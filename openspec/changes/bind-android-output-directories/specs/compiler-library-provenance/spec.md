## ADDED Requirements

### Requirement: Attribute selected Android compiler output directories

The classpath assessor SHALL associate an exact fingerprinted Android Debug
compiler output directory with one observed producing task in the bound
phase traces when all selected consumers have compatible inputs and run
after task completion. The result SHALL retain its post-build timing limit.

#### Scenario: An executed task and later selections are recorded

- **WHEN** one valid producer declares the exact output alongside any
  recognized cache hits and every selected consumer follows it
- **THEN** the directory has an observed local producer and retains an
  invocation-time evidence gap

#### Scenario: Producer or consumer evidence is incomplete

- **WHEN** the task is missing, ambiguous or unsuccessful, or a consumer
  cannot be ordered and attributed
- **THEN** the directory remains unresolved

### Requirement: Revalidate trace-bound inputs on publication recovery

Publication recovery SHALL verify the same phase trace files used to derive
the selected input specifications when the checkpoint binds those files.

#### Scenario: A bound trace changes or moves to a different phase

- **WHEN** a checkpoint trace reference cannot be verified for its phase
- **THEN** recovery refuses before new provider requests
