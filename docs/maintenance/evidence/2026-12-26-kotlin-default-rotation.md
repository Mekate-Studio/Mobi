# Historical Kotlin pair through the default rotation

The disposable checkout at `e9c2a73115854e76ce5221ba56aba06404f6da99`
used the historical Kotlin and Swift exporter 2.5.0-RC declarations.
A sealed fixture supplied the catalog inputs for all six components. The
Kotlin catalog used retained release and Maven metadata with the exact two
source tags. The other catalogs supplied controlled releases. The fixture
cursor yielded Clocks, Concurrency Extras, Toolchain, Kotlin, Metro, then TCA.
The first two leads were below the release age threshold. Toolchain supplied
the current pin only. Kotlin 2.5.0 took the single qualification slot ahead
of eligible Metro and TCA fixture leads.

The first fixture omitted two Toolchain routes. Its preliminary run was
stopped and its owned build workspace released. The corrected fixture
passed an offline catalog check. Historical rotation now requires all six
fixture catalogs to be collected before starting a native check.

In run `2efc866992656b32e9a5867f3b61d420`, the coordinator was interrupted
after the RC phase passed Android and iOS and the candidate check started.
Resume rejected altered fixture bytes before changing the report or ledger.
With the original fixture restored, resume recovered the interrupted
attempt, reused the RC receipt and started the candidate phase with the
same run ID and deadline. At interruption the ledger held 37 requests and
1,877,916 bytes.

Both phases passed the Android and iOS tests and debug builds. The exact
patch retained digest `ff5aabb6847b6570c124ed5955f976c1be5f12bfab48b7feb94fa7f89172033b`.
The packet verified **277 of 277 selected archives per phase**. Both
advisory sets completed with **1,042 queries per phase**. Comparing the
bound receipt sets reproduced 99 retained advisory IDs, zero introduced
and zero resolved. The candidate had 50 High and eight Critical blocking
findings under policy, so the historical recommendation was to defer.

The final ledger recorded **261 of 384 requests** and **163,258,956 of
268,435,456 bytes**, with the original deadline. The initial verifier
overwrote the captured Git binding with the retained Kotlin reference
while checking the packet. After separating those bindings in the
verifier, the same packet verified offline with its original source,
native receipts, and ledger. Packet digest
`550d9a109e06fe3932a99a096c13da08b09adbffc61742e163ba9b4e32e06e2b`.
Raw evidence stays in ignored `.maintenance/kotlin-default-rotation-final/`.
The controlled selection leaves the operational prerequisite incomplete.
