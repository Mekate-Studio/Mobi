# Metro attestation in the default assessment

The six-catalog rotation replayed the historical Metro 1.4.5 → 1.5.0 interval
from the verified archive packet. It matched both release endpoints and all
ten archives and retained the passing Mobi Android and iOS simulator checks
for Metro 1.5.0 with Kotlin 2.5.0. The controlled catalog planned no newer
Metro candidates. [Metro archive and Mobi evidence](2026-12-27-metro-archives-adopted-pair.md)

The installed GitHub CLI verified a locally signed, timestamped SLSA fixture
offline against the exact Metro 1.5.0 compiler JAR, source commit and tag.
The fixture uses isolated test trust roots and is recorded as controlled
evidence. The same verifier refused a changed signature, a wrong commit
and a wrong tag. The other nine archive entries exercised controlled HTTP
404 responses and kept their attestations open. The earlier live GitHub
lookup remains recorded separately as unavailable publisher evidence.
[Metro publisher lookup](2026-12-27-metro-publisher-attestations.md) ·
[GitHub CLI offline verification](https://cli.github.com/manual/gh_attestation_verify)

| Policy in the assessment | Result for the same open candidate attestations |
| --- | --- |
| Optional | The claim stays open and the candidate can continue to the next assessment stage. |
| Required | MNT-01 records the upstream blocker and the candidate does not reach patch preparation. |

The disposable checkout enabled required attestation for the rehearsal.
An offline evaluation of the same ledger under optional policy reproduced
the open claim. The packet verifier rejected a resealed policy downgrade.

A controlled transient failure paused the first runtime lookup after the
compiler lookup, with **60 requests and 16,879,336 charged bytes** recorded.
Resume rejected a changed fixture, then finished with the original fixture,
run ID, deadline and ledger. The packet verified at **69 of 384 requests**
and **21,597,928 of 268,435,456 bytes**. The first development rehearsal
exposed an offline filter that missed query-bearing receipts and was
preserved separately. The corrected run produced packet
`2f019512333a920942b27cf8be68904e` with assessment state `incomplete`
under the required policy. Raw evidence and the signed test fixture remain
in ignored local storage.
