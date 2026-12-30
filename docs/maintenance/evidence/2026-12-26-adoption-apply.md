# Controlled successful apply rehearsal

Assessment `d458d1749fc8cddab58df360adfe48ab` refreshed the packet for the
successful apply path. It reused the same Maven fixture bytes and the same
one-line `android-app/module.yaml` diff as the
[interrupted JVM rehearsal](2026-12-26-adoption-mid-jvm-recovery.md).
The fixture candidate changes `com.slack.circuit:circuit-foundation` from
`0.34.0` to `0.34.999998`. The assessment used 12 synthetic requests and zero
live provider requests. Its decision covered this rehearsal only.

1. Rehearsal `80408fd58da735d75d4e502f39889dac` created a detached disposable
   checkout, verified its source and Git identities, and passed the baseline
   JVM check. It revalidated the packet and applied the exact reviewed diff.
2. The candidate JVM check passed using the same verified JAR and probe as the
   assessment. The rehearsal revalidated the packet and decision again after
   qualification. The complete candidate source matched its expected snapshot,
   and HEAD and the index matched the baseline.
3. Git generated `applied.diff` from the actual checked-out candidate. An
   independent byte comparison matched the original preview, the recorded
   approved diff and the previous rehearsal diff. All have SHA-256
   `6049f5c7ae0dcaba57540f5c3b0235163c04e600041a244051a5ba05af0213cf`.
   The contract test also checks that a mismatched final diff produces no
   retained `applied.diff`.
4. The command recorded `apply_verified` and removed the disposable checkout.
   The owning checkout's source and Git identities were unchanged, and the
   assessment packet verified again. The retained diff, checks and receipts
   stay in ignored `.maintenance/adoption-apply-proof/`.

This result qualifies the controlled fixture apply path. It carries zero
live adoption or PR authority.
