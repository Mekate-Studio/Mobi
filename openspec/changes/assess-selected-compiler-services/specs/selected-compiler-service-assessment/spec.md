# Spec Delta

## Purpose

Explain changed Java service metadata against exact selected compiler artifacts while retaining uncertainty about execution and complete classloader coverage.

## ADDED Requirements

### Requirement: Bounded nonexecuting service inspection
The assessment SHALL inspect root Java service descriptors and same-archive provider class members from already acquired plugin bytes under explicit size, count and process limits. Unsafe, malformed or unsupported archives SHALL receive incomplete results without partial credit.

#### Scenario: Safe descriptor and provider member
- **WHEN** a bounded plugin archive contains a supported descriptor and matching provider class member
- **THEN** the result records normalized ordered provider names and descriptor/member byte identities without executing or extracting them

#### Scenario: Unsafe or excessive archive
- **WHEN** an archive contains duplicate or unsafe entries, unsupported resolution layouts or exceeds an inspection limit
- **THEN** the result is incomplete and credits no partial inventory

### Requirement: Scoped artifact membership
The assessment SHALL connect changed provider names only to exact independently matched plugin bytes and their recorded invocation scopes, separately per phase. Ambiguous owners, differing bytes and missing evidence SHALL remain unresolved.

#### Scenario: Phase-specific selected match
- **WHEN** a changed provider is listed in a descriptor of a uniquely matched selected plugin
- **THEN** the result identifies that artifact, invocation scope and same-archive provider-member observation for that phase

#### Scenario: Unmatched or missing member
- **WHEN** plugin ownership is ambiguous or a provider or descriptor is missing from inspected bytes
- **THEN** the result preserves uncertainty without claiming the provider is unused or failed to load

### Requirement: No inferred activation or approval
Service membership observations SHALL preserve existing impact blockers and native obligations and SHALL NOT establish provider execution, complete classloader coverage, source-to-publication correspondence, dependency adoption or workaround retirement.

#### Scenario: All observed providers are packaged
- **WHEN** every expected provider has a selected artifact membership observation
- **THEN** the assessment still records execution and complete classloader coverage as unproven and preserves independent assessment gaps
