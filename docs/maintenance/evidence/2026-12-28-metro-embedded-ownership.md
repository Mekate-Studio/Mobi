# Metro embedded-content ownership replay

The replay used the sealed Metro 1.5.0 → 1.6.1 captures, the completed selected
archive and classpath receipts, and the original embedded publisher bodies.
It rehashed the six captured JARs and regenerated their class-member inventories
in each phase. It repeated the exact member, relocation, overlay and shaded
packaging comparisons, including the dedicated ANTLR check.

| Replayed evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Captured containers with matched member proofs | 6 of 6 | 6 of 6 |
| Embedded component claims verified | 35 | 35 |
| Class matches across the component claims | 10,338 | 10,338 |
| Selected outer archive conflicts reconciled | 2 of 2 | 2 of 2 |

The aggregate embedded conflict traced to IntelliJ Core and the bundled Kotlin
compiler in the AGP classpath. Their resolver records identify each outer
archive. The corresponding publisher proofs account for all 10 inner claims
in IntelliJ Core and all 13 in the bundled compiler. The original aggregate
also required completed archive and classpath ownership. Reapplying that gate
to the verified receipts resolved the recorded provenance gaps for both phases.

The coordinator was killed after the baseline checkpoint. A changed class
member in the candidate capture and a missing publisher body were refused in
disposable copies. Resume revalidated the baseline and verified the candidate.
A repeat invocation verified both phase receipts. All checks used ledger
`df3e17f2f337260aaf626b8924ff8494` at **40 of 384 requests and 12,600,727 of
268,435,456 bytes**, with zero added requests or bytes.

The result covers the selected embedded claims in the captured Metro pair.
The original assessment and the security and source-impact decisions retain
their existing scope.

[Metro classpath closure replay](2026-12-28-metro-classpath-closure.md)
