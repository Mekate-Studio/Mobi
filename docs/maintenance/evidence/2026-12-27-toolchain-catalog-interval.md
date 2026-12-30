# Controlled Toolchain catalog and interval rehearsal

One disposable checkout based on `e9c2a73115854e76ce5221ba56aba06404f6da99`
rehearsed Toolchain publication and source binding. The baseline uses the
retained official Toolchain 0.14.1 release, Git advertisement and commit
response that [previously bound the adopted archive](2026-12-26-toolchain-0141-publication-binding.md).
The release digest matched the checked-in pin. The catalog entry matched
release ID `451706225`, the publication date and release notes. The Git
advertisement and commit response agreed on `f53674bce744f0b5e9ff235110dcc1d565d2c114`.
The fixture copied the identified retained bodies and kept the adopted
commit as the comparison base. The other versions are synthetic.

| Controlled input | Packet result |
| --- | --- |
| `90.0.0-RC1` in the release catalog | Bound publication and complete interval from 0.14.1 |
| `90.0.0` in Maven and Git tags | Recovered the exact release by tag, then bound its publication and complete interval |
| `90.0.1` with a missing comparison | Interval blocked |
| `90.0.2` with a moved commit target | Interval blocked before requesting the comparison |
| `90.0.3` with conflicting release records | Publication blocked |
| `90.0.4` with a comparison at the 300-file response boundary | Interval blocked as potentially truncated |
| `90.0.5` with a Maven POM and corroborating commit | Source claim recorded. Publication and interval evidence remain missing. |

The coordinator was killed after the first comparison receipt was saved.
`resume-release-assessment` reused all 11 completed acquisitions and kept
the same run ID and deadline. It finished at **17 of 384 requests** and
**8,428,232 of 268,435,456 bytes charged**. The intentionally missing
comparison kept its response reservation in that charge. All Toolchain
provider acquisitions used the fixture. The original official capture dates
remain historical.

Resume refused a changed sealed fixture before altering the report or
ledger. Verification refused missing or changed response bytes, an expired
receipt set, and a changed derived interval even after the report digest
was recomputed. The controls issued zero provider requests. Verification of
the restored packet passed. Its assessment stays incomplete because the
controlled refusal cases are unresolved.

Run `40a62a671df6f7a1b3505960aa938eae` and packet digest
`93d7ecc89ada4e484c6c03e1b2c4a0e3f2799ef55938ee58d0b34742635a8665`
are retained under ignored `.maintenance/toolchain-catalog-proof/` with the
fixture, control outputs and ledgers. This establishes the controlled
publication and interval behavior. Fresh official catalog coverage and full
candidate qualification remain open.
