package mobi.maintenance;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

public final class MobiLocalKlibRead {
    private static final int MAX_BYTES = 1024 * 1024;
    private static final int MAX_INPUTS = 8;
    private static final Set<String> OPTIONS = Set.of("-library", "-l", "-friend-modules", "-Xinclude", "-Xrefines-paths");
    private static final ThreadLocal<Session> ACTIVE = new ThreadLocal<>();

    private record Identity(String sha, int bytes) {}
    private record Session(Path evidence, Path directory, String arguments, long start, Map<Path, Identity> files,
                           Map<Integer, Identity> selections) {}

    private MobiLocalKlibRead() {}

    public static void begin(Class<?> compiler) {
        MobiNativeCompilerJarRead.begin(compiler);
        if (System.getenv("MOBI_KLIB_EVIDENCE") != null) ACTIVE.set(new Session(null, null, null, 0, Map.of(), Map.of()));
    }

    static long now() {
        Instant time = Instant.now();
        return time.getEpochSecond() * 1_000_000_000L + time.getNano();
    }

    private static MessageDigest sha256() throws NoSuchAlgorithmException {
        return MessageDigest.getInstance("SHA-256");
    }

    private static byte[] read(Path path) throws IOException {
        if (!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS) || !path.equals(path.toRealPath())) {
            throw new IOException("Unowned KLib input");
        }
        try (var stream = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
            byte[] bytes = stream.readNBytes(MAX_BYTES + 1);
            if (bytes.length == 0 || bytes.length > MAX_BYTES) throw new IOException("Unsupported KLib size");
            return bytes;
        }
    }

    private static Identity identity(byte[] bytes) throws NoSuchAlgorithmException {
        return new Identity(HexFormat.of().formatHex(sha256().digest(bytes)), bytes.length);
    }

    static Path directory(String name) throws IOException {
        Path path = Path.of(System.getenv(name));
        if (!path.isAbsolute() || !path.equals(path.toRealPath()) || !Files.isDirectory(path) ||
                path.toString().matches(".*[\\t\\r\\n].*")) throw new IOException("Unowned KLib root");
        return path;
    }

    static String argumentsDigest(List<String> arguments, Map<Path, String> roots) throws NoSuchAlgorithmException {
        var ordered = roots.entrySet().stream().sorted(Comparator.comparingInt(
                (Map.Entry<Path, String> root) -> root.getKey().toString().length()).reversed()).toList();
        var digest = sha256();
        for (String argument : arguments) {
            for (var root : ordered) argument = argument.replace(root.getKey().toString(), root.getValue());
            digest.update(argument.getBytes(StandardCharsets.UTF_8));
            digest.update((byte) 0);
        }
        return HexFormat.of().formatHex(digest.digest());
    }

    private static boolean freshCache(List<String> arguments, Path tasks, Path home, Path phaseCache) throws IOException {
        // A warm incremental link could reuse compiled code. The reviewed fresh
        // link may retain its normal flags, with no pre-existing local cache.
        if (arguments.stream().anyMatch(arg -> arg.startsWith("-Xcache-") || arg.startsWith("-Xauto-cache-dir"))) return false;
        var incremental = arguments.stream().filter(arg -> arg.startsWith("-Xic-cache-dir")).toList();
        if (incremental.size() > 1 || arguments.contains("-Xenable-incremental-compilation") && incremental.isEmpty()) return false;
        for (String arg : arguments) {
            if (arg.startsWith("-Xauto-cache-from") && !arg.equals("-Xauto-cache-from=" + home.resolve("Library/Caches/JetBrains/Kotlin")) &&
                    !arg.equals("-Xauto-cache-from=" + phaseCache)) {
                return false;
            }
            if (arg.startsWith("-Xic-cache-dir")) {
                if (!arg.startsWith("-Xic-cache-dir=")) return false;
                Path cache = Path.of(arg.substring("-Xic-cache-dir=".length()));
                if (!cache.startsWith(tasks) || !cache.equals(cache.normalize()) ||
                        !cache.getParent().equals(cache.getParent().toRealPath())) return false;
                if (Files.exists(cache, LinkOption.NOFOLLOW_LINKS)) {
                    if (!cache.equals(cache.toRealPath()) || !Files.isDirectory(cache)) return false;
                    try (var entries = Files.newDirectoryStream(cache)) {
                        if (entries.iterator().hasNext()) return false;
                    }
                }
            }
        }
        return true;
    }

    public static List<String> supply(List<String> arguments) {
        MobiNativeCompilerJarRead.arguments(arguments);
        MobiSimulatorStdlibRead.begin(arguments);
        Session active = ACTIVE.get();
        if (active == null || active.directory() != null || arguments.size() > 512 ||
                !arguments.contains("-target=ios_simulator_arm64")) return arguments;

        Path copies = null;
        try {
            Path work = directory("MOBI_KLIB_WORK");
            Path home = directory("MOBI_KLIB_HOME");
            Path cache = directory("MOBI_KLIB_CACHE");
            Path tasks = work.resolve("build/tasks");
            Path evidence = directory("MOBI_KLIB_EVIDENCE");
            if (evidence.startsWith(work) || !freshCache(arguments, tasks, home, cache)) return arguments;
            var selections = new LinkedHashMap<Integer, Path>();
            for (int i = 0; i < arguments.size(); i++) {
                String argument = arguments.get(i);
                if (argument.startsWith("@") || argument.indexOf(0) >= 0 || argument.length() > 8192) return arguments;
                int equals = argument.indexOf('=');
                if (equals < 0 || !OPTIONS.contains(argument.substring(0, equals))) continue;
                String value = argument.substring(equals + 1);
                if (!value.startsWith(tasks + "/") || !value.endsWith(".klib")) continue;
                Path path = Path.of(value);
                if (!path.equals(path.normalize()) || value.matches(".*[:,;\\t\\r\\n].*")) return arguments;
                selections.put(i, path);
            }
            if (selections.isEmpty() || selections.size() > MAX_INPUTS) return arguments;

            long started = now();
            String digest = argumentsDigest(arguments, Map.of(work, "{work}", cache, "{cache}", home, "{home}"));
            // Failed or cancelled native children can exit before Java returns.
            // Keep transient copies in the phase workspace the executor removes.
            Path build = tasks.getParent();
            if (!build.equals(build.toRealPath())) return arguments;
            copies = Files.createTempDirectory(build, "mobi-klibs-", PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")));
            var snapshots = new LinkedHashMap<Path, Path>();
            var identities = new LinkedHashMap<Path, Identity>();
            var effective = new ArrayList<>(arguments);
            var selected = new LinkedHashMap<Integer, Identity>();
            for (var selection : selections.entrySet()) {
                Path source = selection.getValue();
                Path copy = snapshots.get(source);
                if (copy == null) {
                    Path folder = Files.createDirectory(copies.resolve(Integer.toString(snapshots.size())));
                    copy = folder.resolve(source.getFileName());
                    byte[] content = read(source);
                    Files.write(copy, content, StandardOpenOption.CREATE_NEW);
                    Files.setPosixFilePermissions(copy, PosixFilePermissions.fromString("r--------"));
                    snapshots.put(source, copy);
                    identities.put(copy, identity(content));
                }
                int position = selection.getKey();
                String argument = arguments.get(position);
                effective.set(position, argument.substring(0, argument.indexOf('=') + 1) + copy);
                selected.put(position, identities.get(copy));
            }
            ACTIVE.set(new Session(evidence, copies, digest, started, identities, selected));
            return effective;
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            remove(copies);
            return arguments;
        }
    }

    public static void finished() {
        MobiNativeCompilerJarRead.finished();
        MobiSimulatorStdlibRead.finished();
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session == null || session.directory() == null) return;
        try {
            for (var entry : session.files().entrySet()) {
                if (!entry.getValue().equals(identity(read(entry.getKey())))) return;
            }
            var process = ProcessHandle.current();
            long parent = process.parent().orElseThrow().pid();
            var body = new StringBuilder().append(parent).append('\t').append(session.start()).append('\t')
                    .append(now()).append('\t').append(session.arguments()).append('\n');
            // Supply order is deterministic. A KLib used in two roles keeps one
            // copy but writes a separate position for each actual selection.
            for (var selected : session.selections().entrySet()) {
                Identity id = selected.getValue();
                body.append(selected.getKey()).append('\t').append(id.sha()).append('\t').append(id.bytes()).append('\n');
            }
            Files.writeString(session.evidence().resolve("compiler-" + process.pid() + ".tsv"), body, StandardOpenOption.CREATE_NEW);
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            // The baseline build remains usable when independent evidence is unavailable.
        } finally {
            remove(session.directory());
        }
    }

    public static void aborted() {
        MobiNativeCompilerJarRead.aborted();
        MobiSimulatorStdlibRead.aborted();
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session != null) remove(session.directory());
    }

    private static void remove(Path directory) {
        if (directory == null) return;
        try (var tree = Files.walk(directory)) {
            for (Path path : tree.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(path);
        } catch (IOException unavailable) {
            // The owned assessment workspace is cleaned by the executor.
        }
    }
}
