# Controlled rollback after abrupt termination

The rehearsal reused the same Maven fixture and exact one-line
`android-app/module.yaml` diff as the [previous rollback rehearsal](2026-12-26-adoption-rollback.md).
Assessment `ffa215ae9e293d1110a4e9a487e3efbc` ran both fixture JVM checks with
12 synthetic requests and zero live provider requests. Its fixture decision
covered the rehearsal only.

1. Rehearsal `02346083023966fad9b63e2d804274dd` passed the baseline JVM check.
   Before writing, it saved the approved diff, baseline bytes and checkout
   identities. It verified the complete candidate checkout after the write,
   then terminated with SIGKILL. The journal was at `written` and the candidate
   JVM check had yet to start.
2. The test added an unexpected edit to `README.md` in the disposable checkout.
   A fresh `recover-adoption-rollback` invocation exited with status 2. Source
   and Git snapshots matched before and after the refusal, and the workspace
   and edit remained available for inspection.
3. After the test removed its edit, recovery verified the candidate snapshot
   and restored the original bytes. The complete source snapshot, HEAD and
   index matched the baseline. The restored file SHA-256 was
   `94b5fd77fcfa98994ff17f501c13189bb71158a9f0830acadf62f6acdd7bed3b`.
   Recovery saved the receipt and removed the disposable workspace.
4. A second recovery returned byte-identical JSON and left the journal and
   event history unchanged. The assessment checkout matched its original
   snapshot and its packet verified again.

The ordinary forced-failure path also passed both JVM checks and verified
rollback in run `bf5dfe92f1dc8889ac45b6a98ae0b97e`, using the same assessment
packet. Raw evidence stays in ignored `.maintenance/adoption-crash-recovery-proof/`.
The SIGKILL proof covers the period after the candidate write and before its
JVM check. Recovery refuses an uncertain candidate process state. Both
rehearsals carry zero live adoption or PR authority.
