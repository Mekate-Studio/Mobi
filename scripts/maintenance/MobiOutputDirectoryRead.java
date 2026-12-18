package mobi.maintenance;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.PosixFilePermission;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Set;
import java.util.StringJoiner;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;

public final class MobiOutputDirectoryRead {
    private static final String WORK = System.getenv("MOBI_OUTPUT_DIRECTORY_WORK");
    private static final String OUTPUT = System.getenv("MOBI_OUTPUT_DIRECTORY_EVIDENCE");
    private static final String PREFIX = "build/artifacts/CompiledJvmArtifact/";
    private static final Pattern ROOT = Pattern.compile(PREFIX + "([a-z0-9][a-z0-9-]{0,79})androiddebug/kotlin-output");
    private static final Pattern NAME = Pattern.compile("[a-zA-Z0-9_.$-]{1,255}");
    private static final int MAX_BYTES = 16 * 1024 * 1024;
    private static final int MAX_ENTRIES = 2048;
    private static final int MAX_INVOCATIONS = 32;
    private static final Set<PosixFilePermission> DIRECTORY = PosixFilePermissions.fromString("r-x------");
    private static final Set<PosixFilePermission> FILE = PosixFilePermissions.fromString("r--------");
    private static final AtomicInteger INVOCATIONS = new AtomicInteger();
    private static final ThreadLocal<Session> ACTIVE = new ThreadLocal<>();

    private record FileValue(String path, String sha, boolean executable) {}
    private record Identity(String sha, long bytes, int entries) {}
    private record Input(Path path, String owner, Identity identity, String roles) {}
    private record Session(Path folder, String module, int id, long start, List<Input> inputs) {}

    private static final class Budget {
        int entries;
        long bytes;
    }

    private static String owner(String path) {
        if (!path.startsWith(WORK + "/")) return null;
        var match = ROOT.matcher(path.substring(WORK.length() + 1));
        return match.matches() ? match.group(1) : null;
    }

    public static Object supply(Object original) {
        if (WORK == null || OUTPUT == null || ACTIVE.get() != null) return original;
        Path folder = null;
        try {
            Class<?> type = original.getClass();
            String module = (String) type.getMethod("getModuleName").invoke(original);
            String cp = (String) type.getMethod("getClasspath").invoke(original);
            String[] friends = (String[]) type.getMethod("getFriendPaths").invoke(original);
            if (module == null || !module.matches("[a-z0-9][a-z0-9_-]{0,99}") || cp == null) return original;
            String[] classpath = cp.split(Pattern.quote(File.pathSeparator), -1);
            var selected = new LinkedHashMap<String, String>();
            for (String item : classpath) if (owner(item) != null) selected.put(item, "classpath");
            if (friends != null) {
                for (String item : friends) {
                    if (owner(item) != null) {
                        selected.compute(item, (path, role) -> role == null ? "friend" : "classpath,friend");
                    }
                }
            }
            if (selected.isEmpty() || selected.size() > 16) return original;
            int id = INVOCATIONS.getAndIncrement();
            if (id >= MAX_INVOCATIONS) return original;

            folder = Files.createTempDirectory(Path.of(OUTPUT), "inputs-");
            var copies = new LinkedHashMap<String, Path>();
            var inputs = new ArrayList<Input>();
            Budget budget = new Budget();
            for (var entry : selected.entrySet()) {
                Path source = Path.of(entry.getKey());
                if (!source.equals(source.toRealPath())) throw new IOException("Unbound compiler directory");
                // Keep the original root basename and use the same copy in
                // classpath and friend arguments when both name this input.
                Path copy = folder.resolve(owner(entry.getKey())).resolve("kotlin-output");
                Files.createDirectories(copy);
                Identity identity = tree(source, copy, budget);
                Files.setPosixFilePermissions(copy.getParent(), DIRECTORY);
                copies.put(entry.getKey(), copy);
                inputs.add(new Input(copy, owner(entry.getKey()), identity, entry.getValue()));
            }
            Files.setPosixFilePermissions(folder, DIRECTORY);
            var setClasspath = type.getMethod("setClasspath", String.class);
            Object arguments = type.getMethod("copyOfInternal$org_jetbrains_kotlin_cli_base").invoke(original);
            if (arguments == original) throw new IOException("Compiler arguments were not copied");
            String mapped = String.join(File.pathSeparator, replace(classpath, copies));
            setClasspath.invoke(arguments, mapped);
            String[] mappedFriends = friends == null ? null : replace(friends, copies);
            if (mappedFriends != null) type.getMethod("setFriendPaths", String[].class).invoke(arguments, (Object) mappedFriends);
            if (!mapped.equals(type.getMethod("getClasspath").invoke(arguments)) ||
                    !java.util.Arrays.equals(mappedFriends, (String[]) type.getMethod("getFriendPaths").invoke(arguments))) {
                throw new IOException("Compiler paths were not installed");
            }
            ACTIVE.set(new Session(folder, module, id, now(), List.copyOf(inputs)));
            return arguments;
        } catch (Exception unavailable) {
            // Fall back to the original invocation and leave the proof absent.
            cleanup(folder);
            return original;
        }
    }

