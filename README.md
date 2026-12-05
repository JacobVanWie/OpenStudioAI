# OpenStudio AI

OpenStudio AI is a standalone, offline-capable graphical Lua editor for OpenComputers and OpenOS. It uses the OpenOS `component`, `event`, `keyboard`, and `filesystem` APIs directly; it does not depend on TherOS or a desktop UI toolkit.

## Install

On an OpenOS computer with an Internet Card, run:

```sh
wget https://raw.githubusercontent.com/JacobVanWie/OpenStudioAI/main/install.lua /tmp/openstudio-install.lua
lua /tmp/openstudio-install.lua
openstudio
```

The installer downloads each application file over HTTPS to a temporary sibling in its install directory, then renames it into place. It installs the launcher at `/usr/bin/openstudio.lua` and modules under `/usr/lib/openstudio`; it does not stage the full application in `/tmp`, which is often a small memory filesystem. No package manager, Pastebin, or third-party installer is used. To install from a branch before it is merged to `main`, edit the `branch` value near the top of `install.lua`.

Requires OpenOS, a screen, and a GPU. An Internet Card is optional and is only needed for AI requests. The installer does not need elevated network services beyond OpenOS's Internet API; writing to `/usr` may require a writable filesystem.

## Use

- Click **OPEN**, or click a file in the left browser. Use `..`, `+F`, `+D`, `R`, and `X` to navigate, create files/folders, rename, and delete. Deletion requires typing `DELETE`; deleting a directory is recursive, as in OpenOS.
- Edit in the main pane. Open up to six files as tabs; use the row-two arrows to switch tab groups, click a tab's `x` or use `Ctrl+W` to close it. `Ctrl+S` saves, `Ctrl+O` opens a path, `Ctrl+F` searches, `Ctrl+N` creates a file, `Ctrl+R` runs the active file, and `Ctrl+Q` exits. Arrow, Home, End, Page Up/Down, Backspace, Delete, Enter, and Tab are supported.
- Click **RUN** to execute the saved active file. Output and errors appear in a scrollable window; the active file's directory is temporarily added to Lua's module search path so sibling `require` calls work. Runtime tracebacks are retained for AI debugging, and the editor moves to the reported source line when one is available.
- Click **AI** for code explanation, review, generation, runtime debugging, or a proposed whole-file replacement. On the first request, choose an API adapter and endpoint, enter a model name and API key. The key is masked while entering and held only in memory for the current launch; it is never written to the settings file or application logs. Endpoint, adapter, and model settings are stored under `/home/.openstudio-ai`.
- AI actions send the active source, the request, and (for debugging) the last captured traceback. Up to three literal `require("module")` dependencies found beside the active file may also be included. Review the endpoint and provider privacy terms before sending code. A patch is displayed as a diff and is only copied into the editor after pressing `y`; it is not saved until you save the file.

AI adapters included:

| Adapter | Endpoint format |
|---|---|
| `openai-compatible` | Chat Completions JSON API, such as `https://api.openai.com/v1/chat/completions` |
| `anthropic` | Messages JSON API, such as `https://api.anthropic.com/v1/messages` |

Models and endpoints are entered by the user, not fixed by the application. New adapters can be registered through `openstudio.ai.registerProvider`, implementing `encode`, `decode`, and `headers`.

## Hardware and offline behavior

All editing, file operations, syntax highlighting, running local Lua files, and traceback display work offline. If the Internet API is unavailable, AI actions report that they are offline without blocking normal IDE use.

To keep memory use predictable, the editor caps individual files at 32 KiB, open tabs at six, the visible file listing at 200 entries, and AI context/response sizes at 18/24 KiB. AI requests are bounded to 700 output tokens. API requests are synchronous because the OpenOS Internet API is iterator-based; a slow backend can pause the UI while the request completes. Rendering uses ordinary text cells and RGB colors, which the GPU quantizes to the attached screen's supported depth. The editor intentionally accepts printable ASCII input; UTF-8 bytes from existing files are preserved, but cursor positioning and editing non-ASCII text are not supported.

Programs run with the OpenOS process's filesystem and component permissions, not in a security sandbox. `print` is captured in the output window and `os.exit` is disabled for the launched chunk; other program side effects are not isolated.

## Project layout

```text
install.lua                 Standalone HTTPS installer
openstudio-ai.lua           OpenOS launcher
openstudio/                 UI, editor, file, execution, AI and JSON modules
examples/hello.lua          Small OpenOS example program
tests/run.lua               Host-side Lua smoke tests
```

## Validation and API references

The application targets the documented OpenOS APIs: [GPU component](https://ocdoc.cil.li/component:gpu), [event API](https://ocdoc.cil.li/api:event), [keyboard API](https://ocdoc.cil.li/api:keyboard), [filesystem API](https://ocdoc.cil.li/api:filesystem), and [Internet API](https://ocdoc.cil.li/api:internet). The host smoke tests exercise the pure Lua editor, lexer, JSON codec, and runner; hardware rendering, mounted-filesystem behavior, and network calls still need confirmation in an OpenComputers/OpenOS instance.

Run tests from the repository root with Lua 5.3:

```sh
lua tests/run.lua
```
