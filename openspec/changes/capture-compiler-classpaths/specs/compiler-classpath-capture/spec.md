## Purpose

Record which explicit library bytes actual compiler invocations use without inferring ownership or irrelevance from download locations.

## ADDED Requirements

### Requirement: Explicit compiler inputs preserve argument semantics

The assessment SHALL retain module, target, argument identity, role and order for supported explicit classpath/library/friend/include inputs. JVM versus Android classification MUST use executed settings; native targets MUST agree with settings. Ambiguous or unsupported argument forms MUST remain incomplete.

#### Scenario: A JVM tool has compiler telemetry

- **WHEN** a non-native invocation belongs to a module whose settings declare JVM
- **THEN** its compiler input evidence is labeled JVM rather than Android

### Requirement: Fingerprints require bounded owned bytes

The assessment SHALL hash files and deterministic directory contents only inside bound owned roots. Symlinks, escapes, missing paths, changed inputs and exhausted limits MUST remain incomplete. JDK/cache controls MUST NOT become selected library inventories.

#### Scenario: An input escapes through a symlink

- **WHEN** an explicit input path traverses a symlink outside its owned root
- **THEN** it receives no fingerprint or ownership credit

### Requirement: Selection observations preserve provenance limits

The assessment SHALL report exact selected-input/download and existing owner-byte matches. Missing retained fingerprints and unknown ownership MUST remain visible. Absence of observed selection MUST NOT prove irrelevance, complete classpaths, service consumption or retirement.

#### Scenario: A retained workspace output has been cleaned

- **WHEN** the replay has its input path but no bound output bytes
- **THEN** it reports missing evidence rather than reconstructing or inventing a fingerprint
