package mobi.maintenance;

import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassHierarchyResolver;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.CodeBuilder;
import java.lang.classfile.CodeElement;
import java.lang.classfile.CodeTransform;
import java.lang.classfile.MethodTransform;
import java.lang.classfile.instruction.InvokeInstruction;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.TreeSet;
import java.util.concurrent.atomic.AtomicInteger;

/** Native backend hooks shared by the Swift export and simulator test-link proofs. */
public final class MobiNativeStdlibTrace {
    private static final String LOADER = "org/jetbrains/kotlin/backend/konan/serialization/LoadNativeKlibsKt";
    private static final String DAG = "org/jetbrains/kotlin/backend/konan/library/KlibDAG";
    private static final String CACHES = "org/jetbrains/kotlin/backend/konan/CachedLibraries";
    private static final String LINK = "org/jetbrains/kotlin/backend/konan/ResolvedCacheBinaries";
    private static final String NATIVE_LINKER = "org/jetbrains/kotlin/backend/konan/Linker";
    private static final ClassDesc CONFIG = ClassDesc.of("org.jetbrains.kotlin.backend.konan.NativeSecondStageCompilationConfig");
    private static final ClassDesc CACHED_LIBRARIES = ClassDesc.ofInternalName(CACHES);
    private static final ClassDesc RESOLVED_BINARIES = ClassDesc.ofInternalName(LINK);
    private static final String COMMAND = "org/jetbrains/kotlin/konan/exec/Command";
    private static final int MAX_SKPARAGRAPH = 4 * 1024 * 1024;
    private static final int MAX_FILELIST = 256 * 1024;
    private static final String PLATFORM_PREFIX = "org.jetbrains.kotlin.native.platform.";
    private static final String PLATFORM_ROOT = "klib/platform/ios_simulator_arm64";
    private static final int MAX_PLATFORMS = 256;
    // Both reviewed Kotlin/Native distributions have these exact class bodies.
    private static final Map<String, String> CLASSES = Map.of(
            LOADER, "013b43e929f276d1bb58d21b38b4be00cc3a2083db8c9dad1e4bfa4b01a67674",
            DAG, "0dbdb53ae9fa57456872e4542c40b91754bf39d9c76a13f42f5ad714020c3b5a",
            CACHES, "3d63585d1bf2dc8cca002cd815021830f0439a2cb3b00b1263e932db56f7adad",
            LINK, "04a1cdd88f2a3e004d17f195cf8d109b6af8afd997069521a403039888b38f74",
            NATIVE_LINKER, "5d64f9e14a35dced20fb880d2e904e4c7fb529269eb859047e25477dec901f2d",
            COMMAND, "4ce3964248093899d56dd124e02f132861544fdfb0b1471ad0d5d9af3462a210");
    private static final Map<String, String> CONSTRUCTORS = Map.of(
            DAG, "(Ljava/util/Map;)V",
            CACHES, "(Lorg/jetbrains/kotlin/config/CompilerConfiguration;Lorg/jetbrains/kotlin/konan/target/KonanTarget;"
                    + "Lorg/jetbrains/kotlin/backend/konan/library/KlibDAG;Ljava/util/Map;Ljava/util/List;Ljava/nio/file/Path;"
                    + "Ljava/util/List;Lorg/jetbrains/kotlin/library/KotlinLibrary;)V",
            LINK, "(Ljava/util/List;Ljava/util/List;)V");
    private static final ClassDesc SIMULATOR = ClassDesc.of("mobi.maintenance.MobiSimulatorStdlibRead");
    private static final ClassDesc TRACE = ClassDesc.of("mobi.maintenance.MobiNativeStdlibTrace");
    private static final ClassDesc MAP = ClassDesc.of("java.util.Map");
    private static final String TOKEN = System.getenv("MOBI_SWIFT_STDLIB_OBSERVATION");
    private static final AtomicInteger RECORDS = new AtomicInteger();

    private MobiNativeStdlibTrace() {}

    public static boolean enabled(String name) {
        if (NATIVE_LINKER.equals(name)) return MobiSimulatorStdlibRead.enabled();
        if (LOADER.equals(name)) return System.getenv(MobiSimulatorStdlibRead.BUNDLED_EVIDENCE) != null;
        return (TOKEN != null && TOKEN.matches("[0-9a-f]{32}") || MobiSimulatorStdlibRead.enabled()) && name != null && CLASSES.containsKey(name);
    }

