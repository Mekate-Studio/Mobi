## Purpose

Attribute actual compiler-plugin input bytes to independently fetched published artifacts while retaining exact invocation scope and unresolved evidence.

## ADDED Requirements

### Requirement: Plugin reference leads preserve execution scope

The assessment SHALL derive explicit plugin leads from executed effective settings for each module/platform invocation with selected plugin inputs. Implicit Compose leads MUST use official source bound to the executed Toolchain version. Unsupported or conflicting scopes MUST remain incomplete.

#### Scenario: Platform-specific plugin settings

- **WHEN** applicable effective-settings fragments disagree about plugin roots
- **THEN** the affected scope is incomplete and no arbitrary fragment supplies ownership

### Requirement: Published bytes establish selected plugin identity

The assessment SHALL require both SHA-256 and byte length to match an independently fetched published artifact before assigning an owner to an actual selected plugin input. Multiple matching components MUST remain ambiguous. Filenames and configuration alone MUST NOT establish ownership.

#### Scenario: Reference bytes differ

- **WHEN** a configured plugin artifact has different bytes from the selected compiler input
- **THEN** ownership remains incomplete and the mismatch is retained

### Requirement: Collection preserves paired advisory priority and bounded work

Both phases' advisory batches and finding records MUST precede plugin-byte references. Unique artifact requests SHALL be shared across phases and bounded in count, body size and aggregate bytes. Missing, oversized or unavailable evidence MUST remain incomplete without granting adoption or complete classpath coverage.

#### Scenario: Shared plugin in both phases

- **WHEN** both phases request the same published component
- **THEN** its artifact is fetched once and assessed separately against each phase's scoped selected bytes
