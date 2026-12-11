## Decisions

Recognize only the observed JSON object with empty names and no size. For that
response, read metadata for the exact `maven.zip` of the same corroborated public
build. Record whether the response identifies that archive, is empty, or is
incomplete. Keep the primary member observation separate from the diagnostic.

The fallback uses the existing 16 KiB and ten-second metadata limits. It
replaces a path that would otherwise stop before reading either JAR, so both
paths fit the existing four physical requests per binding. Both bindings can
reuse the same archive metadata within a run. Keep genuine mismatches,
provider failures and complete byte comparisons independent.

## Verification

Exercise empty, valid, conflicting, malformed and refused responses against
the narrow metadata route. Replay prior retained receipts and verify one fresh
full assessment. Keep the cause of archive unavailability open.
