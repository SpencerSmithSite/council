// Mirrors test/local_model_remote_catalogue_test.dart.

import Foundation
import Testing
@testable import CouncilCore

/// The published model list (models/catalogue.json, served from the site as
/// council/models.json) and how the app reads it.
///
/// Only the pure parts: the active list is process-wide, and these run in
/// parallel with suites that read it.
@Suite struct LocalModelRemoteCatalogueTests {
    let today = AppVersion([2026, 12, 10])

    func shipped() throws -> [String: Any] {
        let data = try Data(contentsOf: Repo.root.appending(path: "models/catalogue.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// A copy of the shipped list with `edit` applied to the first model's MLX
    /// build (or, with `toModel`, the model itself).
    func withFirst(_ edit: (inout [String: Any]) -> Void, toModel: Bool = false) throws -> [String: Any] {
        var c = try shipped()
        var models = try #require(c["models"] as? [[String: Any]])
        if toModel {
            edit(&models[0])
        } else {
            var builds = try #require(models[0]["builds"] as? [String: Any])
            var mlx = try #require(builds["mlx"] as? [String: Any])
            edit(&mlx)
            builds["mlx"] = mlx
            models[0]["builds"] = builds
        }
        c["models"] = models
        return c
    }

    @Test func thePublishedListKeepsFaithWithTheBuiltInOne() throws {
        // The site serves models/catalogue.json from main. Every built-in
        // model must either be in it exactly as the app has it, or be named in
        // some published model's `replaces`.
        let parsed = try #require(LocalModelCatalogue.parse(try shipped(), appVersion: today))
        let replaced = Set(parsed.flatMap(\.replaces))
        for model in LocalModel.builtIn {
            if let published = parsed.first(where: { $0.id == model.id }) {
                #expect(published == model, "\(model.id) differs from the built-in entry")
            } else {
                #expect(replaced.contains(model.id), "\(model.id) dropped unreplaced")
            }
        }
    }

    @Test func aListForALaterAppIsIgnored() throws {
        var c = try shipped()
        c["schema"] = LocalModelCatalogue.supportedSchema + 1
        #expect(LocalModelCatalogue.parse(c, appVersion: today) == nil)
    }

    @Test func aListWithNothingForAPhoneIsRefused() throws {
        var c = try shipped()
        var models = try #require(c["models"] as? [[String: Any]])
        for i in models.indices {
            var builds = try #require(models[i]["builds"] as? [String: Any])
            var mlx = try #require(builds["mlx"] as? [String: Any])
            mlx["minPhoneRAMMB"] = NSNull()
            builds["mlx"] = mlx
            models[i]["builds"] = builds
        }
        c["models"] = models
        #expect(LocalModelCatalogue.parse(c, appVersion: today) == nil)
    }

    @Test func onlyTheWrongEntryIsLost() throws {
        let edits: [(inout [String: Any]) -> Void] = [
            { $0["revision"] = "main" },
            { $0["repository"] = "https://evil.example/x" },
            { mlx in
                var files = mlx["files"] as! [[String: Any]]
                files[0]["sha256"] = "abc"
                mlx["files"] = files
            },
            { mlx in
                var files = mlx["files"] as! [[String: Any]]
                files[0]["path"] = "../escape.json"
                mlx["files"] = files
            },
            { mlx in
                var files = mlx["files"] as! [[String: Any]]
                files.removeAll { $0["path"] as? String == "config.json" }
                mlx["files"] = files
            },
            { $0["ramMB"] = true },
        ]
        let whole = try #require(LocalModelCatalogue.parse(try shipped(), appVersion: today)).count
        for edit in edits {
            let parsed = try #require(LocalModelCatalogue.parse(try withFirst(edit), appVersion: today))
            #expect(!parsed.map(\.id).contains("qwen3-0.6b"))
            #expect(parsed.count == whole - 1)
        }
        let noMLX = try withFirst({ $0["builds"] = ["litertlm": ["repository": "x/y"]] }, toModel: true)
        #expect(LocalModelCatalogue.parse(noMLX, appVersion: today)?.map(\.id).contains("qwen3-0.6b") == false)
    }

    @Test func aModelThisBuildIsTooOldForIsHeldBack() throws {
        let c = try withFirst { $0["minAppVersion"] = "2027.1.1" }
        #expect(LocalModelCatalogue.parse(c, appVersion: today)?.map(\.id).contains("qwen3-0.6b") == false)
        #expect(LocalModelCatalogue.parse(c, appVersion: AppVersion([2027, 1, 1]))?.map(\.id)
            .contains("qwen3-0.6b") == true)
    }

    @Test func aNewModelCarriesWhatItReplaces() throws {
        let c = try withFirst({ m in
            m["id"] = "qwen3-0.6b-next"
            m["replaces"] = ["qwen3-0.6b"]
        }, toModel: true)
        let parsed = try #require(LocalModelCatalogue.parse(c, appVersion: today))
        #expect(parsed.first?.id == "qwen3-0.6b-next")
        #expect(parsed.first?.replaces == ["qwen3-0.6b"])
    }

    @Test func aDroppedModelStaysKnownWhileItMayBeOnDisk() throws {
        let previous = try shipped()
        let next = try withFirst({ $0["id"] = "renamed" }, toModel: true)
        let retired = LocalModelCatalogue.retiredAfter(stored: ["catalogue": previous], next: next,
                                                       appVersion: today)
        #expect(retired.compactMap { $0["id"] as? String } == ["qwen3-0.6b"])
        #expect(LocalModelCatalogue.model(retired[0], appVersion: nil)?.id == "qwen3-0.6b")

        let again = LocalModelCatalogue.retiredAfter(stored: ["catalogue": next, "retired": retired], next: next,
                                                     appVersion: today)
        #expect(again.compactMap { $0["id"] as? String } == ["qwen3-0.6b"])
    }

    /// Still listed under the same id, but this build can no longer read the
    /// entry, so without its old one the weights on disk would be orphaned.
    @Test func aModelRewrittenForALaterAppStaysKnownToo() throws {
        let next = try withFirst { $0["minAppVersion"] = "2027.1.1" }
        let retired = LocalModelCatalogue.retiredAfter(stored: ["catalogue": try shipped()], next: next,
                                                       appVersion: today)
        #expect(retired.compactMap { $0["id"] as? String } == ["qwen3-0.6b"])
    }

    @Test func aReplacedModelStaysKnownAndLinksToTheNewest() throws {
        var c = try shipped()
        var models = try #require(c["models"] as? [[String: Any]])
        for (id, replaces) in [("second", "qwen3-0.6b"), ("third", "second")] {
            var copy = models[0]
            copy["id"] = id
            copy["replaces"] = [replaces]
            models.append(copy)
        }
        c["models"] = models
        let active = try #require(LocalModelCatalogue.parse(c, appVersion: today))
        let superseded = LocalModelCatalogue.supersededIn(c, appVersion: today)
        #expect(!active.map(\.id).contains("second"))
        // Beside whatever the shipped list itself has replaced.
        #expect(Set(superseded.map(\.id)).isSuperset(of: ["qwen3-0.6b", "second"]))
        #expect(!superseded.map(\.id).contains("third"))
        // Two generations behind goes straight to the newest.
        #expect(LocalModelUpgrade.successor(of: "qwen3-0.6b", in: active + superseded)?.id == "third")
    }

    @Test func pathsStayInsideTheModelFolder() {
        #expect(LocalModelCatalogue.isSafePath("config.json"))
        #expect(LocalModelCatalogue.isSafePath("sub/model.safetensors"))
        for bad in ["../x", "/etc/passwd", "a/../b", "a//b", "", "a b"] {
            #expect(!LocalModelCatalogue.isSafePath(bad), "\(bad)")
        }
    }

    /// The id names the model's folder, which is replaced and deleted whole.
    @Test func anIdThatIsNotAPlainNameIsNotAModel() throws {
        for bad in ["..", ".", "../..", "a/b", "/tmp", ".hidden", "a..", "a b", ""] {
            let c = try withFirst({ $0["id"] = bad }, toModel: true)
            let ids = try #require(LocalModelCatalogue.parse(c, appVersion: today)).map(\.id)
            #expect(!ids.contains(bad), "\(bad)")
        }
        #expect(LocalModelCatalogue.isPlainName("qwen3.5-0.8b_v2"))
    }

    // MARK: - Successors

    func model(_ id: String, replaces: [String] = []) -> LocalModel {
        LocalModel(id: id, name: id, repository: "mlx-community/\(id)", revision: String(repeating: "a", count: 40),
                   files: [], ramMB: 1, minDeviceRAMMB: 1, minPhoneRAMMB: 1, maxTokens: 1, contextBudgetChars: 1,
                   thinksByDefault: false, note: "", replaces: replaces)
    }

    @Test func aModelNothingReplacesHasNoSuccessor() {
        #expect(LocalModelUpgrade.successor(of: "a", in: [model("a"), model("b")]) == nil)
    }

    @Test func theSuccessorSkipsGenerationsAReaderMissed() {
        let list = [model("b", replaces: ["a"]), model("c", replaces: ["b"])]
        #expect(LocalModelUpgrade.successor(of: "a", in: list)?.id == "c")
        #expect(LocalModelUpgrade.successor(of: "b", in: list)?.id == "c")
    }

    @Test func aModelNoLongerPublishedIsPassedThroughAndNeverChosen() {
        let retired = [model("b", replaces: ["a"])]
        #expect(LocalModelUpgrade.successor(of: "a", in: [model("c", replaces: ["b"])], retired: retired)?.id == "c")
        #expect(LocalModelUpgrade.successor(of: "a", in: [model("z")], retired: retired) == nil)
    }

    @Test func aCircleInTheListEnds() {
        let list = [model("b", replaces: ["a"]), model("a", replaces: ["b"])]
        #expect(LocalModelUpgrade.successor(of: "a", in: list)?.id == "b")
    }
}
