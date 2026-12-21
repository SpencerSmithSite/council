import CouncilShared
import SwiftUI
import WidgetKit

// Words for the day, from the lists Home uses: the catechism question, the
// verse, and a line from the library.

/// The catechism question, its answer a tap away. `toggle` is the widget's
/// "Show answer" / "Hide answer" button (an App Intent in the extension), so
/// the widget turns over in place. Small shows the question, then the
/// answer; medium shows the question, then both with a link to the reader.
public struct CatechismView<Toggle: View>: View {
    let question: CatechismQuestion?
    let shown: Bool
    let small: Bool
    /// Whether the catechism's collection is installed, so the reader can
    /// open at the question.
    let opens: Bool
    let palette: WidgetPalette
    let toggle: Toggle

    public init(question: CatechismQuestion?, shown: Bool, small: Bool, opens: Bool, palette: WidgetPalette,
                @ViewBuilder toggle: () -> Toggle) {
        self.question = question
        self.shown = shown
        self.small = small
        self.opens = opens
        self.palette = palette
        self.toggle = toggle()
    }

    public var body: some View {
        Group {
            if let question {
                if small { smallBody(question) } else { mediumBody(question) }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    WidgetLabel("Catechism", colour: palette.secondary)
                    Text("Turned off on Home")
                        .font(WidgetFonts.display(22))
                        .foregroundStyle(palette.text)
                    Text("Choose a catechism in Council’s settings.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func heading(_ title: String, _ question: CatechismQuestion) -> some View {
        HStack(alignment: .firstTextBaseline) {
            WidgetLabel(title, colour: palette.secondary)
            Spacer(minLength: 6)
            Text(question.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.accent)
                .lineLimit(1)
                .widgetAccentable()
        }
    }

    private func smallBody(_ question: CatechismQuestion) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Catechism", question)
            if shown {
                Text(question.answer)
                    .font(WidgetFonts.reading(13))
                    .foregroundStyle(palette.text)
                    .lineLimit(6)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 6)
            } else {
                Text(question.question)
                    .font(WidgetFonts.display(26))
                    .foregroundStyle(palette.text)
                    .lineLimit(4)
                    .minimumScaleFactor(0.55)
                    .padding(.top, 6)
            }
            Spacer(minLength: 4)
            toggle
        }
    }

    private func mediumBody(_ question: CatechismQuestion) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(question.catechismTitle, question)
            if shown {
                Text(question.question)
                    .font(WidgetFonts.display(22))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 4)
                Text(question.answer)
                    .font(WidgetFonts.reading(13))
                    .foregroundStyle(palette.text)
                    .lineLimit(4)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 4)
                Spacer(minLength: 4)
                HStack {
                    if opens {
                        Link(destination: WidgetLink.reader(sourceID: question.sourceID,
                                                            title: question.catechismTitle,
                                                            unitID: question.unitID).url) {
                            HStack(spacing: 8) {
                                ReferenceRule(palette: palette)
                                Text("Open in the reader")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.accent)
                                    .widgetAccentable()
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    toggle
                }
            } else {
                Text(question.question)
                    .font(WidgetFonts.display(28))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 6)
                Spacer(minLength: 4)
                toggle
            }
        }
    }
}

/// The face of the catechism's button: "Show answer" in a soft capsule, or
/// "Hide answer" as quiet text beside the reader's link.
public struct CatechismToggleLabel: View {
    let shown: Bool
    let palette: WidgetPalette

    public init(shown: Bool, palette: WidgetPalette) {
        self.shown = shown
        self.palette = palette
    }

    public var body: some View {
        if shown {
            Text("Hide answer")
                .font(.system(size: 12))
                .foregroundStyle(palette.secondary)
        } else {
            Text("Show answer")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(palette.control))
                .widgetAccentable()
        }
    }
}

/// Lock Screen · Catechism: the question, and a tap for the answer.
public struct CatechismRectangularView: View {
    let question: CatechismQuestion?

    public init(question: CatechismQuestion?) {
        self.question = question
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let question {
                Text("Catechism · \(question.label)")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text(question.question)
                    .font(WidgetFonts.display(19))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("Tap for the answer")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Catechism").font(.system(size: 13, weight: .semibold))
                Text("Turned off").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The verse of the day over a faint glow of the accent, as on Home.
public struct VerseView: View {
    let verse: DailyVerse?
    let palette: WidgetPalette

    public init(verse: DailyVerse?, palette: WidgetPalette) {
        self.verse = verse
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let verse {
                Text(verse.text)
                    .font(WidgetFonts.displayItalic(18))
                    .foregroundStyle(palette.text)
                    .lineSpacing(-1)
                    .lineLimit(6)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                Reference(text: verse.reference, palette: palette, size: 11)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { VerseGlow(palette: palette) }
    }
}

/// Lock Screen · Verse: the reference, then the verse in the serif, cut to
/// two lines.
public struct VerseRectangularView: View {
    let verse: DailyVerse?

    public init(verse: DailyVerse?) {
        self.verse = verse
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let verse {
                Text(verse.reference)
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text(verse.text)
                    .font(WidgetFonts.displayItalic(16))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Quote of the day: a line from a work in the library, who wrote it, and
/// their tradition in a chip.
public struct QuoteView: View {
    let quote: DailyQuote?
    let palette: WidgetPalette

    public init(quote: DailyQuote?, palette: WidgetPalette) {
        self.quote = quote
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                WidgetLabel("From the library", colour: palette.secondary)
                Spacer(minLength: 8)
                if let tradition = quote?.tradition {
                    Text(tradition)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(palette.separator, lineWidth: 1))
                }
            }
            if let quote {
                HStack(alignment: .top, spacing: 4) {
                    QuotationMark(palette: palette, size: 26)
                        .offset(y: -2)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(quote.text)
                            .font(WidgetFonts.displayItalic(21))
                            .foregroundStyle(palette.text)
                            .lineLimit(3)
                            .minimumScaleFactor(0.6)
                        Reference(text: quote.attribution, palette: palette)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { VerseGlow(palette: palette) }
    }
}
