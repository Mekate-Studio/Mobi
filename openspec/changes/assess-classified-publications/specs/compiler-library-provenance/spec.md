# Spec Delta

## Purpose

Verify independently addressed publication bytes for explicit compiler inputs while preserving the distinction between cache leads, publisher correspondence and selected graph ownership.

## ADDED Requirements

### Requirement: Explicit classifier publication leads
The assessor SHALL retain a bounded classifier from an exact direct publication filename and construct its distinct Maven-layout address. Cache names MUST remain unverified leads until independent publication bytes match.

#### Scenario: Captured classified KLIB
- **WHEN** a safe captured input has an exact artifact/version/classifier/extension filename
- **THEN** its lead retains the classifier and exact publication URL without granting provenance credit

### Requirement: Separate classifier evidence
Paired and queued verification MUST keep different classifier URLs distinct and preserve classifier identity in successful and incomplete references. Main-artifact or other-classifier bytes MUST NOT substitute for an exact reference.

#### Scenario: Same component has main and classified artifacts
- **WHEN** both inputs are captured across two phases
- **THEN** each distinct address is requested once and each input requires its own matching reference

### Requirement: Preserve refusals and authority limits
Malformed, oversized or unsafe classifiers, mismatched versions, snapshots and unsupported extracted-member layouts MUST remain incomplete. Publication correspondence MUST NOT establish full graph/classpath ownership, adoption or retirement.

#### Scenario: Classified bytes differ
- **WHEN** the reference bytes or checksum disagree with the captured classified input
- **THEN** verification stays incomplete without borrowing matching main-artifact evidence
