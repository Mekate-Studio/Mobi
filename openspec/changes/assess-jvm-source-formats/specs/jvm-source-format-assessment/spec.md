## Purpose

Describe service-provider and JVM binary-signature changes without losing whole-file semantics or mistaking structural coverage for verified application ownership.

## ADDED Requirements

### Requirement: Structural analysis requires bounded endpoint text

The assessment SHALL retain complete before/after regular-file text and its digest for supported service and JVM dump paths. Missing, malformed, binary or over-limit input MUST remain incomplete.

#### Scenario: Small compare requires format context

- **WHEN** an otherwise complete upstream compare includes a supported format
- **THEN** exact endpoint text is collected under the existing bounded transport and retained for structural analysis

### Requirement: Service membership and order are preserved

The assessment SHALL normalize comments, surrounding spaces/tabs, blank lines and duplicate service entries before comparing lists. Changed discovery MUST retain a dynamic owner/classpath proof gap.

#### Scenario: Removing a duplicate provider line

- **WHEN** an unchanged occurrence still registers the same provider
- **THEN** the result does not claim provider membership removal

### Requirement: JVM signatures retain owners and overloads

The assessment SHALL compare complete class/member records, including owners, descriptors and flags, and expose authored-source reference leads and qualification obligations. Unsupported dialects MUST remain incomplete.

#### Scenario: One overload is removed

- **WHEN** a method descriptor disappears while another overload keeps the same name
- **THEN** the removed signature remains visible and a possible authored consumer triggers qualification obligations

### Requirement: Unknown changes preserve adoption gates

Unsupported formats, opaque binaries and unproven ownership MUST NOT become clean compatibility or retirement claims.

#### Scenario: Unsupported KLib dump

- **WHEN** a KLib API dump is encountered
- **THEN** the assessment reports an explicit unsupported dialect gap
