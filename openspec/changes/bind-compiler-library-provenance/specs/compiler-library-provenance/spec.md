# Spec Delta

## Purpose

Verify independent publication evidence for captured compiler library inputs while preserving scope, uncertainty and provider limits.

## ADDED Requirements

### Requirement: Publication leads retain captured identity
The assessment SHALL derive publication leads only from supported normalized input paths with validated fingerprints and invocation bindings. Paths and embedded metadata SHALL remain leads until independent publication evidence matches.

#### Scenario: Unsupported or missing input
- **WHEN** an input has no supported layout, a missing fingerprint or ambiguous ownership
- **THEN** the assessment records an explicit gap without promoting an owner or inferring irrelevance

### Requirement: Independent publication verification
The assessment SHALL compare direct JAR/AAR/KLib inputs with published SHA-256 evidence and supported extracted AAR members with independently retrieved member bytes. Conflicting claims, differing bytes and unavailable evidence SHALL remain visible.

#### Scenario: Extracted library differs
- **WHEN** a captured `classes.jar` differs from the independently published AAR member
- **THEN** the assessment withholds the publication binding and records the difference

### Requirement: Paired collection is bounded and attributable
The assessment SHALL deduplicate publication requests across phases, prioritize observed unassigned archive matches and preserve request, deadline, byte and archive limits. Initial paired advisory queries and records SHALL precede publication requests. Verified identities SHALL bind to their phase's advisory queries without crediting missing responses.

#### Scenario: Provider or budget failure
- **WHEN** one publication request fails or reaches a bound
- **THEN** both phases retain their existing advisory evidence and explicit publication gaps without labeling absent findings as resolved

### Requirement: Results preserve authority boundaries
The assessment SHALL emit compact actual paired coverage and bindings while retaining raw evidence outside tracked source. Publication matches SHALL NOT grant complete classpaths, runtime reachability, adoption, retirement or renewed approval.

#### Scenario: Partial paired proof
- **WHEN** only a bounded subset of inputs is verified
- **THEN** the overall result remains incomplete and manual new-release assessments remain gated
