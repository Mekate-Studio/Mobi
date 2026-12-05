# Spec Delta

## Purpose

Interpret verified upstream review-routing declarations as bounded structural metadata while preserving their separate meaning from runtime and dependency ownership.

## ADDED Requirements

### Requirement: Verified complete metadata inputs
The assessor SHALL obtain complete identity-verified regular-file endpoints for the exact root .space/CODEOWNERS path through the existing source transport. Missing, changed, binary, unsafe or oversized evidence MUST remain incomplete.

#### Scenario: Small compare patch lacks the full policy
- **WHEN** a source interval changes .space/CODEOWNERS
- **THEN** interpretation requires complete before/after content rather than trusting diff context alone

### Requirement: Ordered Space declarations
The assessor SHALL preserve ordered pattern and owner declarations, quotation and duplicate occurrences, and report structural additions, removals and reordering. Unknown syntax or bound overflow MUST receive no partial structural credit.

#### Scenario: Comments change around duplicate rules
- **WHEN** comments or external whitespace change while normalized ordered declarations stay equal
- **THEN** no structural change is reported, and duplicate occurrences remain preserved

#### Scenario: Precedence order changes
- **WHEN** the same declarations appear in a different order
- **THEN** the ordered change remains visible even if membership is unchanged

### Requirement: Keep review metadata separate
The assessor MUST classify these changes as upstream review metadata without treating owner labels as APIs, runtime owners, artifact provenance, verified identities, approvals or retirement evidence. Upstream patterns MUST NOT be matched against Mobi's paths.

#### Scenario: A reviewer label resembles an app symbol
- **WHEN** a changed rule names an owner that matches a Mobi type name
- **THEN** no source-consumption or provenance credit follows from that label, and existing qualification/security gaps remain independent
