import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.HashMap;
import java.util.Map;
import java.util.List;
import java.util.TreeSet;
import java.util.regex.Pattern;
import java.util.zip.ZipFile;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Label;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.Remapper;

/** Compares class models under a single, measured package prefix. */
public class MobiEmbeddedRelocationProof {
    private static final long BODY_LIMIT = 96L * 1024 * 1024;
    private static final int CLASS_LIMIT = 4 * 1024 * 1024;
    private static final int CLASS_COUNT = 8192;
    private static final long CLASS_TOTAL = 96L * 1024 * 1024;
    private static final int ZIP_ENTRIES = 65_536;
    private static final int PREFIX_LIMIT = 8;

    public static void main(String[] args) throws Exception {
        boolean minimized = args.length == 3 && args[2].startsWith("--minimized=");
        boolean subset = args.length == 3 && args[2].startsWith("--namespace=");
        boolean overlay = args.length == 5 && args[2].equals("--overlay");
        boolean publishedLiterals = args.length == 3 && args[2].startsWith("--literals=");
        var roots = publishedLiterals ? literalRoots(args[2].substring("--literals=".length())) : List.<String>of();
        var aliases = subset || minimized || overlay || publishedLiterals
            ? List.<NamespaceAlias>of() : Arrays.stream(args).skip(2).map(NamespaceAlias::parse).toList();
        if (aliases.size() > PREFIX_LIMIT) return;
        try (ZipFile publisher = archive(Path.of(args[0])); ZipFile selected = archive(Path.of(args[1]))) {
            if (overlay) {
                try (ZipFile alternate = archive(Path.of(args[4]))) {
                    overlay(publisher, alternate, selected, args[3]);
                }
                return;
            }
            if (subset || minimized) {
                String argument = args[2].split("=", 2)[1];
                var mapping = minimized ? NamespaceAlias.parse(argument) : null;
                namespaceSubset(publisher, selected, minimized ? mapping.original() : argument, mapping);
                return;
            }
            var expected = classNames(publisher);
            var observed = new HashSet<>(classNames(selected));
            if (expected.isEmpty() || expected.size() > CLASS_COUNT || publisher.stream().anyMatch(entry -> versionedClass(entry.getName()))) return;

            var prefixes = new TreeSet<String>();
            String example = expected.getFirst();
            for (String name : observed) {
                String prefix = name.endsWith("/" + example) ? name.substring(0, name.length() - example.length()) : "";
                if (!prefix.isEmpty() && prefix.length() <= 120 && prefix.matches("(?:[A-Za-z0-9_$-]+/)+")) {
                    prefixes.add(prefix);
                }
            }
            if (prefixes.size() > PREFIX_LIMIT) return;
            prefixes.removeIf(prefix -> !expected.stream().allMatch(name -> observed.contains(prefix + name)));
            if (expected.stream().allMatch(observed::contains)) prefixes.add("");
            if (prefixes.size() != 1) return;

            String prefix = prefixes.getFirst();
            if (publishedLiterals && !prefix.equals("org/jetbrains/kotlin/")) return;
            if (selected.stream().anyMatch(entry -> {
                String name = entry.getName();
                if (!versionedClass(name)) return false;
                String[] parts = name.split("/", 4);
                return parts.length == 4 && parts[3].startsWith(prefix) && expected.contains(parts[3].substring(prefix.length()));
            })) return;
            Relocation relocation = relocatedLiterals(publisher, selected, expected, prefix).withRoots(roots);
            long total = 0;
            boolean debugChanged = false;
            var digest = MessageDigest.getInstance("SHA-256");
            for (String name : expected) {
                byte[] original = read(publisher, name);
                byte[] embedded = read(selected, prefix + name);
                total += original.length + embedded.length;
                if (total > CLASS_TOTAL) return;
                byte[] left = canonical(name, original, "", null, List.of(), false);
                byte[] right = canonical(prefix + name, embedded, prefix, relocation, aliases, false);
                if (!Arrays.equals(left, right)) {
                    left = canonical(name, original, "", null, List.of(), true);
                    right = canonical(prefix + name, embedded, prefix, relocation, aliases, true);
                    if (!Arrays.equals(left, right)) return;
                    debugChanged = true;
                }

                digest.update(name.getBytes(StandardCharsets.UTF_8));
                digest.update((byte) 0);
                digest.update(MessageDigest.getInstance("SHA-256").digest(left));
            }
            System.out.printf("%s\t%d\t%s\t%s%n", prefix, expected.size(), HexFormat.of().formatHex(digest.digest()),
                debugChanged ? "debug_tables_changed" : "debug_tables_equal");
        }
    }

