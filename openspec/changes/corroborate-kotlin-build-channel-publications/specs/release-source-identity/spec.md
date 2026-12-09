## ADDED Requirements

### Requirement: Assess Kotlin build channel publication evidence

The assessor SHALL join exact Kotlin build tag version tokens to bounded
official dev and bootstrap metadata. It SHALL retain scope, input digests and
complete membership accounting while bounding examples and descriptor probes.

#### Scenario: An exact build publication corroborates an advertised source

- **WHEN** an exact channel listing and descriptor identify the artifact and
  official immutable SCM revision, and the advertised and independently
  resolved exact tag targets both agree with it
- **THEN** the packet records corroborated descriptor source evidence and
  preserves the canonical release and qualification requirements

#### Scenario: The publication or source claim remains incomplete

- **WHEN** the name is absent from checked sources or a listing, descriptor,
  or tag target is missing, malformed, truncated or contradictory
- **THEN** the packet preserves the applicable scope and incomplete state
  without assigning source-only status or promoting a candidate
