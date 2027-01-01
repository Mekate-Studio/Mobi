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
import java.util.HexFormat;
import java.util.Map;
import java.util.Set;
import java.util.StringTokenizer;
import java.util.WeakHashMap;
import java.util.concurrent.atomic.AtomicInteger;

public final class MobiResourceJarRead {
    private static final int BUFFER_BYTES = 64 * 1024;
    private static final Target RESOURCE = new Target("MOBI_RESOURCE_JAR", BUFFER_BYTES, 8);
    private static final Target SDK = new Target("MOBI_ANDROID_SDK_JAR", 64 * 1024 * 1024, 32);
    private static final Target MAPLIBRE = new Target("MOBI_MAPLIBRE_COMPILER_JAR", 1024 * 1024, 64);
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
        final AtomicInteger mappings = new AtomicInteger();
        int events;

        Target(String environment, int maxBytes, int maxEvents) {
            path = System.getenv(environment + "_PATH");
            output = System.getenv(environment + "_OUTPUT");
            this.maxBytes = maxBytes;
            this.maxEvents = maxEvents;
        }

        boolean matches(String file) {
            return file.equals(path) && output != null;
        }
    }

    private static Target target(String path) {
        if (RESOURCE.matches(path)) return RESOURCE;
        if (MAPLIBRE.matches(path)) return MAPLIBRE;
        return SDK.matches(path) ? SDK : null;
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
                    channel.size() == bytes && target.mappings.getAndIncrement() < target.maxEvents) {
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
        if (index != null && !module.equals(index.originModule())) {
            record(index.target(), "cached", index.proof(), index.originSequence());
        }
    }

    public static void beginCompiler(String module, String classpath) {
        COMPILER_MODULE.remove();
        if (classpath == null || module == null || !module.matches("[a-z0-9][a-z0-9_-]{0,99}")) return;
        var entries = new StringTokenizer(classpath, File.pathSeparator);
        while (entries.hasMoreTokens()) {
            String path = entries.nextToken();
            if (SDK.matches(path) || MAPLIBRE.matches(path)) {
                COMPILER_MODULE.set(module);
                return;
            }
        }
    }

    public static void endCompiler() {
        COMPILER_MODULE.remove();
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
        try {
            Files.writeString(Path.of(target.output, "compiler-" + pid + "-" + target.events + ".tsv"), type + "\t" + nanos + "\t" + proof + scope + "\n",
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
