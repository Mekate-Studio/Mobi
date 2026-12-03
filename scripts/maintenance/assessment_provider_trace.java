// Bounded JDK RecordingFile reader. No agent, reflection or external library.
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import jdk.jfr.consumer.RecordedEvent;
import jdk.jfr.consumer.RecordedMethod;
import jdk.jfr.consumer.RecordedStackTrace;
import jdk.jfr.consumer.RecordingFile;

class ProviderTraceReader {
    static String quote(String value) { return quote(value, 512); }

    static String quote(String value, int limit) {
        if (value == null) return "null";
        if (value.length() > limit) throw new IllegalArgumentException("text limit");
        StringBuilder text = new StringBuilder("\"");
        for (char c : value.toCharArray()) {
            if (c == '"' || c == '\\') text.append('\\').append(c);
            else if (c < 32) text.append(String.format("\\u%04x", (int) c));
            else text.append(c);
        }
        return text.append('"').toString();
    }

    static String owner(RecordedMethod method) {
        return quote(method.getType().getName().replace('/', '.'));
    }

    public static void main(String[] args) throws Exception {
        List<String> rows = new ArrayList<>();
        List<String> jvms = new ArrayList<>();
        List<String> starts = new ArrayList<>();
        int scanned = 0;
        try (RecordingFile recording = new RecordingFile(Path.of(args[0]))) {
            while (recording.hasMoreEvents()) {
                if (++scanned > 4096) throw new IllegalArgumentException("event limit");
                RecordedEvent event = recording.readEvent();
                String type = event.getEventType().getName();
                if (type.equals("jdk.DataLoss")) throw new IllegalArgumentException("recording data loss");
                if (type.equals("jdk.JVMInformation")) {
                    if (jvms.size() >= 16) throw new IllegalArgumentException("JVM identity limit");
                    String options = event.getString("jvmArguments");
                    if (options == null || options.length() > 131072) throw new IllegalArgumentException("JVM options limit");
                    var tags = List.of(options.split("\\s+")).stream().filter(option -> option.startsWith("-Dmobi.maintenance.owner=")).toList();
                    boolean tagged = !tags.isEmpty() && tags.stream().allMatch(option -> option.equals("-Dmobi.maintenance.owner=" + args[1]));
                    jvms.add("{\"pid\":" + event.getLong("pid") + ",\"start_millis\":" + event.getLong("jvmStartTime") + ",\"tagged\":" + tagged + "}");
                    continue;
                }
                if (type.equals("jdk.ProcessStart")) {
                    String command = event.getString("command");
                    // Retain only the reviewed host Java argument-file launch.
                    // Other commands never appear in interpreted output.
                    if (command != null && command.startsWith(args[2] + " @")) {
                        if (starts.size() >= 128) throw new IllegalArgumentException("Java child limit");
                        starts.add("{\"pid\":" + event.getLong("pid") + ",\"time\":" + quote(event.getStartTime().toString()) + ",\"command\":" + quote(command, 4096) + "}");
                    }
                    continue;
                }
                if (!type.equals("jdk.MethodTrace")) continue;
                if (rows.size() >= 256) throw new IllegalArgumentException("method limit");
                RecordedMethod method = event.getValue("method");
                RecordedStackTrace stack = event.getStackTrace();
                if (method == null || stack == null || stack.getFrames().size() > 128)
                    throw new IllegalArgumentException("unsupported method trace");
                var loader = method.getType().getClassLoader();
                List<String> frames = new ArrayList<>();
                for (var frame : stack.getFrames()) {
                    var caller = frame.getMethod();
                    frames.add("{\"owner\":" + owner(caller) + ",\"name\":" + quote(caller.getName()) + "}");
                }
                rows.add("{\"type\":\"jdk.MethodTrace\",\"owner\":" + owner(method)
                    + ",\"name\":" + quote(method.getName()) + ",\"descriptor\":" + quote(method.getDescriptor())
                    + ",\"time\":" + quote(event.getStartTime().toString())
                    + ",\"loader_id\":" + (loader == null ? "null" : loader.getId())
                    + ",\"loader_name\":" + quote(loader == null ? null : loader.getName())
                    + ",\"truncated\":" + stack.isTruncated() + ",\"frames\":[" + String.join(",", frames) + "]}");
            }
        }
        System.out.println("{\"schema\":2,\"jvms\":[" + String.join(",", jvms) + "],\"starts\":[" + String.join(",", starts) + "],\"events\":[" + String.join(",", rows) + "]}");
    }
}
