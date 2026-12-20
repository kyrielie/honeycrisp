# Honeycrisp framework (target design)

Status: target design. Layers L0 to L3 for flowing formats are largely built (the table in section 2 says where each file sits); paged formats (PDF, CBZ), MOBI conversion and the capability
model (C9) are not. `ARCHITECTURE.md` describes what the code does today; this file
describes what it should become and the rules that keep it there. `docs/ROADMAP.md` says in what
order. Where this file and the code disagree, the code is current and this file is the goal.

Why this file exists: the app grew feature by feature on one reading surface, so layers, contracts
and ownership were implicit. The result was bugs that come from missing contracts (offset drift,
duplicated URL rewriting, style stripping that loses meaning) and plans that conflicted with each
other. This document makes the structure explicit so each change has a home, a contract and a test.

## 1. Product

Honeycrisp is a native macOS reader for local files, built with AppKit and WebKit (pure AppKit `@main` on
`AppDelegate`, no SwiftUI). It reads flowing text formats (EPUB, HTML, Markdown and plain text today; MOBI/AZW3
through conversion later) and fixed-page formats (PDF, CBZ, not built). One window per open book. No library view.

Principles, in priority order. When two conflict, the earlier one wins.

1. Reading comes first: position is never lost, text is legible, themes never reduce contrast below
   the floor.
2. Data is never destroyed: stored data survives bad entries, downgrades and layout changes.
3. Book content is untrusted input, always.
4. Respect the book, own the reading experience: keep the book's meaning-bearing styling, override
   only the properties the user controls.
5. Small and native: AppKit and WebKit, few dependencies, no background services.

Non-goals: library view, cross-book search, quote sharing, translation, cloud or AI voices, sync,
export, statistics, per-window or per-book reading mode. A proposal that needs one of these is a
product change and must go through the admission checklist in section 6, not slip into a milestone.

## 2. Layers

```
 L5  Shell        windows, menus, toolbar, sidebar, settings, popovers          AppKit
 L4  State        Locator, history, bookmarks, navigation history, settings    pure Swift + UserDefaults, theme files
 L3  Surface      FlowingSurface (WKWebView host) | PagedSurface (PDFKit/images) WebKit, PDFKit
 L2  Content      sanitize, transform, style layers, text extraction            pure Swift (+ SwiftSoup)
 L1  Publication  format-neutral model: metadata, resources, reading order, TOC pure Swift
 L0  Format       EPUB, Markdown, TXT, PDF, CBZ, MOBI->EPUB adapters            Foundation, ZIPFoundation, PDFKit
```

Dependency rule: a layer imports only from layers below it. L0 to L2 import no AppKit and no WebKit
(PDFKit is allowed only in the PDF adapter and `PagedSurface`). L3 never reads `UserDefaults`; it
receives settings as values. L4 never touches the DOM; it speaks only in `Locator`. L5 never parses
a book.

Cross-cutting: Settings (L4, one source of truth), Persistence (L4, versioned and durable), Trust
(enforced at L2 and L3), Tests (section 5).

### Where the current code sits

| Today | Layer(s) | Target home |
|---|---|---|
| `Parsing/EPUBParser.swift` (unzip, OPF, DRM, landmarks), `Parsing/TOCParser.swift`, the importers and `BookFormat` | L0 | `Format/*` |
| `Parsing/EPUBPackage.swift` | L1 | `Publication` |
| `Content/*` | L2 | `Content` (already split; `EPUBParser.searchResults` and `speechText` forward to `ChapterSearch`) |
| `Reader/FlowSurface.swift`, `FlowDocumentBuilder.swift`, `EPUBResourceSchemeHandler.swift`, `ReaderStyles.swift`, `ReaderScripts.swift`, `PaginationEngine.swift`, `PaginationJS.swift`, `ChapterHost*.swift` | L3 | `Render/Flowing` |
| `Reader/ReaderViewController.swift` (state, navigation, speech, search host, toolbar, settings reaction) | L3, L4, L5 mixed | shell controller plus session objects; extract by contract, not by size |
| `History/*`, `Settings/SettingsManager.swift`, `Settings/ThemeStore.swift`, `Settings/ThemeFileCodec.swift` | L4 | `State` |
| `Settings/*Controller`, `Sidebar/*`, `App/*`, `Reader/BookInfoViewController.swift` | L5 | `Shell` |

