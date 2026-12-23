package mobi.maintenance;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Map;
import java.util.concurrent.TimeUnit;

final class MobiMappedJdkRead {
    private static final long LAUNCHER_LIMIT = 1024 * 1024;
    private static final long IMAGE_LIMIT = 256 * 1024 * 1024;

    private record Identity(long device, long inode, String sha256, long bytes) {
        String fields() {
            return device + "\t" + inode + "\t" + sha256 + "\t" + bytes;
        }
    }

    private MobiMappedJdkRead() {}

    static void observe(ProcessHandle process, String evidenceVariable) throws IOException, InterruptedException {
        if (System.getenv(evidenceVariable) == null || Runtime.version().feature() != 25) return;

        long start = MobiLocalKlibRead.now();
        Path evidence = MobiLocalKlibRead.directory(evidenceVariable);
        Path home = Path.of(System.getProperty("java.home")).toRealPath();
        Path launcher = home.resolve("bin/java");
        Path image = home.resolve("lib/modules");
        if (!process.info().command().orElse("").equals(launcher.toString())) return;

        Identity launcherBytes = fingerprint(launcher, LAUNCHER_LIMIT);
        Identity imageBytes = fingerprint(image, IMAGE_LIMIT);
        if (!mapped(process.pid(), launcher, launcherBytes, image, imageBytes)) return;

        String executable = HexFormat.of().formatHex(sha256().digest(launcher.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        String row = start + "\t" + MobiLocalKlibRead.now() + "\t" + executable + "\t" +
                launcherBytes.fields() + "\t" + imageBytes.fields() + "\n";
        Files.writeString(evidence.resolve("runtime-" + process.pid() + ".tsv"), row,
                StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS);
    }

    private static Identity fingerprint(Path file, long limit) throws IOException {
        Map<String, Object> before = attributes(file);
        long size = (long) before.get("size");
        if (!(boolean) before.get("isRegularFile") || size <= 0 || size > limit) throw new IOException("Unbounded JDK input");

        var digest = sha256();
        long remaining = size;
        byte[] buffer = new byte[64 * 1024];
        try (var stream = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
            while (remaining > 0) {
                int read = stream.read(buffer, 0, (int) Math.min(buffer.length, remaining));
                if (read <= 0) throw new IOException("Truncated JDK input");
                digest.update(buffer, 0, read);
                remaining -= read;
            }
            if (stream.read() != -1) throw new IOException("JDK input size changed");
        }
        if (!before.equals(attributes(file))) throw new IOException("JDK input was replaced or changed");
        return new Identity((long) before.get("dev"), (long) before.get("ino"), HexFormat.of().formatHex(digest.digest()), size);
    }

    private static Map<String, Object> attributes(Path file) throws IOException {
        if (!file.equals(file.toRealPath())) throw new IOException("JDK input is not canonical");
        return Files.readAttributes(file, "unix:dev,ino,isRegularFile,size,lastModifiedTime,ctime", LinkOption.NOFOLLOW_LINKS);
    }

    private static boolean mapped(long pid, Path launcher, Identity executable, Path image, Identity modules) throws IOException, InterruptedException {
        // On the qualified macOS host, txt entries identify mapped executable
        // text and the VM's module image by device and inode.
        Process query = new ProcessBuilder("/usr/sbin/lsof", "-nP", "-a", "-p", Long.toString(pid), "-d", "txt",
                "-F", "fDint", "--", launcher.toString(), image.toString())
                .redirectError(ProcessBuilder.Redirect.DISCARD).start();
        try (var stdout = query.getInputStream()) {
            if (!query.waitFor(3, TimeUnit.SECONDS) || query.exitValue() != 0) return false;
            byte[] body = stdout.readNBytes(4097);
            if (body.length > 4096) return false;
            String[] records = new String(body, java.nio.charset.StandardCharsets.UTF_8).split("(?m)(?=^ftxt\\n)");
            return records.length == 3 && records[0].equals("p" + pid + "\n") &&
                    (mappedFile(records[1], launcher, executable) && mappedFile(records[2], image, modules) ||
                     mappedFile(records[2], launcher, executable) && mappedFile(records[1], image, modules));
        } finally {
            if (query.isAlive()) query.destroyForcibly();
        }
    }

    private static boolean mappedFile(String record, Path path, Identity identity) {
        return record.equals("ftxt\ntREG\nD0x" + Long.toHexString(identity.device()) + "\ni" + identity.inode() + "\nn" + path + "\n");
    }

    private static MessageDigest sha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (java.security.NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }
}
