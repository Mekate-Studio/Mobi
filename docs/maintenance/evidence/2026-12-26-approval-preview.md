# Controlled exact-packet approval preview

The disposable checkout started from
`e9c2a73115854e76ce5221ba56aba06404f6da99` and ran the same
[controlled Maven assessment](2026-12-26-maven-fixture-assessment.md) twice.
Both JVM qualification phases passed in each run, and the same exact patch
was recorded. The selected packet was
`490c893540fba9f0b0bbedadd9ddd77b`. The comparison packet was
`190bfcc1fad91583fb6dce0be3e3b30f`. Each assessment used 12 fixture acquisitions
and zero live provider requests.

| Input | Observed result |
| --- | --- |
| Fresh selected packet and its fixture decision | `dry_run_ready`. The preview rendered the exact one-line dependency diff in `android-app/module.yaml` and a draft PR title and body. Git checked the diff against private copies of the verified preimages. |
| Same original bytes after the review clock passed the evidence freshness limit | Refused with `provider_evidence_stale`. |
| Changed candidate patch with the original packet and decision | Refused because the candidate patch digest changed. |
| The other packet's decision for the selected packet | Refused even though the patch and candidate scope were identical. |
| The controlled packet in maintainer preview mode | Refused because the assessment has no complete adoption recommendation. |

All refusal paths withheld the diff and draft. The restored selected packet
verified again. The checkout's source digest, HEAD and index identity matched
before and after the preview tests. The two decision files were synthetic
preview inputs. They carry no maintainer adoption or publication approval.

The exact diff, draft summary, decisions, packets and refusal logs are retained
under ignored `.maintenance/adoption-preview-proof/`. The preview binds the
review to the packet, source, Git identity, policy, candidate scope and patch.
Live application and PR creation remain open.
