import CouncilCore
import Testing

@Test func matchesExactOllamaNamesAndImplicitLatest() {
    let installed = ["qwen3:4b", "qwen3.5:latest", "gemma:latest", "registry:5000/team/gemma:latest"]
    #expect(OllamaBackend.matchingModel("qwen3:4b", in: installed) == "qwen3:4b")
    #expect(OllamaBackend.matchingModel("qwen3", in: installed) == nil)
    #expect(OllamaBackend.matchingModel("qwen", in: installed) == nil)
    #expect(OllamaBackend.matchingModel("gemma:8b", in: installed) == nil)
    #expect(OllamaBackend.matchingModel("gemma", in: installed) == "gemma:latest")
    #expect(OllamaBackend.matchingModel("registry:5000/team/gemma", in: installed) == "registry:5000/team/gemma:latest")
}
