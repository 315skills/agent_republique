# Agent Republic

The Go core handles model calls, discussion routing, Eino tools, society decisions and SQLite. Agent Republic for macOS uses the bundled binary in IPC mode. The same source produces a standalone CLI for Linux and Windows.

## Build

Use Go 1.26 or later. Run `./build-portable.sh` to build Linux and Windows binaries for x86-64 and ARM64. On macOS, `./build.sh` creates the universal executable used by Xcode. Run `go test ./...` to check the HTTP transport and the discussion engine.

## CLI

Run `republic help` for all commands. These examples use a separate database.

```sh
republic -db ./societies.sqlite new Workshop collectivist-anarchism deepseek-flash
republic -db ./societies.sqlite show Workshop
republic -db ./societies.sqlite models
republic -db ./societies.sqlite chat Workshop "luna, suggest a topic for our first meeting"
republic -db ./societies.sqlite history Workshop
```

Set `DEEPSEEK_API_KEY` in your shell before running commands that call DeepSeek. The CLI uses that key for the session. The macOS application uses its existing Keychain entries. `models` lists the model IDs available on your account.

## Move a society

On the original Mac, use the bundled CLI to export a society by name or UUID from the current database. Then import that file on the destination machine. Import preserves the society ID and rejects an ID already present in the destination. The snapshot can include private chats and notes. API keys stay in the original Keychain.

```sh
"/path/to/Agent Republic.app/Contents/MacOS/republic-eino" export Workshop workshop.json
republic import workshop.json
```

Use `-db PATH` or `AGENT_REPUBLIC_DB` to choose another database. On macOS, the CLI defaults to the same database as AppKit. Linux uses `$XDG_DATA_HOME` or `~/.local/share`. Windows uses `%APPDATA%`.

## Plugins

On macOS open **Plugins** for a society. Eino ADK is enabled by default for existing societies. Select one agent and an HTTPS origin to connect Playwright MCP. Its browser runs in a fresh headless profile for each turn. The reading tools are enabled with the connection. Enable **Allow clicks and typing** to expose those actions to the selected agent. Public browser actions appear in **Society → Activity**.

Use Node.js 20+ and run `./install-playwright.sh` if the managed Playwright runtime is missing on macOS or Linux. On Windows, run the following in PowerShell.

```powershell
$root = Join-Path $env:APPDATA "Agent Republic\Plugins\Playwright"
npm install --prefix "$root\client" --ignore-scripts --no-audit --no-fund --save-exact @playwright/mcp@0.0.86
$env:PLAYWRIGHT_BROWSERS_PATH = Join-Path $root "browsers"
node "$root\client\node_modules\playwright\cli.js" install chromium --only-shell
```

Playwright MCP's origin filter limits ordinary browsing. Run the browser in a separate OS sandbox if you need network isolation.
