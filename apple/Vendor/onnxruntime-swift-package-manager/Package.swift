// swift-tools-version: 5.9

// Copyright (c) Microsoft Corporation. All rights reserved.
// Licensed under the MIT License.
//
// Council's copy of microsoft/onnxruntime-swift-package-manager at tag 1.24.2
// (commit b7fb7f7dea8a2469e6335d95a61b8f36d0dc83b2). Microsoft removed that
// repository from GitHub in November 2026 and the pod archives on
// download.onnxruntime.ai with it, so neither can be resolved any more. See
// README.md here for where each file came from and how it was checked.
//
// Changes from Microsoft's Package.swift, and nothing else:
// - The pod archive is fetched from a release of this repository instead of
//   download.onnxruntime.ai. It is the same file: the checksum below is
//   Microsoft's own, unchanged, and SwiftPM refuses any archive that doesn't
//   match it.
// - The onnxruntime_extensions product, its binary target and both test
//   targets are left out. Council links only `onnxruntime`, and SwiftPM
//   downloads every binary target a package declares, used or not.

import PackageDescription
import class Foundation.ProcessInfo

let package = Package(
    name: "onnxruntime",
    platforms: [.iOS(.v15),
                .macOS(.v14)],
    products: [
        .library(name: "onnxruntime",
                 type: .static,
                 targets: ["OnnxRuntimeBindings"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "OnnxRuntimeBindings",
                dependencies: ["onnxruntime"],
                path: "objectivec",
                exclude: ["ReadMe.md", "format_objc.sh",
                            "ort_checkpoint.mm",
                            "ort_checkpoint_internal.h",
                            "ort_training_session_internal.h",
                            "ort_training_session.mm",
                            "include/ort_checkpoint.h",
                            "include/ort_training_session.h",
                            "include/onnxruntime_training.h"],
                cxxSettings: [
                    .define("SPM_BUILD"),
                ]),
    ],
    cxxLanguageStandard: .cxx17
)

// As upstream: ORT_POD_LOCAL_PATH, relative to this file, builds against a
// local pod archive instead, without a download.
if let pod_archive_path = ProcessInfo.processInfo.environment["ORT_POD_LOCAL_PATH"] {
    package.targets.append(Target.binaryTarget(name: "onnxruntime", path: pod_archive_path))
} else {
    package.targets.append(
       Target.binaryTarget(name: "onnxruntime",
                           url: "https://github.com/SpencerSmithSite/council/releases/download/onnxruntime-1.24.2/pod-archive-onnxruntime-c-1.24.2.zip",
                           // Microsoft's SHA-256 for
                           // https://download.onnxruntime.ai/pod-archive-onnxruntime-c-1.24.2.zip
                           checksum: "f7100a992d2a8135168c8afd831e6a58b465349101982aa58b3e11d36e600b54")
    )
}
