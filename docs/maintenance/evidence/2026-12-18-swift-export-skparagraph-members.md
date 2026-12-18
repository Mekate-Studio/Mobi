# SkParagraph objects in the Swift export archive

The simulator Debug assessment observes the Kotlin/Native invocation of Apple
`libtool -static` for `libMobiNative.a`. It fingerprints the selected
`libskparagraph.a` and the file list before and after the process. The library
must match the embedded archive in the selected Skiko simulator KLib.

A bounded reader selects the arm64 archive slice and compares every SkParagraph
object with the corresponding member in `libMobiNative.a` by SHA-256 and exact
size. The receipt includes each match and its position in the output archive.
Missing or conflicting observations, duplicate object names, unsupported
layouts and changed member bytes leave the scoped proof incomplete.

The warm build verifies the receipt against the current KLib and output archive.
The assessment uses the Apple linker dependency record to bind that archive to
the app link.

The local 2.5.0-RC and 2.5.0 runs each observed the same 1,073,552-byte
`libskparagraph.a` at `libtool`. All 15 arm64 objects, totaling 466,016 bytes,
had matching identities in both app archives. Each warm relink reused its
phase's verified archive and receipt with zero archive compiler invocations.
A one-byte change in `libskparagraph.Decorations.o` with the archive size
and timestamp preserved invalidated both the member proof and receipt reuse.
Restoring the original byte restored the match. The replay used zero
assessment-provider requests under the unchanged 384-request budget.

This covers the SkParagraph objects present in the selected
archive. The origins of other embedded libraries and the app linker's
individual member extraction remain open under
[MNT-02](../maintenance-completion.md#mnt-02).
