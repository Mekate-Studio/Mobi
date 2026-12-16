## ADDED Requirements

### Requirement: Bound direct whole-publication fallback by matchable inputs
The assessment SHALL attempt exact SHA-256 sidecars for supported whole-file
leads and SHALL limit direct fallback to the largest eligible capture within
the existing artifact body cap. Each phase SHALL require its own exact byte
match for credit. Member-level evidence SHALL preserve its independent proof
requirements and body cap.

#### Scenario: Every whole-file capture exceeds the body cap
- **WHEN** an allowed checksum failure would trigger whole-file fallback and every captured whole file exceeds the acquisition cap
- **THEN** the assessment SHALL report an explicit size gap without reserving or issuing the full-file request

#### Scenario: A whole-file capture within the cap is available
- **WHEN** a publication has whole-file captures of different sizes across phases and at least one size fits the body cap
- **THEN** fallback SHALL fit the largest eligible capture, and credit SHALL require its exact byte identity
