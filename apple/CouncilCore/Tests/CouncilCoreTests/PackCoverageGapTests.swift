import CouncilCore
import Testing

@Test func coverageFavoursTheCollectionThatAddsMoreMissingText() {
    let catalogue = PackCatalogue(
        packs: [
            ("partial", PackContents(tags: ["baptism": 55], fragments: ["installed", "small"])),
            ("other", PackContents(tags: ["baptism": 45], fragments: ["large"])),
        ],
        fragments: [
            "installed": PackContents(tags: ["baptism": 15]),
            "small": PackContents(tags: ["baptism": 40]),
            "large": PackContents(tags: ["baptism": 45]),
        ]
    )
    let suggestions = catalogue.suggest(question: "What is baptism?", queryTags: ["baptism"],
                                        installedFragments: ["installed"])
    #expect(suggestions.map(\.packID) == ["other"])
}
