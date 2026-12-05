# Spec Delta

## Purpose

Acquire official primary documentation at dated source identities and retain bounded interval evidence without treating collection as adoption or retirement authority.

## ADDED Requirements

### Requirement: Dated primary document identity
The assessor SHALL resolve the official Swift-export guide uniquely within complete dated repository trees and bind its bytes to the selected commit, path and blob. It MUST refuse ambiguous, missing, unsafe, truncated, future or inconsistent evidence without substituting current content.

#### Scenario: Source layout differs from the old configured path
- **WHEN** a dated complete tree contains one supported official guide path
- **THEN** the assessor acquires that path at the immutable selected revision and verifies its bytes against the tree's blob identity

#### Scenario: Identity cannot be established
- **WHEN** the tree is truncated, the guide is ambiguous or its bytes disagree with the listed blob
- **THEN** acquisition stays incomplete with a specific reason and no alternate current-document fallback

### Requirement: Bounded revision-pinned history
The assessor SHALL traverse guide history from the candidate revision to a proven baseline ancestor, retaining bounded intermediate snapshots and an explicit boundary. Missing boundaries, unsupported moves/merges, identity drift and overflow MUST remain incomplete.

#### Scenario: Intermediate changes return to the original content
- **WHEN** endpoint contents match but intervening guide changes are present
- **THEN** those snapshots remain visible and endpoint equality cannot erase the changes

#### Scenario: Traversal or lineage cannot be completed
- **WHEN** traversal exceeds its limit or encounters unsupported path lineage
- **THEN** retained partial evidence grants no complete-history credit

### Requirement: Separate acquisition from applicability
Changed primary documentation MUST retain an explicit applicability gap until automation relates it to Mobi. Official sample guidance and issue snapshots MUST preserve their supporting roles and cannot grant retirement or adoption.

#### Scenario: Primary guide changes were collected
- **WHEN** the bounded history contains documentation changes
- **THEN** acquisition can complete while the authority assessment stays incomplete for applicability, and all human decision gates remain closed
