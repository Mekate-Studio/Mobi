## Decisions

Only a whole-file checksum sidecar can use the reduced reservation. Preserve the standard cap when it fits. Use the existing exact URL, checksum parser, receipt validation and per-phase byte match.

Charge unsuccessful compact requests at their reserved cost. Persist an oversized response as a pending byte refusal, preventing a repeat of that request within the checkpoint. Preserve the existing fallback rules for missing or malformed checksums and require an independent match for every input.