    private static List<String> literalRoots(String argument) {
        var roots = Arrays.asList(argument.split(",", -1));
        if (roots.isEmpty() || roots.size() > 16 || roots.stream().anyMatch(root ->
                root.length() > 120 || !root.matches("(?:[A-Za-z_$][A-Za-z0-9_$]*/){2,}"))) {
            throw new IllegalArgumentException("unsupported publisher literal roots");
        }
        return roots;
    }

    private static void overlay(ZipFile publisher, ZipFile alternate, ZipFile selected, String argument) throws Exception {
        String[] mapping = argument.split("=", -1);
        if (mapping.length != 2 || mapping[0].length() > 120 || mapping[1].length() > 120 ||
                !Arrays.stream(mapping).allMatch(name -> name.matches("(?:[A-Za-z_$][A-Za-z0-9_$]*/){2,}"))) return;
        String original = mapping[0], packaged = mapping[1];
        var aliases = original.equals(packaged) ? List.<NamespaceAlias>of() : List.of(NamespaceAlias.parse(argument));
        var all = classNames(publisher);
        var expected = all.stream().filter(name -> name.startsWith(original)).toList();
        var observed = new HashSet<>(classNames(selected));
        var replacements = new HashSet<>(classNames(alternate));
        if (expected.isEmpty() || expected.size() != all.size() || expected.size() > CLASS_COUNT ||
                publisher.stream().anyMatch(entry -> versionedClass(entry.getName())) ||
                alternate.stream().anyMatch(entry -> versionedClass(entry.getName())) ||
                selected.stream().anyMatch(entry -> versionedClass(entry.getName()) &&
                    entry.getName().split("/", 4)[3].startsWith(packaged))) return;

        int alternateMatches = 0;
        long total = 0;
        var literals = relocatedLiterals(publisher, selected, expected, "");
        var digest = MessageDigest.getInstance("SHA-256");
        for (String name : expected) {
            String actual = packaged + name.substring(original.length());
            if (!observed.contains(actual)) return;
            byte[] upstream = read(publisher, name);
            byte[] embedded = read(selected, actual);
            total += upstream.length + embedded.length;
            byte[] left = canonical(name, upstream, "", null, List.of(), true);
            byte[] right = canonical(actual, embedded, "", literals, aliases, true);
            if (!Arrays.equals(left, right)) {
                if (!replacements.contains(actual)) return;
                byte[] replacement = read(alternate, actual);
                total += replacement.length;
                left = canonical(actual, replacement, "", null, List.of(), true);
                right = canonical(actual, embedded, "", null, List.of(), true);
                if (!Arrays.equals(left, right)) return;
                alternateMatches++;
            }
            if (total > CLASS_TOTAL) return;
            digest.update(name.getBytes(StandardCharsets.UTF_8));
            digest.update((byte) 0);
            digest.update(MessageDigest.getInstance("SHA-256").digest(left));
        }
        if (alternateMatches == 0) return;
        System.out.printf("%s\t%d\t%s\tdebug_tables_normalized\t%d%n", packaged, expected.size(),
            HexFormat.of().formatHex(digest.digest()), alternateMatches);
    }

