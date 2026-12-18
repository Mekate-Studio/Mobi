# Compiler bytes for the selected Android resource JAR

The Android Debug build passed for Kotlin `2.5.0-RC` and `2.5.0`. In
each scoped replay, `:android-app:generateDebugRFile` produced the same
285-byte `R.jar`. The app compilation parsed the archive index from a
read-only mapping of those bytes. The paired comparison matched the
producer fingerprint, the compiler input, and the compiler process and
span in both builds.

| Phase | Kotlin | Archive index mappings | Entry mappings | Result |
| --- | --- | ---: | ---: | --- |
| Baseline | `2.5.0-RC` | 1 | 0 | Match |
| Candidate | `2.5.0` | 1 | 0 | Match |

SHA-256 `f3a8c35121726e722f1c0db1252e7f6a1c8414df0b12715585fe14ab009c429d`.
The parser consumed the ZIP index. Neither compiler reported an entry
mapping for this input. The observer covers both mapping paths for the
two verified reader classes. It passes the same bytes it hashes to the
compiler using an unlinked, read-only mapping and attributes each receipt
to the owning Android command and compiler trace. Unsupported reader
classes, incomplete capture, and changed bytes preserve the existing gap.

The scoped comparison made zero assessment-provider requests. Missing
receipts, changed fingerprints and attempts to reuse a different
compiler process or span fail the focused contracts. Android directory,
SDK and broader security provenance remain open.

Paired replay `c2aee72570d34405c00ef3661fb4991583e425c270c415dcfccc3315a5a61cec`.
