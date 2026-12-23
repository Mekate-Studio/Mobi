package mobi.maintenance;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.NoSuchAlgorithmException;
import java.util.List;
import java.util.Map;

final class MobiNativeCompilerJarRead {
    private static final String EVIDENCE = "MOBI_NATIVE_COMPILER_JAR_EVIDENCE";
    private static final ThreadLocal<Session> ACTIVE = new ThreadLocal<>();

    private record Session(Class<?> entry, MobiCompilerJarRead.Jar jar, long start, String arguments) {}

    private MobiNativeCompilerJarRead() {}

    static boolean enabled() {
        return System.getenv(EVIDENCE) != null;
    }

    static void begin(Class<?> entry) {
        ACTIVE.remove();
        if (!enabled()) return;

        var jar = MobiCompilerJarRead.observe(MobiCompilerJarRead.Compiler.NATIVE, entry);
        if (jar != null) ACTIVE.set(new Session(entry, jar, MobiLocalKlibRead.now(), null));
    }

    static void arguments(List<String> arguments) {
        Session session = ACTIVE.get();
        // A test link may expand additional argument lists for nested cache work.
        // Keep the first simulator invocation for the enclosing compiler process.
        if (session == null || session.arguments() != null || arguments.size() > 512 || !arguments.contains("-target=ios_simulator_arm64") ||
                arguments.stream().anyMatch(arg -> arg.startsWith("@") || arg.indexOf(0) >= 0 || arg.length() > 8192)) return;

        try {
            Path work = MobiLocalKlibRead.directory("MOBI_KLIB_WORK");
            Path home = MobiLocalKlibRead.directory("MOBI_KLIB_HOME");
            Path cache = MobiLocalKlibRead.directory("MOBI_KLIB_CACHE");
            String digest = MobiLocalKlibRead.argumentsDigest(arguments, Map.of(work, "{work}", cache, "{cache}", home, "{home}"));
            ACTIVE.set(new Session(session.entry(), session.jar(), session.start(), digest));
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            // The invocation has no bounded argument binding.
        }
    }

    static void finished() {
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session == null || session.arguments() == null) return;

        try {
            var process = ProcessHandle.current();
            observeRuntime(process);

            var jar = MobiCompilerJarRead.observe(MobiCompilerJarRead.Compiler.NATIVE, session.entry());
            if (!session.jar().equals(jar)) return;

            Path home = MobiLocalKlibRead.directory("MOBI_KLIB_HOME");
            Path cache = MobiLocalKlibRead.directory("MOBI_KLIB_CACHE");
            String path;
            if (jar.path().startsWith(home)) {
                path = "{home}/" + home.relativize(jar.path());
            } else if (jar.path().startsWith(cache)) {
                path = "{cache}/" + cache.relativize(jar.path());
            } else {
                return;
            }
            if (path.length() > 512 || path.matches(".*[\\t\\r\\n].*")) return;

            long parent = process.parent().orElseThrow().pid();
            String row = parent + "\t" + session.start() + "\t" + MobiLocalKlibRead.now() + "\t" + session.arguments() + "\t"
                    + path + "\t" + jar.sha256() + "\t" + jar.bytes() + "\n";
            Path evidence = MobiLocalKlibRead.directory(EVIDENCE);
            Files.writeString(evidence.resolve("compiler-" + process.pid() + ".tsv"), row, StandardOpenOption.CREATE_NEW);
        } catch (IOException | RuntimeException unavailable) {
            // The native build can succeed without proving this origin.
        }
    }

    private static void observeRuntime(ProcessHandle process) {
        try {
            // Complete the mapped-file observation inside this compiler receipt.
            MobiMappedJdkRead.observe(process, "MOBI_NATIVE_COMPILER_JDK_EVIDENCE");
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
        } catch (IOException | RuntimeException unavailable) {
            // Missing runtime evidence leaves this proof incomplete independently.
        }
    }

    static void aborted() {
        ACTIVE.remove();
    }
}
