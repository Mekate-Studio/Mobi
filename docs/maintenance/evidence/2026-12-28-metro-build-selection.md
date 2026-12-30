# Metro changed-file selection replay

The Metro 1.5.0 → 1.6.1 source interval contains six changed Gradle wrapper
JARs and eight other unsupported paths. The review joins their two official
Git endpoints to the retained Mobi build of the exact Metro version patch
with Kotlin 2.5.0 and Toolchain 0.14.1.

| Mobi evidence | Baseline and candidate selection |
| --- | --- |
| Android compiler arguments | Metro compiler JAR and JVM runtime JAR |
| iOS simulator compiler arguments | Metro compiler JAR and simulator ARM64 runtime KLib |
| Toolchain resolution graph | Common runtime and device ARM64 runtime coordinates, with their publications inspected as additional coverage |
| Delegated Android Debug build and preparation | Gradle 9.8.1 daemon main JAR and its instrumentation agent |

Across the captured selection, the five inspected Metro archives in each
phase had zero content or filename matches for the changed wrappers and
tooling files. Those tooling files include the REPL, Gradle graph viewer,
IDE marketplace description, `metrow`, Renovate configuration and three
CI scripts. The candidate endpoint removes the CI classification test.

The six baseline Metro wrapper paths share Git blob
`9fa7f288283f81eec4952784c271abd7e0938dee`. Gradle 9.8.1 embeds its 48,749
bytes as `lib/plugins/gradle-wrapper-main-9.8.1.jar!/gradle-wrapper.jar`.
The same embedded blob is present in both captured Gradle installations.
The candidate Metro wrappers share blob
`51cbd2a6f8121b2ce12daf979b128058fb9672ee` and have no corresponding
exact-byte match. The captured delegated launches show the versioned
daemon main class, classpath and Java agent. The comparison covers the
captured compiler inputs, resolved Metro publications and observed launch
commands. The packet records zero wrapper main launches and zero matches to
Metro's wrapper paths in those commands.

The replay preserves the verified class-origin, protobuf and advisory
evidence. Broader service-provider ownership remains open.
