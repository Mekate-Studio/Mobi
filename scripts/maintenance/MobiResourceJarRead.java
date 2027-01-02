package mobi.maintenance;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.Collections;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.Map;
import java.util.Set;
import java.util.StringTokenizer;
import java.util.WeakHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;

public final class MobiResourceJarRead {
    private static final int BUFFER_BYTES = 64 * 1024;
    private static final Target RESOURCE = new Target("MOBI_RESOURCE_JAR", BUFFER_BYTES, 8);
    private static final Target SDK = new Target("MOBI_ANDROID_SDK_JAR", 64 * 1024 * 1024, 32);
    private static final Target MAPLIBRE = new Target("MOBI_MAPLIBRE_COMPILER_JAR", 1024 * 1024, 64);
    private static final Target GEOJSON = new Target("MOBI_GEOJSON_COMPILER_JAR", 1024 * 1024, 64);
    private static final String AAR_ROOT = System.getenv("MOBI_ANDROID_AAR_CACHE");
    private static final String AAR_OUTPUT = System.getenv("MOBI_ANDROID_AAR_OUTPUT");
    private static final Pattern AAR_MEMBER = Pattern.compile(
            "(?:[A-Za-z0-9][A-Za-z0-9._+-]{0,127}/){3,24}(?:classes\\.jar|libs/repackaged\\.jar)");
    private static final Map<String, Target> AAR_TARGETS = new HashMap<>();
    private static final ThreadLocal<Map<String, Target>> SELECTED_AAR_MEMBERS = new ThreadLocal<>();
    private static final AtomicLong AAR_BYTES = new AtomicLong();
    private static final Set<ClassLoader> ENTRY_READERS = Collections.synchronizedSet(Collections.newSetFromMap(new WeakHashMap<>()));
    private static final Map<FileChannel, Read> CHANNELS = Collections.synchronizedMap(new WeakHashMap<>());
    private static final Map<Object, CachedIndex> SCOPED_INDEXES = Collections.synchronizedMap(new WeakHashMap<>());
    private static final ThreadLocal<String> COMPILER_MODULE = new ThreadLocal<>();
    private static final ThreadLocal<Index> INDEX = new ThreadLocal<>();

    private record Read(Target target, boolean entry) {}
    private record Index(Target target, String proof) {}
    private record CachedIndex(Target target, String proof, String originModule, int originSequence) {}

    private static final class Target {
        final String path;
        final String output;
        final int maxBytes;
        final int maxEvents;
        final String relative;
        final int ordinal;
        final AtomicInteger mappings = new AtomicInteger();
        int events;

        Target(String environment, int maxBytes, int maxEvents) {
            this(System.getenv(environment + "_PATH"), System.getenv(environment + "_OUTPUT"), maxBytes, maxEvents, null, -1);
        }

        Target(String path, String output, int maxBytes, int maxEvents, String relative, int ordinal) {
            this.path = path;
            this.output = output;
            this.maxBytes = maxBytes;
            this.maxEvents = maxEvents;
            this.relative = relative;
            this.ordinal = ordinal;
        }

        boolean matches(String file) {
            return file.equals(path) && output != null;
        }
    }

    private static Target target(String path) {
        if (RESOURCE.matches(path)) return RESOURCE;
        if (MAPLIBRE.matches(path)) return MAPLIBRE;
        if (GEOJSON.matches(path)) return GEOJSON;
        if (SDK.matches(path)) return SDK;
        Map<String, Target> selected = SELECTED_AAR_MEMBERS.get();
        return selected == null ? null : selected.get(path);
    }

    private static synchronized Target aarTarget(String path) {
        String prefix = AAR_ROOT + File.separator;
        if (!path.startsWith(prefix)) return null;
        String relative = path.substring(prefix.length());
        if (relative.length() > 512 || !AAR_MEMBER.matcher(relative).matches()) return null;

        Target existing = AAR_TARGETS.get(path);
        if (existing != null || AAR_TARGETS.size() >= 128) return existing;
        Target target = new Target(path, AAR_OUTPUT, 8 * 1024 * 1024, 32, relative, AAR_TARGETS.size());
        AAR_TARGETS.put(path, target);
        return target;
    }

    public static void enableEntryReader(ClassLoader loader) {
        ENTRY_READERS.add(loader);
    }

    public static long indexLength(RandomAccessFile file, String path, Class<?> caller) throws IOException {
        Target target = target(path);
        if (target != null) {
            INDEX.remove();
            if (ENTRY_READERS.contains(caller.getClassLoader())) {
                CHANNELS.put(file.getChannel(), new Read(target, false));
            } else {
                record(target, "unavailable", "-");
            }
        }
        return file.length();
    }

    public static long entryLength(RandomAccessFile file, String path, Class<?> caller) throws IOException {
        Target target = target(path);
        if (target != null) CHANNELS.put(file.getChannel(), new Read(target, true));
        return file.length();
    }

    public static MappedByteBuffer map(FileChannel channel, FileChannel.MapMode mode, long offset, long bytes) throws IOException {
        Read read = CHANNELS.get(channel);
        if (read == null) return channel.map(mode, offset, bytes);
        if (!read.entry()) INDEX.remove();
        Target target = read.target();
        try {
            if (offset == 0 && bytes > 0 && bytes <= target.maxBytes && mode == FileChannel.MapMode.READ_ONLY &&
                    channel.size() == bytes && target.mappings.getAndIncrement() < target.maxEvents &&
                    (target.relative == null || AAR_BYTES.addAndGet(bytes) <= 256L * 1024 * 1024)) {
                return snapshot(channel, bytes, read);
            }
        } catch (IOException | NoSuchAlgorithmException unavailable) {
            // The ordinary reader can still run. Its bytes earn no credit.
        }
        record(target, "unavailable", "-");
        return channel.map(mode, offset, bytes);
    }

