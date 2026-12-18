# Local iOS simulator KLib compiler bytes

The Kotlin assessment reuses the maintenance Java agent to observe the effective
Kotlin/Native arguments after argfile expansion. The recorder checks the two
reviewed compiler classes by SHA-256. It supplies private read-only copies
of the packed local KLibs under the phase workspace and checks the copies again
after the compiler returns. Repeated roles use the same copy. For the incremental
test runner link, the recorder requires a fresh local link cache so prior local
code cannot substitute for the selected inputs.

The assessor matches each receipt to one successful Toolchain compiler span by
parent process, the digest of the original argument list, and time bounds. Each
selected argument position must match the corresponding local KLib fingerprint
and the earlier producer in the same trace. The simulator test link selects the
six main KLibs as libraries and the `shared-ios-app_test.klib` via `-Xinclude`.
A missing or mismatched receipt leaves `local_klib_compile_time_bytes_unproven` open.

This evidence covers explicit packed local KLibs supplied to the observed
compiler invocations. Implicit dependencies, internal archive members and the
separate Swift exporter archive invocation remain outside this proof. See
[maintenance completion](../maintenance-completion.md) for the other
selected-input requirements. The recorder makes no assessment-provider requests.
The full assessment still uses its existing 384-request budget.
