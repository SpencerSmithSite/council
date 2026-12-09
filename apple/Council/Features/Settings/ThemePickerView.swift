import CouncilCore
import SwiftUI

/// The theme picker: the light/dark mode on top, on the Mac the translucent
/// window, then Quiet with its accents, the palettes, and High Contrast on its
/// own, each theme a card with live previews of its light and dark variants.
/// The native counterpart of lib/src/screens/theme_screen.dart, in catalogue
/// order (shared/themes.json).
///
/// Reads the `ThemeStore` from the environment, which `.councilTheme` puts
/// there, so it can be pushed from Settings with no arguments.
struct ThemePickerView: View {
    @Environment(ThemeStore.self) private var store
    @Environment(\.councilPalette) private var palette

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]

    var body: some View {
        @Bindable var store = store

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Appearance")
                    Picker("Appearance", selection: $store.mode) {
                        ForEach(ThemeMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                #if os(macOS)
                WindowSection()
                #endif

                QuietSection()

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Palettes")
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(ThemeCatalogue.palettes) { theme in
                            card(theme)
                        }
                    }
                }

                if let highContrast = ThemeCatalogue.highContrast {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader("Accessibility")
                        LazyVGrid(columns: columns, spacing: 12) {
                            card(highContrast)
                        }
                        Footnote("The strongest contrast between text and page.")
                    }
                }
            }
            .padding()
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Theme")
        .councilScreenBackground(grouped: true)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private func card(_ theme: ThemeCore) -> some View {
        ThemeCard(
            label: theme.label,
            light: CouncilPalette(theme.palette(.light)),
            dark: CouncilPalette(theme.palette(.dark)),
            selected: store.themeID == theme.id
        ) {
            store.themeID = theme.id
        }
    }
}

/// Quiet, the house theme: its card, wide, with the six accents under the
/// previews. Choosing an accent chooses Quiet too; the accent is remembered
/// while another theme is in use, and shown unselected then.
private struct QuietSection: View {
    @Environment(ThemeStore.self) private var store

    var body: some View {
        let quiet = ThemeCatalogue.quiet(store.quietAccent)
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Quiet")
            VStack(alignment: .leading, spacing: 14) {
                ThemeCard(
                    label: quiet.label,
                    light: CouncilPalette(quiet.palette(.light)),
                    dark: CouncilPalette(quiet.palette(.dark)),
                    selected: store.isQuiet
                ) {
                    store.themeID = ThemeCatalogue.quietThemeID
                }
                .frame(maxWidth: 360)

                AccentPicker()
            }
            Footnote("The house theme. Choose its accent colour.")
        }
    }
}

