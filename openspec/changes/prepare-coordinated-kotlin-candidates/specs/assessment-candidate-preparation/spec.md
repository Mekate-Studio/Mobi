# Spec Delta

## Purpose

Prepare coherent dependency candidates from Mobi's captured declarations for bounded isolated qualification without adopting them.

## ADDED Requirements

### Requirement: Coherent Kotlin candidate patch
The assessor SHALL prepare every declared module's explicit compiler version and the standalone exporter's compiler-owned dependency versions together, from one verified baseline. It MUST preserve unrelated content and the original source.

#### Scenario: Consistent project
- **WHEN** all declared modules and exporter dependencies select the captured baseline
- **THEN** one digest-bound patch selects the candidate for every coupled declaration and changes no guard or unrelated pin

### Requirement: Refuse unsafe candidate preparation
The assessor MUST refuse missing, mixed, ambiguous, changed or unsupported coupled declarations before allocating native qualification resources.

#### Scenario: Partial or changed tuple
- **WHEN** a module omits a compiler version, declares another version, or has changed since capture
- **THEN** preparation reports an explicit incomplete reason and returns no partial patch

#### Scenario: Unsupported syntax or scope
- **WHEN** duplicate keys, aliases, conditional compiler versions or unrecognized compiler-owned dependencies are encountered
- **THEN** preparation refuses instead of guessing their effective selection

### Requirement: Bounded component selection
The local assessor SHALL support selecting one known component for qualification while retaining complete catalog collection, normal version and age eligibility, the single-candidate limit and existing provider/execution bounds. Focused history MUST be isolated from default scheduled rotation.

#### Scenario: Focused compiler assessment
- **WHEN** the caller selects Kotlin
- **THEN** only an eligible Kotlin lead can enter qualification, other releases remain visibly deferred, and the result grants no adoption or retirement authority

#### Scenario: Default invocation
- **WHEN** no component is selected
- **THEN** existing scheduled rotation and history behavior remain unchanged
