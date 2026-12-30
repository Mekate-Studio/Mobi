# Controlled apply and rollback rehearsal

The rehearsal started with the same fixture bytes and the same one-line
`android-app/module.yaml` diff as the
[approval preview](2026-12-26-approval-preview.md). A new controlled
assessment `6010dc87cecfa8e093138e48accf28c5` qualified that diff on the
current implementation. Its synthetic decision authorized the rehearsal
preview. The apply-and-rollback run was `215b1089440002ff3ad8f105ef9c2956`.

1. The command created a detached disposable checkout, verified its source
   and Git identity, and ran the sealed Maven baseline JVM check.
2. It checked the diff, revalidated the fresh packet and exact decision,
   and applied that diff only in the disposable checkout. The full source
   manifest after the write matched the assessment's expected candidate
   bytes. The paired candidate JVM check passed using the same verified JAR
   and probe as the assessment.
3. The coordinator raised `controlled_failure_after_candidate_checks`.
   Recovery verified the candidate preimage, checked and reversed the same
   diff, and compared the restored file directly with the original bytes.
   The restored source digest, HEAD and index matched the baseline.
4. The disposable checkout was removed after rollback verification. The
   original assessment verified again. The rehearsal made zero provider
   requests and carries no adoption, retirement or PR authority.

The result and event log retain the exact diff, both qualification receipts,
the restored preimage and the source identities. The restored file SHA-256
is `94b5fd77fcfa98994ff17f501c13189bb71158a9f0830acadf62f6acdd7bed3b`.
Raw evidence is under ignored `.maintenance/adoption-rollback-proof/`.
The contract test also checks that rollback refuses to overwrite an unexpected
change. This rehearsal covers a caught failure after the write. Recovery after
abrupt coordinator termination and the live approval-to-adoption workflow
remain open.
