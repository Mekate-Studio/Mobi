package mobi.maintenance;

import java.io.IOException;
import java.nio.file.FileSystems;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.HexFormat;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;

public final class MobiJvmSystemImageRead {
    private static final String OUTPUT = System.getenv("MOBI_JVM_IMAGE_EVIDENCE");
    private static final ThreadLocal<Scope> SCOPE = new ThreadLocal<>();
    private static final AtomicInteger SEQUENCE = new AtomicInteger();
    private static final int MAX_ANDROID_SAMPLES = 11;
    private static final Set<String> MODULES = Set.of("android-app", "android-app_test", "swift-export",
            "shared-core", "shared-core_test", "shared-di", "shared-di_test", "shared-feature-home", "shared-feature-home_test",
            "shared-feature-nearby-vehicle-map", "shared-feature-nearby-vehicle-map_test", "shared-ui-home");
    private static final String MEMBER = "/modules/[a-z][a-z0-9.]{0,80}/[A-Za-z0-9_$/-]{1,250}\\.class";

    private static final class Scope {
        final String module;
        final String home;
        final Class<?> compiler;
        final MobiCompilerJarRead.Jar jar;
        boolean sampled;
        String sample;

        Scope(String module, String home, Class<?> compiler) {
            this.module = module;
            this.home = home;
            this.compiler = compiler;
            this.jar = MobiCompilerJarRead.observe(MobiCompilerJarRead.Compiler.JVM, compiler);
        }
    }

    public static void begin(String module, String home, boolean noJdk, String jdkRelease, Class<?> compiler) {
        SCOPE.remove();
        // An older API release can select ct.sym instead of the runtime image.
        boolean runtimeRelease = jdkRelease == null || jdkRelease.equals(Integer.toString(Runtime.version().feature()));
        if (OUTPUT != null && !noJdk && runtimeRelease && home != null && module != null && MODULES.contains(module)) {
            SCOPE.set(new Scope(module, home, compiler));
        }
    }

    public static byte[] read(Path file, String home) throws IOException {
        byte[] bytes = Files.readAllBytes(file);
        Scope scope = selected(file, home);
        if (scope != null) {
            scope.sampled = true;
            if (bytes.length > 0 && bytes.length <= 1024 * 1024) remember(scope, file, bytes);
        }
        return bytes;
    }

    public static java.io.InputStream stream(Path file, java.nio.file.OpenOption[] options, String home) throws IOException {
        Scope scope = selected(file, home);
        if (scope != null) {
            scope.sampled = true;
            try (var source = Files.newInputStream(file, options)) {
                byte[] bytes = source.readNBytes(1024 * 1024 + 1);
                if (bytes.length > 0 && bytes.length <= 1024 * 1024) {
                    remember(scope, file, bytes);
                    return new java.io.ByteArrayInputStream(bytes);
                }
            }
        }
        return Files.newInputStream(file, options);
    }

    private static Scope selected(Path file, String home) {
        Scope scope = SCOPE.get();
        return scope != null && !scope.sampled && scope.home.equals(home) &&
                "jrt".equals(file.getFileSystem().provider().getScheme()) && file.toAbsolutePath().toString().matches(MEMBER) ? scope : null;
    }

    private static void remember(Scope scope, Path file, byte[] bytes) {
        scope.sample = file.toAbsolutePath() + "\t" + sha(bytes) + "\t" + bytes.length;
    }

    public static void finish(Object exitCode) {
        Scope scope = SCOPE.get();
        SCOPE.remove();
        if (scope == null || scope.sample == null || !(exitCode instanceof Enum<?> code) || !"OK".equals(code.name())) return;
        int sequence = SEQUENCE.getAndIncrement();
        // Keep one extra record so the collector can distinguish overflow from an exact fit.
        if (sequence > MAX_ANDROID_SAMPLES) return;
        Instant now = Instant.now();
        long nanos = now.getEpochSecond() * 1_000_000_000L + now.getNano();
        String jar = scope.jar != null && scope.jar.equals(MobiCompilerJarRead.observe(MobiCompilerJarRead.Compiler.JVM, scope.compiler))
                ? "\t" + scope.jar.fields() : "";
        String row = nanos + "\t" + scope.module + "\t" +
                sha(scope.home.getBytes(java.nio.charset.StandardCharsets.UTF_8)) + "\t" + scope.sample + jar + "\n";
        try {
            Files.writeString(Path.of(OUTPUT, "compiler-" + ProcessHandle.current().pid() + "-" + sequence + ".tsv"), row,
                    java.nio.file.StandardOpenOption.CREATE_NEW, java.nio.file.StandardOpenOption.WRITE);
        } catch (IOException unavailable) {
            // The missing event leaves this span incomplete.
        }
    }

    public static void abort() {
        SCOPE.remove();
    }

    // Read the bounded reference entries with the selected JDK's own JRT provider.
    public static void main(String[] args) throws IOException {
        if (args.length == 0 || args.length > MAX_ANDROID_SAMPLES) throw new IllegalArgumentException("JRT member count out of bounds");
        var jrt = FileSystems.getFileSystem(java.net.URI.create("jrt:/"));
        for (String member : args) {
            if (!member.matches(MEMBER)) throw new IllegalArgumentException("Invalid JRT member");
            try (var stream = Files.newInputStream(jrt.getPath(member))) {
                byte[] bytes = stream.readNBytes(1024 * 1024 + 1);
                if (bytes.length == 0 || bytes.length > 1024 * 1024) throw new IOException("JRT member out of bounds");
                System.out.println(member + "\t" + sha(bytes) + "\t" + bytes.length);
            }
        }
    }

    private static String sha(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }
}
