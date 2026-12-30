# Adopted Android transform coverage rehearsal

The local rehearsal used Toolchain **0.14.1**, the checksum-matched Gradle
**9.8.1** distribution and a disposable Mobi checkout at
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The fixture registered a real
Gradle transform over a 194-byte synthetic AAR and verified the extracted
36-byte member and Gradle's workspace result record.

| Fixture invocation | Evidence | Classification |
| --- | --- | --- |
| Cold private Gradle home | One completed transform action and one independent action witness. The transform produced the verified workspace bytes. | Executed |
| Warm private Gradle home | Gradle reported `UP-TO-DATE` with the cold run's origin and workspace ID. The consumer selected the same input and output checksums and the witness remained at one action. | Local transform cache hit |
| Tracing disabled | The consumer selected the same bytes and produced a successful build result. Transform telemetry was unavailable. | Incomplete |

The fixture runs with Gradle build caching disabled. The observed reuse was
of Gradle's local immutable transform workspace. Removing the warm identity
event or contradicting its work result also produced an incomplete result.

The fresh Android Debug attempt reached the **384-request** limit against
the retained local Maven mirror during dependency resolution. It delivered
**19,328 of 268,435,456 bytes** through the bounded mirror. External provider
requests were zero under the loopback-only process policy. The final packet
records the fresh build as incomplete.

The packet also reverified the [retained Android Debug capture](2026-12-27-kotlin-swift-combined-rehearsal.md)
on the same Toolchain and Gradle pair with **AGP 9.3.1**. The previously
qualified candidate's Android and shared sources and delegated launcher
matched the adopted checkout. The capture binds the selected MapLibre AAR
and its ARM64 member through the transform and the native merge. The fixture
proves the three lifecycle classifications within its controlled scope.
Fresh app-wide transform coverage remains open.

Packet `91e65d1f55ffb0499a0565a21c096e65` and digest
`64e68a92e17e475856f967a345c6af85287f863ed52c987927df030f25c6e8b4`
are retained under ignored `.maintenance/android-transform-proof/` with the
Gradle traces, commands, receipts and request ledger. The packet verifier
recomputed the results offline.