    private static String[] replace(String[] paths, LinkedHashMap<String, Path> map) {
        String[] result = paths.clone();
        for (int i = 0; i < result.length; i++) {
            Path replacement = map.get(result[i]);
            if (replacement != null) result[i] = replacement.toString();
        }
        return result;
    }

    private static Identity tree(Path source, Path destination, Budget budget) throws Exception {
        var records = new ArrayList<FileValue>();
        long start = budget.bytes;
        visit(source, destination, "", 0, records, budget);
        records.sort(Comparator.comparing(FileValue::path));
        var json = new StringJoiner(",", "[", "]");
        for (FileValue file : records) {
            json.add("{\"path\":\"" + file.path() + "\",\"sha256\":\"" + file.sha() + "\",\"executable\":" + file.executable() + "}");
        }
        String digest = sha(MessageDigest.getInstance("SHA-256").digest(json.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        return new Identity(digest, budget.bytes - start, records.size());
    }

    private static void visit(Path path, Path target, String relative, int depth, List<FileValue> records, Budget budget) throws Exception {
        if (depth > 32 || ++budget.entries > MAX_ENTRIES || Files.isSymbolicLink(path)) throw new IOException("Compiler directory limit or link");
        if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
            if (target == null && !Files.getPosixFilePermissions(path).equals(DIRECTORY)) throw new IOException("Compiler snapshot directory mode changed");
            if (target != null) Files.createDirectories(target);
            try (var children = Files.newDirectoryStream(path)) {
                for (Path child : children) {
                    String name = child.getFileName().toString();
                    if (!NAME.matcher(name).matches()) throw new IOException("Unsupported compiler output path");
                    visit(child, target == null ? null : target.resolve(name), relative.isEmpty() ? name : relative + "/" + name,
                            depth + 1, records, budget);
                }
            }
            if (target != null) Files.setPosixFilePermissions(target, DIRECTORY);
        } else if (Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) {
            var expected = Files.readAttributes(path, java.nio.file.attribute.BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (expected.size() > MAX_BYTES - budget.bytes) throw new IOException("Compiler directory byte limit");
            boolean executable = Files.isExecutable(path);
            if (target == null && !Files.getPosixFilePermissions(path).equals(executable ? DIRECTORY : FILE)) {
                throw new IOException("Compiler snapshot file mode changed");
            }
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            try (InputStream input = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS);
                    var output = target == null ? java.io.OutputStream.nullOutputStream() :
                            Files.newOutputStream(target, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
                byte[] buffer = new byte[8192];
                long remaining = expected.size();
                while (remaining > 0) {
                    int count = input.read(buffer, 0, (int) Math.min(buffer.length, remaining));
                    if (count <= 0) throw new IOException("Compiler output shrank");
                    digest.update(buffer, 0, count);
                    output.write(buffer, 0, count);
                    remaining -= count;
                }
                if (input.read() != -1) throw new IOException("Compiler output grew");
            }
            var after = Files.readAttributes(path, java.nio.file.attribute.BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!expected.lastModifiedTime().equals(after.lastModifiedTime()) || !expected.fileKey().equals(after.fileKey()) ||
                    expected.size() != after.size()) throw new IOException("Compiler output changed");
            if (target != null) Files.setPosixFilePermissions(target, executable ? DIRECTORY : FILE);
            budget.bytes += expected.size();
            records.add(new FileValue(relative, sha(digest.digest()), executable));
        } else {
            throw new IOException("Unsupported compiler output type");
        }
    }

    public static void finished(Object result) {
        Session session = ACTIVE.get();
        if (session == null) return;
        ACTIVE.remove();
        long end = now();
        try {
            if (!"OK".equals(result.toString())) return;
            Budget budget = new Budget();
            var receipt = new StringBuilder();
            for (Input input : session.inputs()) {
                Identity verified = tree(input.path(), null, budget);
                if (!verified.equals(input.identity())) return;
                receipt.append(session.module()).append('\t').append(session.start()).append('\t').append(end)
                        .append('\t').append(input.owner()).append('\t').append(input.roles()).append('\t')
                        .append(verified.sha()).append('\t').append(verified.bytes()).append('\t').append(verified.entries()).append('\n');
            }
            long pid = ProcessHandle.current().pid();
            Files.writeString(Path.of(OUTPUT, "compiler-" + pid + "-" + session.id() + ".tsv"), receipt,
                    StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE);
        } catch (Exception unavailable) {
            // A changed, unreadable or unrecorded copy earns no credit.
        } finally {
            cleanup(session.folder());
        }
    }

    public static void aborted() {
        Session session = ACTIVE.get();
        ACTIVE.remove();
        if (session != null) cleanup(session.folder());
    }

    private static void cleanup(Path folder) {
        if (folder == null) return;
        try (var tree = Files.walk(folder)) {
            List<Path> paths = tree.toList();
            for (Path path : paths) {
                if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) {
                    Files.setPosixFilePermissions(path, PosixFilePermissions.fromString("rwx------"));
                }
            }
            for (Path path : paths.reversed()) Files.delete(path);
        } catch (IOException unavailable) {
            // The owned command workspace is still eligible for recovery.
        }
    }

    private static long now() {
        Instant now = Instant.now();
        return now.getEpochSecond() * 1_000_000_000L + now.getNano();
    }

    private static String sha(byte[] digest) {
        return HexFormat.of().formatHex(digest);
    }
}
