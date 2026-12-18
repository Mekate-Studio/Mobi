package mobi.maintenance;

import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassHierarchyResolver;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.MethodTransform;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.TreeSet;
import java.util.concurrent.atomic.AtomicInteger;

/** The Swift export archive proof only enables these hooks on its own konanc process. */
public final class MobiNativeStdlibTrace {
    private static final String DAG = "org/jetbrains/kotlin/backend/konan/library/KlibDAG";
    private static final String CACHES = "org/jetbrains/kotlin/backend/konan/CachedLibraries";
    private static final String LINK = "org/jetbrains/kotlin/backend/konan/ResolvedCacheBinaries";
    private static final String PLATFORM_PREFIX = "org.jetbrains.kotlin.native.platform.";
    private static final String PLATFORM_ROOT = "klib/platform/ios_simulator_arm64";
    private static final int MAX_PLATFORMS = 256;
    // Both reviewed Kotlin/Native distributions have these exact class bodies.
    private static final Map<String, String> CLASSES = Map.of(
            DAG, "0dbdb53ae9fa57456872e4542c40b91754bf39d9c76a13f42f5ad714020c3b5a",
            CACHES, "3d63585d1bf2dc8cca002cd815021830f0439a2cb3b00b1263e932db56f7adad",
            LINK, "04a1cdd88f2a3e004d17f195cf8d109b6af8afd997069521a403039888b38f74");
    private static final Map<String, String> CONSTRUCTORS = Map.of(
            DAG, "(Ljava/util/Map;)V",
            CACHES, "(Lorg/jetbrains/kotlin/config/CompilerConfiguration;Lorg/jetbrains/kotlin/konan/target/KonanTarget;"
                    + "Lorg/jetbrains/kotlin/backend/konan/library/KlibDAG;Ljava/util/Map;Ljava/util/List;Ljava/nio/file/Path;"
                    + "Ljava/util/List;Lorg/jetbrains/kotlin/library/KotlinLibrary;)V",
            LINK, "(Ljava/util/List;Ljava/util/List;)V");
    private static final ClassDesc TRACE = ClassDesc.of("mobi.maintenance.MobiNativeStdlibTrace");
    private static final ClassDesc MAP = ClassDesc.of("java.util.Map");
    private static final String TOKEN = System.getenv("MOBI_SWIFT_STDLIB_OBSERVATION");
    private static final AtomicInteger RECORDS = new AtomicInteger();

    private MobiNativeStdlibTrace() {}

    public static boolean enabled(String name) {
        return TOKEN != null && TOKEN.matches("[0-9a-f]{32}") && name != null && CLASSES.containsKey(name);
    }

    public static byte[] instrument(ClassLoader loader, String name, byte[] bytes) throws NoSuchAlgorithmException {
        String digest = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        if (!digest.equals(CLASSES.get(name))) return null;

        var file = ClassFile.of(ClassFile.ClassHierarchyResolverOption.of(ClassHierarchyResolver.ofResourceParsing(loader).cached()));
        int[] matched = {0};
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("<init>") && method.methodType().equalsString(CONSTRUCTORS.get(name)),
                MethodTransform.transformingCode((code, element) -> {
                    if (element instanceof ReturnInstruction) {
                        matched[0]++;
                        if (LINK.equals(name)) {
                            code.aload(1).aload(2).invokestatic(TRACE, "linkCaches",
                                    MethodTypeDesc.ofDescriptor("(Ljava/util/List;Ljava/util/List;)V"));
                        } else {
                            if (DAG.equals(name)) {
                                code.aload(1);
                            } else {
                                code.aload(0).getfield(ClassDesc.ofInternalName(CACHES), "allCaches", MAP);
                            }
                            code.invokestatic(TRACE, DAG.equals(name) ? "resolved" : "selectedCaches",
                                    MethodTypeDesc.ofDescriptor("(Ljava/util/Map;)V"));
                        }
                    }
                    code.with(element);
                })));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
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

    public static void resolved(Map<?, ?> libraries) {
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
                emit("platform-error", "unexpected-platform-root");
                return;
            }
            emit("platform-sources", String.join("\t", platforms.stream().map(path -> path.getFileName().toString()).toList()));
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            emit("error", "native-library-graph");
        }
    }

    public static void selectedCaches(Map<?, ?> caches) {
        try {
            if (caches.size() > 2048) throw new IllegalArgumentException();
            int stdlib = 0;
            int platforms = 0;
            for (var entry : caches.entrySet()) {
                if (entry.getValue() == null) continue;

                String name = uniqueName(entry.getKey());
                if ("stdlib".equals(name)) stdlib++;
                if (name.startsWith(PLATFORM_PREFIX)) platforms++;
            }
            emit("stdlib-cache-count", Integer.toString(stdlib));
            emit("platform-cache-count", Integer.toString(platforms));
        } catch (ReflectiveOperationException | RuntimeException unavailable) {
            emit("error", "stdlib-cache-selection");
        }
    }

    public static void linkCaches(List<?> statics, List<?> dynamics) {
        emit("link-cache-counts", statics.size() + "," + dynamics.size());
    }

    private static void emit(String kind, String value) {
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
