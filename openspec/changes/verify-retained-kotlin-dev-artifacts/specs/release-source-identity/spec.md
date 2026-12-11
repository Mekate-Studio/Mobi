## ADDED Requirements

### Requirement: Replay retained Kotlin dev artifact evidence

The assessor SHALL support offline replay of bounded positive Kotlin dev
artifact claims using the retained packet's captured official provider bodies.

#### Scenario: An exact original claim is reproducible

- **WHEN** the original tag, resolved checkout, listing and JAR receipts
  agree under the existing verification rules
- **THEN** the command reports the exact claim as historically verified with
  the original capture and packet identity

#### Scenario: Evidence is missing or disagrees

- **WHEN** a required receipt or body is missing, ambiguous, unsafe, oversized
  or disagrees with the original claim
- **THEN** the command withholds verification and performs no provider calls

#### Scenario: A packet has incomplete or no positive claims

- **WHEN** any reported artifact result lacks a positive original byte proof
- **THEN** the command keeps it out of the verified results and grants no
  freshness, canonical publication, adoption, or retirement authority
