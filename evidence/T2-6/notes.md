# T2-6 notes, second round

## Point 1: no adopted compiled bundles

`.mlmodelc` bundles found in a search folder are no longer adopted, whatever
their weights. Only catalog `.mlpackage` files whose size and pinned hash match
are copied from a search folder; otherwise the files are downloaded and this app
compiles them. Voice bins are still taken only when their hash equals the pinned
`voiceBinDigests` value.

Replaced tests (they demanded adoption): `adoptsLocalCompiledBundle` is now
`refusesLocalCompiledBundle`, and `systemUpdateRevalidatesAdoptedBundle` is now
`systemUpdateDoesNotAdoptLocalBundle`. `rejectsCompiledBundleWithDifferentWeights`
is kept.

## Point 2: where the 1.2-1.4 s went

Measured with the bake-off Kokoro folder and the release worker
(`work/audit/prepare_time`: 1447, 1380, 1540, 1332, 1413 ms). A sample of the
process and a no-op preparer run showed the cost is not hashing: FluidAudio's
`KokoroAneV3Assets.pinnedIndex` rewrites `base-index-v3.json` and
`vocoder-v2-index-v3.json` every time a worker loads. The receipt hash then no
longer matched the file, the integrity check failed, and preparation fell
through to the full path: a new disposable worker process plus loading the
compiled bundles (about 1.2 s). With a no-op preparer, later preparations took
32 ms; with the real worker, 1.2-1.4 s.

The receipt now records each file's size, modification time, inode and device.
A later call in the same process checks only that identity (3-7 ms measured),
starts no worker, and hashes nothing. A new launch with an unchanged receipt and
macOS build returns in 45 ms measured; the full hash check then runs in the
background and reports a damaged file. A changed, missing or replaced file, or
another macOS build, takes the full way. The two index files may legitimately be
rewritten by FluidAudio; they are accepted when their JSON still equals the
catalog-generated index, and the recorded identity is updated.

| capability | before | after |
| --- | --- | --- |
| Reading | prepare 1332-1540 ms each; start after unload 2807 ms | prepare 45 ms first launch, 3-7 ms later; start after unload = worker load only (1179 ms) |
| Dictation | preparation failed (noConnection) in the reviewer run | first preparation 9385 ms, second 2 ms, first start 90 ms, second start 89 ms, one clip 67 ms |

## Point 3: the empty-bundle message

An empty compiler output now says
`compiled bundle <path> has no regular files, only missing entries or symbolic links`.
A bundle with some files but no `coremldata.bin`, `model.mil` or
`weights/weight.bin` names the missing file and the bundle path.

## Point 4: Dictation with the real worker

The catalog wants 18 Parakeet files; `work/bakeoff/models/parakeet-ultra` has all
18 with matching sizes and SHA-256 hashes, so nothing was missing. A complete
search folder was made with `cp -c -R` in `work/dictation/source`. The release
worker ran without network on an FLEURS clip and transcribed it correctly.
