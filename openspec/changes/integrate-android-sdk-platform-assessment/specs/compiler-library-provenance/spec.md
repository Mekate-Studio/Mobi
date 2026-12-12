## ADDED Requirements

### Requirement: Collect Android SDK proof in paired assessments

The security stage SHALL bind the selected Android 37.0 SDK platform captures
in each passing phase to the scoped publisher archive under the assessment's
existing acquisition limits. It SHALL retain phase attribution, evidence
identities and resource cost in the sealed local result.

#### Scenario: Both phases match a shared publication

- **WHEN** each bound capture matches the publisher's JAR and platform properties
- **THEN** the packet records both matches, the shared provider evidence and cost

#### Scenario: Evidence or budget is insufficient

- **WHEN** a capture is missing or different, or provider acquisition cannot finish
- **THEN** the packet keeps the affected evidence incomplete and preserves the advisory phase results
