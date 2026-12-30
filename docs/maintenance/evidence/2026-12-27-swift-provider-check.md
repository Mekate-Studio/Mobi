# Swift provider check and controlled recovery

## Already-adopted Swift lock

`check-adopted-swift-providers` inspected the committed Xcode lock at
`e9c2a73115854e76ce5221ba56aba06404f6da99`. It matched all 16 pinned
commit and tree identities returned by GitHub against the retained mirrors.
It also recorded the package manifest digests and checked the retained
MapLibre archive against its pinned Swift manifest checksum.

A fresh OSV batch returned one result per pinned commit and no advisory
IDs for those queries. The check used 17 HTTPS requests and retained the
original responses. Offline verification accepted packet digest
`873c8c00ba7f4c185845d96093930a857900e2747f8de5f24a0ebaab6aa7fc70`
and refused the same receipts with the verification clock advanced by 25
hours. The freshness control left the packet and ledger bytes intact. This
is coverage for the adopted Swift pins at the time of collection.

Provider contracts are documented by the [GitHub Git commit API](https://docs.github.com/en/rest/git/commits#get-a-commit)
and the [OSV commit batch API](https://google.github.io/osv.dev/post-v1-querybatch/).

## Controlled Clocks recovery

Run `c69b70ae6eb05e3672f1b03038329bbb` replayed the same Clocks patch and
generated Xcode lock. A simulated HTTP 503 on the candidate OSV batch
paused the run before native qualification. The original ledger held 41
successful receipts and one charged failure. Resume reused those receipts,
retried only the failed request, and kept the original deadline and
binding. The successful retry matched the failure's URL and request digest.

A second interruption at candidate startup reused the passing native
baseline and made no additional provider requests. Both phases passed
Android and iOS tests and debug builds. The completed app qualification
and cleanup are recorded in verified packet digest
`7c1e0a5a762ae9422da94d1aa4695899273f36e8c281f9f042416cd3e5152cc6`.
Its ledger ended at 43 of 384 requests. Live security coverage for the
synthetic candidate remains outside the rehearsal.

## Swift verification from the selected Xcode checkouts

Run `024f8e4a2df3720f1575605ead0f3bb8` captured the actual Swift revisions,
trees, and package manifest digests after both Xcode tests and the debug
build. The adopted baseline witness matched all 16 retained official
source responses. The normal assessment query builder derived the same
16 Swift commits as the adopted OSV receipt. That replay made no new
provider requests.

The simulated candidate OSV failure occurred after both Android and iOS
phases had passed their tests and debug builds. The paused packet kept
the native result and original ledger at 42 requests. Resume refused an
edited candidate checkout witness before changing the packet or ledger.
Restoring the exact bytes let it reuse both native phases and retry just
the failed request. The verified final packet stayed within the original
deadline at 43 of 384 requests, with source and advisory coverage for
16 of 16 pins in each phase. Its digest is
`559700725f3750f754f8ba9efc170032737f38c99f5dd91977f816062986a0b5`.
Live provider evidence remains scoped to the adopted lock.
