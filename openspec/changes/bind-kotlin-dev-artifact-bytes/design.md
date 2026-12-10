## Context

The public TeamCity build archive exposes the exact Kotlin/Native utility JAR
as a named member. The retained build's member was about 332 KB. Direct member
reads avoid acquiring or extracting the enclosing archive.

## Decisions

Require a corroborated checkout and the exact dev coordinate listing. Request
the precise build member's metadata and require the expected path, name and a
positive size no larger than 1 MiB. Read the TeamCity member and the published
JAR under that exact size bound. Require a JAR header and equal full SHA-256
digests. The registry permits only the existing exact, signed delivery pattern
for this named JAR. TeamCity allows only the member metadata and content routes
specified here.

The comparison shares the existing request and byte budgets. A match binds
one coordinate's bytes to the corroborated checkout. Canonical release
identity and the other artifacts retain their own requirements.

## Verification

Run the focused contracts, replay the prior packet and verify one fresh
automated assessment against frozen source.
