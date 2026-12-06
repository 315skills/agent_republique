# Agent Republique CLI and plugins

The Go core handles model calls, discussion routing, native tool calls, society decisions and SQLite. Agent Republique for macOS uses the bundled binary in IPC mode. The same source produces a standalone CLI for Linux and Windows.

## Build

Use Go 1.26 or later. Run `./build-portable.sh` to build Linux and Windows binaries for x86-64 and ARM64. On macOS, `./build.sh` creates the universal executable used by Xcode. Run `go test ./...` to check the HTTP transport and the discussion engine.

## CLI

See the [project README](../README.md) for political presets, model and tool provider settings, and the macOS release procedure. Use `wake-due SOCIETY` for one scheduled check-in or `watch SOCIETY` to poll for follow-ups scheduled by agents while the process is running.


Run `republic help` for all commands. These examples use a separate database.

```sh
republic -db ./societies.sqlite new Workshop collectivist-anarchism deepseek-flash
republic -db ./societies.sqlite show Workshop
republic -db ./societies.sqlite models
republic -db ./societies.sqlite chat Workshop "luna, suggest a topic for our first meeting"
republic -db ./societies.sqlite history Workshop
```

Set `DEEPSEEK_API_KEY` in your shell before running commands that call DeepSeek. The CLI uses that key for the session. The macOS application uses its existing Keychain entries. `models` lists the model IDs available on your account.

Use `republic plugins Workshop` to see the available switches, and `republic plugin Workshop search on` to enable one. Use `republic attach files document.pdf` to get an attachment ID for your next message. The same command accepts `vision` or `ocr`.


## Move a society

On the original Mac, use the bundled CLI to export a society by name or UUID from the current database. Then import that file on the destination machine. Import preserves the society ID and rejects an ID already present in the destination. The snapshot can include private chats and notes. API keys stay in the original Keychain.

```sh
"/path/to/Agent Republique.app/Contents/MacOS/republic-core" export Workshop workshop.json
republic import workshop.json
```

Use `-db PATH` or `AGENT_REPUBLIQUE_DB` to choose another database. On macOS, the CLI defaults to the same database as AppKit. Linux uses `$XDG_DATA_HOME` or `~/.local/share`. Windows uses `%APPDATA%`.

## Plugins

Open **Plugins** in a society to enable the tools you want. Search and Fetch use the standalone DeepSeek endpoints. The paperclip prepares Files, Vision and OCR attachments using the selected DeepSeek account. Files API uploads expire after 24 hours.

Playwright MCP uses a fresh headless browser for each Go run. Send an HTTPS link in a society chat to grant one agent access to the matching origin. Start a message with `/browse` to allow keyboard and mouse interaction within that origin. Public browser actions appear in **Society → Activity**.

For third-party tools, set `AGENT_REPUBLIQUE_MCP_URL` to a trusted HTTPS Streamable HTTP MCP endpoint and `AGENT_REPUBLIQUE_MCP_TOOLS` to the comma-separated names of the tools you want to expose. These variables must be present in the app or CLI environment at launch. Enable **MCP Go SDK** in the society. Remote tools are available in the group chat.

Use Node.js 20+ and run `./install-playwright.sh` if the managed Playwright runtime is missing on macOS or Linux. On Windows, run the following in PowerShell.

```powershell
$root = Join-Path $env:APPDATA "Agent Republique\Plugins\Playwright"
npm install --prefix "$root\client" --ignore-scripts --no-audit --no-fund --save-exact @playwright/mcp@0.0.86
$env:PLAYWRIGHT_BROWSERS_PATH = Join-Path $root "browsers"
node "$root\client\node_modules\playwright\cli.js" install chromium --only-shell
```

Playwright MCP's origin filter limits ordinary browsing. Run the browser in a separate OS sandbox if you need network isolation.
