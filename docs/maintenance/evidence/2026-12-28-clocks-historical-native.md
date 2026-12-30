# Historical Clocks 1.0.6 to 1.1.1 paired qualification

The default six-catalog rotation assessed the historical Clocks update in a
disposable checkout of `e9c2a73115854e76ce5221ba56aba06404f6da99`. The two
working-tree preimages came from Mobi commit `8da37587f6e17bec7f9884ea14932117792351c6`.
The generated patch reproduced the adopted bytes from
`a77f3524245416b527f8b0d3dda39d084e1fcb48` for exactly two files.

- `ios-app/Dependencies/Package.swift`
- `ios-app/module.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`

The packet bound the official releases, exact tags and source trees, 10-commit
interval and 16 changed upstream paths to the original locks and selected
manifest profiles. Xcode 27.3 resolved both locks using the retained mirrors.
The checkout receipts confirmed all 16 revisions in each phase. Fifteen pins
stayed the same. [Historical Clocks upstream evidence](2026-12-27-clocks-default-historical-interval.md)

| Phase | Clocks revision | Android tests and debug build | iOS simulator tests and debug build |
| --- | --- | --- | --- |
| 1.0.6 baseline | `cc46202b53476d64e824e0b6612da09d84ffde8e` | Passed | Passed |
| 1.1.1 candidate | `82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204` | Passed | Passed |

The coordinator stopped after the baseline receipt was recorded and before
candidate checks started. Resume rejected an altered resolver input. With
the original input restored, the second native attempt reused the sealed
baseline receipt and ran only the candidate phase. The run ID, deadline
and provider ledger stayed the same. The ledger charged **32 of 384 requests**
and **117,358 of 268,435,456 bytes**. It contains 14 official historical
Clocks receipts and 18 controlled catalog receipts.

The offline verifier rejected a resealed patch with different lock bytes and
accepted the restored packet. Cleanup completed, and the owning checkout's
diff matched its starting state. Historical qualification passed. Current
advisory reassessment and adoption authorization remain outside this packet.

Run `904db1e348ba1db87aca602ac79bf21e` sealed packet
`0df6164b78e8fe8cfdd4bb7e48ed9d8c1d5b193b107bb7ed2d860ba2149a193b`
and patch
`cb689a7c1892402928544d8d330a1ede87eafc66ad7086724e5965fd2d680e4f`.
