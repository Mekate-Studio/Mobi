import java.lang.instrument.ClassFileTransformer;
import java.lang.instrument.Instrumentation;
import java.net.URL;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.util.HexFormat;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.lang.classfile.ClassFile;
import java.lang.classfile.ClassTransform;
import java.lang.classfile.Opcode;
import java.lang.classfile.instruction.ReturnInstruction;
import java.lang.constant.ClassDesc;
import java.lang.constant.MethodTypeDesc;

/** Observes the exact factory's normal return in a disposable compiler JVM. */
public final class MobiMetroFactoryReturnAgent {
    private static final String CONTEXT = "dev.zacsweers.metro.compiler.compat.CompatContext";
    private static final String REGISTRAR = "dev.zacsweers.metro.compiler.MetroCompilerPluginRegistrar";
    private static final String DESCRIPTOR = "()Ldev/zacsweers/metro/compiler/compat/CompatContext;";
    private static final AtomicInteger RETURNS = new AtomicInteger();
    private static String target;

    public static void premain(String factory, Instrumentation instrumentation) {
        if (factory == null || !factory.matches("dev\\.zacsweers\\.metro\\.compiler\\.compat\\.[a-z0-9_]+\\.CompatContextImpl\\$Factory")) {
            throw new IllegalArgumentException("unexpected Metro factory");
        }
        target = factory;
        instrumentation.addTransformer(new ClassFileTransformer() {
            @Override
            public byte[] transform(Module module, ClassLoader loader, String name, Class<?> previous,
                                    ProtectionDomain domain, byte[] bytes) {
                if (!target.replace('.', '/').equals(name)) return null;
                try {
                    return observeReturns(name, bytes);
                } catch (Exception error) {
                    throw new IllegalStateException("Metro return instrumentation failed", error);
                }
            }
        });
    }

    private static byte[] observeReturns(String owner, byte[] bytes) throws Exception {
        String originalSha = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        ClassFile classFile = ClassFile.of();
        ClassDesc agent = ClassDesc.of("MobiMetroFactoryReturnAgent");
        MethodTypeDesc observer = MethodTypeDesc.ofDescriptor("(Ljava/lang/Object;Ljava/lang/Class;Ljava/lang/String;)V");
        return classFile.transformClass(classFile.parse(bytes), ClassTransform.transformingMethodBodies(
            method -> method.methodName().equalsString("create") && method.methodType().equalsString(DESCRIPTOR),
            (builder, element) -> {
                if (element instanceof ReturnInstruction instruction && instruction.opcode() == Opcode.ARETURN) {
                    builder.dup().ldc(ClassDesc.ofInternalName(owner)).ldc(originalSha).invokestatic(agent, "returned", observer);
                }
                builder.with(element);
            }));
    }

    public static void returned(Object value, Class<?> factory, String originalSha) throws ClassNotFoundException {
        if (RETURNS.incrementAndGet() > 32) throw new IllegalStateException("Metro factory return limit exceeded");
        ClassLoader loader = factory.getClassLoader();
        List<StackWalker.StackFrame> frames = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE)
            .walk(stack -> stack.skip(1).limit(16).toList());
        List<StackWalker.StackFrame> callers = frames.stream()
            .dropWhile(frame -> is(frame, factory.getName(), "create", loader)).toList();
        boolean selected = !frames.isEmpty() && is(frames.getFirst(), target, "create", loader) && !callers.isEmpty()
            && is(callers.getFirst(), CONTEXT + "$Companion", "create", loader)
            && callers.stream().anyMatch(frame -> is(frame, REGISTRAR, "registerExtensions", loader));
        Class<?> context = Class.forName(CONTEXT, false, loader);
        boolean compatible = context.isInstance(value);
        URL origin = factory.getProtectionDomain().getCodeSource().getLocation();
        URL returnedOrigin = compatible ? value.getClass().getProtectionDomain().getCodeSource().getLocation() : null;
        System.err.println(String.join("\t", "MOBI_METRO_FACTORY_RETURN", System.getProperty("mobi.maintenance.owner"),
            Long.toString(ProcessHandle.current().pid()), factory.getName(), originalSha, origin.toExternalForm(),
            Integer.toUnsignedString(System.identityHashCode(loader)), Boolean.toString(selected), Boolean.toString(compatible),
            compatible ? value.getClass().getName() : "invalid", returnedOrigin == null ? "invalid" : returnedOrigin.toExternalForm()));
    }

    private static boolean is(StackWalker.StackFrame frame, String name, String method, ClassLoader loader) {
        return frame.getClassName().equals(name) && frame.getMethodName().equals(method)
            && frame.getDeclaringClass().getClassLoader() == loader;
    }
}
