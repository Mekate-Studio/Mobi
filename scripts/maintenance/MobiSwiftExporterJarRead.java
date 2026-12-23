package mobi.maintenance;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.ProtectionDomain;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.zip.ZipInputStream;

public final class MobiSwiftExporterJarRead {
    private static final String JAR = "build/tasks/_swift-export_jarJvm/swift-export-jvm.jar";
    private static final int MAX_JAR_BYTES = 1024 * 1024;
    private static final int MAX_EXPANDED_BYTES = 2 * MAX_JAR_BYTES;

    private MobiSwiftExporterJarRead() {}

    public static void observe(ProtectionDomain origin, byte[] definedClass) throws Exception {
        long start = MobiLocalKlibRead.now();
        Path evidence = MobiLocalKlibRead.directory("MOBI_SWIFT_EXPORTER_JAR_EVIDENCE");
        Path jar = MobiLocalKlibRead.directory("MOBI_KLIB_WORK").resolve(JAR);
        if (origin == null || origin.getCodeSource() == null ||
                !jar.equals(Path.of(origin.getCodeSource().getLocation().toURI())) || !jar.equals(jar.toRealPath())) return;
        String first = System.getProperty("java.class.path", "").split(java.util.regex.Pattern.quote(File.pathSeparator), 2)[0];
        if (!jar.toString().equals(first)) return;

        var before = Files.readAttributes(jar, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!before.isRegularFile() || before.size() == 0 || before.size() > MAX_JAR_BYTES) return;
        byte[] archive;
        try (var stream = Files.newInputStream(jar, LinkOption.NOFOLLOW_LINKS)) {
            archive = stream.readNBytes(MAX_JAR_BYTES + 1);
        }
        if (archive.length != before.size() || !containsDefinedClass(archive, definedClass)) return;
        var after = Files.readAttributes(jar, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        if (!jar.equals(jar.toRealPath()) || !after.isRegularFile() || !before.fileKey().equals(after.fileKey()) ||
                !before.lastModifiedTime().equals(after.lastModifiedTime()) || before.size() != after.size()) return;

        var process = ProcessHandle.current();
        long parent = process.parent().orElseThrow().pid();
        var sha256 = MessageDigest.getInstance("SHA-256");
        String jarDigest = HexFormat.of().formatHex(sha256.digest(archive));
        String mainDigest = HexFormat.of().formatHex(sha256.digest(definedClass));
        String row = parent + "\t" + start + "\t" + MobiLocalKlibRead.now() + "\t" + jarDigest + "\t" + archive.length + "\t" + mainDigest + "\n";
        Files.writeString(evidence.resolve("exporter-" + process.pid() + ".tsv"), row,
                StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS);
        MobiMappedJdkRead.observe(process, "MOBI_SWIFT_EXPORTER_JDK_EVIDENCE");
    }

    private static boolean containsDefinedClass(byte[] archive, byte[] definedClass) throws Exception {
        int remaining = MAX_EXPANDED_BYTES;
        int entries = 0;
        int matches = 0;
        try (var zip = new ZipInputStream(new ByteArrayInputStream(archive))) {
            for (var entry = zip.getNextEntry(); entry != null; entry = zip.getNextEntry()) {
                if (++entries > 128) return false;
                byte[] contents = zip.readNBytes(remaining + 1);
                remaining -= contents.length;
                if (remaining < 0) return false;
                if (!entry.getName().equals("MainKt.class")) continue;
                if (entry.isDirectory() || !Arrays.equals(contents, definedClass) || ++matches > 1) return false;
            }
        }
        return matches == 1;
    }
}