The split is mechanical and behavior-neutral, done one layer boundary at a time (roadmap M1, M3,
M5; the `EPUBParser` split landed in M5 pass 7). Do not reorganize directories ahead of the contract that justifies it.

## 3. Contracts

Each contract has one owner, one definition and at least one test. Changing a contract means:
update this section, bump any persisted version, add or change a test, say so in the PR.

### C1. Locator (the only currency between L3, L4 and L5)

```
Locator = flow(resource: Int, offset: Int, layout: Int, fraction: Double)
        | page(index: Int)
```

- `resource` is the zero-based reading-order index. `offset` is the UTF-16 length of text-node
  characters before the position, in DOM order, within that one resource's rendered content.
  `layout` is the version of that definition. `fraction` is the position inside the resource from
  0 to 1, stored as the fallback.
- Restore rule: if the saved `layout` equals the current one, seek by `offset`. Otherwise seek by
  `fraction`. Implemented in `Locator.flowRestoreTarget`, reading `anchorLayout`.
- Book progress is derived, never stored as truth: weighted by known text length per resource,
  falling back to resource byte size until lengths are known. Do not derive it from total scroll
  height (estimated heights made global percentages unstable in the Sumra reference).
- Bump `layout` whenever sanitizing, transforming or extraction changes which characters count.

### C2. Offset parity

One definition of an offset exists: the text-node walk performed by the page script on the live DOM.
Swift-side extraction (search, speech, length estimates) must produce identical offsets for the
same served chapter. Enforced by a parity test that loads synthetic chapters in a real `WKWebView`
and compares JS offsets with Swift offsets, including entities, supplementary Unicode, whitespace
and self-closing tags. Any change to L2 output requires this test to pass.

The walk counts every text node under its root, including text that CSS or the `hidden` attribute does not display. Hiding an element therefore never changes offsets; deleting text always does. The walk is rooted at one chapter, never at a whole multi-chapter document: in `MergedDocumentStrategy` at that chapter's `section[data-resource]` (with zero wrapper text nodes around the chapter markup), and in `ChapterDocumentStrategy` at `document.body`. All four strategy cells report identical 0-delta `(resource, offset)` matching `ChapterText` (`EPUBAnchor.currentLayout = 3`).

### C3. Publication and chapter shape

- `Publication` (L1): metadata (title, authors, language, identifiers), reading-order resources,
  TOC tree, cover reference, and a `kind`: flowing or paged.
- Flowing resource: an id, a href, a media type, and a way to obtain bytes. The Content layer turns
  it into a served chapter. Markdown and plain text are converted to chapters at L0; MOBI and AZW3
  are converted to a temporary EPUB at L0. Nothing above L1 knows the original format.
- Single-file sources (HTML, TXT, Markdown, legacy MOBI) are split into chapters at L0 (roadmap R22). Chapter bodies enter L2 as bytes plus a media type; EPUB XHTML is parsed as XML, everything else as HTML, and L2 emits one canonical HTML serialization.
- Paged publication: a page count, per-page rendering owned by the paged surface, an optional
  outline. PDF and CBZ are paged. A paged publication is not forced into the chapter shape.
- The abstraction is narrow: it carries only what L2 to L5 read. Add a field when a second consumer
  needs it, not before.

### C4. Style cascade (flowing content)

Order inside each chapter document: (1) app reset, minimal and defensive (box sizing, image and
table containment); (2) the book's own styles, left intact; (3) the user layer.

The user layer owns exactly these properties: font family, base size, text and background color,
line height, link colors, body width and margins, image size, and the optional text alignment,
hyphenation, paragraph spacing and bold weight. It sets them through CSS variables.

It never touches: italics, bold, small caps, underline, `white-space`, centered or right-aligned
text, `display`, text direction, list styles.

Mechanism for the optional properties: element-type selectors without `!important`
(for example `p { text-align: var(--reader-text-align) }`). A book's class or inline rule is more
specific and wins, so centered verse and titles survive. Verify in a rendered fixture before
relying on it. Owned properties that must win (font family, color) use `!important` and `revert`
on descendants.