    private static void namespaceSubset(ZipFile publisher, ZipFile selected, String original, NamespaceAlias declared) throws Exception {
        if (original.length() > 120 || !original.matches("(?:[A-Za-z_$][A-Za-z0-9_$]*/){2,}")) return;
        String suffix = original.substring(original.lastIndexOf('/', original.length() - 2) + 1);
        var expected = new HashSet<>(classNames(publisher));
        var observed = classNames(selected);
        var candidates = new TreeSet<String>();
        for (String name : observed) {
            int at = name.indexOf("/" + suffix);
            if (name.startsWith(suffix)) at = -1;
            else if (at < 0) continue;
            String namespace = name.substring(0, at + suffix.length() + 1);
            if (namespace.length() <= 120 && namespace.matches("(?:[A-Za-z_$][A-Za-z0-9_$]*/)+")
                    && expected.contains(original + name.substring(namespace.length()))) {
                candidates.add(namespace);
                if (candidates.size() > PREFIX_LIMIT) return;
            }
        }
        if (candidates.size() != 1) return;
        String namespace = candidates.getFirst();
        if (declared != null && !namespace.equals(declared.packaged())) return;
        if (publisher.stream().anyMatch(entry -> versionedClass(entry.getName()) && entry.getName().split("/", 4)[3].startsWith(original)) ||
                selected.stream().anyMatch(entry -> versionedClass(entry.getName()) && entry.getName().split("/", 4)[3].startsWith(namespace))) return;

        var members = observed.stream().filter(name -> name.startsWith(namespace)).toList();
        if (members.size() < 8 || members.size() > CLASS_COUNT) return;
        var aliases = namespace.equals(original) ? List.<NamespaceAlias>of() : List.of(NamespaceAlias.parse(original + "=" + namespace));
        var literals = relocatedLiterals(publisher, selected, expected.stream().sorted().toList(), "");
        var digest = MessageDigest.getInstance("SHA-256");
        long total = 0;
        boolean debugChanged = false;
        int matched = 0;
        for (String name : members) {
            String publisherName = original + name.substring(namespace.length());
            byte[] embedded = read(selected, name);
            if (!expected.contains(publisherName)) {
                if (declared == null || !emptyPackageMarker(name, embedded)) return;
                digest.update(MessageDigest.getInstance("SHA-256").digest(embedded));
                continue;
            }
            matched++;
            byte[] upstream = read(publisher, publisherName);
            total += upstream.length + embedded.length;
            if (total > CLASS_TOTAL) return;
            byte[] left = canonical(publisherName, upstream, "", null, List.of(), false);
            byte[] right = canonical(name, embedded, "", literals, aliases, false);
            if (!Arrays.equals(left, right)) {
                left = canonical(publisherName, upstream, "", null, List.of(), true);
                right = canonical(name, embedded, "", literals, aliases, true);
                if (!Arrays.equals(left, right)) return;
                debugChanged = true;
            }
            digest.update(publisherName.getBytes(StandardCharsets.UTF_8));
            digest.update((byte) 0);
            digest.update(MessageDigest.getInstance("SHA-256").digest(left));
        }
        if (matched < 8) return;
        System.out.printf("%s\t%d\t%s\t%s%n", namespace, matched, HexFormat.of().formatHex(digest.digest()),
            debugChanged ? "debug_tables_changed" : "debug_tables_equal");
    }

    private static boolean emptyPackageMarker(String name, byte[] body) throws IOException {
        if (!name.endsWith("/DoNotRemove.class")) return false;
        String type = name.substring(0, name.length() - ".class".length());
        var writer = new ClassWriter(0);
        writer.visit(new ClassReader(body).readInt(4), Opcodes.ACC_SUPER, type, null, "java/lang/Object", null);
        var constructor = writer.visitMethod(0, "<init>", "()V", null, null);
        constructor.visitCode();
        constructor.visitVarInsn(Opcodes.ALOAD, 0);
        constructor.visitMethodInsn(Opcodes.INVOKESPECIAL, "java/lang/Object", "<init>", "()V", false);
        constructor.visitInsn(Opcodes.RETURN);
        constructor.visitMaxs(1, 1);
        constructor.visitEnd();
        writer.visitEnd();
        return Arrays.equals(writer.toByteArray(), canonical(name, body, "", null, List.of(), true));
    }

    private static ZipFile archive(Path path) throws IOException {
        if (!Files.isRegularFile(path) || !path.equals(path.toRealPath()) || Files.size(path) < 1 || Files.size(path) > BODY_LIMIT) {
            throw new IOException("unexpected archive path or size");
        }
        var result = new ZipFile(path.toFile());
        if (result.size() <= ZIP_ENTRIES) return result;
        result.close();
        throw new IOException("archive entry count exceeds bound");
    }

    private static boolean versionedClass(String name) {
        return name.startsWith("META-INF/versions/") && name.endsWith(".class") && !name.endsWith("/module-info.class");
    }

