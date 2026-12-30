import java.io.BufferedWriter;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.CodeSource;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.time.Duration;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Map;
import java.util.TreeMap;
import java.util.Set;
import jdk.jfr.Recording;
import jdk.jfr.consumer.RecordedEvent;
import jdk.jfr.consumer.RecordedMethod;
import jdk.jfr.consumer.RecordingFile;

/** Observes selected class definitions and ordinary method entries in local compiler/build JVMs. */
public final class MobiRuntimeObserver {
    private static final Set<String> ROLES = Set.of(
        "org.jetbrains.amper.cli.MainKt", "org.gradle.launcher.daemon.bootstrap.GradleDaemon",
        "org.gradle.process.internal.worker.GradleWorkerMain", "worker.org.gradle.process.internal.worker.GradleWorkerMain",
        "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler", "com.android.tools.lint.Main",
        "com.android.tools.lint.LintCliClient", "com.android.build.gradle.tasks.LintGlobalTask");

    private static final String NONCE = "mobi.maintenance.runtime.nonce";
    private static final String MARKER = "MobiRuntimeObserver$Marker";
    private static final Map<String, String> WATCHED = readWatches();

    private static Map<String, String> readWatches() {
        Map<String, String> watches = new TreeMap<>();
        watches.put(MARKER, "ready");
        try (InputStream input = MobiRuntimeObserver.class.getResourceAsStream("/mobi-observer-watches.tsv")) {
            if (input == null) throw new IllegalStateException("observer watch list missing");
            String text = new String(input.readNBytes(16_384), StandardCharsets.UTF_8);
            for (String line : text.lines().toList()) {
                String[] row = line.split("\t", -1);
                if (row.length != 2 || !row[0].matches("[A-Za-z_$][A-Za-z0-9_$.]*")
                    || !row[1].matches("[A-Za-z0-9_$<>]*") || watches.putIfAbsent(row[0], row[1]) != null) {
                    throw new IllegalStateException("invalid observer watch");
                }
            }
        } catch (Exception problem) {
            throw new IllegalStateException("observer watch list unavailable", problem);
        }
        return Map.copyOf(watches);
    }

    private static boolean thirdParty(String name) {
        return !name.equals(MARKER) && !name.startsWith("sun.") && !name.startsWith("jdk.internal.");
    }

