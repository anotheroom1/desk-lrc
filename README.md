# Desk LRC

Synced lyrics for the active media player, shown as a centred block on the
desktop and on the Noctalia lockscreen. The current line is drawn large and
bright; the surrounding lines are smaller and dimmed, following the look of
wyt4r's `LyricsWidget.qml`.

## Plugin

| Field | Value |
| --- | --- |
| ID | `anotheroom/desk-lrc` |
| Entries | Service: `service`; Desktop widget: `desktop`; Bar widget: `bar`; Control panel: `panel` |
| Plugin API | `52` (requires Noctalia 5.7.0 or newer) |

The headless `service` follows the active MPRIS player, reads a sidecar
`.lrc`/`.elrc` file next to local tracks, or looks lyrics up online, caches the
result under Noctalia's plugin data directory, and publishes them as the
`lyrics` plugin state. The `desktop` entry renders the lines, the `bar` entry
is a microphone button that toggles the `panel` control panel.

## Install

For local development, put or link this directory under Noctalia's local plugin
source and enable it:

```sh
mkdir -p ~/.local/share/noctalia/plugins
ln -sfn /home/anotheroom/Projects/git/desk-lrc ~/.local/share/noctalia/plugins/desk-lrc
noctalia msg plugins list
noctalia msg plugins enable anotheroom/desk-lrc
```

Otherwise add a `path` source pointing at a directory that contains this plugin
as a subdirectory:

```sh
noctalia msg plugins source add desk-lrc path ~/Projects/git
```

Edits to `.luau` files hot-reload; manifest changes are picked up on the next
config reload.

## Desktop and lockscreen

Add the **Desk LRC** widget from the desktop widget editor, or configure it by
hand. The same `desktop_widget` entry can be placed on the lockscreen under
`[lockscreen_widgets]`.

```toml
[desktop_widgets.widget.desk-lrc]
type = "anotheroom/desk-lrc:desktop"
output = "eDP-1"
cx = 960.0
cy = 540.0
box_width = 640.0
box_height = 220.0
rotation = 0.0
enabled = true

[lockscreen_widgets.widget.desk-lrc]
type = "anotheroom/desk-lrc:desktop"
output = "eDP-1"
cx = 960.0
cy = 540.0
box_width = 640.0
box_height = 220.0
rotation = 0.0
enabled = true
```

Noctalia's desktop-widget editor owns the widget's position and size; the
widget only renders its content.

## Bar button and control panel

Add **Desk LRC** as a bar widget (`type = "anotheroom/desk-lrc:bar"`). It is
just a microphone glyph button that toggles the control panel
(`anotheroom/desk-lrc:panel`); lyrics are only shown by the desktop widget.
The glyph uses the primary color while the panel is open. The panel can also be
opened directly:

```sh
noctalia msg panel-toggle anotheroom/desk-lrc:panel
```

The panel uses `dismiss_on_outside_click = true` (the default) so clicking empty
desktop or outside the panel closes it. Escape and the Close button also dismiss
it.

The control panel shows the current track, lyric and translation status, and
provides runtime controls without editing Noctalia's settings file:

