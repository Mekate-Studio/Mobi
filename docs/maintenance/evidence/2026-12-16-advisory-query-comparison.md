# Kotlin advisory query comparison

The offline replay used both advisory receipts from the verified warm Kotlin
2.5.0 assessment. It checked the receipts against their sealed file
digests and used no additional provider requests.

| Recorded coverage | Shared | Baseline only | Candidate only |
| --- | ---: | ---: | ---: |
| OSV queries | 614 | 16 | 16 |
| Advisory IDs returned | 64 | 0 | 0 |

All 64 advisories had identical matching queries in the two receipts. A
control with the candidate phase marked incomplete produced no comparison.
The retained packet's overall security state remains incomplete. The replay
compares recorded advisory observations and carries their original dates.

- Retained packet `731df5a1fe3bbaf28a32cb41da6a238099a800f9a3e568e510f6a8f3dbbe9fc3`.
- Retained native run `aabdfe346098907d84794b307b2a12d5`.
