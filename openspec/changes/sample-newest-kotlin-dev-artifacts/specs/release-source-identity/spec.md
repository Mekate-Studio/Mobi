## ADDED Requirements

### Requirement: Sample the newest paired Kotlin dev artifact lead

The assessor SHALL reserve one descriptor slot for the newest exact dev
version listed for both Swift exporter and Kotlin/Native utility artifacts
when listings are complete and the listed leads exceed the descriptor cap.

#### Scenario: An eligible newest lead is available

- **WHEN** the slot can be reserved
- **THEN** the newest lead is probed first, the cursor selects up to two other
  leads, and only the cursor-selected attempts advance the rotation

#### Scenario: The reservation cannot be applied

- **WHEN** listings are incomplete, all leads fit, or no exact pair qualifies
- **THEN** the assessor uses the ordinary bounded rotation and preserves its
  existing cursor and failure rules

#### Scenario: A reserved lead is probed

- **WHEN** a checkout or its artifact evidence is incomplete
- **THEN** the packet preserves the applicable failure and grants byte authority
  only under the existing complete checks
