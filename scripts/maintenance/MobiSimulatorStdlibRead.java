package mobi.maintenance;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;

/** Records the stdlib selected by the real shared-ios-app simulator test link. */
public final class MobiSimulatorStdlibRead {
    private static final String EVIDENCE = "MOBI_SIM_TEST_STDLIB_EVIDENCE";
    private static final String OUTPUT = "build/tasks/_shared-ios-app_linkIosSimulatorArm64TestDebug/shared-ios-app_test.kexe";
    private static final int MAX_FILES = 2048;
    private static final long SOURCE_BYTES = 64L * 1024 * 1024;
    private static final long CACHE_BYTES = 128L * 1024 * 1024;
    private static final int MAX_FILELIST = 2 * 1024 * 1024;
    private static final ThreadLocal<Session> ACTIVE = new ThreadLocal<>();

    private record Identity(String sha, long bytes) {}
    private record Library(String sha, long bytes, int files) {}
    private record Link(String digest, Map<Path, Identity> archives) {}

    private static final class Session {
        final Path directory;
        final Path output;
        final Map<Path, String> roots;
        final String arguments;
        final long start;
        final Set<Path> cacheRoots = new LinkedHashSet<>();
        Path stdlib;
        Library source;
        boolean cacheObserved;
        Set<Path> selected;
        Link before;
        boolean linkerSucceeded;
        boolean incomplete;

        Session(Path directory, Path output, Map<Path, String> roots, String arguments) {
            this.directory = directory;
            this.output = output;
            this.roots = roots;
            this.arguments = arguments;
            this.start = MobiLocalKlibRead.now();
        }
    }

    private MobiSimulatorStdlibRead() {}

    static boolean enabled() {
        return System.getenv(EVIDENCE) != null;
    }

    static void begin(List<String> arguments) {
        if (!enabled() || arguments.size() > 512 || !arguments.containsAll(List.of("-target=ios_simulator_arm64",
                "-produce=program", "-generate-test-runner", "-module-name=shared-ios-app_test"))) return;
        try {
            Path work = MobiLocalKlibRead.directory("MOBI_KLIB_WORK");
            Path output = work.resolve(OUTPUT);
            if (!arguments.contains("-output=" + output)) return;
            var roots = Map.of(work, "{work}", MobiLocalKlibRead.directory("MOBI_KLIB_CACHE"), "{cache}",
                    MobiLocalKlibRead.directory("MOBI_KLIB_HOME"), "{home}");
            ACTIVE.set(new Session(MobiLocalKlibRead.directory(EVIDENCE), output, roots,
                    MobiLocalKlibRead.argumentsDigest(arguments, roots)));
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            ACTIVE.remove();
        }
    }

    static void unavailable() {
        Session session = ACTIVE.get();
        if (session != null) session.incomplete = true;
    }

