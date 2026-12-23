package mobi.maintenance;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.util.HexFormat;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.jar.JarFile;

public final class MobiCompilerJarRead {
    static final String JVM_CLASS_SHA256 = "04835d66773175310f146ca5a9fbd21b9e3ab4130110d261aa2fef0c9472f346";
    static final String NATIVE_CLASS_SHA256 = "95585c61b79ee2c4858dcc5c014ad05af6731335a8d9d9fa65b26e0e10a6912d";
    private static final int CLASS_LIMIT = 1024 * 1024;

    public enum Compiler {
        JVM("org/jetbrains/kotlin/cli/jvm/K2JVMCompiler.class", JVM_CLASS_SHA256,
                "kotlin-compiler-embeddable-2\\.5\\.0(?:-RC)?\\.jar", 64),
        NATIVE("org/jetbrains/kotlin/cli/bc/K2NativeKt.class", NATIVE_CLASS_SHA256,
                "kotlin-native-compiler-embeddable\\.jar", 96);

        final String entry;
        final String sha256;
        final String filename;
        final long limit;
        final Map<ClassLoader, Jar> origins = new WeakHashMap<>();

        Compiler(String entry, String sha256, String filename, int mebibytes) {
            this.entry = entry;
            this.sha256 = sha256;
            this.filename = filename;
            this.limit = mebibytes * 1024L * 1024;
        }
    }

    record Jar(Path path, Map<String, Object> initial, String sha256, long bytes) {
        String fields() {
            return path.getFileName() + "\t" + sha256 + "\t" + bytes;
        }
    }

    public static synchronized void defined(Compiler compiler, ClassLoader loader, ProtectionDomain domain) {
        if (compiler.origins.containsKey(loader)) return;
        try {
            Path jar = origin(domain);
            if (jar == null || !jar.getFileName().toString().matches(compiler.filename)) return;

            var initial = attributes(jar);
            long size = (long) initial.get("size");
            if (!(boolean) initial.get("isRegularFile") || size <= 0 || size > compiler.limit) return;
            try (var archive = new JarFile(jar.toFile())) {
                var entry = archive.getJarEntry(compiler.entry);
                if (entry == null || entry.isDirectory()) return;
                try (var input = archive.getInputStream(entry)) {
                    byte[] bytes = input.readNBytes(CLASS_LIMIT + 1);
                    if (bytes.length > CLASS_LIMIT || !compiler.sha256.equals(hex(MessageDigest.getInstance("SHA-256").digest(bytes)))) return;
                }
            }

            var digest = MessageDigest.getInstance("SHA-256");
            byte[] buffer = new byte[64 * 1024];
            long remaining = size;
            try (var input = Files.newInputStream(jar, LinkOption.NOFOLLOW_LINKS)) {
                while (remaining > 0) {
                    int read = input.read(buffer, 0, (int) Math.min(buffer.length, remaining));
                    if (read <= 0) return;
                    digest.update(buffer, 0, read);
                    remaining -= read;
                }
                if (input.read() != -1) return;
            }
            if (initial.equals(attributes(jar))) compiler.origins.put(loader, new Jar(jar, initial, hex(digest.digest()), size));
        } catch (Exception unavailable) {
            // The compiler can run, but its defining archive earns no credit.
        }
    }

    private static Path origin(ProtectionDomain domain) throws java.net.URISyntaxException {
        var source = domain == null ? null : domain.getCodeSource();
        return source == null || !"file".equals(source.getLocation().getProtocol()) ? null : Path.of(source.getLocation().toURI());
    }

    private MobiCompilerJarRead() {}

    static synchronized Jar observe(Compiler compiler, Class<?> entry) {
        Jar jar = compiler.origins.get(entry.getClassLoader());
        if (jar == null) return null;
        try {
            // A reused compiler classloader must still point at the same file.
            return jar.path().equals(origin(entry.getProtectionDomain())) && jar.initial().equals(attributes(jar.path())) ? jar : null;
        } catch (Exception unavailable) {
            return null;
        }
    }

    private static Map<String, Object> attributes(Path path) throws IOException {
        if (!path.equals(path.toRealPath())) throw new IOException("Noncanonical compiler JAR");
        return Files.readAttributes(path, "unix:dev,ino,isRegularFile,size,lastModifiedTime,ctime", LinkOption.NOFOLLOW_LINKS);
    }

    private static String hex(byte[] bytes) {
        return HexFormat.of().formatHex(bytes);
    }
}