    private static List<String> classNames(ZipFile jar) throws IOException {
        var names = new HashSet<String>();
        var classes = new ArrayList<String>();
        var entries = jar.entries();
        while (entries.hasMoreElements()) {
            var entry = entries.nextElement();
            String name = entry.getName();
            if (!names.add(name)) throw new IOException("duplicate archive entry");
            if (!name.endsWith(".class") || name.endsWith("/module-info.class") || name.equals("module-info.class")) continue;
            // A multi-release placement has different loading semantics and
            // cannot be treated as an ordinary package-prefix relocation.
            if (name.startsWith("META-INF/versions/")) continue;
            if (name.length() > 512 || !name.matches("[A-Za-z0-9_$.+@/-]+\\.class") ||
                    Arrays.stream(name.split("/", -1)).anyMatch(part -> part.isEmpty() || part.equals(".") || part.equals(".."))) {
                throw new IOException("unsupported archive class name");
            }
            classes.add(name);
        }
        classes.sort(String::compareTo);
        return classes;
    }

    private static byte[] read(ZipFile jar, String name) throws IOException {
        var entry = jar.getEntry(name);
        if (entry == null || entry.isDirectory() || entry.getSize() < 1 || entry.getSize() > CLASS_LIMIT) {
            throw new IOException("missing or oversized class entry");
        }
        try (var stream = jar.getInputStream(entry)) {
            byte[] body = stream.readNBytes((int) entry.getSize() + 1);
            if (body.length != entry.getSize()) throw new IOException("class entry size changed");
            return body;
        }
    }

    private static Relocation relocatedLiterals(ZipFile publisher, ZipFile selected, List<String> expected, String prefix) throws IOException {
        var literals = new HashMap<String, String>();
        var resourceNames = new HashSet<String>();
        var relocatedResources = new HashSet<String>();
        var selectedResources = new HashSet<String>();
        for (String name : expected) {
            String type = name.substring(0, name.length() - ".class".length());
            literals.put(prefix + type, type);
            literals.put((prefix + type).replace('/', '.'), type.replace('/', '.'));
        }

        long total = 0;
        var entries = publisher.entries();
        while (entries.hasMoreElements()) {
            var original = entries.nextElement();
            String name = original.getName();
            if (!(name.endsWith(".properties") || name.endsWith(".txt")) || name.startsWith("META-INF/") ||
                    !name.contains("/") || name.length() > 512 || !name.matches("[A-Za-z0-9_$.+@/-]+") ||
                    Arrays.stream(name.split("/", -1)).anyMatch(part -> part.isEmpty() || part.equals(".") || part.equals("..")) ||
                    original.getSize() < 1 || original.getSize() > 1024 * 1024) continue;
            if (!resourceNames.add(name) || resourceNames.size() > 2048) throw new IOException("relocated resource count limit");
            var relocated = selected.getEntry(prefix + name);
            if (relocated == null || relocated.getSize() != original.getSize()) continue;
            total += original.getSize() + relocated.getSize();
            if (total > 8 * 1024 * 1024) throw new IOException("relocated resource byte limit");
            if (!Arrays.equals(read(publisher, name), read(selected, prefix + name))) continue;

            literals.put(prefix + name, name);
            relocatedResources.add(name);
        }
        for (String name : relocatedResources) {
            if (!name.endsWith(".properties")) continue;
            String bundle = name.substring(0, name.length() - ".properties".length());
            if (resourceNames.stream().filter(entry -> entry.startsWith(bundle + "_") && entry.endsWith(".properties"))
                    .allMatch(relocatedResources::contains)) {
                literals.put((prefix + bundle).replace('/', '.'), bundle.replace('/', '.'));
            }
        }
        var selectedEntries = selected.entries();
        while (selectedEntries.hasMoreElements()) {
            String name = selectedEntries.nextElement().getName();
            if (name.startsWith(prefix) && (name.endsWith(".properties") || name.endsWith(".txt"))) {
                selectedResources.add(name.substring(prefix.length()));
                if (selectedResources.size() > 4096) throw new IOException("selected relocation resource count limit");
            }
        }
        return new Relocation(literals, resourceNames, relocatedResources, selectedResources, List.of());
    }

