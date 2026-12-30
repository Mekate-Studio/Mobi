# Metro compiler service impact replay

The Metro 1.5.0 → 1.6.1 source-impact replay used the sealed paired Mobi
checks on Kotlin 2.5.0 and the patch
`083acbb6420b207b417ccddf6bd38b4481d9d74718d895f86c4e5c3d39cc1fc3`.
The replay joined tag-bound service descriptor blobs to the service resource
and class member hashes in each publisher compiler JAR, then joined the
observed factory calls to specific Kotlin/Native invocations selecting that
JAR. Each join checked the child PID, recorded parent launch, compiler
argument digest, and event time within the same invocation.

| Phase | Factory observed | Exact invocation joins | Other attempts without an exact join |
| --- | --- | ---: | ---: |
| Metro 1.5.0 | `k250_dev_10106.CompatContextImpl$Factory` | 4 | 10 |
| Metro 1.6.1 | `k250.CompatContextImpl$Factory` | 4 | 10 |

Both phases joined simulator test compiles of `shared-core`, `shared-di`,
`shared-feature-home`, and `shared-feature-nearby-vehicle-map`. The packet
retains the selected Mobi file hashes, including `SharedDependencies.kt`
for `shared-di`. The candidate also publishes the
`k2520_dev_6103.CompatContextImpl$Factory` registration and class. The
joined Kotlin 2.5.0 invocations observed the `k250` factory.

The coordinator was killed after the baseline service checkpoint. A missing
recording and a changed baseline JAR binding in a re-sealed report were
refused. Resume reproduced the baseline proof, completed the candidate
proof, and kept the provider ledger byte-for-byte identical. The run used
**0 of 384 provider requests and 0 of 268,435,456 bytes**. The reused
advisory evidence reproduced 99 retained, zero introduced and zero resolved
findings.

The evidence covers an observed factory call and the exact publisher JAR
selected by that invocation. Direct JVM class origin, successful factory
return, and commit-to-binary attestation remain open. The broader
source-impact stage remains incomplete.

Run `fe8fd83ec7d7cc99f2d960c3c91e495e` recorded packet SHA-256
`ef623ebbb0163062405107eeb17598e121e2cfcf2b94a473c057559d9e242265`.
Raw captures and the refusal controls live in ignored local evidence.

[Prior Metro ownership and advisory replay](2026-12-28-metro-assess-releases.md)
