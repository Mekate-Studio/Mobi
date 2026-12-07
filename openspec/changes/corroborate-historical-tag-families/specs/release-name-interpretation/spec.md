# Spec Delta

## Purpose

Interpret supported historical tag grammars using independently corroborated namespace evidence without granting inferred names canonical release or source authority.

## ADDED Requirements

### Requirement: Bound historical short-name witnesses
Already-bound exact published short-name correspondences MAY supply historical major/minor target witnesses. The assessor MUST retain their publication-record identity and naming-only precision; omitted patches/ordinals MUST NOT become canonical version or artifact identities.

#### Scenario: Published short-name target
- **WHEN** a recognized exact historical short publication and a supported variant share an advertised target
- **THEN** the variant can receive namespace-only direct corroboration with publication provenance retained

### Requirement: Independent namespace-scoped grammar models
A historical grammar model SHALL require at least two distinct advertised-target proofs for the same declared grammar and exact older major/minor namespace. Repeated aliases or annotations of one target MUST NOT establish independence. Models MUST NOT transfer across namespaces, grammars, repositories, baselines, inventories or interpreter identities.

#### Scenario: Historical family member without a direct match
- **WHEN** its supported grammar and exact older namespace have two independent direct proofs
- **THEN** the assessor may record historical naming inference with the complete model and membership hashes

#### Scenario: Repeated source target
- **WHEN** multiple apparent proofs share one peeled or direct target
- **THEN** no family model is established from those repetitions alone

### Requirement: Stronger evidence vetoes inference
Family inference MUST preserve current/newer and unsupported-name refusals, unresolved-publication target vetoes and conflicting known-target namespaces. It MUST NOT override contradictory direct evidence or promote any alias into canonical release/source binding, compatibility, adoption or retirement.

#### Scenario: Family-shaped tag points at conflicting evidence
- **WHEN** its target has an unresolved publication or known witnesses in another namespace
- **THEN** the tag remains unresolved despite an otherwise corroborated family

### Requirement: Bounded faithful accounting
Model count SHALL be capped, examples bounded and full proof/classification membership hashed under existing input/acquisition bounds. Overflow MUST refuse all family credit and remain an explicit gap. Direct and family classifications MUST be disjoint, with each raw tag accounted exactly once and no additional provider requests.

#### Scenario: Model bound exceeded
- **WHEN** eligible grammar/namespace models exceed the declared cap
- **THEN** family inference reports incomplete coverage with zero family classifications and preserves direct evidence
