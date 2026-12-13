# Capture-sized direct publication downloads

The paired library queue now bounds fallback downloads by the largest
selected whole-file size for the exact publication across both phases, up to
the existing 8 MiB cap. AAR member checks still need the containing archive.

The offline experiment used the same paired specifications, starting costs and
retained publisher responses as the [queue deferral replay](2026-12-13-publication-queue-byte-deferrals.md).
The bodies were checked against their recorded digests before use.

| Replay result | Queue deferrals | With direct fallback bounds |
| --- | ---: | ---: |
| Baseline inputs verified | 159 | 173 |
| Candidate inputs verified | 159 | 172 |
| Publications left pending | 57 | 36 |
| Aggregate simulated bytes charged | 264,800,481 | 268,435,023 |

The updated queue issued 26 simulated artifact requests with smaller caps.
The available bodies supplied 14 additional baseline matches and 13 candidate
matches. The aggregate stayed within the 268,435,456-byte limit and used seven
of eight queue batches. The replay made zero network requests. Fresh provider
evidence and the remaining publication and security gaps stay open.

- Original assessment packet `ad6b2ab2f006f0544e49f2610c1edbcfda47baa5a774956e39b34e01481ac522`.
- Additional transport fixture packet `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
