package mobi.maintenance;

import java.lang.classfile.ClassFile;
import java.lang.classfile.CodeBuilder;
import java.lang.classfile.CodeElement;
import java.lang.classfile.CodeTransform;
import java.lang.classfile.ClassHierarchyResolver;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.Label;
import java.lang.classfile.MethodModel;
import java.lang.classfile.MethodTransform;
import java.lang.classfile.Opcode;
import java.lang.classfile.instruction.InvokeInstruction;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;
import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.util.HexFormat;

public final class MobiResourceJarAgent implements ClassFileTransformer {
    private static final String JVM_COMPILER = "org/jetbrains/kotlin/cli/jvm/K2JVMCompiler";
    private static final String JVM_COMPILER_SHA = MobiCompilerJarRead.JVM_CLASS_SHA256;
    private static final ClassDesc JVM_ARGUMENTS = ClassDesc.of("org.jetbrains.kotlin.cli.common.arguments.K2JVMCompilerArguments");
    private static final String JRT_FILE = "org/jetbrains/kotlin/cli/jvm/modules/CoreJrtVirtualFile";
    private static final String JRT_FILE_SHA = "2dcad96db6c80a2d029e3e48b7e3e6d3ed549ae7cd1f01555fd8e73a9a01a07b";
    private static final ClassDesc SYSTEM_IMAGE = ClassDesc.of("mobi.maintenance.MobiJvmSystemImageRead");
    private static final String JARFS = "org/jetbrains/kotlin/cli/jvm/compiler/jarfs/";
    private static final String HANDLER = JARFS + "FastJarHandler";
    private static final String CACHE = JARFS + "FastJarFileSystem$cachedOpenFileHandles$1";
    // Both reviewed Kotlin versions contain these exact classes. Refuse a new
    // implementation until its archive-loading sites have been requalified.
    private static final String HANDLER_SHA = "130a006ecc08bba13c209979fc52b0920999774fe191f36a849616c9c623f8a2";
    private static final String CACHE_SHA = "afe373dd3194ee50f7c966e2917aa9bad82b60f92cde6fb2998e85bdf22a22a7";
    private static final ClassDesc READER = ClassDesc.of("mobi.maintenance.MobiResourceJarRead");
    private static final ClassDesc DIRECTORIES = ClassDesc.of("mobi.maintenance.MobiOutputDirectoryRead");

    // Identical class bodies in the reviewed Kotlin/Native RC and stable distributions.
    private static final String NATIVE_MAIN = "org/jetbrains/kotlin/cli/bc/K2NativeKt";
    private static final String NATIVE_MAIN_SHA = MobiCompilerJarRead.NATIVE_CLASS_SHA256;
    private static final String NATIVE_ARGS = "org/jetbrains/kotlin/cli/common/arguments/PreprocessCommandLineArgumentsKt";
    private static final String NATIVE_ARGS_SHA = "53108fb5d976214081aee6f66e00056d6727185b56d6382f26023c5d49ef9434";
    private static final ClassDesc KLIBS = ClassDesc.of("mobi.maintenance.MobiLocalKlibRead");

    public static void premain(String unused, Instrumentation instrumentation) {
        instrumentation.addTransformer(new MobiResourceJarAgent());
    }

