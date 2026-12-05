# Spec Delta

## Purpose

Allocate bounded downloaded-archive inspection toward captured input bytes while keeping selection hints, embedded claims and independent provenance distinct.

## ADDED Requirements

### Requirement: Fingerprint-bound inspection priority
The assessor SHALL inspect owned downloaded JARs matching captured compiler/library or plugin input fingerprints before incidental JARs. It MUST retain deterministic order and the existing archive cap, with explicit counts for matched, unmatched, inspected and deferred records.

#### Scenario: Incidental cache entries exceed the cap
- **WHEN** a later-sorted owned JAR matches a captured input fingerprint
- **THEN** it receives inspection before incidental entries and any deferred archives remain explicit

#### Scenario: Selected inputs exceed the cap
- **WHEN** fingerprint-matched inputs alone exceed the inspection allowance
- **THEN** excess inputs remain explicitly deferred without claiming complete selected-input coverage

### Requirement: Refuse unsafe or inconsistent priority evidence
Priority inputs SHALL be bounded and source-bound. Unsafe paths, conflicting fingerprints and malformed evidence MUST refuse; unavailable capture or unmatched inventory entries MUST remain explicit without inventing inspection credit.

#### Scenario: Captured bytes disagree with the download inventory
- **WHEN** the same normalized owned path has different fingerprints
- **THEN** inspection refuses the contradictory priority evidence

#### Scenario: Captured input is absent from downloaded inventory
- **WHEN** a safe priority reference has no corresponding inventory entry
- **THEN** it is reported unmatched and grants no inspection or ownership credit

### Requirement: Preserve attribution boundaries
Inspection order and embedded archive metadata MUST NOT establish independent publication bytes, ownership, complete classpaths, classloader execution, adoption or retirement. Existing actual-byte checks and native qualification remain required.

#### Scenario: A prioritized JAR contains Maven metadata
- **WHEN** the scanner reads a fingerprint-matched archive
- **THEN** its metadata remains an embedded claim and existing independent attribution obligations remain