    private record Relocation(Map<String, String> literals, java.util.Set<String> resources,
                              java.util.Set<String> verified, java.util.Set<String> selected, List<String> roots) {
        Relocation withRoots(List<String> permitted) {
            return new Relocation(literals, resources, verified, selected, permitted);
        }

        String literal(String literal, String prefix) {
            String direct = literals.get(literal);
            if (direct != null) return direct;
            for (String root : roots) {
                if (literal.startsWith(prefix + root) && literal.matches("[A-Za-z0-9_$.+@/%-]{1,512}")) {
                    return literal.substring(prefix.length());
                }
                String dotted = prefix.replace('/', '.');
                if (literal.startsWith(dotted + root.replace('/', '.')) && literal.matches("[A-Za-z0-9_$.+-]{1,512}")) {
                    return literal.substring(dotted.length());
                }
            }
            if (!literal.startsWith(prefix)) return literal;
            String path = literal.substring(prefix.length());
            if (path.length() > 512 || !path.matches("(?:[A-Za-z0-9_$.+@/-]*%s){1,3}[A-Za-z0-9_$.+@/-]*\\.(?:txt|properties)")) return literal;

            String expression = String.join("[A-Za-z0-9_-]{1,80}",
                Arrays.stream(path.split("%s", -1)).map(Pattern::quote).toList());
            Pattern pattern = Pattern.compile(expression);
            var expected = resources.stream().filter(name -> pattern.matcher(name).matches()).sorted().toList();
            var present = selected.stream().filter(name -> pattern.matcher(name).matches()).sorted().toList();
            return !expected.isEmpty() && expected.equals(present) && verified.containsAll(expected) ? path : literal;
        }
    }

    private record NamespaceAlias(String original, String packaged) {
        static NamespaceAlias parse(String argument) {
            String[] parts = argument.split("=", -1);
            if (parts.length != 2 || !Arrays.stream(parts).allMatch(part -> part.length() <= 120 && part.matches("(?:[A-Za-z0-9_$-]+/)+"))
                    || parts[0].startsWith(parts[1]) || parts[1].startsWith(parts[0])) {
                throw new IllegalArgumentException("unsupported publisher namespace mapping");
            }
            return new NamespaceAlias(parts[0], parts[1]);
        }
    }

    private static byte[] canonical(String name, byte[] bytes, String prefix, Relocation relocation,
                                    List<NamespaceAlias> aliases, boolean normalizeDebug) throws IOException {
        var reader = new ClassReader(bytes);
        if (!name.equals(reader.getClassName() + ".class")) throw new IOException("class entry has a different binary name");
        var writer = new ClassWriter(0);
        ClassVisitor target = normalizeDebug ? withoutDebugTables(writer) : writer;
        if (prefix.isEmpty() && aliases.isEmpty()) {
            reader.accept(target, ClassReader.EXPAND_FRAMES);
        } else {
            var mapping = new Remapper(Opcodes.ASM9) {
                @Override
                public String map(String internalName) {
                    String unprefixed = internalName.startsWith(prefix) ? internalName.substring(prefix.length()) : internalName;
                    for (NamespaceAlias alias : aliases) {
                        if (unprefixed.startsWith(alias.packaged())) {
                            return alias.original() + unprefixed.substring(alias.packaged().length());
                        }
                    }
                    return unprefixed;
                }

                @Override
                public Object mapValue(Object value) {
                    if (value instanceof String literal) return relocation.literal(literal, prefix);
                    return super.mapValue(value);
                }
            };
            reader.accept(new ClassRemapper(target, mapping), ClassReader.EXPAND_FRAMES);
        }
        return writer.toByteArray();
    }

    // Parameter names, type annotations, frames and all instructions remain in
    // the comparison. ASM's SKIP_DEBUG also drops reflective MethodParameters.
    private static ClassVisitor withoutDebugTables(ClassVisitor visitor) {
        return new ClassVisitor(Opcodes.ASM9, visitor) {
            @Override
            public void visitSource(String source, String debug) {}

            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                return new MethodVisitor(Opcodes.ASM9, super.visitMethod(access, name, descriptor, signature, exceptions)) {
                    @Override
                    public void visitLineNumber(int line, Label start) {}

                    @Override
                    public void visitLocalVariable(String name, String type, String signature, Label start, Label end, int index) {}
                };
            }
        };
    }
}
