# Platform KLibs used by the Swift export archive

The simulator Debug assessment fingerprints the installed
`klib/platform/ios_simulator_arm64` inventory before the archive compile.
Each KLib identity records the exact byte count, file count and a SHA-256
over sorted relative file paths, sizes and file hashes. The scan limits the
library count, tree entries and aggregate bytes, and rejects links and
unexpected layouts.

The guarded compiler observer reports the platform KLibs in the resolved
library graph, the count of selected platform compiler caches and the counts
of static and dynamic compiler cache binaries for the archive link. The
receipt carries the selected KLib fingerprints after the inventory is
rechecked. Missing or conflicting observations and nonempty compiler-cache
selections leave the scoped evidence incomplete.

The warm Swift export build checks the inventory and the archive bytes
against the receipt before reuse. The assessment binds that receipt to
`libMobiNative.a` through the Apple linker dependency record. The inventory
digest also catches changes to available platform libraries that could
affect resolution.

| Kotlin phase | Selected KLibs | Selected files | Exact selected bytes | Compiler cache entries selected |
| --- | ---: | ---: | ---: | ---: |
| 2.5.0-RC baseline | 19 | 392 | 13,752,160 | 0 |
| 2.5.0 candidate | 19 | 392 | 13,752,103 | 0 |

Both phases selected the same 19 library names from their respective
182-library inventories. All 19 fingerprints differed between phases and
matched an independent scan of the corresponding phase's files. Each
warm app relink selected the original archive and receipt with zero archive
compiler invocations. In both phases, a same-size edit to a selected
KLib manifest with its modification time preserved made the prior receipt
ineligible for reuse. Restoring the bytes restored the receipt match.
The replay used zero assessment-provider requests under the unchanged
384-request budget.

This evidence is scoped to the simulator Debug Swift export archive.
Other implicit native inputs and native archive-member ownership remain
open under [MNT-02](../maintenance-completion.md#mnt-02).
