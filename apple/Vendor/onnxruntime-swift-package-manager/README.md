# ONNX Runtime for Swift Package Manager (Council's copy)

CouncilCore runs the search model (`assets/model/model_quantized.onnx`) with
ONNX Runtime, through Microsoft's Swift package
`microsoft/onnxruntime-swift-package-manager`. In November 2026 Microsoft
removed that repository from GitHub, together with `microsoft/onnxruntime`, and
`download.onnxruntime.ai` stopped serving the pod archives the package
downloads. Microsoft has published no replacement. Every fresh clone and CI
run then failed to resolve CouncilCore's packages.

This folder is the package as it was at tag `1.24.2`, the version
`apple/CouncilCore/Package.resolved` pinned. CouncilCore now depends on it by
path.

## Where the files came from

Both came from the Swift package cache of a Mac that had resolved the original
package before it was removed (`~/Library/Caches/org.swift.swiftpm`).

- **Source.** `LICENSE` and `objectivec/` are exported unchanged from the
  cached clone at commit `b7fb7f7dea8a2469e6335d95a61b8f36d0dc83b2` (tag
  `1.24.2`, "Update ORT to 1.24.2 (#43)"), the commit `Package.resolved` named.
  `git fsck` passed on the clone, so the content matches that commit hash.
  Left out: `objectivec/test/` and `objectivec/docs/` (upstream excluded
  them from the build too), `extensions/`, `swift/` (tests), and the
  repository's Microsoft housekeeping files.
- **Binary.** `pod-archive-onnxruntime-c-1.24.2.zip` (the prebuilt
  `onnxruntime.xcframework` for macOS, iOS and the iOS simulator, with ONNX
  Runtime's MIT `LICENSE`) is attached to this repository's release
  [`onnxruntime-1.24.2`](https://github.com/SpencerSmithSite/council/releases/tag/onnxruntime-1.24.2).
  Its SHA-256 is
  `f7100a992d2a8135168c8afd831e6a58b465349101982aa58b3e11d36e600b54`,
  the checksum in Microsoft's own `Package.swift` at `b7fb7f7`. SwiftPM checks
  it on every download, so a different file can't be substituted.

`Package.swift` is Microsoft's, with the changes listed at its top.

## Updating ONNX Runtime

There is no upstream to update from. If Microsoft publishes a new official
source, depend on that instead and delete this folder. Until then, a new
version means building the pod archive from ONNX Runtime's source
(`tools/ci_build/github/apple/build_and_assemble_apple_pods.py`, as the
comment in upstream's `Package.swift` described), attaching it to a new
release here, and updating the URL and checksum. `ORT_POD_LOCAL_PATH` builds
against a local archive while trying one out.

## Licence

MIT, Copyright (c) Microsoft Corporation: see `LICENSE`. Not affiliated with
or endorsed by Microsoft.
