# Verified Maven cache reuse for adopted Android Debug

The previous [Android transform rehearsal](2026-12-27-android-transform-coverage.md)
exhausted its 384-request loopback budget during Maven resolution. The
follow-up staged 1,718 retained Maven files in a disposable Toolchain cache.
It verified each file's size and SHA-256 before deriving the adjacent local
SHA-512 sidecar Toolchain uses to validate cached bytes. This includes
POMs, Gradle module metadata and artifacts from the retained seed manifest.
The local sidecars preserve that evidence's authority and capture dates.

`scripts/ci/run_job.sh android-build-debug` passed in the disposable checkout
at `e9c2a73115854e76ce5221ba56aba06404f6da99` with **Toolchain 0.14.1**,
**Gradle 9.8.1**, and **AGP 9.3.1**. The packet binds the actual delegated
Gradle core and the 83,182,966-byte Debug APK.

The fresh Gradle receipt identifies the selected MapLibre 13.3.0 AAR and the
ARM64 member in the transform workspace. Verification re-read the input AAR,
the 12,506,744-byte `libmaplibre.so` transform output and the native merge
output. Both output files matched the member digest in the fresh receipt.
The coverage is scoped to this selected transform and ABI.

| Request ledger | Observed |
| --- | ---: |
| Loopback requests | 30 of 384 |
| Checksum probes among those requests | 23 |
| Requests for a seeded file or its checksum | 0 |
| Charged response bytes | 0 of 268,435,456 |
| External provider requests | 0 |

All 30 loopback requests were misses in the retained seed. The build finished
on the first attempt under the original limits and deadline. Controls refused
changed or missing donor bytes and a changed attempt starting count. Packet
verification replayed the captured evidence offline.

Run `4598204bb31594c1becc2e34eb89b64f` and packet digest
`f764bc44ead1f48fe0c245316a379940339856b8c52c4da14cd0ab7f90b52e52`
are retained under ignored `.maintenance/android-maven-reuse-proof/` with the
seed, the Debug build evidence and the cumulative ledger.
