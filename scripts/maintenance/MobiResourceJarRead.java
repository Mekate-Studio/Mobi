package mobi.maintenance;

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
import java.util.WeakHashMap;

public final class MobiResourceJarRead {
    private static final String TARGET = System.getenv("MOBI_RESOURCE_JAR_PATH");
    private static final String OUTPUT = System.getenv("MOBI_RESOURCE_JAR_OUTPUT");
    private static final int MAX_BYTES = 64 * 1024;
    private static final int MAX_EVENTS = 8;
    private static final Set<ClassLoader> ENTRY_READERS = Collections.synchronizedSet(Collections.newSetFromMap(new WeakHashMap<>()));
    private static final Map<FileChannel, Boolean> CHANNELS = Collections.synchronizedMap(new WeakHashMap<>());
    private static final ThreadLocal<String> INDEX = new ThreadLocal<>();
    private static int events;

    public static void enableEntryReader(ClassLoader loader) {
        ENTRY_READERS.add(loader);
    }

    public static long indexLength(RandomAccessFile file, String path, Class<?> caller) throws IOException {
        if (path.equals(TARGET) && OUTPUT != null) {
            INDEX.remove();
            if (ENTRY_READERS.contains(caller.getClassLoader())) {
                CHANNELS.put(file.getChannel(), false);
            } else {
                record("unavailable", "-");
            }
        }
        return file.length();
    }

    public static long entryLength(RandomAccessFile file, String path, Class<?> caller) throws IOException {
        if (path.equals(TARGET) && OUTPUT != null) CHANNELS.put(file.getChannel(), true);
        return file.length();
    }

    public static MappedByteBuffer map(FileChannel channel, FileChannel.MapMode mode, long offset, long bytes) throws IOException {
        Boolean entry = CHANNELS.get(channel);
        if (entry == null) return channel.map(mode, offset, bytes);
        if (!entry) INDEX.remove();
        try {
            if (offset == 0 && bytes > 0 && bytes <= MAX_BYTES && mode == FileChannel.MapMode.READ_ONLY && channel.size() == bytes) {
                ByteBuffer body = ByteBuffer.allocate((int) bytes);
                while (body.hasRemaining() && channel.read(body, body.position()) > 0) {
                    // A positional read leaves the compiler's channel cursor alone.
                }
                if (!body.hasRemaining() && channel.size() == bytes) {
                    String proof = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(body.array())) + "\t" + bytes;
                    MappedByteBuffer buffer = snapshot(mode, body);
                    if (entry) {
                        record("entry", proof);
                    } else {
                        INDEX.set(proof);
                    }
                    return buffer;
                }
            }
        } catch (IOException | NoSuchAlgorithmException unavailable) {
            // The ordinary reader can still run. Its bytes earn no credit.
        }
        record("unavailable", "-");
        return channel.map(mode, offset, bytes);
    }

    private static MappedByteBuffer snapshot(FileChannel.MapMode mode, ByteBuffer body) throws IOException {
        Path file = Files.createTempFile(Path.of(OUTPUT), "buffer-", ".tmp");
        try (var copy = FileChannel.open(file, StandardOpenOption.READ, StandardOpenOption.WRITE,
                StandardOpenOption.DELETE_ON_CLOSE, LinkOption.NOFOLLOW_LINKS)) {
            // Hash and pass the same bytes to the compiler. An unlinked read-only
            // mapping cannot be replaced through the original or temporary path.
            if (!Files.notExists(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("Snapshot remains linked");
            body.flip();
            while (body.hasRemaining()) {
                if (copy.write(body) <= 0) throw new IOException("Incomplete archive snapshot");
            }
            return copy.map(mode, 0, body.capacity());
        } finally {
            Files.deleteIfExists(file);
        }
    }

    public static void parsed(String path) {
        if (!path.equals(TARGET)) return;
        String proof = INDEX.get();
        INDEX.remove();
        if (proof != null) record("index", proof);
    }

    private static synchronized void record(String type, String proof) {
        if (events > MAX_EVENTS) return;
        long pid = ProcessHandle.current().pid();
        Instant time = Instant.now();
        long nanos = time.getEpochSecond() * 1_000_000_000L + time.getNano();
        if (events == MAX_EVENTS) type = "overflow";
        try {
            Files.writeString(Path.of(OUTPUT, "compiler-" + pid + "-" + events + ".tsv"), type + "\t" + nanos + "\t" + proof + "\n",
                    StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE);
            events++;
        } catch (IOException unavailable) {
            // Fail the instrumented invocation if it cannot keep an auditable
            // record after substituting a buffer.
            throw new java.io.UncheckedIOException(unavailable);
        }
    }
}
