# Fresh Metro publisher and advisory evidence

Run `df3e17f2f337260aaf626b8924ff8494` opened a fresh provider ledger for the
sealed Metro 1.5.0 → 1.6.1 pair. It verified the original five-file patch and
the retained passing Android and iOS captures from run
`86c9d80b653c21b6f6e616cd756eb626`.

The shared publication plan fetched 27 stale receipts once for both phases
and revalidated seven still-fresh receipts. The refreshed evidence comprised
19 whole JARs and eight publisher checksum responses. Each fresh response
matched the captured archive bytes or checksum. Both phases retained
**277 of 277 matched selected archive identities**.

After the archive checkpoint, the coordinator was killed. Resume reused
that checkpoint and acquired only OSV evidence. It refreshed all 123 shared
queries in two batch requests and verified 11 advisory records. The 919
original queries in each phase still had fresh, digest-verified responses.
Combining the sets yielded 1,042 verified queries per phase, of which 1,037
were shared. The finding delta for those query sets retained 99 advisory IDs,
with zero introduced and zero resolved.

The archive checkpoint charged 27 requests and 12,552,470 bytes. The final
ledger charged **40 of 384 requests and 12,600,727 of 268,435,456 bytes**,
with the same run ID and deadline across interruption and resume. A changed
publisher body and a changed OSV body were refused without extra requests.
Offline verification accepted seal
`cc73363c46f952a784a1970da7b3e0440fe15a8f0bc4c936ea6f313c6e38f5df`.
The original Metro packet, historical replay and original ledger were preserved.

The result covers the selected archive identities and captured advisory query
sets. Classpath and embedded-content ownership and the source-impact and
publisher-attestation gaps remain open in the assessment.

[Selected archive and historical advisory replay](2026-12-28-metro-selected-archives-advisories.md)
