## Trace scope

Use the exact Android Debug task output declaration and compiler execution
hierarchy for the selected directory. Validate the trace and invocation
identities, successful observed spans, unambiguous producer, and order all
eligible consumers after task completion. Cache hits that only read and
compare state are separate observations. Unrecognized or competing producer
claims keep directory ownership unresolved.

The directory fingerprint is post-build evidence. Keep the invocation-time
gap and exclude these local inputs from Maven lookup. Bind the same retained
trace files by phase so publication recovery can re-derive the input set.
