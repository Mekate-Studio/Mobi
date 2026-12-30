# Controlled rollback during candidate JVM qualification

Assessment `9290de6a7668405d53d0b159cf010698` used the same fixture bytes and
the same one-line `android-app/module.yaml` diff as the
[post-write interruption rehearsal](2026-12-26-adoption-crash-recovery.md).
The packet recorded passing paired fixture JVM checks, 12 synthetic requests
and zero live provider requests. Both interruption cases used this packet in
detached disposable checkouts.

1. In run `de64e626a5812392aa7a861a3b52097d`, the supervisor recorded its
   identity before starting the candidate check. The test observed the actual
   `javac` process compiling the fixture consumer and sent SIGKILL to the
   coordinator. It verified that the supervisor, check runner and compiler
   were still in the owned process group, then paused the compiler so the
   recovery could be tested while the check was still outstanding.
2. A fresh `recover-adoption-rollback` invocation verified the supervisor's
   identity, stopped its group and recorded that it was empty before rollback.
   A separate test process remained alive in its own group. Recovery verified
   the full baseline source, HEAD and index, and compared the restored file
   with the original bytes. Its SHA-256 was
   `94b5fd77fcfa98994ff17f501c13189bb71158a9f0830acadf62f6acdd7bed3b`.
3. In run `ceb3a99958125a117a41ddaa68d3dea3`, the test changed the saved
   supervisor receipt's nonce. Recovery exited with status 2 before planning
   a signal or rollback. The owned processes and the separate test process
   remained alive, and the checkout snapshot was identical. After restoring
   the original receipt, recovery stopped the owned group and verified the
   same byte-for-byte rollback.
4. Both recovered runs removed their disposable workspaces after verification.
   Repeating recovery returned byte-identical receipts and left each journal
   and event history unchanged. The assessment checkout was unchanged and its
   packet verified again.

Run `de14f9ea6c6952a45f4ee5cecafb9164` also passed the ordinary paired JVM
checks and verified rollback after the controlled failure. The two interrupted
runs retain only the completed baseline check. The supervisor uses the existing
group identity checks and a 15-second fallback for this fixture if no recovery
process intervenes. Raw receipts, logs and the proof harness stay in ignored
`.maintenance/adoption-mid-jvm-proof/`. The rehearsal authorizes no live adoption
or PR creation.
