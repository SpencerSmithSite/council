# Council for Apple platforms — native SwiftUI plan

Started 2026-11-02. The Flutter app keeps Android, Windows and Linux. This
folder becomes the iPhone, iPad and Mac app, written in SwiftUI so that Liquid
Glass is the real system material rather than the `GlassSurface` approximation
described in PLAN.md Phase 23. Flutter draws every pixel itself and can't get
closer than that approximation, so the Apple app moves to SwiftUI. The rest of
the app stays shared.

**Status, 2026-12-12:** shipped. 2026.12.9 (9) went out on 2026-12-10 as the
native app everywhere Apple: a notarised DMG for the Mac and TestFlight for
iPhone and iPad, approved by Apple on 2026-12-11. The Flutter `ios/` and
`macos/` folders are gone (PR #148). Left: the App Store submission (Phase 9),
the real-device migration check on iPhone and iPad (Phase 7), and the few open
items in Phases 3 and 4. New features follow the parity rule at the end.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Platforms | iPhone, iPad and Mac together, one multiplatform SwiftUI target | One codebase; the Mac is not a later port |
| Minimum OS | iOS, iPadOS and macOS 26 | Liquid Glass and Foundation Models both start there; no fallback look to maintain |
| When it replaces Flutter | At full feature parity, TestFlight until then | Existing users must not lose features or data on update. Done with 2026.12.9 |
| Mac distribution | Developer ID DMG, now notarised, with an in-app updater | Unchanged channel; no sandbox or App Review |
| Shared logic | Rewritten in Swift, held to the Flutter app by golden tests | No third language in the build; drift is caught in CI |
| Downloaded local model | MLX (`mlx-swift`) with MLX builds of Qwen3 0.6B / 1.7B, now listed in `models/catalogue.json` (Qwen 3.5 4B where memory allows) | Apple's own Metal framework, fastest on Apple silicon |
| Themes | The whole catalogue, every theme the Flutter app offers | Readers keep the theme they chose |
| Reader | Continuous scroll, Books-style reading controls | Keeps jump-to-search-hit simple |
| Bundle ID | `site.spencersmith.council`, the same as today | Ships as an update to the existing "Council" listing and keeps the data container |

Not in scope: pre-26 support; any shared Rust/C core; changes to the Flutter
app beyond the small shared-fixture work below and removing `ios/` and `macos/`
once this ships.

## Repo layout

```
apple/
  Council.xcodeproj
  Council/            app target: iOS, iPadOS, macOS
    App/              scenes, navigation, commands (Mac menus)
    Features/         Read, Browse, Search, Chat, Notes, Bookmarks, Settings, Onboarding
    DesignSystem/     theme palettes, reading typography, glass usage rules
  CouncilCore/        local Swift package: no UI, fully unit-tested
    Corpus/           SQLite access, FTS5, corpus version stamp
    Packs/            catalogue, manifest, download, checksum, merge
    Search/           WordPiece tokenizer, query encoder, vector index,
                      entity recogniser, hybrid ranker
    Inference/        backends: Foundation Models, MLX, Ollama, cloud
    UserData/         highlights, notes, conversations, bookmarks, shelf
    Updates/          release manifest, Mac installer
    Migration/        one-time import of the Flutter app's data
shared/
  golden/search/      search fixtures both apps are tested against
  golden/packs/       pack-format fixtures both apps are tested against
  themes.json         theme palettes, read by both apps
```

## Technical choices

- **UI:** SwiftUI with `@Observable` models and Swift concurrency. Use the
  standard building blocks everywhere (`TabView` with `.sidebarAdaptable`,
  `NavigationSplitView`, `.toolbar`, `.searchable`, `.sheet`, `Menu`), and add
  custom `.glassEffect()` only where no standard component fits. Never put
  glass behind body text.
- **SQLite:** GRDB.swift on the system SQLite, which already includes FTS5 on
  Apple platforms. The same files are read as today: the seed corpus,
  `theology.db`, the `packs/` workspace and `council_user.db`.
- **Query encoder:** ONNX Runtime's Swift package running the *same*
  `model_quantized.onnx` (all-MiniLM-L6-v2, 384 dims) used by the Flutter app
  and `tools/build_embeddings.py`. Same file, same vectors. A Core ML conversion
  might be more "native", but it risks small numeric differences against an
  index built with ONNX, so it isn't worth it.
- **Local model:** `mlx-swift` / MLXLLM. Models come from `mlx-community`
  4-bit Qwen3 builds, with a memory check equivalent to `device_memory.dart`
  before offering the 1.7B model.
- **Foundation Models:** called directly, replacing the `FoundationModelsBridge`
  method channel.
- **Chat Markdown:** a block-level SwiftUI Markdown renderer, chosen in
  Phase 5. `AttributedString(markdown:)` only handles inline formatting.
- **Secrets:** Keychain via Security.framework.

## Themes with real glass

Liquid Glass picks up colour from whatever is underneath it, so it stays
authentic on a custom palette. Each catalogue theme supplies a background,
surface, text and accent colour. Glass bars float over those backgrounds and
pick up their colour; the accent is applied with `.tint()`. The "System"
choice uses Apple's semantic colours and is the default.

To keep one source of truth, move the palettes out of
`lib/src/theme/themes.dart` into `shared/themes.json`, read by both apps. If
changing the Flutter side isn't wanted, generate a Swift file from
`themes.dart` instead, with a test that checks the theme ids match.

**Translucent window (Mac, added after parity, 2026-12-08).** The Mac
counterpart of the Flutter app's Windows/Linux transparency setting, with its
keys: `window_translucency_scope` (`off` / `wholeApp`; Flutter's `sidebar`
reads as off, the Mac sidebar being system glass already),
`window_transparency` (0–1, 0.3) and `window_blur` (0–1, 2/3), in
`WindowTranslucencyPreferences` (CouncilCore, tested). `.councilTheme` makes
the window `.containerBackground(material, for: .window)` and each screen's
`councilScreenBackground` paints the page at 1 − transparency (the scene root
stops painting, so the two layers don't add up; List/Form backgrounds are
hidden). Blur snaps to the five SwiftUI materials, since Apple gives them no
radius. Off is pixel-identical to before. iOS and iPadOS don't offer it.
Screenshots need a region capture (`screencapture -R`): a window capture
(`-l`) leaves out what is behind the window.

## Phases

### Phase 0 — Groundwork (done 2026-11-02)
- [x] `apple/Council.xcodeproj`, generated by XcodeGen from `apple/project.yml`
      (multiplatform app, deployment target 26, the existing bundle ID and team
      Y2Q5JVG8X5), the `CouncilCore` local package, and a bare SwiftUI tab
      shell. See `apple/README.md`.
- [x] Search golden fixtures: `shared/golden/search/search.json`, 37 queries
      against the bundled core corpus, recording every stage (token ids, query
      vector, vector top-N, entities, FTS match, tags, the Read tab's search,
      and the chat retrieval's lexical, semantic, fused and final lists).
      `tools/search_goldens.sh` verifies them on macOS (`--update`
      regenerates), because the sandboxed macOS test build can't read or write
      the repo directly. `test/search_golden_test.dart` checks the
      native-free stages in the normal CI run. The fixture README lists what
      will be awkward to mirror in Swift: score ties, accumulation order, and
      SQL with no tie-breaking `ORDER BY`.
- [x] Pack golden fixtures: `shared/golden/packs/`, built by
      `tools/build_pack_goldens.py` on top of `build_packs.py`. They cover the
      install, overlap, reinstall, uninstall and replace lifecycle plus four
      refusals (wrong idSpace, wrong embedding model, checksum mismatch,
      reshaped table). `test/pack_golden_test.dart` runs them through the real
      `PackService`.
- [x] CI: `.github/workflows/apple.yml` checks that the project matches
      `project.yml`, runs the `CouncilCore` tests on macOS, and builds for the
      iOS Simulator. The Swift side of the golden tests arrives with Phase 1.

### Phase 1 — CouncilCore: corpus, packs, search (done 2026-11-03)
- [x] Corpus install and open (`Corpus/`): the bundled `theology.db.gz` is
      installed into the given directory with the `theology.corpus-version`
      stamp and reinstalled when the stamp is stale. It opens as a GRDB
      `DatabasePool` in WAL mode with foreign keys off (as sqflite has them),
      so searches never wait behind a pack merge. WAL persists, so a corpus
      inherited from the Flutter install becomes three files. The two apps
      never share the file.
- [x] Packs (`Packs/`): manifest and catalogue, the idSpace and
      embedding-model checks, download through an injectable `PackFetcher`,
      SHA-256 checks, gunzip, then a positional merge with branches first,
      reference-counted uninstall, and atomic replacement of stale fragments.
      All six scenarios in `shared/golden/packs` match.
- [x] Search building blocks (`Search/`): WordPiece tokenizer, vector index
      (scores bit-identical to Flutter's), entity recogniser, `HybridRanker`,
      `QueryShaping`. They reproduce Dart's UTF-16 string semantics where Swift
      would otherwise compare by Unicode canonical equivalence.
- [x] Query encoder: the same `.onnx` file on ONNX Runtime 1.24.2, with
      `MatMulIntegerToFloatFusion` turned off. That leaves 35 of 37 queries
      within 1e-7 of Flutter's ORT 1.15.1; `ent-catholic` and `edge-long` are
      recorded as known issues, with cosine similarity ≥ 0.99997. ORT is pinned
      by a test, because the numbers move between versions.
- [x] Retrieval (`Retrieval` actor, `SemanticSearch` actor): the Read tab's
      search and `searchForRAG` with every stage. If the model fails to load,
      search continues lexical-only. `contentDidChange()` is meant to be
      passed as PackService's `onContentChanged`.
- [x] Gate: every golden stage matches on all 37 queries (`read` and every
      `rag` sub-stage) when ranking from the recorded query vectors. A smoke
      test with the real encoder returns the same final ids on the 6 queries
      it runs. Result: `swift test` passes 139 tests (2 known issues), and the
      app builds for iOS Simulator and macOS.

### Phase 2 — App shell and design system (done 2026-11-03)
- [x] Top-level navigation with the same sections as the Flutter app: a tab
      bar on iPhone that becomes a sidebar on iPad and Mac
      (`.sidebarAdaptable`), and the tab bar shrinking on scroll.
      The Phase 0 shell follows `lib/main.dart`: Ask, Read and Browse as
      primary tabs, a Library section (Notes, Bookmarks, Chat History),
      a search-role tab, and Settings behind a gear (a `Settings` scene on
      the Mac). Decided: in compact width a single Library tab lists Notes,
      Bookmarks and Chat History (the compact tab bar otherwise flattens the
      section and pushes them into a "More" tab); the sidebar and the
      regular-width iPad tab bar show the section natively. See `RootView`.
- [x] App shell wired to CouncilCore: `AppModel` installs the corpus in
      Application Support (Flutter's directory on iOS), loads semantic search
      behind it, and owns `Retrieval` and `PackService`. The search tab shows
      real results. The build refuses to run without the embedding model.
- [x] Theme system. `shared/themes.json` is the one source for all 24 themes.
      `tools/generate_themes.py` writes both `lib/src/theme/themes.g.dart` and
      `CouncilCore/Themes/ThemeCatalogue.g.swift`, and CI runs `--check` on
      both. Flutter's palette derivation is ported to Swift and matches
      `shared/golden/themes/derived.json` exactly (48 theme variants plus
      Apple light and dark). `ThemeStore` persists the Flutter keys
      `theme_id` and `theme_mode`. `ThemePickerView` has live previews.
      Default uses SwiftUI system colours; custom palettes tint the content
      and the accent, and leave the bars as system glass.
      **Rules for every later screen:** put `.councilScreenBackground()` on
      each screen root inside a navigation stack (stacks paint over anything
      set outside them), put `.councilListRow()` on list and form rows, and
      take text colours from `@Environment(\.councilPalette)` (`text`,
      `secondaryLabel`). Never use `.tertiary`, which ignores the theme and
      is illegible on dark palettes.
- [x] Check the system accessibility settings in every theme. On the iPhone
      17 simulator in Default and Gruvbox dark: Dynamic Type at the largest
      accessibility size (rows wrap correctly) and Increase Contrast (the
      glass gets more defined). Done 2026-11-13, on the iPhone 17 simulator
      with Reduce Transparency and Reduce Motion on (set in its Settings app,
      off again afterwards): Ask, the Read shelf, Search with a hit, the
      reader on a prose work with the find marks, a highlight and a note,
      Browse, Notes and Settings, in all 24 catalogue themes, light and dark
      each. Reduce Transparency turns the tab bar, toolbars and the composer
      solid, and nothing on them lost contrast. No text was illegible in any
      theme; the find yellow and the highlight colours read on every dark
      palette. Reduce Motion: the app's only motion of its own was the Ask
      transcript's animated scroll to the end and Jump to Latest growing in;
      both now jump and fade with it on (`ChatView.scrollToEnd`), built but
      not seen, since the button only shows mid-answer. Everything else is
      system navigation and list edits, which follow the setting already.
      Open: Rosé Pine light (Dawn) has the faintest accent in the catalogue,
      its muted purple on Ask's suggestion capsules and Browse's Download
      readable but low; whether to darken that theme's accent is a palette
      decision, not made here.

### Phase 3 — Reading (done 2026-11-03, checks open)
Started 2026-11-03. The reader is the one place the native app deliberately
differs from Flutter's shape: Flutter pages a work one section at a time, the
native reader scrolls through the whole work.

**Design**
- **One scroll per work.** A `ScrollView` over a `LazyVStack` of every
  section of the source, each section's text fetched as it nears the screen
  (`Library.contentUnits(ids:)`, a batch around what's visible) and its
  highlights with it. The section at the top of the screen is the reading
  position, saved as Flutter saves it (`reading_position_<sourceId>`, a
  section index), so Phase 7 carries places across. Opening at a unit (a
  citation, a bookmark, later a search hit) scrolls to that section's id.
- **Passage text is a platform text view**, `UITextView` / `NSTextView`
  (TextKit 2), not editable and with the system's own selection off, wrapped
  for SwiftUI. Tapping picks the segment under the finger (a custom attribute
  carries the segment index), as Flutter's reader does: a verse, a paragraph,
  or a sentence of a long paragraph (`SegmentedPassage`). SwiftUI `Text`
  can't do this: it has no hit-testing by character range, and making each
  segment a link brings the link long-press preview and has VoiceOver
  announce every verse as a link. Highlights are background colours from
  `HighlightColour` (light and dark values); the selection wash is the tint
  at 20% (32% in dark), as in Flutter. Segment offsets are UTF-16, which is
  what `NSString` ranges use, so stored highlights from either app line up.
- **The action bar is the system toolbar.** While segments are selected, a
  bottom toolbar (iOS/iPadOS, system glass) or window toolbar items (Mac)
  offer Copy, Share (`ShareLink`), Highlight (a `Menu` with a palette picker
  of the five colours, plus Remove Highlight when the selection has one),
  Note and Ask, with the count ("3 verses") as the title. The same actions
  are the context menu on long-press or right-click, which selects the
  segment under it first. Ask opens the Ask tab's placeholder until Phase 5
  wires the pinned passage.
- **Books-style reading controls** behind an "Aa" toolbar button: a sheet at
  a medium detent on iPhone, a popover on iPad and Mac. Text size (− / +),
  font (System, New York, Iowan Old Style, Palatino, Georgia, Charter), line
  spacing, margins, justification, and the theme (the catalogue's themes as
  swatches, plus Auto / Light / Dark). Keys: `font_size` (Flutter's, a
  0.8–1.5 multiplier on the Dynamic Type body size, so the reader still
  follows the system size) and new `reader_font`, `reader_line_spacing`,
  `reader_margins`, `reader_justified`.
- **Contents** behind a list button: a sheet with `.searchable` filtering. A
  work with books ("Genesis 1", "Genesis 2", …, decided once from the whole
  work by `ContentsIndex`) shows each book with a grid of chapter numbers,
  as Books does; anything else is a plain list.
- **Bookmark** toggle in the reader's toolbar for the section at the top,
  the same passage-level bookmarks the content detail screen sets.
- **Browse moves to Phase 6.** In the Flutter app Browse is the content-pack
  library, so it is built with the rest of the pack UI.

**Work** (done 2026-11-03, checks open)
- [x] CouncilCore `Reading/`: `SegmentedPassage` and `PassageCitation`
      (reference and quote), `HighlightColour`, `ContentsIndex`,
      `RelativeDate`. `shared/golden/segments/` (87 cases: 31 KJV chapters
      and 56 hand-written edge cases, generated from the Dart code by
      `tools/build_segment_goldens.py`, verified by
      `test/segments_golden_test.dart`) matches exactly. Dart's `\d`, `\s`,
      multiline `^` and `trim()` differ from ICU's, so the Swift side scans by
      hand instead of using NSRegularExpression; see the fixture README.
- [x] CouncilCore `UserData/`: `council_user.db` with sqflite's schema and
      `user_version` (checked both ways against a file made by the Dart code),
      a `DatabaseQueue` so the file stays out of WAL; `AnnotationStore` with a
      change stream; `BookmarkStore`, `ShelfStore`, `ReadingPositionStore`,
      `ReaderPreferences` on the Flutter keys and encodings, including Dart's
      local ISO dates (`DartDateTime`). `Corpus/Library`.
- [x] Source reader (`Features/Reader/`): continuous scroll, the TextKit 2
      passage view with per-segment accessibility elements, selection
      toolbar and context menu, highlight palette, note sheet, reading
      controls (`ReaderStyle`), contents with chapter grids, bookmark. The
      selection count is the navigation subtitle, as in Photos and Files,
      because in the bottom bar it pushed three of the five actions into an
      overflow menu. Ask is shown disabled until Phase 5. The passage
      screen (`ContentDetailView`); search results now open it.
- [x] Read shelf, Notes (notes and highlights), note editor (saves as you
      type, abandons an untouched new note), Bookmarks.
- Open items, tracked in [#287](https://github.com/SpencerSmithSite/council/issues/287)
  and [#229](https://github.com/SpencerSmithSite/council/issues/229) (the VoiceOver pass on a device):
      - VoiceOver run for real on a device.
      - Fixed 2026-12-25 ([#290](https://github.com/SpencerSmithSite/council/issues/290)): on the Mac the per-segment
        accessibility frames were "about 59pt off". They were mirrored top to
        bottom within the chapter, so the error grew with its length.
      - Mac context menu: item icons and the palette swatches don't show.
        Not fixed (2026-11-13): the Mac's screen was locked, so the menu
        couldn't be opened or seen and no change was made blind.
      - Fixed 2026-11-13: the iOS palette picker's thin square outline round
        each colour. The swatches are images already in their colour
        (`HighlightColour.swatch`), not `circle.fill` tinted; checked on the
        iPhone 17 simulator in Light and Dark.
      - Fixed 2026-12-25 ([#286](https://github.com/SpencerSmithSite/council/issues/286)): scrolling upward through sections that load
        late could shift the page. Text is fetched by how much there is to
        read, and a stand-in is about as tall as its text (`ReaderPrefetch`).
        Prose stand-ins still come out short, as the blank lines the reader
        puts between sentences aren't counted.
      - Checked 2026-11-13 on the iPhone 17 simulator with Creeds &
        Confessions and Ante-Nicene Writers installed through Browse:
        sentence selection in Against Marcion (`St. Paul`, `St. Luke` kept
        whole), Dositheus's Decree 14 (a sentence ending `.”` splits there),
        Gangra's background (`Mr. Ffoulkes` whole), Trent's Session 5 (long
        text above canon 1 in paragraphs, the canons numbered); highlight
        across two sentences, a note on one, the contents sheet with its
        filter on a 104-section work. Fixed: a numbered paragraph long
        enough to split began with "1." as a sentence of its own, about
        3,500 of them in the shipped packs. A paragraph's opening number now
        stays with its sentence (`_isSectionNumber`, in both apps; fixture
        case `prose-section-numbers`, 93 cases). No CRLF text is in the
        shipped corpus, so that rule is held by the fixture alone.
      - Fixed 2026-11-13: the reader reloads on `contentRevision`
        (`SourceReaderModel.reload`). It stays on its section if that's still
        in the work, says "Work Removed" if the work went, and comes back
        when it returns. Checked on the iPad Pro simulator by removing and
        reinstalling the World English Bible under an open reader. The shelf
        already reloaded on it.
      - Checked 2026-11-13 on the iPad Pro 11-inch simulator: the shelf
        (context menu with Pin, Star, Open in New Window; Starred Only with
        its "Starred works" subtitle and empty state; Collapse All in the
        More menu) and the Aa popover. Fixed: the popover opened as a sliver
        showing "Re…", since a navigation stack has no ideal size; the form
        now has one (400×600) off the Mac; the iPhone's sheet is unchanged.
        Also fixed, seen in the popover: going back to Default from a theme
        left the Line Spacing slider in the theme's accent.
- Fixed 2026-11-13 in both apps, fixture regenerated (now 92 cases): the
  Dart segmenter quirks found while building it. `St. Paul`, `Mr. Smith`
  and initials no longer split as sentences (`_abbreviationBefore`); `”` and
  `’` close a sentence and `‘` opens one; CRLF blank lines are paragraph
  breaks; text over 700 units above verse 1 is segmented as prose;
  `_labelFor` cuts the stem from the trimmed title.

### Phase 4 — Search (done 2026-11-03)
- [x] The Search tab: the Read tab's query (`lexicalSearch`, limit 40,
      FTS5 then LIKE), results grouped by work in order of each work's best
      match, each row the verse or paragraph that matched with the matched
      words in bold (`SearchHits`, `SearchSnippet` in CouncilCore). The
      matched words are re-found in Swift, folded as FTS5's `unicode61`
      folds them, rather than with FTS5's `highlight()`, so the shared,
      golden-tested query is untouched. Recent searches (`recent_searches`,
      native-only) when the field is empty.
- [x] A result opens the whole work in the reader at that section, with the
      matched words marked in the system yellow and the first scrolled to a
      quarter of the way down (`ReadingRoute.source(find:)`). The marks clear
      when the reader starts selecting.
- [x] The shelf's filter offers "Search Passages for …", which hands the
      query to the Search tab (Flutter's submit-to-search on the Read tab).
- Open ([#285](https://github.com/SpencerSmithSite/council/issues/285)): the iOS 26 search tab that becomes a field in the tab bar. With
      `.searchable` on the TabView the search tab stays an ordinary tab in
      this tab bar (seen in Phase 2 too) and no field appears, so the field
      is pinned under the title instead (`.navigationBarDrawer(.always)`).
      Worth another look once the tab set is final.
- [x] Fixed 2026-11-13: a unit FTS matched only on its title showed its
      opening and marked nothing. The search's words are now marked in the
      title, in the reader's find yellow (`FindMarks`), in the result row and
      in the section title when the reader opens. The opening stays as the
      snippet. The shared query is untouched.

### Phase 5 — AI (done 2026-11-04, checks open)
Started 2026-11-03.

**Design**
- **Core first, in two parallel pieces.** CouncilCore `Inference/`: the
  `InferenceBackend` contract (written first, so both pieces build on it),
  `ReasoningFilter`, `ChatPrompt` held to a new `shared/golden/prompts/`
  fixture generated from the Dart, `Citation` with Dart's JSON,
  `ChatHistoryStore` on `council_user.db`, `InferenceSettings` on Flutter's
  keys, cloud keys in the Keychain, and the Foundation Models, Ollama and
  cloud backends. `Inference/Local/`: the MLX backend, model catalogue,
  download and storage.
- **The Ask tab is a transcript and a composer,** both standard: a scroll
  view of messages, the composer a glass bar at the bottom (`TextField` with
  axis vertical in a `.safeAreaBar`/bottom toolbar), Send turning into Stop
  while an answer streams. The answer follows the stream until the reader
  scrolls up, with a jump-to-latest button, as in Flutter.
- **Markdown**: answers are rendered block by block from
  `AttributedString(markdown:)` with full syntax, walking its
  `presentationIntent` (paragraphs, lists, quotes, headings, code), so no
  third-party renderer. Citation markers `[1]` become tappable.
- **Citations** under each answer: the source, author and tradition, the
  traceable/untraced badge, opening the passage
  (`ReadingRoute.passage`). The reliability caveat on the first generated
  answer in a thread, as Flutter.
- **Ask about a passage**: the reader's Ask action switches to the Ask tab
  with the passage pinned (a banner above the transcript); it leads the
  prompt and names the thread.
- **History**: Chat History lists threads (swipe to delete); opening one
  continues it in the Ask tab.
- **The AI backend screen** in Settings: the backends as a picker list with
  their privacy line and live status; Foundation Models' availability states
  (with the "Apple Intelligence is off" hint and a link to Settings); MLX
  model choice, download progress, storage used, delete; Ollama host and
  model list; cloud provider, key (secure field, Keychain) and model.
- The coverage notice ("a collection that would help isn't installed"),
  done 2026-11-04: `PackLibrary` (Flutter's `PackProvider`: the bundled
  `pack_catalogue.json`, installed fragments, the manifest fetched on
  demand, one install with progress) on `AppModel`; `CoverageNotice` above
  the composer with "Add <collection> · <size>", which installs and asks
  the question again. Checked in the iPhone simulator: an Orthodox question
  on the bare library, Add Creeds & Confessions, progress, then a cited
  answer from the Orthodox catechism. Flutter's second button, "Browse
  library", waits for Phase 6's Browse.

**Work**
- [x] Core, in CouncilCore (2026-11-03): `ReasoningFilter`; `ChatPrompt` and
      `Citation`, matching `shared/golden/prompts/prompts.json` (21 cases,
      written by `test/chat_prompt_golden_test.dart` from the prompt building
      now pulled out of the chat screen into `chat_prompt.dart`);
      `ChatHistoryStore`; `InferenceSettings` on Flutter's keys with the
      opening-backend rule; `SecretStore` (Keychain service
      `site.spencersmith.council.cloud`, account = provider id; Flutter's
      item names recorded on `KeychainSecretStore` for Phase 7);
      `OllamaBackend`, `CloudBackend`, `FoundationModelsBackend` over an
      injectable `HTTPTransport`; `Generation`, the stream driver the chat
      screen consumes (Stop that always stops, a stall limit, outcomes worded
      as Flutter's screen words them). Deliberate differences from Dart: an
      error event inside a stream (Ollama `{"error"}`, a provider's SSE error)
      ends the answer with that error, where Dart skips it and stores the
      truncated answer as complete; a cloud error body whose `error` is a
      string is shown, where Dart throws a type error; Foundation Models'
      context-overflow and guardrail failures get sentences of their own.
      Fixed in both apps (2026-11-04): a failed answer's partial text, which
      stays on screen, is now stored too, ahead of the error, so a reopened
      thread shows what the screen showed (`Generation.Outcome
      .persistsAnswer`; Flutter's `_streamAnswer`, with a widget test).
- [x] Backends: Foundation Models, MLX local model (download, progress,
      storage, delete), Ollama on the local network
      (`NSLocalNetworkUsageDescription`), and cloud (Anthropic, OpenAI,
      Gemini, xAI) with keys in Keychain. The MLX backend
      (`Inference/Local/`, mlx-swift-lm 3.32.3 + swift-transformers 1.3.5
      Tokenizers): Qwen3 0.6B, 1.7B, 4B Instruct 2507 and 8B, 4-bit, pinned
      revisions, hash-checked resumable downloads into Application Support
      `MLXModels/`, thinking off through the chat template
      (`enable_thinking: false`), greedy decoding. Smoke test on an M4 Mac:
      0.6B at 153 tokens/s in Release, peak 701 MB. Unavailable in the
      Simulator and on Intel Macs, by design. Open: MLX not yet run on an
      iPhone or iPad; the 1.7B's phone memory floor (7,000 MB, admitting
      8 GB iPhones) is untested on a real phone; release archives must be
      arm64-only or MLX checked for x86_64; CI now needs Xcode 26.4+ (Swift
      tools 6.3) and has not run on GitHub yet.
- [x] Streaming, the reasoning filter, citations into the reader, chat
      history (2026-11-03). `InferenceModel` (on `AppModel`) owns the
      settings, Keychain, the shared `LocalModelStore`, Apple Intelligence's
      availability, the resolved backend and its status, rebuilding when an
      inference key changes in `UserDefaults` (call `reload()` after a
      Keychain change). The Ask tab (`ChatView` over `ChatSession`, Flutter's
      send flow with an epoch guard on every reply), `MarkdownText` (block
      renderer over `presentationIntent`, `[n]` markers as links), Ask about
      a passage from the reader (`AppModel.ask(about:)`), Chat History
      handing threads back to Ask. Checked with Foundation Models on the Mac
      and the iPhone 17 simulator, and Qwen 3 0.6B on MLX on the Mac.
      Differences from Flutter: while an answer streams its sources are one
      line ("Drawing on 6 sources") so following keeps the newest words in
      view; opening the thread already on screen from History doesn't stop
      its answer; the history preview strips inline Markdown; citations are
      always shown (Flutter's `show_citations` setting isn't ported yet).
      Open: several Mac windows share
      `pendingAsk` as they share `pendingSearch`, so an Ask request is taken
      by whichever window's `RootView` sees it.
- [x] The AI backend screen: availability states matching
      `PlatformLlmState`, including the "Apple Intelligence is off" hint
      (2026-11-04). `AIBackendView`, a grouped `Form` pushed from Settings
      (whose row shows the current backend): live status with a re-check;
      the backends as an inline picker with Flutter's summaries and a
      privacy line each; Apple Intelligence's off/downloading states with
      Open Settings (iOS) / System Settings' Siri pane (Mac) and Check
      Again; the downloaded model's tiers (recommended marked, memory
      note), Download with the disk check, progress with bytes and Cancel,
      Resume and Delete (confirmed), space used, other models on disk, and
      the Simulator/Intel `unsupportedReason` instead; Ollama host
      (validated, trimmed), connection test in Flutter's words, model
      picker from the host; cloud provider and model pickers, key in a
      `SecureField` to the Keychain, Get a Key link, Remove Key, the
      off-device warning. Downloads live in `InferenceModel.downloads`
      (`LocalModelDownloads`), so they survive leaving the screen.
      Checked on the Mac (download, leave and return, cancel, delete the
      partial; Ollama reachable and unreachable) and the iPhone 17
      simulator (Default, Gruvbox dark, Solarized Light, accessibility
      text sizes; cloud key saved and removed). On the Mac the
      data-protection keychain refused every write (`errSecMissingEntitlement`,
      -34018: it needs a `keychain-access-groups` entitlement and so a
      provisioning profile), so `KeychainSecretStore` uses the login keychain
      on macOS, the usual home for an unsandboxed Developer ID app's
      passwords; iOS keeps the data-protection keychain (round trip tested
      on the Mac). Flutter's `show_citations` lives on its Settings screen,
      so it waits for Phase 6.

### Phase 6 — Settings, onboarding, updates
- [x] Browse, the content-pack library (`browse_screen.dart`), on
      `PackCatalogue` and `PackService`; Settings' Content Packs opens it too.
      (2026-11-04) `BrowseView`, one view for the tab and every push: the
      bundled-KJV notice, the manifest's collections grouped in Flutter's
      order (`CollectionGroup.grouping`), cost to add now ("Already
      downloaded" at zero, no button then), Download with progress, Remove
      confirmed, Flutter's error wording, `.searchable` over name and
      description (`PackCollection.matches`), refresh on appear and pull.
      Offline it still lists installed collections from the local record
      (`PackService.installedCollectionNames`) with Remove, which Flutter's
      screen meant to but doesn't. `PackLibrary` gained `uninstall` (reloads
      its installed sets itself: removing a collection whose fragments
      another needs changes no content, so `contentRevision` doesn't move).
      Pushed from Settings' Content Packs, the shelf's "Add More to Your
      Library" footer, the empty shelf, and the coverage notice's "Browse
      Library". Checked on the iPhone 17 Pro simulator against the live
      manifest: Richard Baxter added (progress, then on the shelf and in
      Search), removed again.
- [x] Settings (2026-11-04): the grouped `Form` of `settings_screen.dart`:
      Theme (with its name) and Font Size (`ReaderStyle.fontSize`, the Aa
      sheet's setting), Content Packs and Semantic Search, AI Backend and
      Show Citations (`show_citations`; off hides the sources under answers
      in Ask, as Flutter does), `UpdateSettingsSection`, Version, Reset All
      Settings (Flutter's dialog; clears `AppSettings.resetKeys`: Dart's
      `clearAll` keys plus the four native `reader_` keys, never user data
      or the AI configuration, which Dart leaves too). Mac window sized
      520×560 minimum, 560×680 ideal. Show Onboarding replays it
      (`OnboardingGate.replay`, closing the iOS Settings sheet first). Open:
      the Mac Settings window not yet looked at (built
      and tested only); a sheet left open across a reset (or Theme → System
      from Dark) keeps the dark scheme until reopened, a ThemeStore /
      `preferredColorScheme(nil)` limitation that predates this.
- [x] Onboarding (2026-11-04), `Features/Onboarding/`: Flutter's three steps
      (Scripture, the library with Creeds & Confessions preselected, Answers)
      as a `NavigationStack` of grouped forms under large SF Symbol headers,
      `.glassProminent` Continue / Get Started, Skip on every step; a
      full-screen cover on iPhone, a sheet on iPad and Mac (Back beside
      Continue there). The AI step reuses the AI backend screen's rows and
      sections (opening on the backend `resolveBackend` chose: Apple
      Intelligence when ready, else the downloaded model with its size).
      Get Started queues the collections in `OnboardingGate`, which outlives
      the sheet; a downloads page follows them and Start Reading closes it
      while they carry on. `has_onboarded` (no prefix) is written when the
      reader commits. Not shown when `has_onboarded` or
      `flutter.has_onboarded` is set, or when the library already holds a
      highlight, note, conversation or installed collection
      (`ExistingInstall`, read before the files are opened; the flag is then
      written). Phase 7's Mac copy must run before `OnboardingGate.decide`.
      Checked on the iPhone Air simulator (Default, Gruvbox dark/light, AX5
      text; Get Started with 1 and 3 collections, Start Reading mid-download,
      Skip; relaunch; existing user by installed pack and by the Flutter
      flag) and on the Mac (sheet; existing user). iPad, 2026-11-13, on the
      iPad Pro 11-inch simulator, replayed from Settings: a form sheet,
      the three steps, the system back button, Skip. Once, with three
      windows open, the library step came up with Creeds & Confessions off;
      each window's sheet refreshes the pack library and one that finds a
      refresh in flight returned before the manifest was in. It now also
      preselects when the manifest arrives; the miss didn't come back, with
      or without the change, so that cause is likely, not proven. Open: Apple
      Intelligence off or unsupported not seen (the simulator reports it
      ready).
- [x] Update check against the existing `updates.json` (2026-11-04): `CouncilCore/Updates` ports
      `app_version.dart`, `release_manifest.dart`, `update_service.dart` and
      `update_provider.dart` (as `UpdateFlow`), held to them by
      `shared/golden/updates/updates.json` (written by
      `test/updates_golden_test.dart`) plus ports of the Dart tests.
      `UpdateModel` on `AppModel` runs the once-per-launch check
      (`auto_check_updates`, default on) from `RootView` and raises
      `UpdateSheet`; `UpdateSettingsSection` has the toggle, version and Check
      Now ("Council is up to date."). iOS/iPadOS mirror Flutter: no
      self-update, the sheet opens TestFlight. Release notes are shown, which
      Flutter parses but doesn't display.
- [x] Mac: port the `_macos` path of `update_installer.dart` (download DMG,
      verify, replace, relaunch). `MacUpdateInstaller`: after the SHA-256
      check, mounts the image privately (`diskutil image attach`; `hdiutil` until
      2026-12-25, issue 294),
      ditto-copies the one app with our bundle id beside the running one,
      checks the copy (strict nested signature, `anchor apple generic` and
      team Y2Q5JVG8X5, same identifier, newer version), swaps it in with
      `RENAME_SWAP`, and a helper relaunches after this process exits. Only
      where the folder is writable and the running copy is team-signed;
      otherwise (and on any environmental failure) it falls back to Flutter's
      behaviour of opening the verified image in the Finder. A failed
      signature, another app or a non-newer version refuses outright.

### Phase 7 — Migration from the Flutter install (built 2026-11-08, device checks open)
The native app installs over the Flutter one with the same bundle ID, so the
data is still on the device. The new app just has to read it.

`CouncilCore/Migration/FlutterMigration.swift`, in two halves. The
settings half, `migrateSettings`, runs synchronously in `CouncilApp.init`
before `AppModel`, `ThemeStore` and `ReaderStyle` are made, because all
three read `UserDefaults` as they start. The files half, `migrateFiles`,
runs first thing in `AppModel.start`, off the main actor, before the
onboarding gate's library check and before the corpus opens. Each step
(`preferences`, `keychain`, `files`, `models`) is recorded in
`flutter_migration_done` once finished and never runs again, so a setting
reset later stays reset. A step that can't finish is retried at the next
launch. Flutter's own copies (the `flutter.` keys, its Keychain items, the
Mac container) are left in place. `MigrationNotice` (on `RootView`) tells
the reader what didn't come across, one alert at a time. 22 tests in
`FlutterMigrationTests`.
- [x] `council_user.db`, the corpus and `packs/` in Application Support: on
      iOS and iPadOS they're opened in place (same directory, same schema),
      with nothing to copy.
- [x] **Mac: the Flutter app was sandboxed, the native one is not.**
      `FlutterInstall.current` points into
      `~/Library/Containers/site.spencersmith.council/Data/`. The library
      (both databases with their `-wal`/`-shm`/`-journal` sidecars, the
      corpus stamp, `packs/`) is copied into
      `~/Library/Application Support/site.spencersmith.council/` (APFS clones
      the files), but only when the Flutter library holds the reader's own
      data and this app's doesn't (`ExistingInstall`). A copy cut short is
      redone (`flutter_migration_copying`). If the container can't be read,
      onboarding isn't shown and the reader is told, with "Try Again Next
      Time" or "Start Fresh" (`AppModel.startFresh`, which then runs
      onboarding's check). The preferences come from the container's plist.
      The container refuses other processes ("Operation not permitted" from
      a shell, and from an ad-hoc-signed Debug build with no team). **Settled
      by the real Mac test (2026-12-08):** a build signed with team
      `Y2Q5JVG8X5`, not sandboxed, reads it as the container's owner, so the
      team signature is what lets the native app in.
- [x] `shared_preferences`: the `flutter.` keys this app reads (theme,
      `font_size`, `show_citations`, `auto_check_updates`, `has_onboarded`,
      bookmarks, the four shelf keys, `reading_position_*`, the AI backend
      and its configuration) are copied under the same name and encoding,
      never over a key this app has already set. The legacy `theme_choice`
      and `dark_mode` keys are converted as `SettingsService` reads them.
- [x] Keychain: each provider's `api_key_<id>` under
      `flutter_secure_storage_service` is saved again under
      `site.spencersmith.council.cloud`. iOS reads it from the
      data-protection keychain (retried if the phone is locked). On the Mac
      the Flutter items are in the data-protection keychain, which an
      unsandboxed app without `keychain-access-groups` can't open (as in
      Phase 5), so the read is expected to fail there. If the key in use
      can't be read, the reader is asked to enter it again ("Enter Key"
      opens the AI backend screen).
- [x] Downloaded models: every file the Flutter app ever offered (four
      `.litertlm`, three older `.task`), listed by name, is deleted from
      Documents (iOS) or the container's `flutter_gemma/` and `Documents/`
      (Mac). When the downloaded model is still the backend, the device can
      run MLX and nothing is downloaded yet, a notice offers the download.
- [x] Checked in the iPhone 18 Pro simulator, with Flutter-style
      `flutter.` preferences and a 1.2 GB `Qwen3_1.7B.litertlm` planted in
      the container. The first launch came up in Gruvbox dark with no
      onboarding. The model was deleted (an unrelated file stayed) and the
      "Download the Model Again" notice showed 1.26 GB. Download opened AI
      Backend. All four steps were recorded.
- ([#229](https://github.com/SpencerSmithSite/council/issues/229)) Test it for real: install the current Flutter build, create highlights,
      notes, chats, bookmarks, a theme choice and a cloud key, then install the
      native build over it on iPhone, iPad and Mac. Real iPhone and iPad open
      (simulators done).
      **Mac done 2026-12-08:** a Release build of 15efdcf, signed with the
      team and not sandboxed, installed over Flutter 2026.7.27 (build 6).
      All four steps were recorded on the first launch, with no onboarding,
      no notice and no migration errors in the log. Across came the
      highlights, notes and the chat (today's and older ones), the theme
      (Catppuccin, dark), `has_onboarded`, the Ollama backend with its host
      and model, the cloud provider and model, the shelf keys and the
      reading positions. Not exercised: a cloud key (the reader has none),
      bookmarks (none made), and the model deletion (the container can't be
      listed from a shell to check). `theology.db` in the new library is the
      bundled corpus (stamp 16), written at launch rather than Flutter's
      copy; probably the corpus upgrade replacing an older stamp, unchecked.
      **iPhone and iPad simulators done 2026-12-08:** two fresh simulators,
      an iPhone 18 Pro and an iPad Pro 13-inch (M5), both iOS 27.2
      (24B8117), Xcode 27.2 (27B52), commit 3891e77. The Flutter app
      (Debug, 2026.10.29 build 8) and the native app (Debug, ad-hoc signed,
      `application-identifier` Y2Q5JVG8X5.site.spencersmith.council, as the
      Flutter build's) share the bundle id; `simctl install` put the native
      app over Flutter's without an uninstall, and the data stayed in the
      app's container. Seeded through the Flutter app's own services (a
      throwaway integration test, not committed, that booted the real app
      and called `AnnotationService`, `ChatHistoryService`,
      `BookmarkService`, `SettingsService`, `ReadShelfService` and
      `InferenceProvider`), then the plain Flutter build was installed over
      it and launched once. Seeded: a green highlight and a note on John 3:16
      (KJV), a note with no passage, a conversation pinned to John 3:16 with
      a question and a generated answer, a bookmark (Romans 8), Kanagawa
      dark, text size 1.2, the KJV pinned and starred, a reading position in
      it, the Ollama host and model, OpenAI with gpt-4o-mini as the cloud
      backend, and an OpenAI key. A 1 MB file named `Qwen3_1.7B.litertlm`
      and an unrelated `keep-me.txt` were planted in Documents by hand.
      Results, the same on both:
      - Migration ran once: the first launch recorded all four steps, with
        no migration errors in the log and nothing for `MigrationNotice` to
        report (no unreadable key or library); a second launch left
        the preferences byte for byte as they were.
      - Highlight, both notes, the conversation and its two messages: pass.
        `council_user.db` is opened in place and untouched until first used;
        a copy of it read back through `AnnotationStore` and
        `ChatHistoryStore` gave every row as seeded.
      - Bookmark, theme (`dark`, `kanagawa`, a theme this build knows), text
        size, shelf, reading position, `has_onboarded`, the backend, the
        Ollama host and model, the cloud provider and model: pass, copied
        under the native keys and read back through `BookmarkStore`,
        `ShelfStore`, `ReadingPositionStore`, `ReaderPreferences` and
        `InferenceSettings`.
      - Cloud key: the `keychain` step was recorded, which happens only when
        every Flutter key was read and saved, and a new item appeared in the
        app's access group at the first launch beside Flutter's. The
        simulator keeps item names encrypted, so the value wasn't checked
        in the AI Backend screen.
      - Models: the planted `.litertlm` was deleted and `keep-me.txt` stayed.
      - No crash reports from either app. Not checked: the screens themselves
        (no screenshots; the simulator panel's access request went
        unanswered), so the theme on the first frame and the absence of
        onboarding rest on the recorded preferences, not on a look.
      Seen in the log on both, not migration faults: UIKit asks for a scene
      configuration named "flutter" (Flutter's saved scene session, harmless
      on the first launch), and on iOS the menu builder reports Search the
      Library ⌘F clashing with the stock Find ⌘F (the Mac has no such
      clash); see the iPad menu bar check in Phase 8.
      Still open: real iPhone and iPad, through TestFlight (Phase 9).
- [x] `migrateSettings` no longer reads the container once `preferences` and
      `keychain` are both recorded, so a build that can't read it stops
      logging an error on every launch (found in the Mac test).

### Phase 8 — Mac specifics
- [x] Menu commands and keyboard shortcuts, a Settings scene, multiple windows
      where it makes sense, toolbar customisation. (Built 2026-11-13, Mac
      hand check open.) `CouncilCommands` acts on the key window through
      focused values, following Mail, Safari and Books: File ▸ New
      Conversation ⌘N (New Window moves to ⌥⌘N, as Mail's viewer window
      does; with no window open, New Conversation opens one), Edit ▸ Search
      the Library ⌘F (the Search tab, field focused through
      `.searchFocused`), the sections in the View menu in sidebar order
      (Ask ⌘1 … Chat History ⌘6; Search has ⌘F), the reader's text size ⌘+ /
      ⌘− / ⌘0 (enabled only while a passage is on screen, the same
      `font_size` as Settings), Bookmarks ▸ Add/Remove Bookmark ⌘D and Show
      Bookmarks ⌥⌘B, plus `ToolbarCommands` and `SidebarCommands`. The
      reader and the passage screen publish their bookmark only while on
      screen (`passageBookmarkCommand`), since a reader under a pushed
      passage or in another tab is still alive. The Settings scene (⌘,) from
      Phase 2 stays as it is; the Mac has no in-window Settings.
      **The Phase 5 bug is fixed:** `pendingAsk` and `pendingSearch` moved
      off `AppModel` into a `WindowRouter` that each `RootView` owns and
      hands to its screens through the environment, so a request lands in
      the window that made it. The router is also the window's focused
      value, which is how the menu bar reaches it. **Windows:** the main
      `WindowGroup` takes a `WindowRoute` (`Codable`, so restored with the
      window), and the shelf's context menu and each citation under an
      answer offer Open in New Window (Mac and iPad only,
      `supportsMultipleWindows`), which opens the whole app with that work or
      passage pushed onto its Read tab: two works side by side, or a cited
      passage beside the conversation. **Toolbars:** the reader (Contents,
      Reading Controls, Bookmark), the shelf (Starred, Collapse All) and the
      note editor (Share, Delete) are `.toolbar(id:)`; on iOS the reader's
      three still share one glass group. Checked: macOS and iOS Simulator
      builds; CouncilCore 593 tests (2 known issues); the Mac menus read
      back through Accessibility with the expected items, shortcuts and no
      clash with a stock Find item; on the iPad Air simulator, Open in New
      Window from the shelf opened a second window on the KJV, and Ask from
      that window's reader pinned the verse in its own Ask tab. 2026-11-13,
      on the iPad Pro 11-inch simulator: Open in New Window from the shelf
      (the World English Bible) and from a citation under an answer (its
      passage, Colossians 1) each opened a window on it. Fixed: a window
      restored at launch on a work spun for good, because the reader's
      load ran before the corpus was open and nothing ran it again; it is
      now keyed on the library opening, as the shelf's is.
      **2026-12-08, the open items (branch `phase8-open-items`).** Fixed:
      - Edit ▸ Copy (⌘C) copies a passage selection, on the Mac and on an
        iPad with a keyboard: a click or tap makes that `PassageText` the
        first responder, and it answers `copy:` with the screen's selection
        (`PassageSelection.copyCommand`, the same `copy()` and `shareText`
        as the toolbar's Copy), disabled while nothing is selected. A text
        field that takes focus afterwards is the first responder again.
      - `migrationNoticeOwner` lets go when its window disappears, and every
        open window's claim (`.task(id:)` on the owner being nil) runs
        again, so the notices move to another window instead of waiting for
        the next launch. Not seen in a window: there were no notices to show.
      - **A crash**, older than these fixes (four reports on the Mac; the
        first two came from another Council build, launched before any of
        this branch's code had been built): ⌘2 to Read raised in AppKit's
        toolbar layout (`NSToolbarItemViewer _configurePositioningConstraints`,
        inserting past the end of an array), and View ▸ Customize Toolbar…
        on the shelf raised while snapshotting the search field for the
        palette (`NSSearchToolbarItemView updateConstraints`). The cause is
        the shelf's `.toolbar(id:)` beside its `.searchable` field: the
        shelf now has a plain toolbar (e16265e), so it isn't customisable;
        the reader and the note editor, with no search field, still are.
        dbf7415 (customisable items kept present, disabled, rather than
        added later) came first and didn't fix it; the note editor keeps it.
      - ⌘= and ⇧⌘= now make the text bigger too: the menu item's ⌘+
        answered neither. Two invisible buttons in the reading screens carry
        them while a passage is on screen.
      Checked in a Mac window (macOS 27, debug build, Default and Tokyo
      Night, system dark appearance): ⌘C on a clicked verse put the verse
      and "— Genesis 1:2 · The Holy Bible: King James Version" on the
      pasteboard and cleared the selection; ⌘C still copied from the search
      field and from the Ask composer; ⌘F opened Search with the cursor in
      its field; ⌘1/⌘2/⌘3 switched sections with the shelf and with the
      reader showing, no crash; ⌘=, ⇧⌘=, ⌘− and ⌘0 sized the text; File ▸
      New Window, New Conversation, Bookmarks ▸ Show Bookmarks and View ▸
      Read did what they say; View ▸ Customize Toolbar… on the reader
      offers Contents, Reading Controls and Bookmark and closes cleanly; the
      selection's plain items (Copy, Share, Highlight; Note, Ask, Clear)
      sit to the left of the reader's customisable group without
      disturbing it; Settings (⌘,) is the grouped form in Default and in
      Tokyo Night; two windows side by side kept their own Ask (Ask from
      window one's reader pinned Genesis 1:10 there, window two stayed
      empty). **Liquid Glass:** the sidebar, the toolbar buttons and groups,
      the selection's items and the composer are the system's glass, with
      no `toolbarBackground` or other opaque bar anywhere in the app; a
      custom theme's page shows under the toolbar of a key window. CouncilCore
      601 tests (2 known issues), macOS and iOS Simulator builds pass.
      Open:
      - ~~**The Read tab forgets its place on the Mac:** with the reader open,
        going to another section and back shows the shelf again, by the
        sidebar, the menu or ⌘2 alike. Also on 1721f82, so not from these
        fixes. `readPath` is `RootView` state and nothing clears it.~~
        **Fixed** 2026-12-08 (macOS 27, branch `phase8-leftovers`). Logging
        every read and write of the stacks' bindings showed the sidebar
        TabView sends every section's push, pop and switch-time empty write
        through the Ask tab's binding, so ignoring a hidden tab's writes (the
        first try) changed nothing, on the base commit or after. Each stack
        now reads and writes the path of the section showing; the empty
        write that comes 10–20 ms after a switch is dropped and that
        section's path put back once, without animation. Checked: the KJV
        reader stays open in Read after Ask by the sidebar and by View ▸ Ask
        and View ▸ Read (the ⌘1/⌘2 items); a Search result's reader and
        Ask's opened citation stay open too, and Ask's transcript and draft
        survive; Back in the reader returns to the shelf and stays there;
        the reader's Ask pops Ask to a new conversation with the verse
        pinned and leaves Read's reader open. Browse pushes nothing, so has
        no place to keep. iOS keeps the per-tab binding.
      - ~~The update offer (`UpdateLaunchOffer`, `launchOfferOwner`) still has
        the old problem the migration notice had: if its window closes
        first, the sheet waits for the next launch. Its owner is
        `@ObservationIgnored`, so the same fix needs it observed.~~
        **Fixed** (the owner is observed and handed on) and checked
        2026-12-08 with `COUNCIL_UPDATE_MANIFEST`: with two windows open
        and the first, the owner, closed before the check finished (a 12 s
        delay added for the test only), the sheet came up in the other
        window; after Not Now, New Window (⌥⌘N) opened without it. While
        the sheet shows, macOS disables its window's close button and
        File ▸ Close, so it can't be closed from under the sheet.
      - ~~Settings ▸ Theme on the Mac puts its Back button in the middle of the
        window's toolbar, under the title, not at the leading edge.~~
        **Fixed** 2026-12-08. The `Settings` scene kept its preference-pane
        toolbar with `.windowToolbarStyle(.unified)` and with an inline
        title, so Settings is now a `Window` opened by Council ▸ Settings…
        (⌘,), with the unified Liquid Glass toolbar: Back sits at the leading
        edge beside the title in Theme, Content Packs and AI Backend. It
        stays fixed-size (760×680), can't be minimised or made full screen,
        isn't restored at launch and isn't listed in the Window menu, as the
        Settings window was; resizable, the Mac's window tiler tiled it
        beside the main window.
      - Seen once, in an inactive window on Tokyo Night: a hard line under
        the toolbar, where the key window shows the page running under the
        glass. Worth a look on a second Mac.
      - ~~The iPadOS menu bar and hardware-keyboard shortcuts, the new ⌘C on
        iPad included, still haven't been tried on a device.~~ Tried
        2026-12-08 on an iPadOS 27.2 simulator (iPad Pro 13-inch M5, branch
        `phase8-leftovers`), keys sent through a throwaway XCUITest and the
        main menu dumped from `buildMenu(with:)`: ⌘1, ⌘2, ⌘3 and ⌘5 switched
        sections, ⌘N opened Ask with the composer focused, ⌘+ (and ⌘=), ⌘−
        and ⌘0 sized the reader's text, ⌘C on a tapped verse put "In the
        beginning God created the heaven and the earth. — Genesis 1:1 · The
        Holy Bible: King James Version" on the pasteboard, ⌘D filled the
        reader's bookmark and ⌥⌘B showed it in Bookmarks, and ⌘2 came back
        to the reader still open. **Fixed:** ⌘F did nothing. Search the
        Library sat before `.textEditing`, where on iPadOS its SwiftUI group
        was still empty when UIKit built the menu, so the key never reached
        it (system Find taken out or not); it now sits after the pasteboard
        group on iOS. UIKit's stock Edit ▸ Find also claims ⌘F, so
        `CouncilAppDelegate` takes that submenu out of the iOS main menu
        (nothing in the app finds in text) and the Edit menu lists one ⌘F.
        ⌘F now opens Search with its field focused, from Read and from a
        focused Ask composer. The Mac is unchanged. Not seen: the menu bar
        itself. It didn't show for a swipe from the top or a held ⌘ in the
        simulator, so the menus' look is still for a device or TestFlight.
      - ~~Package resolution: `github.com/microsoft/onnxruntime-swift-package-manager`
        answered "Repository not found" on 2026-12-08, so a clean resolve
        fails; these builds used the main checkout's package cache
        (`-disableAutomaticPackageResolution`).~~ Fixed 2026-12-08: Microsoft
        removed the package and its pod archives, with no replacement, so
        CouncilCore now uses a local copy of 1.24.2 in
        `apple/Vendor/onnxruntime-swift-package-manager`, its binary attached
        to this repository's `onnxruntime-1.24.2` release under Microsoft's
        original checksum (README.md there).
      - On a Mac with the Flutter app installed, the native build shares its
        bundle id, so tools that open "Council" by id start the installed
        Flutter app: launch a build by its path.
- [x] Release script: archive, Developer ID sign, notarise with `notarytool`,
      staple, DMG. This replaces the hand re-signing step in today's release
      process. (2026-11-13, dry run only) `scripts/release-mac.sh`: Release
      archive, export with `scripts/export-options-developer-id.plist`
      (manual Developer ID signing from the login keychain, so no Apple ID in
      Xcode), `Council-macos.dmg` in today's layout (UDZO, volume "Council",
      the app and an `Applications` link) signed `--identifier Council-macos`,
      `notarytool submit --wait` on keychain profile `council-notary`
      (`--keychain-profile` or `COUNCIL_NOTARY_PROFILE` for another), staple,
      `stapler validate`, `spctl -a -vv -t install`. Then it mounts the image
      as `MacUpdateInstaller` does and checks the one app there against the
      installer's requirement, and prints the SHA-256, size and `macos`
      entry for `updates.json`. Version and build come from `project.yml`; a
      notarised run refuses padded CalVer, a dirty `apple/`, and a version or
      build the live `updates.json` already offers. How to run it is in
      README.md. `--skip-notarize` run on this Mac from 11891fb (2026.10.29+8):
      universal app, hardened runtime, timestamped, no `get-task-allow`;
      `codesign --verify --deep --strict` and the installer's own
      `SecStaticCodeCheckValidityWithErrors` check pass on the app copied out
      of the DMG; spctl gives the expected "rejected: Unnotarized Developer
      ID". Open: a real notarised run, which needs the `council-notary`
      profile (`xcrun notarytool store-credentials`) and a bumped version.
      macOS 27 deprecates `hdiutil attach` in favour of `diskutil image attach`.
      `MacUpdateInstaller` and this script both moved on 2026-12-25 (issue
      294). `diskutil` doesn't check the image's own checksums; the manifest's
      SHA-256 and the app's signature do that job. The script still builds the
      image with `hdiutil create`: `diskutil image create from` makes only
      APFS volumes from a folder, and every release has been HFS+.

### Phase 9 — Parity and ship
- [x] Parity checklist against `lib/src/screens/`: AI backend, bookmarks,
      browse, chat history, chat, content detail, note editor, notes,
      onboarding, read, settings, source reader, theme.
      Inventoried 2026-11-12 from each screen and the providers and services
      it uses (`main.dart`, `passage_reader.dart`, `update_sheet.dart`
      included). **P** ported, **M** missing, **D** deliberately different.
      Mac menus, windows and shortcuts are Phase 8's, and the open bugs are
      recorded in their phases, so neither is repeated here.
      - App shell (`main.dart`)
        - P Ask, Read, Browse; Notes, Bookmarks, Chat History; Settings; New
          Conversation; the preparing and failed states; the launch update
          check and sheet (Phases 2, 6).
        - D Drawer and floating bubbles: a tab bar that becomes a sidebar,
          with one Library tab in compact width (Phase 2).
      - AI backend
        - P Backends with summaries, privacy lines, live status and Re-check;
          Apple Intelligence states; local model tiers, download, cancel,
          resume, delete and the disk check; Ollama host help, connection test
          and model picker; cloud provider, model, Keychain key, Get a Key,
          Remove Key, the off-device warning (Phase 5).
      - Bookmarks
        - P The list (title, work, preview), opening the passage, the empty
          state.
        - D Removed by swipe or context menu, without Flutter's trash button
          and snack bar: the standard gesture says it by itself
          (`BookmarksView`).
      - Browse
        - P The bundled-KJV notice, groups in Flutter's order, size or
          "Already downloaded", Download with progress, Remove confirmed,
          search, refresh, errors and empty states (Phase 6).
      - Chat history
        - P By last activity; passage or question icon, title, preview,
          "when · N messages"; empty state; pull to refresh; delete confirmed;
          choosing a thread continues it in Ask.
      - Chat
        - P Suggestions (and the pinned-passage set); Send and Stop;
          Thinking and Stopping; Jump to Latest; drag dismisses the keyboard.
        - P The app's replies (nothing found, search-only, backend
          unavailable, connection errors, empty answer, "(stopped)", partial
          answer kept); Markdown; citation tiles and badges; Show Citations;
          the caveat once per thread.
        - P Pinned-passage banner with Open; coverage notice with
          Add · size, Browse Library and the question asked again.
        - D Ask about a passage starts a thread in the Ask tab rather than
          pushing a standalone chat; sources are one line while streaming
          (Phase 5).
      - Content detail
        - P Unit-type header, provenance, Read in Context, the markable
          passage, Topics, the missing-passage state, the bookmark toggle.
        - D No "Added to bookmarks" snack bar: the filled glyph is the state.
        - D Flutter's list of a work's units (`sourceId`) has no caller; the
          reader is that view.
        - P (2026-11-13) Share the whole passage (title, text, "— work",
          "Shared from Council app", `PassageCitation.sharedPassage`). Flutter
          copies it to the clipboard; here it is the share sheet, which has
          Copy. Hidden while verses are selected, so one Share shows.
      - Note editor
        - P Read-only quotation, capped, with reference · work and Open
          Passage; no Save button; an untouched new note removed; Delete
          confirmed; placeholder; autofocus after Note.
        - D No "Copy the passage" button: the quotation is selectable text,
          and Share sends quotation, reference and note.
      - Notes
        - P Notes and Highlights lists, captions and swatches, opening the
          editor or the passage, delete confirmed, empty states, pull to
          refresh. The search field is new.
      - Onboarding
        - P Three steps, Creeds & Confessions preselected, "N selected · X to
          download", Skip and Back, catalogue error with Try Again, the
          backend choice (Phase 6).
        - D The backend is set up inside the step rather than through "Set
          up the Ollama connection" / "Add your API key", and downloads
          carry on behind Start Reading rather than blocking (Phase 6).
      - Read
        - P Shelf by branch and tradition, Pinned with its placeholder, pin
          and star by swipe or menu, Starred Only (not kept), Collapse All,
          collapsed by default, filter by title, author and tradition, empty
          states, Add More to Your Library, reload on pack changes.
        - D Return no longer searches inside the texts: "Search Passages
          for …" hands the words to the Search tab, whose results open the
          reader at the hit (Phase 4).
        - P (2026-11-13) Search finding nothing: Flutter's "Nothing found in
          what you have installed." with Browse Collections.
      - Settings
        - P Theme, Font Size, Content Packs, AI Backend, Show Citations,
          Updates (automatic check, version, Check Now, up to date, the
          platform's footer), Show Onboarding, Reset All Settings.
        - D Font Size scales the reading text only, not every screen. The
          rest of the app follows Dynamic Type (Phase 3: `font_size` is a
          multiplier on the Dynamic Type body size).
          **Changed 2026-12-11** (PR #141): Font Size now scales the whole
          app on iPhone, iPad and Mac, as in Flutter. On iPhone and iPad it
          moves the system text size up or down from the reader's own.
        - P (2026-11-13) The about footer: About shows the library's size
          (`Library.stats()`, "1 source · 1,189 passages") and says what
          Council is for.
      - Source reader
        - D One continuous scroll, not a page per section with an "N of M"
          pager (Decisions: Reader).
        - P Resume where the reader stopped, open at a unit, Contents with
          filter, book grids and the current section, the empty work, font
          size.
        - P Tap to select; Copy, Share, Highlight (five colours, Remove),
          Note and Ask; the count; "Copied" (spoken by VoiceOver).
      - Theme
        - P System, Light and Dark, every catalogue theme with its preview
          and check (Phase 2).
      Count: 20 ported (3 of them on 2026-11-13, checked in the iPhone 18
      Pro simulator; the Mac built, not looked at), 0 missing, 10
      different.
- [x] TestFlight beta on iPhone and iPad: build 2026.12.9 (9) uploaded
      2026-12-10 (PR #127 fixed the first upload's ONNX Runtime minimum-OS
      mismatch). The Mac is deliberately not on TestFlight: it ships as a
      notarised DMG with its own updater, unsandboxed, and Mac TestFlight
      would need a sandboxed App Store build.
- ([#229](https://github.com/SpencerSmithSite/council/issues/229)) Submit as the next version of the existing App Store app. Re-enter the
      subtitle, since a new version can clear it. Captain set the listing in
      App Store Connect on 2026-12-11: name "Council - Bible Study", subtitle
      "Christian & Theology Research" (the store only; the app keeps its own
      name and tagline).
      Before submitting, checked 2026-12-13 against App Review's current
      rules:
      - [x] No update offer on iPhone and iPad: it opened TestFlight, which
            App Review rejects in a store build, and the App Store updates
            the app itself. `updateLaunchOffer()` and Settings' Updates
            section are Mac only; the version is in About.
      - [x] A privacy manifest (`Council/Resources/PrivacyInfo.xcprivacy`):
            no tracking, nothing collected, and the reasons for
            `UserDefaults`, file timestamps and free disk space.
      - [x] Guideline 5.1.2(i): the first question to each cloud AI asks
            first and names the company (`CloudConsent`, both apps).
      - ([#229](https://github.com/SpencerSmithSite/council/issues/229)) App Store Connect: a privacy policy URL (a page of its own, not
            the docs page's section), the App Privacy answers, the age
            rating questions, iPhone 6.9" and iPad 13" screenshots, and
            review notes saying Apple Intelligence answers with no key.
      - ([#229](https://github.com/SpencerSmithSite/council/issues/229)) On a real iPhone or iPad: the Flutter install's data carrying
            across (Phase 7), and a VoiceOver pass (Phase 3).
- [x] Notarised DMG release; `updates.json` and the site download page
      updated. Done with 2026.12.9 (2026-12-10).
- [x] Remove `ios/` and `macos/` from the Flutter project and its CI, delete
      `GlassSurface` and the Apple-imitation theme code, and update the release
      process docs. Done 2026-12-11, after TestFlight approved 2026.12.9 (9):
      the folders, the `liquid_glass_widgets` dependency, `GlassSurface`, the
      Cupertino icons and page transitions and the Apple branches of the theme
      are gone (`glass.dart` is now `floating_insets.dart`, `glass_controls.dart`
      is `floating_controls.dart`, and `GlassBubble`, `GlassComposer` and
      `AppleMetrics` are `FloatingBubble`, `FloatingComposer` and
      `ChromeMetrics`). `applePalette` stays, for the theme golden. CI never
      built Flutter for iOS or macOS, so no workflow changed beyond comments.
      The search goldens now run on the Linux desktop build. The release steps
      for every platform are in `RELEASING.md`.

## Ongoing rule after launch

Any feature or ranking change lands in both apps, or is recorded in TODO.md as
deliberately platform-specific. The golden tests catch drift in search and
packs; nothing automatic catches drift in features, so this rule has to.

## Risks

- **Foundation Models' context window** is small. Retrieval context must fit,
  as it already has to in the Flutter bridge. Port that budget logic.
- **MLX memory on older iPhones.** Gate the model choice on device memory.
- **Two codebases for one person.** The parity rule above, plus keeping
  CouncilCore small and well-tested, is the mitigation. The Rust option stays
  available if the Swift copy of the core starts drifting from the Dart one.
