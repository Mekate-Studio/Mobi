# Capture-sized AAR downloads under byte pressure

The library publication queue can use a captured whole AAR to bound one
smaller request when the standard archive reservation exceeds the remaining
byte budget. A fresh body must still match each whole-file or member
fingerprint independently.

The offline experiment reused the same paired specifications, starting costs
and retained publisher responses as the [direct download replay](2026-12-13-direct-publication-size-bounds.md).
It checked the response bodies against their recorded digests before use.

| Replay result | Direct file bounds | With smaller AAR requests |
| --- | ---: | ---: |
| Baseline inputs verified | 173 | 222 |
| Candidate inputs verified | 172 | 222 |
| Publications left pending | 36 | 38 |
| Aggregate simulated bytes charged | 268,435,023 | 268,433,035 |

The updated queue issued 25 simulated AAR requests below the standard cap.
A shared AAR can verify a whole-file input and a member in each phase. More
inputs matched while two more publications stayed pending. The aggregate
stayed under the 268,435,456-byte limit and used seven of eight queue batches.
The replay made zero network requests. Fresh provider and advisory evidence
remain open.

- Original assessment packet `ad6b2ab2f006f0544e49f2610c1edbcfda47baa5a774956e39b34e01481ac522`.
- Additional transport fixture packet `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
