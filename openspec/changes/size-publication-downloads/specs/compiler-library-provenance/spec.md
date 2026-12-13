## ADDED Requirements

### Requirement: Bound direct publication downloads by selected file sizes

When the publication queue is authorized to fall back from an unavailable
checksum to a direct artifact, it SHALL reserve at most the largest captured
positive whole-file size for that publication across both phases, subject to
the current per-response cap. It SHALL require complete matching bytes to
verify a captured input.

#### Scenario: Phases captured different sizes

- **WHEN** a publisher body is reachable within the largest selected size
- **THEN** the queue compares that complete body to each phase independently

#### Scenario: An archive member supplies only an extracted size

- **WHEN** the publication is needed to verify a selected AAR member
- **THEN** acquisition retains the existing container cap
