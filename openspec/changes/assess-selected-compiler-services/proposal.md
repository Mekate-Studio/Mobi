# Proposal

## Why

The full automated assessment decodes changed Java service descriptors but cannot relate them to selected compiler artifacts. The recorded compiler invocations and independently published plugin bytes already provide a bounded foundation for that connection.

## What Changes

- Inspect service descriptors and corresponding provider class members in already acquired compiler plugin JARs, with strict archive, text, count and execution bounds.
- Connect changed upstream provider names to exact selected plugin byte identities and invocation scopes separately for baseline and candidate.
- Preserve packaging observations separately from provider execution, complete classloader coverage, source-to-publication attribution and adoption readiness.
- Replay the retained full assessment without new provider/native work and record compact results and remaining gaps.

## Capabilities

### New Capabilities

- `selected-compiler-service-assessment`: Bound service metadata observations to selected compiler artifacts and report conservative applicability.

### Modified Capabilities

None.

## Impact

Repo-owned maintenance collectors, impact integration, contracts and playbook. No new dependency, schedule, workflow expansion, version change, policy exception or workaround retirement.