    static void resolved(Path path) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete) return;
        try {
            String name = token(session, path);
            if (!name.endsWith("/klib/common/stdlib") || !path.equals(path.toRealPath())) {
                throw new IOException("Unowned stdlib source");
            }
            if (session.stdlib == null) {
                session.source = library(path);
                session.stdlib = path;
            } else if (!path.equals(session.stdlib)) {
                throw new IOException("Ambiguous stdlib source");
            }
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    static void cacheResolved(Object cache) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete) return;
        try {
            session.cacheObserved = true;
            if (cache == null) return;
            Class<?> type = Class.forName("org.jetbrains.kotlin.backend.konan.CachedLibraries$Cache", false,
                    cache.getClass().getClassLoader());
            Path root = Path.of((String) type.getMethod("getRootDirectory").invoke(cache));
            token(session, root);
            if (!root.equals(root.toRealPath()) || !Files.isDirectory(root) ||
                    (!session.cacheRoots.contains(root) && session.cacheRoots.size() >= 4)) {
                throw new IOException("Unsupported stdlib cache root");
            }
            session.cacheRoots.add(root);
        } catch (IOException | ReflectiveOperationException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    private static boolean stdlibCache(Session session, Path binary) throws IOException {
        boolean owned = session.cacheRoots.stream().anyMatch(binary::startsWith);
        if (!owned && binary.toString().matches(".*(?:/stdlib(?:-per-file)?-cache/|/libstdlib-cache\\.).*")) {
            throw new IOException("Unbound stdlib cache binary");
        }
        return owned;
    }

    static void linkCaches(List<?> statics, List<?> dynamics) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete) return;
        try {
            if (!session.cacheObserved || statics.size() + dynamics.size() > 8192) throw new IOException("Unsupported cache selection");
            var selected = new TreeSet<Path>();
            for (var group : List.of(statics, dynamics)) {
                for (Object name : group) {
                    Path binary = Path.of((String) name);
                    if (stdlibCache(session, binary)) {
                        token(session, binary);
                        selected.add(binary);
                    }
                }
            }
            if (selected.size() > MAX_FILES) throw new IOException("Stdlib cache selection limit");
            session.selected = selected;
        } catch (IOException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    public static void command(int exit, List<String> arguments) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete || arguments.isEmpty() || !arguments.getFirst().endsWith("/bin/ld")) return;
        int output = arguments.indexOf("-o") + 1;
        if (output <= 0 || output >= arguments.size() || !session.output.toString().equals(arguments.get(output))) return;
        try {
            int architecture = arguments.indexOf("-arch") + 1;
            int platform = arguments.indexOf("-platform_version") + 1;
            if (architecture <= 0 || architecture >= arguments.size() || !arguments.get(architecture).equals("arm64") ||
                    platform <= 0 || platform >= arguments.size() || !arguments.get(platform).equals("ios-simulator") ||
                    session.selected == null || session.source == null || arguments.size() > 4096) {
                throw new IOException("Unexpected simulator linker command");
            }

            var digest = MessageDigest.getInstance("SHA-256");
            var selected = new TreeSet<Path>();
            int lists = 0;
            for (int i = 0; i < arguments.size(); i++) {
                String argument = arguments.get(i);
                digest.update(argument.getBytes(StandardCharsets.UTF_8));
                digest.update((byte) 0);
                if (argument.startsWith("@") && (i == 0 || !arguments.get(i - 1).equals("-rpath") ||
                        !Set.of("@executable_path/Frameworks", "@loader_path").contains(argument))) {
                    throw new IOException("Unreviewed linker response file");
                }
                if (argument.equals("-filelist")) {
                    if (i + 1 >= arguments.size() || ++lists > 4) throw new IOException("Linker file list limit");
                    Path list = Path.of(arguments.get(i + 1));
                    if (!list.equals(list.toRealPath())) throw new IOException("Unexpected linker file list");
                    byte[] content = MobiNativeStdlibTrace.readRegular(list, MAX_FILELIST);
                    digest.update(MessageDigest.getInstance("SHA-256").digest(content));
                    for (String line : new String(content, StandardCharsets.UTF_8).lines().toList()) {
                        Path binary = Path.of(line);
                        if (stdlibCache(session, binary)) selected.add(binary);
                    }
                } else if (argument.startsWith("/")) {
                    Path binary = Path.of(argument);
                    if (stdlibCache(session, binary)) selected.add(binary);
                }
            }
            if (!selected.equals(session.selected)) throw new IOException("The linker selected different stdlib caches");

            long remaining = CACHE_BYTES;
            var archives = new LinkedHashMap<Path, Identity>();
            for (Path binary : selected) {
                Identity id = file(binary, remaining);
                archives.put(binary, id);
                remaining -= id.bytes();
            }
            Link link = new Link(HexFormat.of().formatHex(digest.digest()), archives);
            if (exit == -1 && session.before == null) session.before = link;
            else if (exit == 0 && link.equals(session.before) && !session.linkerSucceeded) session.linkerSucceeded = true;
            else session.incomplete = true;
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    private static String token(Session session, Path path) throws IOException {
        if (!path.isAbsolute() || !path.equals(path.normalize()) || path.toString().matches(".*[\\t\\r\\n].*")) {
            throw new IOException("Unexpected input path");
        }
        for (var root : session.roots.entrySet()) {
            if (path.startsWith(root.getKey()) && !path.equals(root.getKey())) {
                String value = root.getValue() + "/" + root.getKey().relativize(path);
                if (value.getBytes(StandardCharsets.UTF_8).length > 512) throw new IOException("Input path length limit");
                return value;
            }
        }
        throw new IOException("Input outside the owned compiler roots");
    }

    private static Identity file(Path path, long maximum) throws IOException, NoSuchAlgorithmException {
        if (!path.equals(path.toRealPath())) throw new IOException("Unexpected input file");
        var before = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!before.isRegularFile() || before.size() > maximum) throw new IOException("Input file size limit");

        var digest = MessageDigest.getInstance("SHA-256");
        long count = 0;
        try (var stream = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
            byte[] buffer = new byte[65536];
            int read;
            while ((read = stream.read(buffer)) != -1) {
                count += read;
                if (count > maximum) throw new IOException("Input file size limit");
                digest.update(buffer, 0, read);
            }
        }
        var after = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!after.isRegularFile() || count != before.size() || count != after.size() || !path.equals(path.toRealPath()) ||
                !before.lastModifiedTime().equals(after.lastModifiedTime()) || !java.util.Objects.equals(before.fileKey(), after.fileKey())) {
            throw new IOException("Input changed during capture");
        }
        return new Identity(HexFormat.of().formatHex(digest.digest()), count);
    }

    private static Library library(Path root) throws IOException, NoSuchAlgorithmException {
        List<Path> paths;
        try (var walk = Files.walk(root)) {
            paths = walk.limit(MAX_FILES + 1L).sorted().toList();
        }
        if (paths.size() > MAX_FILES || !Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("Stdlib tree limit");
        }
        var digest = MessageDigest.getInstance("SHA-256");
        long bytes = 0;
        int files = 0;
        for (Path path : paths) {
            String relative = root.relativize(path).toString();
            if (relative.matches(".*[\\t\\r\\n].*")) throw new IOException("Unexpected stdlib member");
            boolean directory = Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS);
            String row = "dir\t" + relative;
            if (!directory) {
                Identity id = file(path, SOURCE_BYTES - bytes);
                row = "file\t" + relative + "\t" + id.sha() + "\t" + id.bytes();
                files++;
                bytes += id.bytes();
            }
            digest.update((row + "\n").getBytes(StandardCharsets.UTF_8));
        }
        if (files == 0 || bytes == 0) throw new IOException("Empty stdlib tree");
        return new Library(HexFormat.of().formatHex(digest.digest()), bytes, files);
    }

    static void finished() {
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session == null || session.incomplete || !session.linkerSucceeded) return;
        try {
            if (!session.source.equals(library(session.stdlib))) return;
            var process = ProcessHandle.current();
            var body = new StringBuilder().append(process.parent().orElseThrow().pid()).append('\t').append(session.start)
                    .append('\t').append(MobiLocalKlibRead.now()).append('\t').append(session.arguments)
                    .append('\t').append(session.before.digest()).append('\n');
            body.append(token(session, session.stdlib)).append('\t').append(session.source.sha()).append('\t')
                    .append(session.source.bytes()).append('\t').append(session.source.files()).append('\n');
            for (var archive : session.before.archives().entrySet()) {
                Identity id = archive.getValue();
                if (id.bytes() == 0) return;
                body.append(token(session, archive.getKey())).append('\t').append(id.sha()).append('\t').append(id.bytes()).append('\n');
            }
            byte[] receipt = body.toString().getBytes(StandardCharsets.UTF_8);
            if (receipt.length <= 512 * 1024) {
                Files.write(session.directory.resolve("compiler-" + process.pid() + ".tsv"), receipt, StandardOpenOption.CREATE_NEW);
            }
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            // Evidence is optional to the compiler, but required to verify this claim.
        }
    }

    static void aborted() {
        ACTIVE.remove();
    }
}
