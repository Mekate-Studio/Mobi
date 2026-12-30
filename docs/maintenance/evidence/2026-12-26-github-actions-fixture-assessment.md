# Controlled GitHub Actions assessment and resume

A disposable checkout from `e9c2a73115854e76ce5221ba56aba06404f6da99`
assessed one `actions/checkout` fixture. The local fixture mapped the
declared `v7` reference to a synthetic baseline commit. The candidate was
its exact child commit `f27b29fa4b7855c6f28821993c68328d9ebcbf76`.
The assessment verified both Git commit objects, their trees and their
individual `action.yml` blobs through sealed local responses.

| Workflow | Reference replacements |
| --- | ---: |
| Dependency Compatibility | 1 |
| Mobile CI | 8 |
| Mobile Release | 7 |
| Nightly Mobile Candidate | 5 |
| Total | **21** |

An independent byte comparison confirmed that the prepared patch replaced
only those 21 references across the four files. The patch digest was
`97f94e493ad99e3df821ac45e3970f0178bd775951750aca4c36de461f285f17`.
Both phases checked the parsed workflow and the fixture action's input
contract, verified the exact workflow bytes and passed Mobi's changed-path
contract. These checks cover local workflow inputs and behavior of the
changed-path script. Hosted execution and official action evidence remain
outside the result.

The rehearsal interrupted the coordinator after the baseline receipt was
saved and the candidate check started. A changed fixture was refused before
the packet or ledger changed. Resume reused the baseline receipt and
restarted only the candidate check. The original ledger held at **4 of 384
requests** and **1,584 bytes of 256 MiB**, with the original deadline and
zero live provider requests. Verification refused a changed patch and
succeeded after the original bytes were restored.

Run `da2d80153679d974c52f4d4923341021` recorded and verified a single packet.
Packet digest `96a5655293e87e6580f1ffb504bf6632e25080eacbd9da627818ce0ea5589806`.
The packet retains an incomplete recommendation for official release and
security evidence. Raw inputs, check logs and the exact unified diff stay in
ignored `.maintenance/github-actions-proof/`.
