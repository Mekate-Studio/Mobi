# Observing Android SDK archive reads

An isolated Android Debug build on the adopted Toolchain 0.14.1 and Kotlin
2.5.0-RC passed at source `01d3de7`. The compiler capture listed the selected
Android 37.0 SDK JAR in seven Kotlin invocations. The capture file SHA-256 was
`8f836e9ab1dc17349adf3a0b78b463ff51fe045b717eb2ae4b249e98c9764e0c`.

A controlled Java ZIP read produced positive JFR events for that JAR. The
instrumented Android build produced 87,338 positive read events for the
private copy across 11 recordings totaling 14,124,999 bytes. All stacks on
those target events were truncated with a 64-frame limit. Their visible
callers included Gradle file hashing and Android's platform transform, with
zero target events attributed to Kotlin. Native processes were quiescent
after cleanup.

The pinned JDK exposes a path, timing, stack and byte count for
`jdk.FileRead`. The event carries no payload or content digest, so this
capture leaves compiler invocation-time bytes unproven. Exact-read evidence
needs a compiler-attributable source that binds content. See the [JDK read
event implementation](https://github.com/openjdk/jdk25u/blob/master/src/java.base/share/classes/jdk/internal/event/FileReadEvent.java)
and [recording consumer API](https://docs.oracle.com/en/java/javase/25/docs/api/jdk.jfr/jdk/jfr/consumer/RecordingFile.html).
