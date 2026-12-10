## Context

The assessor already seals a compact snapshot for both local runs and the
scheduled workflow. Its scope includes the selected tuple, policy, channel
and focused component when one is requested.

## Decisions

Keep the previous version under the existing selection cursor. Resume using
the same Maven version ordering and exact token tie-breaker as the original
newest-first selection. A disappeared anchor can still determine the next
window. Use the complete current Maven listings to advance the cursor. A
transport preflight refusal holds progression before that slot. Ordinary
provider failures remain visible and are revisited when rotation wraps.

The cursor carries scheduling authority only. It carries no previously
credited source, artifact, publication, security or freshness evidence.
Report input and next cursor in the current packet. Existing snapshot
validation and notification semantics apply, and no workflow changes are
needed.

## Verification

Exercise consecutive snapshots, changed listings, wraparound, missing or
refused inputs and isolated focused history. Replay the already captured
catalog and verify a fresh local assessment packet.
