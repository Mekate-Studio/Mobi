# Official six-catalog rotation for adopted and historical pins

The default assessment coordinator ran in a disposable checkout of
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The catalog-only selection
captured all six bounded GitHub release listings and the six Maven metadata
listings used by Toolchain, Kotlin and Metro. Exact Git ref and commit requests
were confined to the declared pins and three previously reviewed controls.
The packet retained full provider receipts and reported only scoped pins.

| Family | Adopted pin | Historical controls |
| --- | --- | --- |
| Toolchain | 0.14.1 bound | 0.14.0 bound. Maven lists 0.14.0-dev-4632 without a publisher release record. |
| Kotlin | 2.5.0 bound | 2.5.0-RC bound as an official prerelease. |
| Metro | 1.5.0 bound | |
| TCA | 1.26.2 bound | |
| Clocks | 1.1.1 bound | |
| Concurrency Extras | 1.4.3 bound | |

A bound pin has the publisher release and notes digest, the resolved tag and
commit, and matching Maven listings where applicable. The Toolchain
development build remains an explicit publication gap. The run did not
inspect an archive or open a candidate assessment.

The coordinator stopped when the sixth catalog and capture digest were
durable. Resume refused a changed provider body before updating the packet
or ledger. With the original body restored, resume rederived the catalogs
with provider requests disabled. The run ID, deadline and ledger bytes
matched the interrupted capture. The finalized run charged **33 of 384
requests** and **12,392,710 of 268,435,456 bytes**. It recorded ten release
pages, six Maven listings, eight Git ref responses and nine Git object
responses.

Offline verification refused expired receipts and a resealed report that
omitted the development-build gap. The restored packet verified. The
finalized assessment remains incomplete because of that catalog gap.
This proof covers fresh catalog acquisition, refusal and resume. Fresh
candidate qualification remains part of MNT-01 acceptance.

Run `38165838dd9a241d6803f2889a5d9460` sealed packet
`0f92482758f521927faa1da1987f876e0dbbb480ca83fb4be60e7c188c866104`.
