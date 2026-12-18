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
    private static final String JVM_COMPILER_SHA = "04835d66773175310f146ca5a9fbd21b9e3ab4130110d261aa2fef0c9472f346";
    private static final ClassDesc JVM_ARGUMENTS = ClassDesc.of("org.jetbrains.kotlin.cli.common.arguments.K2JVMCompilerArguments");
    private static final String JARFS = "org/jetbrains/kotlin/cli/jvm/compiler/jarfs/";
    private static final String HANDLER = JARFS + "FastJarHandler";
    private static final String CACHE = JARFS + "FastJarFileSystem$cachedOpenFileHandles$1";
    // Both reviewed Kotlin versions contain these exact classes. Refuse a new
    // implementation until its archive-loading sites have been requalified.
    private static final String HANDLER_SHA = "130a006ecc08bba13c209979fc52b0920999774fe191f36a849616c9c623f8a2";
    private static final String CACHE_SHA = "afe373dd3194ee50f7c966e2917aa9bad82b60f92cde6fb2998e85bdf22a22a7";
    private static final ClassDesc READER = ClassDesc.of("mobi.maintenance.MobiResourceJarRead");
    private static final ClassDesc DIRECTORIES = ClassDesc.of("mobi.maintenance.MobiOutputDirectoryRead");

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
                        .invokestatic(READER, "endCompiler", MethodTypeDesc.ofDescriptor("()V")).athrow()
                        .exceptionCatchAll(start, end, handler);
            }

            @Override
            public void accept(CodeBuilder code, CodeElement element) {
                if (element instanceof ReturnInstruction) {

                    code.dup().invokestatic(DIRECTORIES, "finished", MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;)V"));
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

    @Override
    public byte[] transform(ClassLoader loader, String name, Class<?> previous, ProtectionDomain origin, byte[] bytes) {
        boolean cache = CACHE.equals(name);
        boolean compiler = JVM_COMPILER.equals(name);
        if ((!compiler && !cache && !HANDLER.equals(name)) || loader == null || previous != null) return null;
        try {
            String digest = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
            String expected = compiler ? JVM_COMPILER_SHA : cache ? CACHE_SHA : HANDLER_SHA;
            if (!digest.equals(expected)) return null;
            var file = ClassFile.of(ClassFile.ClassHierarchyResolverOption.of(ClassHierarchyResolver.ofResourceParsing(loader).cached()));
            if (compiler) return scopeCompiler(file, bytes);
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
