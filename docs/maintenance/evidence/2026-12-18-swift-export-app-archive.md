# Swift export archive used by the iOS app

The simulator Debug assessment records the explicit Kotlin/Native library and
generated bridge inputs that build `libMobiNative.a`. It supplies private
read-only copies to `konanc`, checks their SHA-256 and exact sizes again after
compilation, and records the reviewed compiler entry files, argument digest and
SDK build. The receipt covers the resulting archive's SHA-256 and size.
The producer publishes the archive and receipt only after the compiler succeeds.

A warm build reuses the receipt only when the current inputs, compiler identity,
arguments, SDK and archive match it. The producer records whether it built or
reused the archive. The assessor checks the app's Apple linker dependency
record for that exact archive path, requires a fresh link after the producer
observation, and checks that the archive's byte and file identities survived the
link. An absent, stale or mismatched record leaves
`swift_export_app_archive_bytes_unproven` open.

This proof covers the explicit archive invocation and the app link for the
simulator Debug assessment. Implicit native dependencies and archive-member
ownership remain open under [MNT-02](../maintenance-completion.md#mnt-02).
The receipt requires zero assessment-provider requests and the full assessment
retains its 384-request budget.