    private static byte[] scopeCompiler(ClassFile file, byte[] bytes) {
        int[] matched = {0};
        var scoped = new CodeTransform() {
            private Label start;

            @Override
            public void atStart(CodeBuilder code) {
                matched[0]++;
                var string = MethodTypeDesc.ofDescriptor("()Ljava/lang/String;");
                code.aload(1).invokevirtual(JVM_ARGUMENTS, "getModuleName", string)
                        .aload(1).invokevirtual(JVM_ARGUMENTS, "getClasspath", string)
                        .invokestatic(READER, "beginCompiler", MethodTypeDesc.ofDescriptor("(Ljava/lang/String;Ljava/lang/String;)V"));
                code.aload(1).invokevirtual(JVM_ARGUMENTS, "getModuleName", string)
                        .aload(1).invokevirtual(JVM_ARGUMENTS, "getJdkHome", string)
                        .aload(1).invokevirtual(JVM_ARGUMENTS, "getNoJdk", MethodTypeDesc.ofDescriptor("()Z"))
                        .aload(1).invokevirtual(JVM_ARGUMENTS, "getJdkRelease", string)
                        .ldc(ClassDesc.ofInternalName(JVM_COMPILER))
                        .invokestatic(SYSTEM_IMAGE, "begin", MethodTypeDesc.ofDescriptor("(Ljava/lang/String;Ljava/lang/String;ZLjava/lang/String;Ljava/lang/Class;)V"));
                code.aload(1).invokestatic(DIRECTORIES, "supply", MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;)Ljava/lang/Object;"))
                        .checkcast(JVM_ARGUMENTS).astore(1);
                start = code.newLabel();
                code.labelBinding(start);
            }

            @Override
            public void atEnd(CodeBuilder code) {
                Label end = code.newLabel();
                Label handler = code.newLabel();
                code.labelBinding(end).labelBinding(handler)
                        .invokestatic(DIRECTORIES, "aborted", MethodTypeDesc.ofDescriptor("()V"))
                        .invokestatic(SYSTEM_IMAGE, "abort", MethodTypeDesc.ofDescriptor("()V"))
                        .invokestatic(READER, "endCompiler", MethodTypeDesc.ofDescriptor("()V")).athrow()
                        .exceptionCatchAll(start, end, handler);
            }

            @Override
            public void accept(CodeBuilder code, CodeElement element) {
                if (element instanceof ReturnInstruction) {

                    code.dup().invokestatic(DIRECTORIES, "finished", MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;)V"));
                    code.dup().invokestatic(SYSTEM_IMAGE, "finish", MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;)V"));
                    code.invokestatic(READER, "endCompiler", MethodTypeDesc.ofDescriptor("()V"));
                }
                code.with(element);
            }
        };
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("doExecutePhased") &&
                        method.methodType().stringValue().startsWith("(Lorg/jetbrains/kotlin/cli/common/arguments/K2JVMCompilerArguments;"),
                MethodTransform.transformingCode(scoped)));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    private static byte[] observeJrtReads(ClassFile file, byte[] bytes) {
        int[] reads = {0, 0};
        var observe = MethodTransform.transformingCode((code, element) -> {
            if (element instanceof InvokeInstruction call && call.opcode() == Opcode.INVOKESTATIC &&
                    call.owner().asInternalName().equals("java/nio/file/Files")) {
                if (call.name().equalsString("readAllBytes") && call.type().equalsString("(Ljava/nio/file/Path;)[B")) {
                    code.aload(0).getfield(ClassDesc.ofInternalName(JRT_FILE), "jdkHomePath", ClassDesc.of("java.lang.String"))
                            .invokestatic(SYSTEM_IMAGE, "read", MethodTypeDesc.ofDescriptor("(Ljava/nio/file/Path;Ljava/lang/String;)[B"));
                    reads[0]++;
                    return;
                }
                if (call.name().equalsString("newInputStream") && call.type().equalsString("(Ljava/nio/file/Path;[Ljava/nio/file/OpenOption;)Ljava/io/InputStream;")) {
                    code.aload(0).getfield(ClassDesc.ofInternalName(JRT_FILE), "jdkHomePath", ClassDesc.of("java.lang.String"))
                            .invokestatic(SYSTEM_IMAGE, "stream", MethodTypeDesc.ofDescriptor("(Ljava/nio/file/Path;[Ljava/nio/file/OpenOption;Ljava/lang/String;)Ljava/io/InputStream;"));
                    reads[1]++;
                    return;
                }
            }
            code.with(element);
        });
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> method.methodName().equalsString("contentsToByteArray") && method.methodType().equalsString("()[B") ||
                        method.methodName().equalsString("getInputStream") && method.methodType().equalsString("()Ljava/io/InputStream;"), observe));
        return reads[0] == 1 && reads[1] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    private static byte[] scopeNative(ClassFile file, byte[] bytes, boolean entry) {
        int[] matched = {0};
        var scoped = new CodeTransform() {
            private Label start;

            @Override
            public void atStart(CodeBuilder code) {
                matched[0]++;
                if (entry) {
                    code.ldc(ClassDesc.ofInternalName(NATIVE_MAIN))
                            .invokestatic(KLIBS, "begin", MethodTypeDesc.ofDescriptor("(Ljava/lang/Class;)V"));
                    start = code.newLabel();
                    code.labelBinding(start);
                }
            }

            @Override
            public void atEnd(CodeBuilder code) {
                if (entry) {
                    Label end = code.newLabel();
                    Label handler = code.newLabel();
                    code.labelBinding(end).labelBinding(handler)
                            .invokestatic(KLIBS, "aborted", MethodTypeDesc.ofDescriptor("()V")).athrow()
                            .exceptionCatchAll(start, end, handler);
                }
            }

            @Override
            public void accept(CodeBuilder code, CodeElement element) {
                if (element instanceof ReturnInstruction) {
                    if (entry) {
                        code.invokestatic(KLIBS, "finished", MethodTypeDesc.ofDescriptor("()V"));
                    } else {
                        // This compiler-owned function has already expanded the
                        // Toolchain argfile. The parser receives the returned list.
                        code.invokestatic(KLIBS, "supply", MethodTypeDesc.ofDescriptor("(Ljava/util/List;)Ljava/util/List;"));
                    }
                }
                code.with(element);
            }
        };
        byte[] updated = file.transformClass(file.parse(bytes), ClassTransform.transformingMethods(
                method -> entry ? method.methodName().equalsString("main") && method.methodType().equalsString("([Ljava/lang/String;)V") :
                        method.methodName().equalsString("preprocessCommandLineArguments") &&
                        method.methodType().equalsString("(Ljava/util/List;Lkotlin/Lazy;)Ljava/util/List;"),
                MethodTransform.transformingCode(scoped)));
        return matched[0] == 1 && file.verify(updated).isEmpty() ? updated : null;
    }

    @Override
    public byte[] transform(ClassLoader loader, String name, Class<?> previous, ProtectionDomain origin, byte[] bytes) {
        if ("MainKt".equals(name) && loader != null && previous == null && System.getenv("MOBI_SWIFT_EXPORTER_JAR_EVIDENCE") != null) {
            try {
                MobiSwiftExporterJarRead.observe(origin, bytes);
            } catch (Exception unsupported) {
                // Missing observation is reported by the assessor.
            }
            return null;
        }
        if (loader != null && previous == null && MobiNativeStdlibTrace.enabled(name)) {
            try {
                return MobiNativeStdlibTrace.instrument(loader, name, bytes);
            } catch (Exception unsupported) {
                return null;
            }
        }
        boolean jrt = JRT_FILE.equals(name) && System.getenv("MOBI_JVM_IMAGE_EVIDENCE") != null;
        boolean cache = CACHE.equals(name);
        boolean compiler = JVM_COMPILER.equals(name);
        boolean nativeMain = NATIVE_MAIN.equals(name);
        boolean nativeArgs = NATIVE_ARGS.equals(name);
        if ((!jrt && !compiler && !cache && !nativeMain && !nativeArgs && !HANDLER.equals(name)) || loader == null || previous != null) return null;
        if ((nativeMain || nativeArgs) && System.getenv("MOBI_KLIB_EVIDENCE") == null) return null;
        try {
            String digest = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
            String expected = (nativeMain || nativeArgs) ? (nativeMain ? NATIVE_MAIN_SHA : NATIVE_ARGS_SHA)
                    : (jrt ? JRT_FILE_SHA : compiler ? JVM_COMPILER_SHA : cache ? CACHE_SHA : HANDLER_SHA);
            if (!digest.equals(expected)) return null;
            var file = ClassFile.of(ClassFile.ClassHierarchyResolverOption.of(ClassHierarchyResolver.ofResourceParsing(loader).cached()));
            if (nativeMain || nativeArgs) {
                byte[] scoped = scopeNative(file, bytes, nativeMain);
                if (scoped != null && nativeMain && System.getenv("MOBI_NATIVE_COMPILER_JAR_EVIDENCE") != null) {
                    MobiCompilerJarRead.defined(MobiCompilerJarRead.Compiler.NATIVE, loader, origin);
                }
                return scoped;
            }
            if (compiler) {
                byte[] scoped = scopeCompiler(file, bytes);
                if (scoped != null && System.getenv("MOBI_JVM_IMAGE_EVIDENCE") != null) {
                    MobiCompilerJarRead.defined(MobiCompilerJarRead.Compiler.JVM, loader, origin);
                }
                return scoped;
            }
            if (jrt) return observeJrtReads(file, bytes);
            int[] rewritten = {0, 0, 0};
            var loaderHooks = MethodTransform.transformingCode((code, element) -> {
                if (element instanceof InvokeInstruction call) {
                    String owner = call.owner().asInternalName();
                    String method = call.name().stringValue();
                    String type = call.type().stringValue();
                    if (call.opcode() == Opcode.INVOKEVIRTUAL && owner.equals("java/io/RandomAccessFile") &&
                            method.equals("length") && type.equals("()J")) {
                        // The guarded methods retain the compiler-selected path in
                        // slot 2 (index parser) or slot 1 (cached entry reader).
                        if (cache) {
                            code.aload(1).invokevirtual(ClassDesc.of("java.io.File"), "getPath", MethodTypeDesc.ofDescriptor("()Ljava/lang/String;"));
                        } else {
                            code.aload(2);
                        }
                        code.ldc(ClassDesc.ofInternalName(name)).invokestatic(READER, cache ? "entryLength" : "indexLength",
                                MethodTypeDesc.ofDescriptor("(Ljava/io/RandomAccessFile;Ljava/lang/String;Ljava/lang/Class;)J"));
                        rewritten[0]++;
                        return;
                    }
                    if (call.opcode() == Opcode.INVOKEVIRTUAL && owner.equals("java/nio/channels/FileChannel") &&
                            method.equals("map") && type.equals("(Ljava/nio/channels/FileChannel$MapMode;JJ)Ljava/nio/MappedByteBuffer;")) {
                        code.invokestatic(READER, "map", MethodTypeDesc.ofDescriptor("(Ljava/nio/channels/FileChannel;Ljava/nio/channels/FileChannel$MapMode;JJ)Ljava/nio/MappedByteBuffer;"));
                        rewritten[1]++;
                        return;
                    }
                    if (!cache && call.opcode() == Opcode.INVOKESTATIC && owner.equals(JARFS + "ZipImplementationKt") && method.equals("parseCentralDirectory")) {
                        code.with(element).aload(2).aload(0).invokestatic(READER, "parsed", MethodTypeDesc.ofDescriptor("(Ljava/lang/String;Ljava/lang/Object;)V"));
                        rewritten[2]++;
                        return;
                    }
                }
                code.with(element);
            });
            int[] found = {0};
            var rootLookup = MethodTransform.transformingCode((code, element) -> {
                if (element instanceof ReturnInstruction) {
                    code.dup().aload(0).aload(1).invokestatic(READER, "openedCachedRoot",
                            MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/String;)V"));
                    found[0]++;
                }
                code.with(element);
            });
            byte[] updated = file.transformClass(file.parse(bytes), (builder, element) -> {
                if (element instanceof MethodModel method) {
                    boolean lookup = !cache && method.methodName().equalsString("findFileByPath");
                    builder.transformMethod(method, lookup ? rootLookup : loaderHooks);
                } else {
                    builder.with(element);
                }
            });
            if (rewritten[0] != 1 || rewritten[1] != 1 || rewritten[2] != (cache ? 0 : 1) ||
                    (!cache && found[0] != 1) || !file.verify(updated).isEmpty()) return null;
            if (cache) MobiResourceJarRead.enableEntryReader(loader);
            return updated;
        } catch (Exception unsupported) {
            return null;
        }
    }
}
