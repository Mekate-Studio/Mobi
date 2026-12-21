import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.Remapper;

/** Bounded class-file comparison. No input classes are loaded or executed. */
public class MobiAntlrRelocationProof {
    private static final String PUBLISHER_PREFIX = "org/antlr/v4/runtime/";
    private static final String RELOCATION = "android/databinding/internal/";
    private static final int MAX_JAR_BYTES = 1024 * 1024;
    private static final int MAX_ENTRIES = 4096;
    private static final int MAX_CLASSES = 512;
    private static final int MAX_CLASS_BYTES = 128 * 1024;
    private static final long MAX_TOTAL_CLASS_BYTES = 4L * 1024 * 1024;

    public static void main(String[] args) throws Exception {
        var publisher = classes(Path.of(args[0]), PUBLISHER_PREFIX);
        var embedded = classes(Path.of(args[1]), RELOCATION + PUBLISHER_PREFIX);
        var names = new TreeSet<>(publisher.keySet());
        names.addAll(embedded.keySet());
        for (String name : names) {
            byte[] original = publisher.get(name);
            byte[] bundled = embedded.get(name);
            if (original == null || bundled == null) {
                System.out.printf("%s\t%s%n", name, original == null ? "embedded_only" : "publisher_only");
                continue;
            }
            byte[] expected = canonical(original, true);
            byte[] observed = canonical(bundled, false);
            System.out.printf("%s\t%s\t%s\t%s\t%s\t%s%n",
                    name, Arrays.equals(expected, observed) ? "relocation_match" : "different",
                    sha256(original), sha256(bundled), sha256(expected), sha256(observed));
        }
    }

    private static Map<String, byte[]> classes(Path path, String prefix) throws IOException {
        long length = Files.size(path);
        if (!Files.isRegularFile(path) || length < 1 || length > MAX_JAR_BYTES) {
            throw new IOException("unexpected archive size");
        }
        Map<String, byte[]> result = new TreeMap<>();
        Set<String> names = new HashSet<>();
        long expanded = 0;
        try (var jar = new ZipFile(path.toFile())) {
            if (jar.size() > MAX_ENTRIES) {
                throw new IOException("archive entry count exceeds bound");
            }
            var entries = jar.entries();
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                String name = entry.getName();
                if (!names.add(name) || name.startsWith("/") || name.contains("\\")
                        || name.chars().anyMatch(c -> c < 32 || c == 127)
                        || Arrays.stream(name.split("/")).anyMatch(p -> p.isEmpty() || p.equals(".") || p.equals(".."))) {
                    throw new IOException("invalid or duplicate entry " + name);
                }
                if (!name.endsWith(".class")) {
                    continue;
                }
                if (!name.startsWith(prefix)) {
                    if (prefix.equals(PUBLISHER_PREFIX) || name.startsWith("org/antlr/") || name.contains("/org/antlr/")) {
                        throw new IOException("unexpected ANTLR class location: " + name);
                    }
                    continue;
                }
                expanded += entry.getSize();
                if (entry.isDirectory() || entry.getSize() < 1 || entry.getSize() > MAX_CLASS_BYTES
                        || expanded > MAX_TOTAL_CLASS_BYTES || result.size() >= MAX_CLASSES
                        || (entry.getMethod() != ZipEntry.STORED && entry.getMethod() != ZipEntry.DEFLATED)) {
                    throw new IOException("class entry exceeds bound");
                }
                try (var stream = jar.getInputStream(entry)) {
                    byte[] content = stream.readNBytes((int) entry.getSize() + 1);
                    if (content.length != entry.getSize()
                            || !new ClassReader(content).getClassName().concat(".class").equals(name)) {
                        throw new IOException("class entry differs from its declared name or size");
                    }
                    result.put(name.substring(prefix.length()), content);
                }
            }
        }
        if (result.isEmpty()) {
            throw new IOException("archive contains no classes of the expected package");
        }
        return result;
    }

    private static byte[] canonical(byte[] content, boolean relocate) {
        var writer = new ClassWriter(0);
        var reader = new ClassReader(content);
        if (relocate) {
            var relocation = new Remapper(Opcodes.ASM9) {
                @Override
                public String map(String internalName) {
                    return internalName.startsWith(PUBLISHER_PREFIX) ? RELOCATION + internalName : internalName;
                }

                @Override
                public Object mapValue(Object value) {
                    // This class uses the relocated GUI class name in Class.forName.
                    if (reader.getClassName().equals(PUBLISHER_PREFIX + "misc/TestRig")
                            && "org.antlr.v4.gui.TestRig".equals(value)) {
                        return "android.databinding.internal.org.antlr.v4.gui.TestRig";
                    }
                    return super.mapValue(value);
                }
            };
            reader.accept(new ClassRemapper(writer, relocation), ClassReader.EXPAND_FRAMES);
        } else {
            reader.accept(writer, ClassReader.EXPAND_FRAMES);
        }
        return writer.toByteArray();
    }

    private static String sha256(byte[] bytes) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
    }
}
