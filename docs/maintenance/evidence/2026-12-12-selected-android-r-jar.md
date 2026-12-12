# Selected Android resource JAR producer

The adopted Kotlin `2.5.0-RC` Android Debug run recorded Gradle
`9.8.0` executing `:android-app:generateDebugRFile`. The observer
read the exact declared `R.jar` output when the task finished. The compiler
capture selected the same path, and the post-build fingerprint matched the
task receipt at 285 bytes and SHA-256 `f3a8c35121726e722f1c0db1252e7f6a1c8414df0b12715585fe14ab009c429d`.

The Android/shared test job passed all 94 tests. The built-in assessment
interpreters matched the captured task receipt and compiler input without
a Maven publication lookup. Refusal contracts cover missing or skipped task
evidence, wrong task or path, changed bytes, duplicate prepare receipts and
a consumer outside the Android app classpath.

This capture covers the adopted Android Debug tuple. The receipt retains
`android_resource_jar_compile_time_bytes_unproven` because both file reads
occur outside the compiler invocation. The selected SDK `android.jar`,
other classpath gaps and security coverage remain open. See
[maintenance completion](../maintenance-completion.md).

- Delegated producer receipt `c9391166ece75ae373cf4d93861b3476fe6653d929aa86dce292c64f8395f8de`.
- Compiler trace capture `201de6c947681f5b29ae8d2d5fab1321d1e6b211493e7e2aa6b34696ee455263`.
- Compiler classpath capture `903a924c6a8fa9e71316e7518af1815d317f667b6075c03cbba0dd754b477fda`.
- Adopted Android test log `eef1fb1f49cdfbd195d3020cfb2adcabf94aced3e74f159af99f8f18d3ed17ea`.