- **Show Lyrics** — hides/shows the desktop/lockscreen lyric block (`ui_visible`).
- **Show Romanization** — hides/shows the romanization row at runtime (`show_romanization_override`); the romanization is still generated while `ai_romanization` is on.
- **Show Translation** — hides/shows the translated row at runtime (`show_translation_override`).
- **Active Line** slider (1–15) — which visible row shows the active lyric line (clamped to `visible_lines`; default `2`).
- **Lyric Spacing**, **Element Spacing**, and **Romanization–Translation Spacing** sliders (0–64 px) — adjust spacing between lyric lines, between elements inside a lyric, and between the romanization and translation rows.
- **AI Translation** button (**Translate**) — requests a translation from the AI for the current track once. Cached translations are still shown when available. While the request runs the button reads **Translating…** and is disabled.
- **Auto Translate** toggle — when enabled, automatically requests a translation when the current track's lyrics become ready and for new tracks, once per track/lyrics/language (runtime override `auto_translate_override`). The persistent default is the `auto_translate` plugin setting.
- **Text Outline** — overrides the desktop widget's `text_outline` at runtime.
- **Outline Width** slider (0–8 px) and **Outline Color** button (opens Noctalia's color picker) — override the outline at runtime.
- **Language** — overrides `translate_language` at runtime.
- **Offset** slider — absolute offset from `-3000` to `+3000` ms (step 50 ms), plus a **Reset** button (sets it to `0` for the current track).
- **Search Lyrics** — search by title/artist across LRCLIB, NetEase and the custom provider (when its URL contains `{query}`); click a result to use it for the current track. The chevron button on the Search Lyrics header minimizes/expands the search input and results (`search_collapsed` in plugin state).
- **Copy** — copies the current line (translation if present, otherwise original).
- **Re-translate** — invalidates the current track's AI translation cache and requests a fresh translation.
- **Settings** — opens this plugin's page in Noctalia settings (`noctalia.openSettings()`).
- **Close** — closes the panel.

Runtime overrides live in `noctalia.state` (`ui_visible`,
`translate_language_override`, `text_outline_override`,
`text_outline_width_override`, `text_outline_color_override`,
`show_romanization_override`, `show_translation_override`,
`active_line_override`, `lyric_gap_override`, `element_gap_override`,
`translation_gap_override`) and are cleared when Noctalia restarts. The desktop
widget and service watch these override/request keys directly, so control-panel
changes apply immediately instead of waiting for the 250 ms poll. Permanent defaults stay in the plugin/desktop-widget
settings. One-shot actions (Translate, Re-translate, offset, search, selecting
a search result) are sent through `control_request` / `search_request` /
`lyric_select_request`.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `font_size` | `int` | `22` | Text size of the active line in pixels (8–96). |
| `inactive_font_size` | `int` | `16` | Text size of the surrounding lines in pixels (6–96). |
| `width` | `int` | `640` | Width of the lyric block in pixels (100–4000). |
| `visible_lines` | `int` | `5` | Number of lyric rows in the clipped viewport (1–15). |
| `lyric_gap` | `int` | `18` | Vertical spacing between lyric lines in pixels (0–64). |
| `element_gap` | `int` | `0` | Vertical spacing between elements inside one lyric (original, romanization, translation) in pixels (0–64). |
| `translation_gap` | `int` | `0` | Extra spacing between the romanization row and the translation row in pixels (0–64). |
| `max_lines` | `int` | `3` | Maximum visual lines per lyric element (1–6). Lines wrap when they exceed `width`; wrapping is visual only and the service/AI still receives the original single lyric line. |
| `active_line` | `int` | `2` | Which visible row (1-based) shows the active lyric line (1–15, clamped to `visible_lines`). |
| `active_color` | `color` | `#ffffff` | Color of the active line. |
| `inactive_color` | `color` | `#d5d5d5` | Color of the surrounding lines (matches `Qt.darker("#ffffff", 1.2)`). |
| `text_outline` | `bool` | `true` | Draw an outline behind each lyric line. |
| `text_outline_width` | `int` | `2` | Outline thickness in pixels (0–8); 0 disables the outline. |
| `text_outline_color` | `color` | `#000000` | Outline color. |
| `font_family` | `string` | `Monocraft` | Font family. The bundled `fonts/Monocraft.ttf` is loaded when available. |
| `animate` | `bool` | `true` | Animate line changes and the widget appearing/disappearing. |
| `hide_when_no_media` | `bool` | `true` | Hide when no media player is active. |
| `hide_when_idle` | `bool` | `false` | Hide while the player is paused or stopped. |
| `hide_when_loading` | `bool` | `true` | Hide while lyrics are being looked up. |
| `hide_when_no_lyrics` | `bool` | `true` | Hide when no lyrics are found or the track is instrumental. |
| `translation_mode` | `select` | `below` | `below` shows the translation under each line; `replace` shows the translation instead of the original when available. |
| `translation_font_size` | `int` | `12` | Text size of translated lines shown below the original (6–96); scales with the lyric line's active/inactive size. |
| `translation_color` | `color` | `#a8a8a8` | Color of translated lines in `below` mode. |
| `show_translation` | `bool` | `true` | Show the translated row; can also be toggled at runtime from the control panel. |
| `romanization_font_size` | `int` | `12` | Text size of the romanization line (6–96); scales with the lyric line's active/inactive size. |
| `romanization_color` | `color` | `#c0c0c0` | Color of the romanization line. |
| `show_romanization` | `bool` | `true` | Show the romanization row; can also be toggled at runtime from the control panel. |

## Lyrics providers and search

Plugin-level settings control which automatic providers are used and add an
optional custom provider:

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `provider_lrcmux` | `bool` | `true` | Use lrcmux |
| `provider_lyricsplus` | `bool` | `true` | Use LyricsPlus |
| `provider_lrclib` | `bool` | `true` | Use LRCLIB (also used by manual search) |
| `provider_kugou` | `bool` | `true` | Use KuGou |
| `provider_netease` | `bool` | `true` | Use NetEase (also used by manual search) |
| `custom_provider_url` | `string` | empty | Optional URL template asked before the built-in providers |

Custom provider URL placeholders (values are URL-encoded):
`{title}`, `{artist}`, `{album}`, `{duration}` (seconds) and `{query}`
(title + artist). The response can be raw LRC/text or JSON containing
`syncedLyrics` (or `lyrics` / `lrc`), `plainLyrics` (or `plain`),
`instrumental`, and optionally `duration`. Example:

```toml
[plugin_settings."anotheroom/desk-lrc"]
custom_provider_url = "https://lyrics.example.com/api?title={title}&artist={artist}&duration={duration}"
```

A miss falls back to the normal provider chain. Include `{query}` in the URL
to make it appear in the control panel's **Search Lyrics** results too.
Manual search returns metadata rows from LRCLIB, NetEase and the custom
provider; picking a row applies those lyrics to the playing track immediately,
stores them in `<pluginDataDir>/manual.json`, and takes precedence over later
automatic lookups for that track. All providers are switches: turning one off
skips it in the chain.

## AI translation

AI translation lives in the service and uses an **OpenAI-compatible**
`/chat/completions` endpoint. By default it is request-only: pressing
**Translate** in the control panel sends the current lyric lines and asks for a
JSON array of translated strings with the same length and order. When
**Auto Translate** is enabled (`auto_translate` setting or the panel toggle),
the service automatically makes the same request once when a track's lyrics
are ready (and for each new track); cached translations are still shown when
available (`translations.json`). Auto mode does not loop on failure: a failed or
incomplete attempt is marked done for that track result and the normal 30 s
failure backoff applies. While a request is in flight the original lyrics keep
showing; when it completes the widget receives the same timed lines with an
extra `translation` field per line. **Re-translate** drops the cached translation
for the current track before requesting again.

Plugin-level settings (Settings → Plugins → gear on **Desk LRC**):

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `translate_language` | `string` | `id` | Target language code or name sent to the prompt, e.g. `id`, `en`, `ja`, `Indonesian`. |
| `auto_translate` | `bool` | `false` | Automatically translate each new track once when its lyrics are ready. Can be overridden at runtime with the panel toggle (`auto_translate_override`). |
| `ai_base_url` | `string` | `https://api.openai.com/v1` | OpenAI-compatible base URL; the plugin appends `/chat/completions`. Works with OpenAI, OpenRouter, Groq, Ollama (`http://localhost:11434/v1`), etc. |
| `ai_api_key` | `string` (secret) | empty | Bearer token. Leave empty for local endpoints that do not require one. |
| `ai_model` | `string` | `gpt-4o-mini` | Model name sent to the endpoint. |
| `ai_prompt` | `string` | empty | Optional custom system prompt. Placeholders: `{language}`, `{count}`. Empty uses the built-in prompt. The required JSON output instruction is always appended. |
| `ai_reasoning_effort` | `string` | empty | Optional `reasoning_effort` sent to reasoning models (`none`, `minimal`, `low`, `medium`, `high`). Empty means automatic: `low` for model names containing `gpt-oss`, `none` for `:free` models on OpenRouter and Gemini models on `googleapis.com`, omitted otherwise. |
| `ai_romanization` | `bool` | `true` | Ask the AI to romanize lines in the configured romanization languages and show them between original and translation. |
| `romanization_languages` | `string_list` | Japanese, Korean, Chinese, Arabic, Hindi, Punjabi, Thai, Russian, Ukrainian, Serbian, Bulgarian, Belarusian, Kyrgyz, Macedonian | Languages that get romanization. Lines in other languages/scripts (including Latin-script lyrics) get no romanization and the extra row is not reserved when none of the lyrics has one. |

Translations are cached per track, target language, model, prompt,
romanization flag and romanization language list in
`<pluginDataDir>/translations.json` (same directory as `cache.jsonl`). Each
cache record holds the translated `lines` and `romanizations` arrays together.
A failed request is retried after 30 seconds; changing any plugin setting resets
that backoff. If the configured API fails, the widget keeps showing the original
lyrics unchanged.

If the AI response is truncated (for example `finish_reason = content_filter`
or a long response), the parser keeps every complete line that arrived and then
requests the missing lines automatically in smaller chunks (starting at 8 lines
for translations and up to 24 lines for romanization, halving on a chunk that
makes no progress, up to 24 retry requests). The cache
is updated after every chunk, so the widget shows the translation/romanization
as it fills in. A line that keeps failing is skipped, and the record is marked
`partial` so pressing **Translate** again retries only the missing lines. A
translation identical to the original line (other than short vocalizations
like "ooh" or "la la") is treated as missing and retried, so English lines are
translated too. Lines already in the target language (detected for Indonesian
and English from common words/affixes, and for other languages by script) are
not sent for translation and do not show a duplicate translation row. The
control panel can toggle translation and change the target
language at runtime without editing the settings file.

Privacy: when enabled, the lyric text of the playing track (and the configured
language/model) is sent to the API you configure. No API key or request body is
written to the Noctalia log. `[shell] offline_mode = true` stops new AI requests;
cached translations still display.

### Romanization

Romanization follows the layout of Metrolist's lyric view: each lyric can show
the original text, then a romanized line, then the translation. When
`ai_romanization` is on, the translation is requested first as a JSON array of
translated lines; the romanization is then requested separately in bounded
chunks of lines that need it (up to 24 lines per request) as a JSON array of
romanized strings. Identical lyric lines share one canonical romanization so a
repeated chorus stays aligned with the original. The prompt lists the configured
`romanization_languages` and instructs the model to return an empty string for
every line outside those languages (for example English or Indonesian lines get
no romanization). The desktop widget only reserves the romanization row when at
least one line in the current lyrics has one.

### Google Gemini

Gemini works through its OpenAI-compatible endpoint, so no extra plugin code
is needed.

Direct Google AI Studio (API key from Google AI Studio):
```toml
[plugin_settings."anotheroom/desk-lrc"]
translate_language = "id"
ai_base_url = "https://generativelanguage.googleapis.com/v1beta/openai"
ai_api_key = "<your-google-ai-studio-key>"
ai_model = "gemini-3.5-flash-lite"
```
Note: use Google's bare model id (no `google/` prefix). Model availability changes; check `https://generativelanguage.googleapis.com/v1beta/models?key=...` for models available to your key.
The plugin appends `/chat/completions`, so the effective URL is
`https://generativelanguage.googleapis.com/v1beta/openai/chat/completions`.

Through OpenRouter:
```toml
[plugin_settings."anotheroom/desk-lrc"]
translate_language = "id"
ai_base_url = "https://openrouter.ai/api/v1"
ai_api_key = "<your-openrouter-key>"
ai_model = "google/gemini-2.0-flash-001"
```

Example with a local Ollama server:

```toml
[plugin_settings."anotheroom/desk-lrc"]
translate_language = "id"
ai_base_url = "http://localhost:11434/v1"
ai_api_key = ""
ai_model = "qwen2.5:7b"
```

## Lookup and IPC

Lookup follows Noctalia's `shell.offline_mode` setting. Local sidecar `.lrc`
files win, then the optional custom provider, then the enabled built-in
providers from the official lyrics service. Results are cached in
`<pluginDataDir>/cache.jsonl`, per-track timing offsets are stored in
`<pluginDataDir>/offsets.json`, and lyrics chosen from the search panel are
stored in `<pluginDataDir>/manual.json`.

Cache, manual selections and translations are reused across plays even when the
player reports the same song with another `trackId` or a decorated/translated
title: the service matches the normalized title, artist and (when available)
duration. A cached manual selection or translation therefore still applies the
next time the same song is played under a different queue entry.

The service keeps the official `noctalia/lyrics` IPC commands, addressed to
this plugin:

```sh
noctalia msg plugin anotheroom/desk-lrc:service all offset -250
noctalia msg plugin anotheroom/desk-lrc:service all offset +250
noctalia msg plugin anotheroom/desk-lrc:service all offset reset
noctalia msg plugin anotheroom/desk-lrc:service all status
noctalia msg plugin anotheroom/desk-lrc:service all translate
noctalia msg plugin anotheroom/desk-lrc:service all retranslate
noctalia msg plugin anotheroom/desk-lrc:service all auto on
noctalia msg plugin anotheroom/desk-lrc:service all auto off
```

`auto on`/`auto off` set the same runtime override as the panel toggle.
Manual selections are loaded from the legacy `<pluginDataDir>/manual.json` and
from `<pluginDataDir>/manual/*.json`; new selections are written as one small
per-track file so saving does not re-encode the whole manual store.

## Differences from the QML widget

- Declarative `ui.*` has no QML `State`/`Transition` easing; animations are
  driven from `onFrameTick` with manual easing. The slide, show and hide
  timings approximate the original 350/400/200 ms transitions.
- `TextOutline` is recreated by stacking eight offset label copies behind each
  line (using overlapping fixed-width cells with a negative flex gap and
  paint-only `translateX`/`translateY`). Width (0–8) and color are configurable
  through the desktop widget settings and the control panel.
- Each lyric row is one line (`maxLines = 1`) with a fixed row height so rows
  can be slid and clipped predictably; very long lines are ellipsized.
- In `below` translation mode the row reserves the extra translation height
  even while the translation is still loading, so rows do not jump when it
  arrives.
- There is no separate plugin lockscreen entry type; the `desktop_widget` entry
  is placed under `[lockscreen_widgets]`.

## Credits

- Service, LRC parser, provider list, cache and offset handling are adapted
  from the MIT-licensed official `noctalia/lyrics` plugin
  (`noctalia-dev/official-plugins`).
- Layout and transitions follow wyt4r's `LyricsWidget.qml` in the dotfiles
  Quickshell configuration.
- Bundled font: [Monocraft](https://github.com/IdreesInc/Monocraft) by Idrees
  Hassan, licensed under the SIL Open Font License 1.1 (see
  `fonts/Monocraft-LICENSE.txt`).

## License

MIT
