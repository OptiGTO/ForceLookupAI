# ForceLookupAI

> **English** | [한국어](README.ko.md)

Turn macOS **Force Click** (deep trackpad press) into an instant AI lookup popover backed by **any local AI CLI** — including `claude`, `agy`, `codex`, `opencode`, `ollama`, `gemini`, `llm`, or your own shell scripts.

Built in pure native **Swift + AppKit + SwiftUI** (no Electron, no Xcode required — compiles with Swift Command Line Tools).

---

## Demo

[![ForceLookupAI Demo](docs/demo-preview.png)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)

> **[▶ Watch full HD demo video (MP4, 0:23)](https://github.com/OptiGTO/ForceLookupAI/releases/download/v0.1.0/ForceLookupAI-demo.mp4)**

---

## Features

- **Universal Force Click Detection (`CGEventTap`)**
  - Detects both native **Stage 2 Force Click** / **QuickLook** events and configurable **Stage 1 firm-press pressure thresholds** (default `0.70`) with haptic feedback — so it works even inside Chrome, VS Code, Terminal, and Electron apps where native macOS Look Up does not engage.
  - Supports **standalone Force Click** (replaces native Look Up) or **modifier coexistence** (`⌥` / `⌘` / `⌃ + Force Click`), plus a **global hotkey (`⌥⇧Space`)** for external mice.
  - Per-app exclusion list (e.g. Figma, Photoshop, Blender).
- **3-Tier Context Extraction**
  1. **Selected Text**: Accessibility `AXSelectedText` with safe clipboard backup/restore (`Cmd+C`) fallback.
  2. **Cursor Word + Enclosing Sentence**: `AXUIElementCopyElementAtPosition` + `AXRangeForPosition` + Apple `NaturalLanguage` (`NLTokenizer`) to extract both the clicked word and its surrounding sentence context. Auto-enables `AXEnhancedUserInterface` for Chromium/Electron apps.
  3. **Optional On-Device Vision OCR**: `ScreenCaptureKit` + `VNRecognizeTextRequest` around the cursor for images, video subtitles, and scanned PDFs (opt-in in Settings).
- **Pluggable CLI Provider Engine (`~/.config/forcelookup/providers.json`)**
  - Not locked to any single AI vendor or API key — reuse your existing CLI subscriptions or local models.
  - Input modes: `argTemplate` (`{{prompt}}`, `{{text}}`, `{{context}}`, `{{model}}`), `stdin`, `tempFile`.
  - Output parsers: `plainText` (real-time streaming + ANSI stripping), custom `ndjsonPath` (dot-path extractors), plus built-in structured parsers for `claude`, `agy`, and `codex`.
  - GUI provider editor with one-click **Test Run** and latency (TTFT) readout.
- **Native macOS Look Up UX & Bilingual (`EN` / `KO`) Switcher**
  - Non-activating frosted-glass `NSPanel` popover (never steals focus from your active app until you click the follow-up input).
  - Instant **`EN` ↔ `KO`** switcher in the popover header, menu bar, and Settings (defaults to **English**; updates both UI and built-in prompt presets).
  - `[Word | Sentence]` toggle, customizable action presets (`Auto`, `Translate`, `Explain`, `Nuance`, `Code & Tech`), live Markdown streaming, inline follow-up chat, persistent window size, copy, and in-memory LRU cache.

---

## Requirements

- macOS 14.0+ (Sonoma or newer) on Apple Silicon or Intel with a Force Touch trackpad (or external mouse via global hotkey)
- Swift Command Line Tools (`xcode-select --install`) — full Xcode is **not** required
- At least one installed CLI tool (e.g. `claude`, `agy`, `codex`, `opencode`, `ollama`, `gemini`, `llm`, or a custom script)

---

## Using the lookup window

- Drag a corner or edge, or use the diagonal arrows menu for **Compact**, **Default size**, or **Large**. The app remembers the last size across launches.
- Click outside the panel or use **×**, **Esc** or **⌘W** to close the lookup. The menu bar app stays running. Immediately after a lookup, ⌘W targets the panel. Typing in another app returns ⌘W to that app. When another app has focus, it also receives Esc.
- Select several paragraphs on the web or in a PDF and press **⌥⇧Space**, or Force Click the selection. A stage-2 press at the end of a drag checks the selection on mouse-up. Click the character count or disclosure arrow to read the full source.
- The app checks web and PDF selections before looking up a word. With clipboard access enabled in **Extraction · Diagnostics**, a temporary ⌘C checks for a more complete selection. Image-only scans need OCR.
- Click the pencil or use **⌘E** to edit. Press **Return** to submit or **Cancel** to keep the previous result. Draft follow-ups while reading and send when the answer is complete.
- New text preserves your scroll position. Wide tables and code blocks scroll horizontally. The top copy button copies the full answer as Markdown. Code and follow-up answers also have individual copy buttons.
- Use `$…$` or `\(…\)` for inline math and `$$…$$` or `\[…\]` for display math. SwiftMath renders equations locally with bundled fonts. Long equations scroll horizontally. Code and copied answers retain the original LaTeX.
- With the window focused, **⌘R** retries the initial response, **⌘.** stops generation and **⇧⌘C** copies the full result.

## Quick Start

```bash
git clone https://github.com/OptiGTO/ForceLookupAI.git
cd ForceLookupAI
./scripts/bundle.sh release
open /Applications/ForceLookupAI.app
```

### Granting macOS Permissions (First Run)

1. Open **System Settings → Privacy & Security → Accessibility** and enable **ForceLookupAI**.
   - Enable only the installed copy in Applications. Force Click detection and the global shortcut pause while System Settings is frontmost or another copy is running. Access is checked again when you switch back. If an ad-hoc rebuild needs a new grant, quit the menu bar app before removing its entry and adding the installed copy. Store backups as ZIP archives.
2. *(Recommended)* If Force Click events aren't received on your macOS version, also add `/Applications/ForceLookupAI.app` under **Privacy & Security → Input Monitoring**.
3. *(Optional)* Only enable **Screen Recording** if you turn on Vision OCR fallback in Settings.

> **Coexisting with native macOS Look Up**
> - Either switch **Trigger Mode** to **`⌥ + Force Click`** in the menu bar, or
> - In **System Settings → Trackpad → Point & Click**, change **Look up & data detectors** to *Tap with three fingers* or *Off* while keeping **Force Click and haptic feedback** enabled.

---

## Connecting Any CLI (`providers.json`)

Add or edit CLIs visually in **Settings → CLI Providers**, or edit `~/.config/forcelookup/providers.json` directly:

```json
{
  "id": "ollama-qwen",
  "name": "Ollama (Qwen)",
  "icon": "desktopcomputer",
  "enabled": true,
  "executable": "ollama",
  "args": ["run", "{{model}}"],
  "model": "qwen2.5:7b",
  "inputMode": "stdin",
  "outputParser": "plainText",
  "followUpMode": "inlineHistory",
  "followUpArgs": [],
  "env": {},
  "timeoutSeconds": 90,
  "stripAnsi": true
}
```

For CLIs that stream custom JSONL/NDJSON, set `"outputParser": "ndjsonPath"` and specify dot-separated paths in `"ndjsonRule"`:

```json
"outputParser": "ndjsonPath",
"ndjsonRule": {
  "deltaPaths": ["choices.0.delta.content", "delta.text"],
  "finalPaths": ["result.response", "message.content"],
  "sessionIdPaths": ["session_id", "conversation_id"],
  "errorPaths": ["error.message", "error"]
}
```

---

## CLI Diagnostics & Testing

Detailed event logging starts off. Turn on **Record Events** in **Extraction · Diagnostics** to inspect pressure events and extracted text in memory. The live log holds the last 100 entries. Startup and trigger configuration messages still go to `~/.config/forcelookup/debug.log`. Older log files are left intact.

```bash
# List detected CLI providers and resolved paths
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --list-providers

# Stream-test a specific provider
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --test-provider claude "Explain 'serendipity' in one sentence."

# Run live Force Click + AX extraction diagnostics in terminal
/Applications/ForceLookupAI.app/Contents/MacOS/ForceLookupAI --diagnose

# Run unit tests
swift test
```

---

## License

MIT — see [LICENSE](LICENSE).
