# Design

## Context

See proposal.md. The adopted Metro registrar calls CompatContext.create before configuring debug logging and trace context. A reviewed-JDK-25 contract fixture loaded two providers but emitted a MethodTrace event only for the chosen factory's create call, including its caller stack. The existing observer already records owned JVM identities, and the executor stops resources before releasing a phase workspace.

## Goals / Non-Goals

Observe factory create execution on the registrar's selection path in owned assessment JVMs. No inference from class loading, absence, constructor presence or source-version names. No proof of a successful return, initialized context, defining artifact bytes or complete classloader coverage. No new dependency or Java agent and no diagnostic flags on ordinary app/onboarding/CI jobs.

## Decisions

- Read related CompatContext.Factory source descriptors at immutable endpoints in the existing temporary Git store. Their names are filter leads only. Share the existing deadline, storage, text and total-file bounds; add at most 64 descriptors per phase and 128 distinct names.
- Use the union of both phases' validated factory names as exact JFR method filters, never a global create filter or class glob. Enable MethodTrace with zero threshold and bounded stacks, plus bounded startup identity/parent-start/data-loss events after static/contracts/settings/dependency prerequisites. Leave source files and compiler plugin bytes unchanged.
- Use phase control directories for recordings so they survive owned JVM shutdown and workspace release. No attachments to unrelated processes. Require recorded PID ownership and source/host/profile bindings; missing or ambiguous identity retains gaps.
- Bind startup PID/time/phase tag to a live OS observation. A short-lived child also needs a recorded spawn from an OS-observed parent, the exact reviewed non-setuid host Java executable and a private argument-file pathname. Require unique temporal correspondence; infer UID only through that launch and label its basis. Do not parse classpath/argument-file content or broaden live signaling rules. No recursive ancestry or unobserved-parent fallback.
- Decode with the explicit reviewed JDK after resource shutdown, before exporting evidence. Do not rewrite frozen phase evidence/check/result files. Retain hashed supplemental receipts and recordings under existing bundle limits.
- Bound files, recording bytes, JVM recording buffers, decoded event counts/output, process time and trace targets. Cap exhaustion or unsupported runtimes/paths reports incomplete observation. Diagnostic failures are infrastructure/inconclusive, never candidate regression. Match only create execution with supported selection/registrar frames; bridge calls are retained without double-counting provider identity.
- Joining a recorded binary name to selected artifact members supplies a lead, not defining-byte proof. Keep existing impact/security/retirement gaps and native obligations.

## Risks / Trade-offs

- JFR adds execution overhead: use sparse exact filters, identical profiles for both phases, record instrumentation scope/cost, and retain separate normal uninstrumented local/hosted gates.
- VM exit, truncation or unsupported event shapes: positive observations only; never infer unused from missing events.
- Compilers may reuse JVMs: report process/phase scope; do not manufacture one-to-one compiler-invocation attribution.
- Different runtime support: preflight explicit native JFR capability and expose unavailable observation without selecting another JDK.
