import CouncilCore
import SwiftUI

/// The theme picker: the light/dark mode on top, on the Mac the translucent
/// window, Quiet's accents while Quiet is chosen, then every theme as a row
/// with a dot of its colours, which shows the whole theme under the pointer.
/// The native counterpart of lib/src/screens/theme_screen.dart, in
/// catalogue order (Quiet, shared/themes.json's palettes, High Contrast).
///
/// Reads the `ThemeStore` from the environment, which `.councilTheme` puts
/// there, so it can be pushed from Settings with no arguments.
struct ThemePickerView: View {
    @Environment(ThemeStore.self) private var store
    @Environment(\.councilPalette) private var palette

    var body: some View {
        @Bindable var store = store

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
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

                // Above the list rather than below it: below twenty rows it
                // would be out of sight.
                if store.isQuiet {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader("Accent colour")
                        AccentPicker()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader("Theme")
                    VStack(spacing: 2) {
                        ForEach(themes) { theme in
                            ThemeRow(theme: theme, selected: store.theme.id == theme.id) {
                                store.themeID = theme.id
                            }
                        }
                    }
                }
            }
            .animation(.smooth(duration: 0.25), value: store.isQuiet)
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Theme")
        .councilScreenBackground(grouped: true)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    /// Quiet in its accent, the palettes, then High Contrast.
    private var themes: [ThemeCore] {
        [ThemeCatalogue.quiet(store.quietAccent)] + ThemeCatalogue.palettes
            + [ThemeCatalogue.highContrast].compactMap { $0 }
    }
}

/// A section's name above it: small, grey, spaced capitals.
private struct SectionHeader: View {
    @Environment(\.councilPalette) private var palette
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(.caption.weight(.medium))
            .tracking(1.6)
            .foregroundStyle(palette.secondaryLabel)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Quiet's accents as large dots, the chosen one ringed, with its name
/// underneath. Each dot shows the accent for the scheme in effect.
private struct AccentPicker: View {
    @Environment(ThemeStore.self) private var store
    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(QuietAccent.allCases) { accent in
                    AccentDot(
                        colour: Color(rgba: palette.brightness == .dark ? accent.dark : accent.light),
                        label: accent.label,
                        selected: store.quietAccent == accent
                    ) {
                        store.chooseQuiet(accent)
                    }
                }
            }
            Text(store.quietAccent.label)
                .font(.subheadline)
                .foregroundStyle(palette.secondaryLabel)
                .padding(.leading, 2)
                .accessibilityHidden(true)
        }
    }
}

private struct AccentDot: View {
    let colour: Color
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(colour)
                // A hairline a shade darker keeps the pale accents from
                // dissolving into a light page.
                .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.75))
                .padding(selected ? 5 : 3)
                .overlay {
                    Circle().strokeBorder(selected ? colour.opacity(0.75) : .clear, lineWidth: 2)
                }
                .frame(width: 52, height: 52)
                .contentShape(.circle)
                .animation(.easeOut(duration: 0.18), value: selected)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One theme as a row: a dot in its page colour holding its accent, and the
/// name. The chosen row is lifted onto a cell. Under the pointer (Mac, iPad)
/// or while pressed, the row shows the theme itself, in the scheme in effect:
/// its page colour, edged with its own divider, and the name in its accent.
private struct ThemeRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: ThemeCore
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let candidate = CouncilPalette(theme.palette(Brightness(colorScheme)))
        Button(action: action) {
            HStack(spacing: 18) {
                ThemeDot(palette: candidate)
                Text(theme.label)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(ThemeRowStyle(candidate: candidate, selected: selected, hovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityLabel(theme.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The row's look: plain on the page, lifted onto a cell when chosen, and the
/// candidate theme's own colours while hovered or pressed.
private struct ThemeRowStyle: ButtonStyle {
    @Environment(\.councilPalette) private var palette
    let candidate: CouncilPalette
    let selected: Bool
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        let preview = hovered || configuration.isPressed
        configuration.label
            .font(.body)
            .foregroundStyle(preview ? candidate.accent : palette.text)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(preview ? candidate.background : selected ? palette.surface : .clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(preview ? candidate.separator : .clear, lineWidth: 1)
            }
            .animation(.easeOut(duration: 0.16), value: preview)
            .animation(.easeOut(duration: 0.16), value: selected)
    }
}

/// A theme as a dot: its page colour, edged with its own divider, and its
/// accent in the middle, so themes with similar pages still tell apart.
private struct ThemeDot: View {
    let palette: CouncilPalette

    var body: some View {
        Circle()
            .fill(palette.background)
            .overlay(Circle().strokeBorder(palette.separator, lineWidth: 1))
            .overlay(Circle().fill(palette.accent).frame(width: 11, height: 11))
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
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
