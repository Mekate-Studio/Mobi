// Inspect the published Wire declaration metadata and generated enum numbers.
import java.lang.annotation.Annotation;
import java.lang.reflect.Modifier;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Set;
import java.util.TreeSet;
import java.util.jar.JarFile;
import java.util.zip.ZipEntry;

class AssessmentMetroWireClasses {
    static final String PKG = "dev.zacsweers.metro.compiler.proto.";
    static final String PREFIX = PKG.replace('.', '/');
    static final String WIRE = "dev.zacsweers.metro.compiler.shaded.com.squareup.wire.";

    static String atom(Object value) {
        String text = value.toString();
        if (text.length() > 512 || !text.matches("[a-zA-Z0-9_.$#-]*")) {
            throw new IllegalArgumentException("Unexpected generated metadata");
        }
        return text;
    }

    static void row(Object... cells) {
        System.out.println(String.join("\t", java.util.Arrays.stream(cells)
            .map(AssessmentMetroWireClasses::atom).toList()));
    }

    static String fingerprint(JarFile jar, String name) throws Exception {
        ZipEntry entry = jar.getEntry(name.replace('.', '/') + ".class");
        if (entry == null || entry.getSize() < 1 || entry.getSize() > 1024 * 1024) {
            throw new IllegalArgumentException("Generated compiler member missing or oversized");
        }
        try (var stream = jar.getInputStream(entry)) {
            byte[] data = stream.readNBytes((int) entry.getSize() + 1);
            if (data.length != entry.getSize()) throw new IllegalArgumentException("Generated member length changed");
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(data));
        }
    }

    static Object annotation(Annotation value, String name) throws Exception {
        return value.annotationType().getMethod(name).invoke(value);
    }

    public static void main(String[] args) throws Exception {
        var path = Path.of(args[0]).toRealPath();
        try (var jar = new JarFile(path.toFile(), true)) {
            Set<String> names = new TreeSet<>();
            Set<String> seen = new TreeSet<>();
            var entries = jar.entries();
            while (entries.hasMoreElements()) {
                var name = entries.nextElement().getName();
                if (name.startsWith(PREFIX) && name.endsWith(".class")) {
                    if (!seen.add(name) || seen.size() > 128) throw new IllegalArgumentException("Unexpected generated member inventory");
                    if (name.substring(PREFIX.length()).matches("[A-Za-z][A-Za-z0-9_]*\\.class")) {
                        names.add(name.substring(0, name.length() - 6).replace('/', '.'));
                    }
                }
            }
            if (names.isEmpty() || names.size() > 32) throw new IllegalArgumentException("Unexpected schema class count");

            for (String name : names) {
                var type = Class.forName(name, false, ClassLoader.getSystemClassLoader());
                var source = Path.of(type.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
                if (!source.equals(path)) throw new IllegalArgumentException("Generated class runtime JAR differs");
                var adapterField = type.getDeclaredField("ADAPTER");
                if (!Modifier.isStatic(adapterField.getModifiers()) || !adapterField.getType().getName().equals(WIRE + "ProtoAdapter")) {
                    throw new IllegalArgumentException("Generated Wire adapter is missing");
                }
                var implementation = name + "$Companion$ADAPTER$1";
                row("class", name, type.isEnum() ? "enum" : "message", fingerprint(jar, name), fingerprint(jar, implementation));

                if (type.isEnum()) {
                    var number = type.getMethod("getValue");
                    for (Object value : type.getEnumConstants()) {
                        row("enum_value", name, ((Enum<?>) value).name(), number.invoke(value));
                    }
                } else {
                    if (!type.getSuperclass().getName().equals(WIRE + "Message")) throw new IllegalArgumentException("Generated Wire message is missing");
                    for (var field : type.getDeclaredFields()) {
                        for (var wire : field.getDeclaredAnnotations()) {
                            if (!wire.annotationType().getName().equals(WIRE + "WireField")) continue;
                            row("field", name, field.getName(), annotation(wire, "tag"), annotation(wire, "adapter"),
                                ((Enum<?>) annotation(wire, "label")).name(), annotation(wire, "oneofName"),
                                annotation(wire, "schemaIndex"), annotation(wire, "declaredName"));
                        }
                    }
                }
            }
        }
    }
}
