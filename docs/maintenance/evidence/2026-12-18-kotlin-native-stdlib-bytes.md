# Kotlin/Native stdlib used by the Swift export archive

The simulator Debug assessment fingerprints the bundled stdlib directory
before compiling `libMobiNative.a`. Its deterministic SHA-256 covers each
relative path, file SHA-256 and exact size. The phase checks the directory and
file identities across the invocation and rehashes the bytes after compilation.

The guarded compiler observer records the resolved stdlib path, the stdlib
cache selection and the final compiler cache binaries for the archive link.
This qualification covers the simulator Swift export configuration where the
compiler selects the bundled stdlib and both cache observations are empty.
Missing, conflicting or unsupported compiler observations leave the scoped
stdlib requirement incomplete.

The archive receipt carries the stdlib fingerprint and cache observation
through to the archive selected by the app linker. A warm build rechecks the
current stdlib fingerprint and archive bytes. It can reuse the verified
`libMobiNative.a` without invoking the archive compiler again.

This scope leaves platform KLibs, other implicit native inputs and native
archive-member ownership open under [MNT-02](../maintenance-completion.md#mnt-02).
It uses zero assessment-provider requests and retains the 384-request budget.
