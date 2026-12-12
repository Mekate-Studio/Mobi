# Selected local KLib producer evidence

The assessor identified the local Kotlin/Native producer for seven selected iOS
simulator KLibs in each retained Kotlin phase. It matched one explicit library
output to the exact selected path, checked that the producer ended before each
consumer in the same trace and target, and attached the post-build fingerprint.
The test KLib selected by the simulator test link was among the seven.

| Retained phase | Selected local KLib producers observed | Inputs still under unsupported cache layout |
| --- | ---: | --- |
| Kotlin 2.5.0-RC baseline | 7 | Android SDK `android.jar`, Gradle-generated `R.jar` |
| Kotlin 2.5.0 candidate | 7 | Android SDK `android.jar`, Gradle-generated `R.jar` |

The replay checked the sealed packet and bundled trace, provenance and graph
digests before re-deriving the observations. It used the regular security
assessment path and made zero provider requests. It used retained native
captures. See the [retained Kotlin assessment](2026-12-12-kotlin-published-release-scope.md).

The new observations carry neither Maven leads nor publication verification.
They retain `local_klib_compile_time_bytes_unproven` because the fingerprint
was captured after the build. JVM output directories, implicit compiler inputs
and the broader selected-input and security requirements remain open. See
[maintenance completion](../maintenance-completion.md).

- Retained packet `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
