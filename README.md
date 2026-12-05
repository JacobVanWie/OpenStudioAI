# OpenStudio AI

OpenStudio AI is a standalone, offline-capable graphical Lua editor for OpenComputers and OpenOS. It uses the OpenOS `component`, `event`, `keyboard`, and `filesystem` APIs directly; it does not depend on TherOS or a desktop UI toolkit.

## Install

On an OpenOS computer with an Internet Card, run:

```sh
wget https://raw.githubusercontent.com/JacobVanWie/OpenStudioAI/main/install.lua?cacheBust=1 /tmp/openstudio-install.lua
lua /tmp/openstudio-install.lua
openstudio
```

The installer downloads each application file over HTTPS to a temporary sibling in its install directory, then renames it into place. It adds a fresh cache-busting query and `no-cache` headers to every request, so updates do not need an OpenOS reinstall. To update later, rerun these commands and change `cacheBust=1` to a new value to avoid a cached copy of the installer itself. It installs the launcher at `/usr/bin/openstudio.lua` and modules under `/usr/lib/openstudio`; it does not stage the full application in `/tmp`, which is often a small memory filesystem. No package manager, Pastebin, or third-party installer is used. To install from a branch before it is merged to `main`, edit the `branch` value near the top of `install.lua`.

Requires OpenOS, a screen, and a GPU. An Internet Card is optional and is only needed for AI requests. The installer does not need elevated network services beyond OpenOS's Internet API; writing to `/usr` may require a writable filesystem.

## Use

- Click **OPEN**, or click a file in the left browser. Use `..`, `+F`, `+D`, `R`, and `X` to navigate, create files/folders, rename, and delete. Deletion requires typing `DELETE`; deleting a directory is recursive, as in OpenOS.
- Edit in the main pane. Open up to six files as tabs; use the row-two arrows to switch tab groups, click a tab's `x` or use `Ctrl+W` to close it. `Ctrl+S` saves, `Ctrl+O` opens a path, `Ctrl+F` searches, `Ctrl+N` creates a file, `Ctrl+R` runs the active file, `Ctrl+I` opens or closes AI chat, and `Ctrl+Q` exits. Arrow, Home, End, Page Up/Down, Backspace, Delete, Enter, and Tab are supported. Paste clipboard text with **Shift+Insert** (or middle-click on the screen); multiline code can be pasted into the editor.
- Click **RUN** to execute the saved active file. Output and errors appear in a scrollable window; the active file's directory is temporarily added to Lua's module search path so sibling `require` calls work. Runtime tracebacks are retained for AI debugging, and the editor moves to the reported source line when one is available.
- Click **AI** to open the chat pane (or press `Ctrl+I`). On screens at least 64 columns wide, chat docks on the right; on narrower screens it uses a focused chat view so the editor remains usable when reopened. Click **SETUP** to connect a model: select `openai-compatible` or `anthropic`, enter the provider's HTTPS endpoint, its exact model ID, and an API key. For example, OpenAI-compatible endpoints commonly use `https://api.openai.com/v1/chat/completions`; Anthropic uses `https://api.anthropic.com/v1/messages`. You need an account and API key from the provider, and API usage may cost money. Provider settings and the API key are saved locally in `/home/.openstudio-ai/settings` so they survive restarts; use **CFG** to change them later. Leave the key blank to keep it or enter `DELETE` to remove it. The key is stored as plain text, not encrypted. Anyone who can read that file can use the key, so protect the computer and revoke the key if the storage is exposed.
- For step-by-step provider setup, endpoint examples, and model IDs, see the [AI provider setup guide](docs/AI_SETUP.md).
- Click **ASK** in the chat pane to type a message in the multiline composer; press **Enter** for a new line and **Ctrl+Enter** to send. **Shift+Insert** pastes multiline text. The assistant can explain code, generate examples, review files, or diagnose the last runtime error. Chat history stays in memory for the current launch; scroll in the pane to read older messages. The active source, up to three literal `require("module")` dependencies, and a relevant captured traceback may be sent with each request. Review the endpoint and provider privacy terms before sharing code. Click **PATCH** for a whole-file replacement proposal; it is shown as a diff and only applied to the editor after approval. It is not saved until you save the file.
- Click **AGT** to start a supervised coding-agent task in the multiline composer. It can list, read, and search files under `/home`, create folders, propose file writes, run Lua files, and use captured output/errors to troubleshoot. Credential-like files, `/home/.openstudio-ai`, and the detected IDE source/installation are excluded; it cannot delete files. You must approve every directory creation, file write, and program run. Programs run with normal OpenOS permissions and can affect the computer, so review each run request. Agent context and tool results are sent to the configured AI provider; only the active file (when allowed) and a bounded `/home` listing are supplied initially, with other files read only when requested. Each agent run is limited to eight actions.
- Click **SYNC** or press **Ctrl+G** to pull a project from or push a local project to an existing GitHub repository. Each file change is previewed and needs approval. Sync is limited to 50 small text files (128 KiB total); it skips secrets and binary files and never deletes files. Public repositories can be pulled without a token; pushing or accessing a private repository requires a fine-grained GitHub token. The token stays in local settings and is not sent to the AI. See [GitHub sync setup](docs/GITHUB_SYNC.md).

AI adapters included:

| Adapter | Endpoint format |
|---|---|
| `openai-compatible` | Chat Completions JSON API, such as `https://api.openai.com/v1/chat/completions` |
| `anthropic` | Messages JSON API, such as `https://api.anthropic.com/v1/messages` |

Models and endpoints are entered by the user, not fixed by the application. New adapters can be registered through `openstudio.ai.registerProvider`, implementing `encode`, `decode`, and `headers`.

## Hardware and offline behavior

All editing, file operations, syntax highlighting, running local Lua files, and traceback display work offline. If the Internet API is unavailable, the chat pane explains that AI needs an Internet Card; offline editing and execution remain available.

To keep memory use predictable, the editor caps individual files at 32 KiB, open tabs at six, the visible file listing at 200 entries, and AI context/response sizes at 18/24 KiB. Chat history is bounded in memory and requests include only recent turns. AI requests are bounded to 700 output tokens. API requests are synchronous because the OpenOS Internet API is iterator-based; a slow backend can pause the UI while the request completes. Rendering uses ordinary text cells and RGB colors, which the GPU quantizes to the attached screen's supported depth. Unchanged screen rows are not repainted, reducing flicker on click and key input. The editor intentionally accepts printable ASCII input; UTF-8 bytes from existing files are preserved, but cursor positioning and editing non-ASCII text are not supported.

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