    public static byte[] instrument(ClassLoader loader, String name, byte[] bytes) throws NoSuchAlgorithmException {
        String digest = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        if (!digest.equals(CLASSES.get(name))) return null;

        var file = ClassFile.of(ClassFile.ClassHierarchyResolverOption.of(ClassHierarchyResolver.ofResourceParsing(loader).cached()));
        if (LOADER.equals(name)) return instrumentLoader(file, bytes);
        if (COMMAND.equals(name)) return instrumentCommand(file, bytes);
        if (NATIVE_LINKER.equals(name)) return instrumentLinker(file, bytes);

        int[] matched = {0};
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("<init>") && method.methodType().equalsString(CONSTRUCTORS.get(name)),
                MethodTransform.transformingCode((code, element) -> {
                    if (element instanceof ReturnInstruction) {
                        matched[0]++;
                        if (LINK.equals(name)) {
                            code.aload(1).aload(2).invokestatic(TRACE, "linkCaches",
                                    MethodTypeDesc.ofDescriptor("(Ljava/util/List;Ljava/util/List;)V"));
                        } else if (DAG.equals(name)) {
                            code.aload(0).aload(1).invokestatic(TRACE, "resolved",
                                    MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;Ljava/util/Map;)V"));
                        } else {
                            code.aload(0).aload(3).aload(0).getfield(CACHED_LIBRARIES, "allCaches", MAP);
                            code.invokestatic(TRACE, "selectedCaches",
                                    MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;Ljava/lang/Object;Ljava/util/Map;)V"));
                        }
                    }
                    code.with(element);
                })));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    private static byte[] instrumentLoader(ClassFile file, byte[] bytes) {
        String descriptor = "(Lorg/jetbrains/kotlin/config/CompilerConfiguration;Lorg/jetbrains/kotlin/konan/target/KonanTarget;)"
                + "Lorg/jetbrains/kotlin/backend/common/LoadedNativeKlibs;";
        int[] matched = {0};
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("loadNativeKlibs") && method.methodType().equalsString(descriptor),
                MethodTransform.transformingCode((code, element) -> {
                    if (element instanceof ReturnInstruction) {
                        matched[0]++;
                        code.dup().invokestatic(TRACE, "frontendLibraries",
                                MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;)V"));
                    }
                    code.with(element);
                })));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    private static byte[] instrumentLinker(ClassFile file, byte[] bytes) {
        String descriptor = "(Ljava/lang/String;Ljava/util/List;Lorg/jetbrains/kotlin/backend/konan/DependenciesTrackingResult;"
                + "Lorg/jetbrains/kotlin/backend/konan/ResolvedCacheBinaries;Ljava/util/List;)Ljava/util/List;";
        int[] matched = {0};
        var entry = new CodeTransform() {
            @Override
            public void atStart(CodeBuilder code) {
                matched[0]++;
                var list = MethodTypeDesc.ofDescriptor("()Ljava/util/List;");
                code.aload(1).aload(0).getfield(ClassDesc.ofInternalName(NATIVE_LINKER), "config", CONFIG)
                        .invokevirtual(CONFIG, "getCachedLibraries$org_jetbrains_kotlin_backend_native",
                                MethodTypeDesc.of(CACHED_LIBRARIES))
                        .aload(4).invokevirtual(RESOLVED_BINARIES, "getStatic", list)
                        .aload(4).invokevirtual(RESOLVED_BINARIES, "getDynamic", list)
                        .invokestatic(SIMULATOR, "linkerInputs",
                                MethodTypeDesc.ofDescriptor("(Ljava/lang/String;Ljava/lang/Object;Ljava/util/List;Ljava/util/List;)V"));
            }

            @Override
            public void accept(CodeBuilder code, CodeElement element) {
                code.with(element);
            }
        };
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("linkCommands") && method.methodType().equalsString(descriptor),
                MethodTransform.transformingCode(entry)));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    private static byte[] instrumentCommand(ClassFile file, byte[] bytes) {
        int[] matched = {0, 0};
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("runProcess") && method.methodType().equalsString("()I"),
                MethodTransform.transformingCode((code, element) -> {
                    boolean before = element instanceof InvokeInstruction call
                            && call.owner().name().equalsString("java/lang/ProcessBuilder")
                            && call.name().equalsString("start") && call.type().equalsString("()Ljava/lang/Process;");
                    if (before || element instanceof ReturnInstruction) {
                        matched[before ? 0 : 1]++;
                        code.aload(0).invokevirtual(ClassDesc.ofInternalName(COMMAND), "getArgsWithExecutable",
                                MethodTypeDesc.ofDescriptor("()Ljava/util/List;"));
                        if (before) code.iconst_1();
                        else code.iconst_0();
                        code.invokestatic(TRACE, "skparagraph", MethodTypeDesc.ofDescriptor("(Ljava/util/List;Z)V"));
                        if (before) {
                            code.dup().invokestatic(SIMULATOR, "beforeCommand",
                                    MethodTypeDesc.ofDescriptor("(Ljava/lang/ProcessBuilder;)V"));
                        } else {
                            code.dup().aload(0).invokevirtual(ClassDesc.ofInternalName(COMMAND), "getArgsWithExecutable",
                                    MethodTypeDesc.ofDescriptor("()Ljava/util/List;"));
                            code.invokestatic(SIMULATOR, "command", MethodTypeDesc.ofDescriptor("(ILjava/util/List;)V"));
                        }
                    }
                    code.with(element);
                })));
        return matched[0] == 1 && matched[1] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    public static void skparagraph(List<String> args, boolean before) {
        if (args.isEmpty() || !args.get(0).endsWith("/bin/libtool")) return;
        try {
            // The guarded compiler supplies one object and one static-library
            // file list to libtool. Require the exact architecture and output.
            if (args.size() != 10 || !args.subList(1, 4).equals(List.of("-D", "-static", "-o"))
                    || !args.subList(5, 7).equals(List.of("-arch_only", "arm64")) || !args.get(8).equals("-filelist")
                    || !Path.of(args.get(4)).getFileName().toString().equals("libMobiNative.a")) {
                throw new IllegalArgumentException();
            }
            byte[] listBytes = readRegular(Path.of(args.get(9)), MAX_FILELIST);
            List<String> selected = new String(listBytes, java.nio.charset.StandardCharsets.UTF_8).lines()
                    .filter(line -> line.endsWith("/libskparagraph.a")).limit(2).toList();
            if (selected.size() != 1) throw new IllegalArgumentException();

            var input = Path.of(selected.getFirst());
            byte[] body = readRegular(input, MAX_SKPARAGRAPH);
            var sha256 = MessageDigest.getInstance("SHA-256");
            emit(before ? "skparagraph-before" : "skparagraph-after",
                    HexFormat.of().formatHex(sha256.digest(body)) + "\t" + body.length + "\t"
                            + HexFormat.of().formatHex(sha256.digest(listBytes)) + "\t" + args.get(4));
        } catch (IOException | NoSuchAlgorithmException | RuntimeException unavailable) {
            emit("skparagraph-error", "archiver-selection-unavailable");
        }
    }

    static byte[] readRegular(Path path, int limit) throws IOException {
        if (!path.isAbsolute() || !path.normalize().equals(path)) throw new IOException("Unexpected archive path");
        Path logical = path;
        path = path.toRealPath();
        var before = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!before.isRegularFile() || before.size() < 1 || before.size() > limit) throw new IOException("Archive size limit");

        try (var stream = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
            byte[] bytes = stream.readNBytes(limit + 1);
            var after = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (bytes.length == before.size() && after.isRegularFile() && before.size() == after.size()
                    && before.lastModifiedTime().equals(after.lastModifiedTime()) && before.fileKey().equals(after.fileKey())
                    && path.equals(logical.toRealPath())) return bytes;
        }
        throw new IOException("Archive input changed");
    }

    private static Class<?> libraryInterface(Object library, String name) throws ClassNotFoundException {
        return Class.forName("org.jetbrains.kotlin.library." + name, false, library.getClass().getClassLoader());
    }

    private static String uniqueName(Object library) throws ReflectiveOperationException {
        var type = libraryInterface(library, "BaseKotlinLibrary");
        var manifest = (Properties) type.getMethod("getManifestProperties").invoke(library);
        return manifest.getProperty("unique_name", "");
    }

    private static Path libraryPath(Object library) throws ReflectiveOperationException {
        var type = libraryInterface(library, "Klib");
        return Path.of(type.getMethod("getCanonicalPath").invoke(library).toString());
    }

    public static void frontendLibraries(Object loaded) {
        try {
            var libraries = (List<?>) loaded.getClass().getMethod("getAll").invoke(loaded);
            if (libraries.size() > 2048) throw new IllegalArgumentException();

            Path stdlib = null;
            var platforms = new TreeSet<Path>();
            for (Object library : libraries) {
                String name = uniqueName(library);
                Path path = libraryPath(library);
                if ("stdlib".equals(name)) {
                    if (stdlib != null) throw new IllegalArgumentException();
                    stdlib = path;
                } else if (name.startsWith(PLATFORM_PREFIX) || path.toString().contains("/klib/platform/")) {
                    if (!name.matches("org\\.jetbrains\\.kotlin\\.native\\.platform\\.[A-Za-z0-9_]{1,80}")
                            || !path.getFileName().toString().equals(name) || !platforms.add(path)
                            || platforms.size() > MAX_PLATFORMS) throw new IllegalArgumentException();
                }
            }
            if (stdlib == null || !stdlib.endsWith("klib/common/stdlib")) throw new IllegalArgumentException();

            Path root = stdlib.getParent().getParent().getParent().resolve(PLATFORM_ROOT);
            if (platforms.stream().anyMatch(path -> !root.equals(path.getParent()))) throw new IllegalArgumentException();
            MobiSimulatorStdlibRead.frontendResolved(loaded, stdlib, platforms);
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            MobiSimulatorStdlibRead.frontendUnavailable();
        }
    }

    public static void resolved(Object graph, Map<?, ?> libraries) {
        try {
            if (libraries.size() > 2048) throw new IllegalArgumentException();

            Path stdlib = null;
            var platforms = new TreeSet<Path>();
            for (Object library : libraries.keySet()) {
                String name = uniqueName(library);
                Path path = libraryPath(library);
                if ("stdlib".equals(name)) {
                    if (stdlib != null) throw new IllegalArgumentException();
                    stdlib = path;
                } else if (name.startsWith(PLATFORM_PREFIX) || path.toString().contains("/klib/platform/")) {
                    if (!name.matches("org\\.jetbrains\\.kotlin\\.native\\.platform\\.[A-Za-z0-9_]{1,80}")
                            || !path.getFileName().toString().equals(name) || !platforms.add(path)
                            || platforms.size() > MAX_PLATFORMS) {
                        throw new IllegalArgumentException();
                    }
                }
            }
            if (stdlib == null || !stdlib.endsWith("klib/common/stdlib")) throw new IllegalArgumentException();

            emit("source", stdlib.toString());
            Path platformRoot = stdlib.getParent().getParent().getParent().resolve(PLATFORM_ROOT);
            if (platforms.stream().anyMatch(path -> !platformRoot.equals(path.getParent()))) {
                MobiSimulatorStdlibRead.unavailable();
                emit("platform-error", "unexpected-platform-root");
                return;
            }
            MobiSimulatorStdlibRead.resolved(graph, stdlib, platforms);
            emit("platform-sources", String.join("\t", platforms.stream().map(path -> path.getFileName().toString()).toList()));
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            MobiSimulatorStdlibRead.unavailable();
            emit("error", "native-library-graph");
        }
    }

    public static void selectedCaches(Object context, Object graph, Map<?, ?> caches) {
        try {
            if (caches.size() > 2048) throw new IllegalArgumentException();
            var bundled = new java.util.LinkedHashMap<String, Object>();
            int stdlib = 0;
            int platforms = 0;
            for (var entry : caches.entrySet()) {
                if (entry.getValue() == null) continue;

                String name = uniqueName(entry.getKey());
                if ("stdlib".equals(name)) stdlib++;
                if (name.startsWith(PLATFORM_PREFIX)) platforms++;
                if ("stdlib".equals(name) || name.startsWith(PLATFORM_PREFIX)) {
                    if (bundled.putIfAbsent(name, entry.getValue()) != null) throw new IllegalArgumentException();
                }
            }
            MobiSimulatorStdlibRead.cacheResolved(context, graph, bundled);
            emit("stdlib-cache-count", Integer.toString(stdlib));
            emit("platform-cache-count", Integer.toString(platforms));
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            MobiSimulatorStdlibRead.unavailable();
            emit("error", "stdlib-cache-selection");
        }
    }

    public static void linkCaches(List<?> statics, List<?> dynamics) {
        emit("link-cache-counts", statics.size() + "," + dynamics.size());
    }

    private static void emit(String kind, String value) {
        if (TOKEN == null) return;
        int count = RECORDS.incrementAndGet();
        if (count > 16) {
            if (count == 17) System.err.println("MOBI_NATIVE_STDLIB " + TOKEN + " error overflow");
            return;
        }
        int maxLength = "platform-sources".equals(kind) ? MAX_PLATFORMS * (PLATFORM_PREFIX.length() + 81) : 4096;
        if (value.length() > maxLength || value.indexOf('\r') >= 0 || value.indexOf('\n') >= 0 || value.indexOf(0) >= 0) {
            System.err.println("MOBI_NATIVE_STDLIB " + TOKEN + " error invalid-value");
            return;
        }
        System.err.println("MOBI_NATIVE_STDLIB " + TOKEN + " " + kind + " " + value);
    }
}
