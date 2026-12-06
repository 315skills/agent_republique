#!/bin/sh
set -eu
case "$(uname -s)" in
    Darwin) data="$HOME/Library/Application Support" ;;
    Linux) data="${XDG_DATA_HOME:-$HOME/.local/share}" ;;
    *) echo "Use Node.js 20+ and the npm instructions in README.md on this platform." >&2; exit 1 ;;
esac
root="${AGENT_REPUBLIQUE_PLAYWRIGHT_DIR:-${AGENT_REPUBLIC_PLAYWRIGHT_DIR:-$data/Agent Republique/Plugins/Playwright}}"
mkdir -p "$root/client" "$root/browsers"
npmbin="${NPM_BIN:-npm}"
nodebin="${NODE_BIN:-node}"
"$npmbin" install --prefix "$root/client" --ignore-scripts --no-audit --no-fund --save-exact @playwright/mcp@0.0.86
PLAYWRIGHT_BROWSERS_PATH="$root/browsers" "$nodebin" "$root/client/node_modules/playwright/cli.js" install chromium --only-shell
