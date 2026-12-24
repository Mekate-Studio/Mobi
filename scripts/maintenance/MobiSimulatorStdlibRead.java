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
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/** Records bundled Kotlin/Native library bytes selected by the simulator test link. */
public final class MobiSimulatorStdlibRead {
    private static final String EVIDENCE = "MOBI_SIM_TEST_STDLIB_EVIDENCE";
    private static final String OUTPUT = "build/tasks/_shared-ios-app_linkIosSimulatorArm64TestDebug/shared-ios-app_test.kexe";
    private static final String PLATFORM_PREFIX = "org.jetbrains.kotlin.native.platform.";
    private static final String STDLIB = "stdlib";
    private static final String XCODE_LINKER = "Toolchains/XcodeDefault.xctoolchain/usr/bin/ld";
    private static final int MAX_CONTEXTS = 128;
    private static final int MAX_PLATFORMS = 256;
    private static final int MAX_PLATFORM_ENTRIES = 8192;
    private static final int MAX_FILES = 2048;
    private static final long SOURCE_BYTES = 64L * 1024 * 1024;
    private static final long CACHE_BYTES = 128L * 1024 * 1024;
    private static final long LINKER_BYTES = 16L * 1024 * 1024;
    private static final long OUTPUT_BYTES = 128L * 1024 * 1024;
    private static final int MAX_FILELIST = 2 * 1024 * 1024;
    private static final ThreadLocal<Session> ACTIVE = new ThreadLocal<>();
    private static final ThreadLocal<Session> BUNDLED = new ThreadLocal<>();
    static final String BUNDLED_EVIDENCE = "MOBI_NATIVE_BUNDLED_LIBRARY_EVIDENCE";

    private record Identity(String sha, long bytes) {}
    private record LinkerExecutable(Identity identity, Map<String, Object> attributes, long observedAt) {}
    private record Library(String sha, long bytes, int files, int entries) {}
    private record Cached(String owner, Identity identity) {}
    private record Link(String digest, Map<Path, Cached> archives) {}
    private record Context(Set<Path> platforms, Map<Path, String> owners) {}

    private static final class Session {
        final Path directory;
        final Path output;
        final Map<Path, String> roots;
        final String arguments;
        final long start;
        final Map<Object, Set<Path>> graphs = new IdentityHashMap<>();
        final Map<Object, Context> contexts = new IdentityHashMap<>();
        final Map<Path, Library> measuredPlatforms = new LinkedHashMap<>();
        int platformEntries = MAX_PLATFORM_ENTRIES;
        long platformBytes = SOURCE_BYTES;
        Path stdlib;
        Library source;
        Map<Path, Library> platforms;
        Map<Path, String> cacheOwners;
        Map<Path, String> selected;
        Link before;
        LinkerExecutable linkerBefore;
        LinkerExecutable linkerAfter;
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
        if (System.getenv(BUNDLED_EVIDENCE) != null && arguments.size() <= 512 && arguments.contains("-target=ios_simulator_arm64")) {
            try {
                var roots = Map.of(MobiLocalKlibRead.directory("MOBI_KLIB_WORK"), "{work}", MobiLocalKlibRead.directory("MOBI_KLIB_CACHE"), "{cache}",
                        MobiLocalKlibRead.directory("MOBI_KLIB_HOME"), "{home}");
                BUNDLED.set(new Session(MobiLocalKlibRead.directory(BUNDLED_EVIDENCE), null, roots,
                        MobiLocalKlibRead.argumentsDigest(arguments, roots)));
            } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
                BUNDLED.remove();
            }
        }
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

    static void frontendUnavailable() {
        Session session = BUNDLED.get();
        if (session != null) session.incomplete = true;
    }

    static void frontendResolved(Object graph, Path path, Set<Path> platforms) {
        resolved(BUNDLED.get(), graph, path, platforms);
    }

    static void resolved(Object graph, Path path, Set<Path> platforms) {
        resolved(ACTIVE.get(), graph, path, platforms);
    }

