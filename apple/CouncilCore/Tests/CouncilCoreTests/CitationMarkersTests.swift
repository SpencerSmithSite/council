import CouncilCore
import Testing

@Test func linksEnDashCitationEndpoints() {
    #expect(CitationMarkers.linked("Sources [1–3]", count: 3)
        == "Sources \\[[1](council-citation://1)–[3](council-citation://3)\\]")
}

@Test func keepsCRLFFencedCitationsPlainAndLinksProse() {
    let input = "~~~\r\ncode [1]\r\n~~~\r\nAnswer [2]"
    let expected = "~~~\ncode [1]\n~~~\nAnswer \\[[2](council-citation://2)\\]"
    #expect(CitationMarkers.linked(input, count: 2) == expected)
}