/// Quiet's accents as a row of colour dots, each a 44-point target, the chosen
/// one ringed. Each dot shows the accent for the scheme in effect.
private struct AccentPicker: View {
    @Environment(ThemeStore.self) private var store
    @Environment(\.councilPalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            ForEach(QuietAccent.allCases) { accent in
                let selected = store.isQuiet && store.quietAccent == accent
                Button {
                    store.chooseQuiet(accent)
                } label: {
                    Circle()
                        .fill(Color(rgba: palette.brightness == .dark ? accent.dark : accent.light))
                        .frame(width: 28, height: 28)
                        .padding(4)
                        .overlay {
                            Circle()
                                .strokeBorder(selected ? palette.text : .clear, lineWidth: 2)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(accent.label)
                .accessibilityLabel(accent.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Accent colour")
    }
}

private struct Footnote: View {
    @Environment(\.councilPalette) private var palette
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(palette.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

private struct SectionHeader: View {
    @Environment(\.councilPalette) private var palette
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.secondaryLabel)
            .padding(.leading, 4)
    }
}

#if os(macOS)
/// The Mac's translucent window: a switch, and while it's on how transparent
/// the page is and which material blurs the desktop behind it. Apple gives the
/// materials no blur radius, so the blur slider has their five stops.
private struct WindowSection: View {
    @Environment(ThemeStore.self) private var store
    @Environment(\.councilPalette) private var palette

    var body: some View {
        @Bindable var store = store

        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Window")
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Translucent window")
                        .foregroundStyle(palette.text)
                    Spacer()
                    Toggle("Translucent window", isOn: translucent)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if store.windowTranslucency == .wholeApp {
                    Divider()
                    SliderRow(label: "Transparency", value: percent) {
                        Slider(value: $store.windowTransparency, in: WindowTranslucencyPreferences.range)
                    }
                    SliderRow(label: "Blur", value: material.label) {
                        Slider(
                            value: materialStop,
                            in: 0...Double(WindowMaterial.allCases.count - 1),
                            step: 1
                        )
                    }
                }
            }
            .padding(12)
            .background(palette.surface, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(palette.separator, lineWidth: 0.5)
            }

            Text("The desktop shows through the window, blurred by macOS. The sidebar and toolbar stay Liquid Glass. Reduce Transparency in System Settings makes the window solid.")
                .font(.footnote)
                .foregroundStyle(palette.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var translucent: Binding<Bool> {
        Binding(
            get: { store.windowTranslucency == .wholeApp },
            set: { store.windowTranslucency = $0 ? .wholeApp : .off }
        )
    }

    private var percent: String {
        store.windowTransparency.formatted(.percent.precision(.fractionLength(0)))
    }

    private var material: WindowMaterial { WindowMaterial(blur: store.windowBlur) }

    /// The blur as the index of its material, so the slider snaps to the five.
    private var materialStop: Binding<Double> {
        Binding(
            get: { Double(material.rawValue) },
            set: { stop in
                if let chosen = WindowMaterial(rawValue: Int(stop.rounded())) {
                    store.windowBlur = chosen.blur
                }
            }
        )
    }
}

/// A slider under its label, with the current value at the right.
private struct SliderRow<Content: View>: View {
    @Environment(\.councilPalette) private var palette
    let label: LocalizedStringKey
    let value: String
    @ViewBuilder let slider: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .foregroundStyle(palette.text)
                Spacer()
                Text(value)
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryLabel)
            }
            slider
                .labelsHidden()
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(value))
        }
    }
}
#endif

/// One theme: its light and dark previews side by side, the name, and a check
/// when chosen. The card itself sits on the *current* theme's surface, so the
/// grid reads as part of the screen while the previews show the candidates.
private struct ThemeCard: View {
    @Environment(\.councilPalette) private var palette
    let label: String
    let light: CouncilPalette
    let dark: CouncilPalette
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ThemeSwatch(palette: light)
                    ThemeSwatch(palette: dark)
                }
                .accessibilityHidden(true)

                HStack(spacing: 6) {
                    Text(label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? palette.accent : palette.secondaryLabel)
                        .imageScale(.large)
                }
            }
            .padding(10)
            .background(palette.surface, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? palette.accent : palette.separator, lineWidth: selected ? 2 : 0.5)
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A miniature screen in one variant: the page, a card on it with a line of
/// body text and a line of secondary text, and the accent as a swatch and a
/// button. The swatch pins its own colour scheme to show each variant whatever
/// the window is in.
private struct ThemeSwatch: View {
    let palette: CouncilPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(palette.text).frame(height: 4)
                    .padding(.trailing, 14)
                Capsule().fill(palette.secondaryLabel).frame(width: 30, height: 4)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: .rect(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5).strokeBorder(palette.separator, lineWidth: 0.5)
            }

            HStack(spacing: 4) {
                Circle().fill(palette.accent).frame(width: 10, height: 10)
                Spacer(minLength: 0)
                Capsule().fill(palette.accent).frame(width: 22, height: 10)
                    .overlay(Capsule().fill(palette.onAccent).frame(width: 10, height: 2))
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .top)
        .background(palette.background, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        }
        .environment(\.colorScheme, palette.brightness.colorScheme)
    }
}

#Preview("Quiet") {
    NavigationStack {
        ThemePickerView()
    }
    .councilTheme(.preview())
}

#Preview("Quiet, sage, dark") {
    NavigationStack {
        ThemePickerView()
    }
    .councilTheme(.preview(accent: .sage, mode: .dark))
}

#Preview("Catppuccin, dark") {
    NavigationStack {
        ThemePickerView()
    }
    .councilTheme(.preview(themeID: "catppuccin", mode: .dark))
}

#if os(macOS)
#Preview("Translucent window") {
    NavigationStack {
        ThemePickerView()
    }
    .councilTheme(.preview(themeID: "catppuccin", mode: .dark, translucency: .wholeApp))
}
#endif

#Preview("Solarized Light, light") {
    NavigationStack {
        ThemePickerView()
    }
    .councilTheme(.preview(themeID: "solarized-light", mode: .light))
}