Two document models coexist under `FlowSurfaceController` (amended R20, R21): in `ChapterDocumentStrategy` (One Chapter at a Time scroll and Paged columns), each chapter is its own document served through `ServedChapter`, and in `MergedDocumentStrategy` (Dynamic and Full Book continuous scroll), chapters share one document as `<section class="hc-chapter hc-slot" data-resource="{N}">` with ids namespaced as `hc-r{N}-{id}`. Both strategies run L2 style harvesting (`harvestStyles = true`) and strip raw `<style>` and stylesheet `<link>` elements so user font size, alignment, and spacing overrides behave identically across Scroll and Paged modes. Geometry is never harvested.

### C5. Flowing surface

`FlowingSurface` is the single L3 protocol that `ReaderViewController`, state, search, and speech talk to, with zero runtime downcasts. It has one concrete implementation, `FlowSurfaceController`, which owns `WKWebView` configuration, `EPUBResourceSchemeHandler`, cosmetics, restore state, `HostCommands`, `HostEvents`, and the shared `honeycrispHost` JS core.

Properties `FlowSurfaceController` provides across all strategies:

- Isolation of the book from the app: author scripts do not run, resources load only through the app scheme, links and navigation follow one policy (C6).
- Positions are `(resource, offset)` (C1, C2) with exact 0-delta parity. Mounting or prepending content above the viewport does not move the visible text (`LayoutSettleGuard`).
- Relative resource URLs resolve to the app scheme: by the browser in `ChapterDocumentStrategy`, by L2 per section in `MergedDocumentStrategy`. No regex rewriting.
- Cosmetic settings patch live without reload; structural settings re-render and restore the `Locator` (C8).
- One residency primitive (`ensureResident(resource) async`) guarantees target chapter availability before navigation, fragment jumps, search hits, speech highlights, or annotations.

Two strategies sit underneath `FlowSurfaceController` (amended R20):

- `MergedDocumentStrategy(mount: .windowed | .all)`: single HTML5 document with `<section class="hc-chapter hc-slot">` slots, zero iframes, and `harvestStyles = true`. `.windowed` (Dynamic, default) mounts 3 to 5 sections near the viewport via `/__app/section/{N}.html` with bounded memory and dynamic `pxPerByte` height calibration. `.all` (Full Book) mounts all sections upfront off the main thread for a native scrollbar on small/medium books, with a non-blocking notice on large books (>100 chapters or >4 MB).
- `ChapterDocumentStrategy(presentation: .scroll | .columns(geometry))`: one isolated chapter document at a time via `ServedChapter` with publisher stylesheets intact (`harvestStyles = false`). `.scroll` (One Chapter at a Time) provides seamless passive trackpad overscroll and keyboard chapter handoff with zero UI banners. `.columns(geometry)` serves Paged mode unconditionally, independent of the user's scroll-mode `FlowEngineKind` setting.

Both the multi-iframe `ChapterHostSurface` and the legacy `FlowSurface`/`ReaderScripts` stack are retired.

### C6. Trust boundary

- Book bytes are untrusted at every layer, including after sanitizing (defense in depth).
- L2 removes active content from chapters: `<script>`, `iframe`, `object`, `embed`, `base`, `meta http-equiv=refresh`, event-handler attributes, `javascript:`
  URLs. It uses a real parser, not regular expressions.
- L3 serves book resources only through the app's scheme handler. The handler resolves paths
  against the book root and rejects anything that escapes it, and it fixes the MIME type. It does
  not serve the network. External `http(s)` images are not loaded by default (roadmap R22). A response `Content-Security-Policy` is defense in depth once its enforcement is verified.
- Author JavaScript is off. The app's own scripts run in a separate content world or as user
  scripts. Verify the exact WebKit behavior on macOS 13 before building on it (roadmap section 6).
- Strings from a book are never interpolated into JavaScript; use
  `EPUBParser.javaScriptStringLiteral` (to be renamed when L2 splits).
- Values interpolated into CSS pass `ReaderCSSSanitizer`.
- Archive extraction relies on ZIPFoundation's containment checks (verified for 0.9.20). Entry-count
  and size limits are intentionally not enforced.

### C7. Persistence

- `UserDefaults` only, except themes (roadmap R19): one JSON file per theme in `Application Support/Honeycrisp/Themes`
  inside the app container, owned by `ThemeStore`. No database. Keys and files are owned by exactly one type.
- Theme files use the versioned `ThemeExport` shape. A file that is unreadable, corrupt or from a newer version is
  skipped and never rewritten. Reads come from an in-memory cache; writes are debounced and flushed on quit.