    private static String identity(Path file) throws Exception {
        long length = Files.size(file);
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS) || length < 1 || length > 32L * 1024 * 1024) {
            throw new IllegalStateException("bounded provider archive required");
        }
        MessageDigest sha = MessageDigest.getInstance("SHA-256");
        try (InputStream input = Files.newInputStream(file)) {
            byte[] buffer = new byte[65536];
            long read = 0;
            for (int count; (count = input.read(buffer)) != -1;) {
                read += count;
                if (read > length) throw new IllegalStateException("provider archive grew");
                sha.update(buffer, 0, count);
            }
            if (read != length || Files.size(file) != length) throw new IllegalStateException("provider archive changed");
        }
        return length + "\t" + HexFormat.of().formatHex(sha.digest());
    }

    private static final class Observer implements ClassFileTransformer {
        private final BufferedWriter log;
        private final Set<String> seen = new HashSet<>();
        private final Map<Path, String> identities = new HashMap<>();

        Observer(BufferedWriter log) { this.log = log; }

        synchronized void record(String value) {
            try {
                log.write(value);
                log.newLine();
                log.flush();
            } catch (Exception problem) {
                throw new IllegalStateException("Runtime observation failed", problem);
            }
        }

        @Override public synchronized byte[] transform(Module module, ClassLoader loader, String raw, Class<?> previous,
                                                       ProtectionDomain domain, byte[] bytes) {
            if (raw == null) return null;
            String name = raw.replace('/', '.');
            if (ROLES.contains(name) && seen.add("role:" + name)) record("role\t" + name);
            if (!WATCHED.containsKey(name)) return null;
            try {
                CodeSource source = domain == null ? null : domain.getCodeSource();
                Path file = source == null || !source.getLocation().getProtocol().equals("file")
                    ? null : Path.of(source.getLocation().toURI()).toRealPath();
                String key = name + "\t" + file;
                if (!seen.add(key)) return null;
                if (seen.size() > 96) throw new IllegalStateException("class observation limit");
                String receipt = "-\t-\t-";
                if (name.startsWith("jdk.internal.net.http.") || name.startsWith("sun.security.ssl.")) {
                    if (module == null || !Set.of("java.base", "java.net.http").contains(module.getName())) {
                        throw new IllegalStateException("unexpected JDK module origin");
                    }
                    receipt = "jrt:" + module.getName() + "\t-\t-";
                } else if (thirdParty(name)) {
                    if (file == null || file.toString().matches("(?s).*[\\t\\r\\n].*")) throw new IllegalStateException("provider origin unavailable");
                    if (!identities.containsKey(file)) identities.put(file, identity(file));
                    receipt = file + "\t" + identities.get(file);
                }
                record("class\t" + name + "\t" + receipt);
            } catch (Exception error) {
                record("error\t" + name + "\t" + error.getClass().getName());
            }
            return null;
        }
    }

    private static final class Marker { static long ready() { return System.nanoTime(); } }

    public static void premain(String output, Instrumentation instrumentation) throws Exception {
        Path directory = Path.of(output).toRealPath();
        String nonce = System.getProperty(NONCE, "");
        if (!Files.isDirectory(directory) || !nonce.matches("[0-9a-f]{32}")) throw new IllegalArgumentException("observer scope missing");
        long pid = ProcessHandle.current().pid();
        long started = ProcessHandle.current().info().startInstant().orElseThrow().toEpochMilli();
        String key = pid + "-" + started;
        Observer observer = new Observer(Files.newBufferedWriter(directory.resolve(key + ".tsv"), StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE));
        observer.record("start\t" + pid + "\t" + started + "\t" + nonce);
        instrumentation.addTransformer(observer);
        if (Arrays.stream(instrumentation.getAllLoadedClasses()).map(Class::getName)
            .anyMatch(name -> thirdParty(name) && WATCHED.containsKey(name))) {
            observer.record("error\tpreloaded_watched_class");
        }
        Recording recording = new Recording();
        String filter = String.join(";", WATCHED.entrySet().stream()
            .map(entry -> entry.getValue().isEmpty() ? entry.getKey() : entry.getKey() + "::" + entry.getValue()).sorted().toList());
        recording.enable("jdk.MethodTrace").with("filter", filter).withThreshold(Duration.ZERO);
        recording.enable("jdk.DataLoss");
        recording.enable("jdk.JVMInformation").with("period", "beginChunk");
        recording.enable("jdk.ProcessStart").withoutStackTrace();
        recording.setName("mobi-runtime-observation");
        recording.setMaxSize(4L * 1024 * 1024);
        recording.setDestination(directory.resolve(key + ".jfr"));
        recording.setDumpOnExit(true);
        recording.start();
        Marker.ready();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> observer.record("shutdown")));
    }

    public static void main(String[] args) throws Exception {
        for (String file : args) {
            Path path = Path.of(file);
            System.out.println("recording\t" + path.getFileName());
            int scanned = 0;
            try (RecordingFile recording = new RecordingFile(path)) {
                while (recording.hasMoreEvents()) {
                    if (++scanned > 4096) throw new IllegalStateException("recording event limit");
                    RecordedEvent event = recording.readEvent();
                    switch (event.getEventType().getName()) {
                        case "jdk.DataLoss" -> throw new IllegalStateException("recording data loss");
                        case "jdk.JVMInformation" -> {
                            String options = event.getString("jvmArguments");
                            String nonce = Arrays.stream(options.split("\\s+")).filter(option -> option.startsWith("-D" + NONCE + "="))
                                .reduce((first, second) -> { throw new IllegalStateException("multiple scope tags"); }).orElse("");
                            System.out.println("vm\t" + event.getLong("pid") + "\t" + nonce);
                        }
                        case "jdk.ProcessStart" -> {
                            String command = event.getString("command");
                            if (command != null && command.matches("(?s)(?:[^ ]*/)?java(?:[ ]|$).*")) {
                                System.out.println("java-child\t" + event.getLong("pid"));
                            }
                        }
                        case "jdk.MethodTrace" -> {
                            RecordedMethod method = event.getValue("method");
                            String owner = method.getType().getName().replace('/', '.');
                            if (!WATCHED.containsKey(owner)) throw new IllegalStateException("unexpected method trace class");
                            System.out.println("method\t" + owner + "\t" + method.getName());
                        }
                        default -> { }
                    }
                }
            }
        }
    }
}
