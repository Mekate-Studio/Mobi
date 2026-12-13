# Selected Android compiler output directory producers

The retained Kotlin `2.5.0-RC` and `2.5.0` phase captures each selected six
Android Debug compiler output directories. All six matched a single executed
producer with an exact `output-files` declaration, a Kotlin compiler span
under the task execution, and later classpath or friend selections.

| Phase | Selected directories | Observed producers | Directory and consumer-span pairs |
| --- | ---: | ---: | ---: |
| Baseline | 6 | 6 | 26 |
| Candidate | 6 | 6 | 26 |

The producing `compileAndroidDebug` tasks belong to `android-app`, `shared-core`,
`shared-di`, `shared-feature-home`, `shared-feature-nearby-vehicle-map`, and
`shared-ui-home`. Later task cache hits contributed neither a second producer
nor a new publication lead. The replay checked the retained evidence file
digests and used no provider requests.

The directory fingerprints describe post-build bytes. The paired assessment
still records an invocation-time gap and retains its wider provenance and
security requirements.

- Retained packet SHA-256 `903f0f777017ef2cf821afa03b63d163d70b40c7871ad2389a8138c2daaf77c5`.
- Native run `c44fc8dbca5b38d4c55443c286e28fb6`.