    private static void resolved(Session session, Object graph, Path path, Set<Path> platforms) {
        if (session == null || session.incomplete) return;
        try {
            String name = token(session, path);
            if (!name.endsWith("/klib/common/stdlib") || !path.equals(path.toRealPath())) {
                throw new IOException("Unowned stdlib source");
            }
            if (session.stdlib == null) {
                session.source = library(path, MAX_FILES, SOURCE_BYTES);
                session.stdlib = path;
            } else if (!path.equals(session.stdlib)) {
                throw new IOException("Ambiguous stdlib source");
            }
            if (session.graphs.size() >= MAX_CONTEXTS || platforms.size() > MAX_PLATFORMS) {
                throw new IOException("Bundled library graph limit");
            }
            for (Path platform : platforms) {
                if (session.measuredPlatforms.containsKey(platform)) continue;

                token(session, platform);
                if (session.measuredPlatforms.size() >= MAX_PLATFORMS || !platform.equals(platform.toRealPath())) {
                    throw new IOException("Unowned platform KLib");
                }
                Library snapshot = library(platform, session.platformEntries, session.platformBytes);
                session.measuredPlatforms.put(platform, snapshot);
                session.platformEntries -= snapshot.entries();
                session.platformBytes -= snapshot.bytes();
            }
            session.graphs.put(graph, Set.copyOf(platforms));
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    static void cacheResolved(Object cacheContext, Object graph, Map<String, Object> caches) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete) return;
        try {
            Set<Path> platforms = session.graphs.get(graph);
            if (platforms == null || session.contexts.size() >= MAX_CONTEXTS || caches.size() > MAX_PLATFORMS + 1) {
                throw new IOException("Unbound bundled cache context");
            }
            var owners = new LinkedHashMap<Path, String>();
            for (var entry : caches.entrySet()) {
                Object cache = entry.getValue();
                Class<?> type = Class.forName("org.jetbrains.kotlin.backend.konan.CachedLibraries$Cache", false,
                        cache.getClass().getClassLoader());
                Path root = Path.of((String) type.getMethod("getRootDirectory").invoke(cache));
                token(session, root);
                if (!root.equals(root.toRealPath()) || !Files.isDirectory(root)) {
                    throw new IOException("Unsupported bundled cache root");
                }
                String previous = owners.putIfAbsent(root, entry.getKey());
                if (previous != null && !previous.equals(entry.getKey())) throw new IOException("Conflicting bundled cache owners");
            }
            session.contexts.put(cacheContext, new Context(platforms, owners));
        } catch (IOException | ReflectiveOperationException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    private static void selectCache(Session session, Path binary, Map<Path, String> selected) throws IOException {
        String owner = null;
        for (Path parent = binary.getParent(); parent != null; parent = parent.getParent()) {
            String match = session.cacheOwners.get(parent);
            if (match == null) continue;
            if (owner != null) throw new IOException("Overlapping bundled cache roots");
            owner = match;
        }
        if (owner == null) {
            if (binary.toString().matches(".*(?:/stdlib(?:-per-file)?-cache/|/libstdlib-cache\\.|/(?:lib)?org\\.jetbrains\\.kotlin\\.native\\.platform\\.).*")) {
                throw new IOException("Unbound bundled cache binary");
            }
            return;
        }
        token(session, binary);
        if (!binary.toString().endsWith(".a") && !binary.toString().endsWith(".dylib")) {
            throw new IOException("Unreviewed bundled cache binary");
        }
        selected.put(binary, owner);
        if (selected.size() > MAX_FILES) throw new IOException("Bundled cache selection limit");
    }

    public static void linkerInputs(String output, Object cacheContext, List<?> statics, List<?> dynamics) {
        Session session = ACTIVE.get();
        if (session == null || session.incomplete || !session.output.toString().equals(output)) return;
        try {
            // Cache construction can resolve smaller KLib graphs in this same
            // process. Only this executable's Linker instance supplies its graph.
            Context context = session.contexts.get(cacheContext);
            if (session.selected != null || context == null || statics.size() + dynamics.size() > 8192) {
                throw new IOException("Unsupported cache selection");
            }
            session.platforms = new TreeMap<>();
            for (Path path : context.platforms()) session.platforms.put(path, session.measuredPlatforms.get(path));
            session.cacheOwners = context.owners();
            var selected = new TreeMap<Path, String>();
            for (var group : List.of(statics, dynamics)) {
                for (Object name : group) selectCache(session, Path.of((String) name), selected);
            }
            session.selected = selected;
        } catch (IOException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    public static void beforeCommand(ProcessBuilder process) {
        // Read the command from the builder about to start, at the guarded call site.
        command(-1, process.command());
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
            var selected = new TreeMap<Path, String>();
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
                        selectCache(session, Path.of(line), selected);
                    }
                } else if (argument.startsWith("/")) {
                    selectCache(session, Path.of(argument), selected);
                }
            }
            if (!selected.equals(session.selected)) throw new IOException("The linker selected different bundled caches");

            long remaining = CACHE_BYTES;
            var archives = new LinkedHashMap<Path, Cached>();
            for (var item : selected.entrySet()) {
                Identity id = file(item.getKey(), remaining);
                archives.put(item.getKey(), new Cached(item.getValue(), id));
                remaining -= id.bytes();
            }
            Link link = new Link(HexFormat.of().formatHex(digest.digest()), archives);
            if (exit == -1 && session.before == null) session.before = link;
            else if (exit == 0 && link.equals(session.before) && !session.linkerSucceeded) session.linkerSucceeded = true;
            else session.incomplete = true;
            if (!session.incomplete) observeLinkerExecutable(session, exit, arguments.getFirst());
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            session.incomplete = true;
        }
    }

