## Bounds and evidence

A fallback body must fit a captured whole-file size before it can match
that fingerprint. Reserve up to the largest such size across both phases
and require the complete body and SHA-256 match. The existing per-response
limit still applies. An AAR member can match even when the size of its
container differs, so member checks retain the full archive cap.

Derive permitted reservation limits from the same paired publication
specifications during checkpoint validation. Historical full-cap artifact
reservations keep their original charge.
