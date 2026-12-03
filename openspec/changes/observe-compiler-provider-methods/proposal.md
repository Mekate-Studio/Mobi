# Proposal

## Why

Selected compiler archives contain multiple compatibility factories. Packaged names and loaded classes do not show which factory executes on the compiler registrar's selection path. JDK 25 provides targeted method tracing that can observe that execution without changing plugin bytes or adding a compiler plugin.

## What Changes

- Acquire bounded source descriptor names at both official Metro endpoints as non-authoritative trace-filter leads, sharing existing Git transport limits.
- Record narrowly filtered JFR method events only during owned assessment native jobs, with the same target union for both phases.
- Decode bounded recordings after owned JVM shutdown; require phase/process ownership and the expected compiler-selection caller stack before crediting factory execution.
- Preserve missing observations, successful initialization, exact defining-byte origin, full classloader coverage and all adoption/retirement decisions as separate claims.
- Demonstrate a full automated instrumented assessment, then run normal local and hosted validation.

## Capabilities

### New Capabilities

- `compiler-provider-execution-observation`: Report bounded, phase-owned factory method execution on a supported compiler selection path.

### Modified Capabilities

None.

## Impact

Repo-owned source transport, assessment native environment, process/evidence collection, service-impact projection, contracts and playbook. No agent, reflection, private service, extra compiler plugin, dependency adoption or workflow expansion. Quality's existing JDK 21 remains unchanged; tracing uses the explicit reviewed native JDK 25.