    private static void observeLinkerExecutable(Session session, int exit, String argument) {
        if (System.getenv("MOBI_SIM_TEST_DEVELOPER_DIR") == null || exit == 0 && session.linkerBefore == null) return;

        try {
            Path developer = MobiLocalKlibRead.directory("MOBI_SIM_TEST_DEVELOPER_DIR");
            Path executable = developer.resolve(XCODE_LINKER);
            if (!executable.toString().equals(argument) || !Files.isExecutable(executable)) return;

            var attributes = linkerAttributes(executable);
            Identity identity = file(executable, LINKER_BYTES);
            if (identity.bytes() == 0 || !attributes.equals(linkerAttributes(executable))) return;

            if (exit == -1) {
                session.linkerBefore = new LinkerExecutable(identity, attributes, MobiLocalKlibRead.now());
            } else if (session.linkerBefore.attributes().equals(attributes) && session.linkerBefore.identity().equals(identity)) {
                session.linkerAfter = new LinkerExecutable(identity, attributes, MobiLocalKlibRead.now());
            }
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            // The archive evidence is independent of the executable fingerprint.
        }
    }

    private static Map<String, Object> linkerAttributes(Path executable) throws IOException {
        return Files.readAttributes(executable, "unix:dev,ino,size,lastModifiedTime,ctime", LinkOption.NOFOLLOW_LINKS);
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

    private static Map<Path, Library> platformLibraries(Session session, Set<Path> paths) throws IOException, NoSuchAlgorithmException {
        if (paths.size() > MAX_PLATFORMS) throw new IOException("Platform KLib limit");
        var selected = new TreeMap<Path, Library>();
        int entries = MAX_PLATFORM_ENTRIES;
        long bytes = SOURCE_BYTES;
        for (Path path : paths) {
            token(session, path);
            if (!path.equals(path.toRealPath())) throw new IOException("Unowned platform KLib");
            Library snapshot = library(path, entries, bytes);
            selected.put(path, snapshot);
            entries -= snapshot.entries();
            bytes -= snapshot.bytes();
        }
        return selected;
    }

    private static Library library(Path root, int entries, long maximum) throws IOException, NoSuchAlgorithmException {
        List<Path> paths;
        try (var walk = Files.walk(root)) {
            paths = walk.limit(entries + 1L).sorted().toList();
        }
        if (paths.size() > entries || !Files.isDirectory(root, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("Bundled KLib tree limit");
        }
        var digest = MessageDigest.getInstance("SHA-256");
        long bytes = 0;
        int files = 0;
        for (Path path : paths) {
            String relative = root.relativize(path).toString();
            if (relative.matches(".*[\\t\\r\\n].*")) throw new IOException("Unexpected bundled KLib member");
            boolean directory = Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS);
            String row = "dir\t" + relative;
            if (!directory) {
                Identity id = file(path, maximum - bytes);
                row = "file\t" + relative + "\t" + id.sha() + "\t" + id.bytes();
                files++;
                bytes += id.bytes();
            }
            digest.update((row + "\n").getBytes(StandardCharsets.UTF_8));
        }
        if (files == 0 || bytes == 0) throw new IOException("Empty bundled KLib tree");
        return new Library(HexFormat.of().formatHex(digest.digest()), bytes, files, paths.size());
    }

    static void finished() {
        finishBundled();
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session == null || session.incomplete || !session.linkerSucceeded) return;
        try {
            if (!session.source.equals(library(session.stdlib, MAX_FILES, SOURCE_BYTES)) ||
                    !session.platforms.equals(platformLibraries(session, session.platforms.keySet()))) return;
            // The successful compiler has finished all work on the test executable.
            Identity output = linkOutput(session);
            long outputObservedAt = MobiLocalKlibRead.now();
            var process = ProcessHandle.current();
            var body = new StringBuilder().append(process.parent().orElseThrow().pid()).append('\t').append(session.start)
                    .append('\t').append(MobiLocalKlibRead.now()).append('\t').append(session.arguments)
                    .append('\t').append(session.before.digest()).append('\n');
            appendLibrary(body, token(session, session.stdlib), session.source);
            if (output != null) {
                body.append("link-output\t").append(outputObservedAt).append('\t').append("{work}/").append(OUTPUT)
                        .append('\t').append(output.sha()).append('\t').append(output.bytes()).append('\n');
            }
            if (session.linkerBefore != null && session.linkerAfter != null) {
                appendLinker(body, "before", session.linkerBefore);
                appendLinker(body, "after", session.linkerAfter);
            }
            for (var entry : session.platforms.entrySet()) {
                body.append("platform-source\t");
                appendLibrary(body, token(session, entry.getKey()), entry.getValue());
            }
            for (var archive : session.before.archives().entrySet()) {
                Cached cached = archive.getValue();
                Identity id = cached.identity();
                if (id.bytes() == 0) return;
                if (!STDLIB.equals(cached.owner())) {
                    body.append("platform-cache\t").append(cached.owner()).append('\t');
                }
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

    private static void finishBundled() {
        Session session = BUNDLED.get();
        BUNDLED.remove();
        if (session == null || session.incomplete || session.graphs.isEmpty() || session.source == null) return;
        try {
            if (!session.source.equals(library(session.stdlib, MAX_FILES, SOURCE_BYTES)) ||
                    !session.measuredPlatforms.equals(platformLibraries(session, session.measuredPlatforms.keySet()))) return;
            var process = ProcessHandle.current();
            var body = new StringBuilder().append(process.parent().orElseThrow().pid()).append('\t').append(session.start)
                    .append('\t').append(MobiLocalKlibRead.now()).append('\t').append(session.arguments)
                    .append('\t').append(session.graphs.size()).append('\n');
            appendLibrary(body, token(session, session.stdlib), session.source);
            for (var entry : new TreeMap<>(session.measuredPlatforms).entrySet()) {
                appendLibrary(body, token(session, entry.getKey()), entry.getValue());
            }
            Files.writeString(session.directory.resolve("compiler-" + process.pid() + ".tsv"), body, StandardOpenOption.CREATE_NEW);
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            // A missing event cannot establish bundled library coverage.
        }
    }

    private static Identity linkOutput(Session session) {
        try {
            if (!Files.isExecutable(session.output)) return null;

            Identity identity = file(session.output, OUTPUT_BYTES);
            return identity.bytes() > 0 ? identity : null;
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            return null;
        }
    }

    private static void appendLinker(StringBuilder body, String stage, LinkerExecutable link) {
        body.append("linker-executable-").append(stage).append('\t').append(link.observedAt()).append('\t')
                .append("{developer}/").append(XCODE_LINKER).append('\t').append(link.identity().sha()).append('\t')
                .append(link.identity().bytes()).append('\n');
    }

    private static void appendLibrary(StringBuilder body, String path, Library identity) {
        body.append(path).append('\t').append(identity.sha()).append('\t')
                .append(identity.bytes()).append('\t').append(identity.files()).append('\n');
    }

    static void aborted() {
        BUNDLED.remove();
        ACTIVE.remove();
    }
}
