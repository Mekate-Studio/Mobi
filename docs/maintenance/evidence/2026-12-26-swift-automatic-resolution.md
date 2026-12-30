# Swift lock generation inside the default rotation

The six-catalog rotation selected the retained synthetic Clocks update from
1.1.1 to `1.1.999999` in a disposable checkout at
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The command supplied the local
Git mirrors and the checksum-verified MapLibre archive. It supplied no
pre-generated lock. Xcode 27.3 generated the candidate lock inside the
assessment. The baseline resolution reproduced the committed lock.

The prepared patch changed the exact Clocks requirement in `Package.swift`
and the Clocks version, revision and origin hash in `Package.resolved`. The
other 15 pins stayed identical. The checkout selected by Xcode matched
commit `4fdd53b735a690f21478ab181c3351fb4f5f1f06`. The generated lock had the
same pins as the earlier Swift rehearsal and a different Xcode origin hash.
A strict resolution in a fresh workspace accepted the exact new lock and
manifest without changing their bytes.

The coordinator was interrupted after Xcode saved the baseline receipt and
started candidate resolution. Resume refused an altered resolver input
before changing the report or ledger. After the input was restored, the
same run reused the baseline receipt and restarted candidate resolution.
The ledger stayed at **21 of 384 requests** and **5,760 bytes of 256 MiB**,
with the original deadline. Verification refused altered resolver output
and passed again after restoration.

The preliminary run hit a nested sandbox error. The successful run used
Xcode's built-in package sandbox, file-only Git, and the retained archive.
The Xcode logs showed no binary download. The packet proves package
resolution and exact patch generation. Paired app builds and official
security evidence retain their separate requirements.

Run `f5bc83526ed9764e3cb6de7491e96879` recorded packet digest
`fefd1eb6dcecd0dc59eabdcdd4e94cb40769c04f99db02abe7316363b505e31d`.
The exact patch digest was
`7b1f75fb341e4fdf9de941638b85d422a7ad08f964bcc774a9e6157b8b9ad05c`.
Raw evidence stays in ignored `.maintenance/swift-automatic-resolution-final/`.
