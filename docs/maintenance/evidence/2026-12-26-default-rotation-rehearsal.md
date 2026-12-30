# Controlled default assessment rotation

The default rotation collected six release and tag catalogs using the declared
inventory in a disposable checkout at `e9c2a73115854e76ce5221ba56aba06404f6da99`.
A sealed fixture supplied synthetic release metadata, tag advertisements,
publication responses and advisory responses. All six catalogs returned
`collected` with no catalog gaps. The live provider request count was zero.

| Rotation order | Declared baseline | Outcome |
| --- | --- | --- |
| Clocks | 1.1.1 | Synthetic 99.900.1 was below the minimum release age |
| Concurrency Extras | 1.4.3 | Synthetic 99.900.1 was below the minimum release age |
| Toolchain | 0.14.1 | Fixture supplied the baseline only |
| Kotlin and Swift exporter | 2.5.0 | Synthetic 99.900.1-RC was below the minimum release age |
| Metro | 1.5.0 | Synthetic 1.900.3 was too young. The run selected 1.900.2 and deferred eligible 1.900.1 |
| TCA | 1.26.2 | Eligible synthetic 99.900.1 was deferred after Metro took the one qualification slot |

The fixture restored its cursor after TCA. After selecting Metro, it saved
Metro as its next cursor in fixture-specific history. The normal rotation
history was untouched.

The normal Metro patch preparation produced exact compiler and runtime edits
across five module manifests. Both checks compiled and ran the JVM consumer
against the SHA-256-verified synthetic runtime JAR for their phase. This
qualifies the controlled leaf consumer. App-wide builds and live publication
and advisory evidence are outside this result. The security stage and the
operational prerequisite remain incomplete.

The rehearsal sent SIGKILL to the disposable coordinator after the paired JVM
result was saved and before the assessment packet was finalized. Status showed
`qualification_started`. A resume with changed fixture bytes was refused
before modifying either the packet or the provider ledger. Restoring those
bytes let resume recover the same completed attempt and finalize the same run.
The request ledger stayed at **31 of 384 requests** and **8,103 bytes of
256 MiB**, with the original deadline. The final packet passed verification
and a further resume was refused.

The ignored run directory contains the sealed fixture, patch, provider
ledger, JVM receipts and report for `ea2698f76b0fcb4361fa261dc2208464`.
Packet digest `b2807724efd11d4cb4bad8374447a35296694456556a0a314e7d98ab0efc0099`.