- Every stored record is versioned and decoded per element. A record that fails to decode is
  preserved and written back; a newer version than the app knows is never overwritten
  (`StorageQuarantine`).
- Records carry a format discriminator once a second format exists, so a PDF page locator is never
  decoded as a flow locator.
- File identity is the path, with a security-scoped bookmark. Moving a book orphans its position.
  This is a known and accepted limit.
- Retention is separate from display: history may retain more entries than the recents menu shows.

### C8. Settings

- `SettingsManager` is the only writer of `reader*` keys and the only caller of `ThemeStore`. Setters notify.
- A change is either cosmetic or structural. Cosmetic: patch CSS variables in all mounted chapters,
  no reload. Structural: re-render the mounted window and restore the `Locator`.
- Appearance (system, light, dark) is a setting, not a theme. A theme holds light and dark color
  sets plus typography. Reset functions and the "customized" check must include every new field.
- New persisted theme fields use `decodeIfPresent` with defaults.

### C9. Commands and capabilities

- Every user action is a command with a menu item, an optional rebindable shortcut and an enabled
  state. Toolbar buttons and menu items are views of the command, never separate code paths.
- A reading session declares capabilities: themeable, searchable, speakable, paginatable, has
  outline, supports bookmarks and back/forward. The shell enables or hides commands from the
  capabilities. PDF and CBZ simply lack some of them. No `if format == pdf` in the shell.

### C10. Chrome tokens

Window chrome (title, toolbar, materials, sidebar, popovers) reads from one small set of chrome
definitions in L5, so a platform generation (for example Liquid Glass on macOS 26) is added in one
place behind an availability check, and the reading surface is never restyled by it.

## 4. Data flow (target)

```
file -> L0 adapter -> Publication -> L2 pipeline (sanitize, transform) -> served chapter
     -> L3 host (+ style cascade, user layer) -> page script reports Locator
     -> L4 stores Locator, history, bookmarks -> L5 shows title, progress, menus
settings change -> L4 notifies -> L3 patches variables (cosmetic) or re-renders (structural)
search/speech  -> L2 text extraction (parity with C2) -> Locator -> L3 scrolls and highlights
```

## 5. Testing

| Level | What | Rule |
|---|---|---|
| Unit (pure) | Locator math, progress, sanitizer, navigation history, theme codec, history and bookmark durability | every pure type ships with tests |
| Pipeline | synthetic chapter fixtures in, expected served HTML and extracted text out | fixtures are generated in temp directories; never add real EPUBs |
| WebKit harness | parity (C2), style cascade (C4), host behavior (C5) in a real `WKWebView` | required before any L2, L3 or C4 change merges; `WebKitOffsetParityTests` and the per-section `ChapterPipelineParityTests` exist; one case in the former is still an `XCTExpectFailure` that predates M4a and is due for removal (roadmap 1.2 item 3, decision B1) |
| Device | local `samples/` runs recorded in `docs/compatibility-corpus.md` | observed outcome only, never copy book content |

A change to an untested area (`SettingsManager`, `KeyBinding`, `PaginationEngine`,
`ReaderViewController`, search UI) says so in the PR. The build environment may lack a macOS
toolchain; do not claim a build or test passed unless it was run.

## 6. Rules that keep it coherent

1. One home per concept. Locator is defined once (L4). Offsets are defined once (C2). Style
   ownership is defined once (C4). A second definition is a bug.
2. Admission checklist for any feature: which principle does it serve, which layer owns it, which
   contract does it touch, what is the test, what is the setting and its default, which non-goal
   does it brush against. A feature with no answer to "which layer" is not ready.
3. No abstraction without two consumers, except the contracts above, which exist because the plan
   already has two consumers (flowing and paged, search and speech).
4. Spikes are time-boxed, flagged, and have written exit criteria. The outcome is recorded as a
   decision in the roadmap, then the spike code is either promoted or deleted.
5. Documents: one design (this file), one plan (`docs/ROADMAP.md`), one code map (`INDEX.md`), one
   as-built description (`ARCHITECTURE.md`), the corpus (`docs/compatibility-corpus.md`), and
   rules for contributors (`CLAUDE.md`). Superseded documents are deleted, not archived; git keeps
   history. A milestone is not done until the affected document is updated.
6. Evidence over assertion. Mark anything unchecked as unverified. APIs, versions and package names
   are verified from docs or source before being relied on.
7. Persisted data changes ship with a migration or a defaulting decode, and a test.
