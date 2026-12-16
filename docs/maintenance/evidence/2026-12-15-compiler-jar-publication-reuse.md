# Reusing primary JAR receipts for archive claims

The warm Kotlin 2.5.0 assessment passed both native phases on merged source
`94d5c3c` and reused 53 publication sidecars. It processed all 210 publications
and verified 259 inputs per phase. The preceding run on the same source and
candidate patch verified 231 per phase and left 28 publications pending.
Both runs reached the shared 384-request ceiling.

The subsequent offline replay matched archive claims from each sealed native
phase using that phase's compiler-library publication receipts. It checked the
referenced bodies against their recorded digests and made zero provider requests.

| Archive claim result | Baseline | Candidate |
| --- | ---: | ---: |
| Claims in the retained capture | 188 | 188 |
| Matched using existing compiler-library receipts | 9 | 9 |
| Of those, matches missing from the warm follow-up results | 5 | 5 |
| Unresolved in the reuse-only replay | 179 | 179 |

Each phase reused four sidecars and five whole-artifact receipts. New archive
acquisition retains its existing bound. Broader provenance and security
comparison remain incomplete.

- Warm packet `731df5a1fe3bbaf28a32cb41da6a238099a800f9a3e568e510f6a8f3dbbe9fc3`.
- Cold packet `45bde5153e1680b766f0aedd56a71b6b3189d0ee99dceb19291a232e465a61f0`.
