# Whole-file publication fallback

The offline replay checked the sealed warm Kotlin assessment, its
publication checkpoint and 204 provider bodies. In each phase it reproduced
167 archives observed among explicit compiler inputs. Of the 160 without a
resolver ownership record, 156 matched published bytes and four remained
unresolved.

Five whole-file publications across the pair had captures above 8 MiB and
missing SHA-256 sidecars. The retained queue attempted the five capped
downloads. The replay used recorded failures to exercise the new queue
behavior. It still attempted the MapLibre AAR needed for its selected
member.

| Cost for the six unresolved publications | Retained | Offline replay |
| --- | ---: | ---: |
| Requests accounted for | 11 | 6 |
| Bytes reserved and charged | 50,352,128 | 8,409,088 |

The replay made zero live requests and preserved the original dates.
All four archive gaps per phase remained open. The skipped downloads
account for 40 MiB of reservations, with no change to the response cap.

- Warm packet `731df5a1fe3bbaf28a32cb41da6a238099a800f9a3e568e510f6a8f3dbbe9fc3`.
- Native run `aabdfe346098907d84794b307b2a12d5`.
