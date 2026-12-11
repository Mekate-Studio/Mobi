## Decisions

Read an owned sealed packet and use the exact retained tag advertisement,
commit, CI record, Maven listing and artifact responses. Reuse acquisition
parsers and comparison rules with a file-only reader. Validate each used
receipt's URL, digest, byte count and captured body. Compare the rederived
claim with the original. Refuse missing, conflicting, ambiguous, or oversized
evidence. Only previously positive byte claims qualify for replay.

This path is historical only. It can run from a later checkout with the
original run directory present. It performs no provider calls, refresh,
adoption, or release authority grant. It retains the original packet, source
and capture identities. The default packet verifier retains its current
source and freshness checks.

## Verification

Run the contract suite with valid and tampered fixtures, verify a retained
packet from main's prior assessment and a fresh paired native assessment,
and exercise the public CLI and normal commit gate.