    private static MappedByteBuffer snapshot(FileChannel original, long bytes, Read read)
            throws IOException, NoSuchAlgorithmException {
        Target target = read.target();
        Path file = Files.createTempFile(Path.of(target.output), "buffer-", ".tmp");
        try (var copy = FileChannel.open(file, StandardOpenOption.READ, StandardOpenOption.WRITE,
                StandardOpenOption.DELETE_ON_CLOSE, LinkOption.NOFOLLOW_LINKS)) {
            // Hash and pass the same bytes to the compiler. An unlinked read-only
            // mapping cannot be replaced through the original or temporary path.
            if (!Files.notExists(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("Snapshot remains linked");
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            ByteBuffer block = ByteBuffer.allocate((int) Math.min(bytes, BUFFER_BYTES));
            for (long position = 0; position < bytes;) {
                block.clear().limit((int) Math.min(block.capacity(), bytes - position));
                int count = original.read(block, position);
                if (count <= 0) throw new IOException("Incomplete archive read");
                position += count;
                block.flip();
                digest.update(block.asReadOnlyBuffer());
                while (block.hasRemaining()) {
                    if (copy.write(block) <= 0) throw new IOException("Incomplete archive snapshot");
                }
            }
            if (original.size() != bytes) throw new IOException("Archive resized during capture");
            MappedByteBuffer buffer = copy.map(FileChannel.MapMode.READ_ONLY, 0, bytes);
            String proof = HexFormat.of().formatHex(digest.digest()) + "\t" + bytes;
            if (read.entry()) {
                record(target, "entry", proof);
            } else {
                INDEX.set(new Index(target, proof));
            }
            return buffer;
        } finally {
            Files.deleteIfExists(file);
        }
    }

    public static void parsed(String path, Object handler) {
        Target target = target(path);
        if (target == null) return;
        Index index = INDEX.get();
        INDEX.remove();
        if (index == null || index.target() != target) return;
        int sequence = record(target, "index", index.proof());
        String module = COMPILER_MODULE.get();
        if (target != RESOURCE && module != null && sequence >= 0) {
            SCOPED_INDEXES.put(handler, new CachedIndex(target, index.proof(), module, sequence));
        }
    }

    public static void openedCachedRoot(Object result, Object handler, String path) {
        String module = COMPILER_MODULE.get();
        if (result == null || module == null || !path.isEmpty()) return;
        CachedIndex index = SCOPED_INDEXES.get(handler);
        if (index != null && !module.equals(index.originModule()) &&
                (index.target().relative == null || target(index.target().path) == index.target())) {
            record(index.target(), "cached", index.proof(), index.originSequence());
        }
    }

    public static void beginCompiler(String module, String classpath) {
        endCompiler();
        if (classpath == null || module == null || !module.matches("[a-z0-9][a-z0-9_-]{0,99}")) return;
        Map<String, Target> members = new HashMap<>();
        boolean discover = AAR_ROOT != null && AAR_OUTPUT != null && (module.equals("android-app") || module.equals("android-app_test"));
        boolean scoped = false;
        var entries = new StringTokenizer(classpath, File.pathSeparator);
        while (entries.hasMoreTokens()) {
            String path = entries.nextToken();
            if (SDK.matches(path) || MAPLIBRE.matches(path) || GEOJSON.matches(path)) {
                scoped = true;
            } else if (discover) {
                Target member = aarTarget(path);
                if (member != null) members.put(path, member);
            }
        }
        if (scoped || !members.isEmpty()) COMPILER_MODULE.set(module);
        if (!members.isEmpty()) SELECTED_AAR_MEMBERS.set(members);
    }

    public static void endCompiler() {
        COMPILER_MODULE.remove();
        SELECTED_AAR_MEMBERS.remove();
    }

    private static int record(Target target, String type, String proof) {
        return record(target, type, proof, -1);
    }

    private static synchronized int record(Target target, String type, String proof, int origin) {
        if (target.events > target.maxEvents) return -1;
        long pid = ProcessHandle.current().pid();
        Instant time = Instant.now();
        long nanos = time.getEpochSecond() * 1_000_000_000L + time.getNano();
        if (target.events == target.maxEvents) type = "overflow";
        // A Toolchain JVM can compile two modules at once. Record the module
        // passed to this compiler invocation on its executing thread.
        String module = COMPILER_MODULE.get();
        String scope = target != RESOURCE ? "\t" + (module == null ? "-" : module) + (origin >= 0 ? "\t" + origin : "") : "";
        String name = target.relative == null ? "compiler-" + pid : "member-" + pid + "-" + target.ordinal;
        String path = target.relative == null ? "" : target.relative + "\t";
        try {
            Files.writeString(Path.of(target.output, name + "-" + target.events + ".tsv"), path + type + "\t" + nanos + "\t" + proof + scope + "\n",
                    StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE);
            int sequence = target.events++;
            return type.equals("overflow") ? -1 : sequence;
        } catch (IOException unavailable) {
            // Fail the instrumented invocation if it cannot keep an auditable
            // record after substituting a buffer.
            throw new java.io.UncheckedIOException(unavailable);
        }
    }
}
