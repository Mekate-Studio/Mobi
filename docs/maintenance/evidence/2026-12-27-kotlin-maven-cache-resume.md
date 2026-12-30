# Historical Kotlin replay with a staged Maven cache

Run `7882bb25800ad6b674f002d8b0aa7fca` replayed Kotlin 2.5.0-RC to
2.5.0 in a disposable checkout based on `e9c2a73115854e76ce5221ba56aba06404f6da99`.
The adopted Toolchain 0.14.1 seed supplied 1,718 files (869,381,274
bytes) to each phase's owned CLI and delegated build caches.

| Evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Android tests and Debug build | Passed | Passed |
| iOS 27.3 tests and Debug build | Passed | Passed |
| Distinct selected Maven cache paths matching the seed by SHA-256 and length | 106 / 106 | 106 / 106 |

The harness interrupted the coordinator after it recorded the passing
baseline. The provider ledger held 24 requests and 9,152,900 bytes. A
one-byte change to the `activity-compose` POM caused
resume to refuse while the report and ledger remained byte-for-byte identical.
Restoring the POM let the coordinator reuse the exact baseline receipt and
qualify the candidate under the original run ID and deadline.

The named publication packet verified at its recorded time. The replay
reacquired expired compiler JAR range evidence. The assessment ledger finished at 213 of 384
requests and 268,378,940 of 268,435,456 bytes. It verified 18 of 157
paired selected archives per phase. Official Swift checkout coverage and
the finding delta remained incomplete under the byte limit. The seeded
files supported local resolution and supplied no current publisher
or advisory authority.

The packet seal verified with digest
`4e56742009a4a17d83236c0c58782d324e2c8adf4babdcce5515c87cc0827df2`.
Both native phases are complete. The assessment decision remains incomplete
because it lacks required security evidence. Raw receipts, logs and the
complete report are retained in the ignored rehearsal directory.
