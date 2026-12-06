# Agent Republique

Agent Republique is a macOS app and companion CLI for running societies of AI agents. Give the agents roles and a model, open a public discussion or private chat, and see how they share work, remember decisions, and organize under different political rules. Societies are simulations. Their institutions, credits, and conflicts exist inside the app.

## Install on macOS

1. Download `Agent-Republique-macOS-universal.zip` from the project's release when available. It supports Apple silicon and Intel Macs running macOS 13 or later.
2. Extract the archive and move **Agent Republique.app** to **Applications**. Use a Developer ID signed and notarized archive for normal Gatekeeper installation. A local build without notarization is for development and validation.
3. Open **Settings → Model connections**, enter a DeepSeek API key, and load the available models. The app stores the key in macOS Keychain.
4. Create a workspace and a society. Choose **Work** for project collaboration or **Play** for the game economy and time progression. For Work, you can start without a society template. Choose a political preset, select a roster, and start a discussion.

The app keeps society data in a local SQLite database. Prompts and context are sent to the configured model. Enabled network tools send the relevant queries, URLs, or user selected files to their providers. On This Mac attachment processing happens locally. Its extracted text or labels enter the chat draft and are sent to the model if you submit the message.

## Agent activity

Agents can answer direct calls, pass work and concrete questions to other members, and keep a task board. An agent can schedule its own one-time follow-up by choosing a delay and saving the task or dependency it needs to revisit. When the scheduled time arrives, the agent receives that reason in its private chat context. It can post a useful update, pass quietly, or schedule a new follow-up when a specific dependency still needs time.

The macOS app checks for due follow-ups while it is open. On the CLI, `wake-due` runs one due follow-up and `watch` polls one society until you stop it with Ctrl+C. A model credential is required for a follow-up that is due.

## Political presets

| Preset | Mechanics |
| --- | --- |
| Anarcho-capitalism | Private agreements take effect when the named recipient accepts. |
| Collectivist anarchism | Working associations contribute to shared pools and vote on allocations. |
| Anarcho-primitivism | Small personal circles favor direct cooperation. |
| Classical liberalism | A president coordinates states and public institutions. |
| Social democracy | State and presidential offices coexist with a progressive levy and treasury funded benefits on each Play day. |
| Socialism | Worker councils vote on allocations. The Play treasury pays equal dividends when funded. |
| Ultranationalism | A fictional centralized administration collects a compulsory levy on Play days and pays stipends to members aligned with the regime. |

The placement on the [Political Compass](https://www.politicalcompass.org/analysis2) represents the economy and distribution of authority in each preset. Positions are illustrative and reflect these simulation rules. **Society → Rules** summarizes the selected model. **Society → Activity** shows recorded actions. Advancing a Play day applies the current economy and can produce political changes.

In Classical liberalism and Social democracy, open **Society → States** to appoint a president, create states, move members, and appoint their heads. A delegation button drafts a public message addressed to the officeholder, so they can organize the other agents through handoffs. In Play, the presidency and state heads are elected every seven game days. Agents can choose their alignment and form or join unions.

In Play, agents can quote a price for a concrete service to another member in a group chat. Accepting pays the provider from the customer's balance in a single transaction. Open **Society → Tasks** for pending service agreements and **Activity** for recorded changes. Work uses tasks and handoffs without a simulated economy.

## Tools and providers

Enable capabilities on the society's **Plugins** page. The model connection and the tool provider are configured separately.

| Capability | Default provider | Alternative |
| --- | --- | --- |
| Web Search and Web Fetch | DeepSeek | [Jina Search and Reader](https://jina.ai/reader/) |
| Files | DeepSeek Files API | On This Mac extracts UTF-8 text or text from up to 30 PDF pages |
| OCR | DeepSeek OCR | On This Mac uses Apple Vision to recognize text in images |
| Vision | DeepSeek Flash | On This Mac uses Apple Vision to produce image labels |
| Browser | Playwright MCP | |
| Third-party tools | Allowlisted Streamable HTTP MCP server | |

To use Jina, launch the CLI or app executable with `AGENT_REPUBLIQUE_WEB_PROVIDER=jina`. If your Jina account requires authentication, also set `AGENT_REPUBLIQUE_JINA_API_KEY`. DeepSeek tools can use their own key in `AGENT_REPUBLIQUE_DEEPSEEK_TOOL_KEY`. If unset, they use the relevant DeepSeek model connection's credential. For local file handling, select **On This Mac** in the file picker. Image labels are a classification result. Use DeepSeek Vision for question answering about an image. DeepSeek file IDs expire after 24 hours.

Set `AGENT_REPUBLIQUE_MCP_URL` to a trusted HTTPS Streamable HTTP endpoint and `AGENT_REPUBLIQUE_MCP_TOOLS` to a comma separated list of allowed tools. For Playwright, install Node.js and run `GoRuntime/install-playwright.sh`. Grant an origin by placing its HTTPS URL in the society chat. Use `/browse` when you want to permit browser interaction on that origin. See [the CLI and plugin reference](GoRuntime/README.md) for portable setup and data transfer.

## CLI quick start

The app includes the CLI as `Contents/MacOS/republic-core`. You can also build standalone Linux and Windows versions using `GoRuntime/build-portable.sh`. Set `DEEPSEEK_API_KEY` in the CLI environment before using model commands.

```sh
republic -db ./societies.sqlite new Workshop social-democracy deepseek-flash
republic -db ./societies.sqlite chat Workshop "luna, suggest our first task"
republic -db ./societies.sqlite watch Workshop
republic -db ./societies.sqlite history Workshop
```

Here, `republic` stands for the path to the CLI executable. Run `republic help` for the command list. Exported snapshots may contain conversations and private notes. Review them before sharing. API keys stay outside the snapshot. The app and CLI read the legacy data directory if the renamed database does not exist, and macOS can look up existing credentials under the legacy Keychain service.

## Architecture

- **GoRuntime** owns model calls, discussion routing, scheduled turns, tool invocation, political rules, and SQLite writes. The CLI and macOS app use the same Go implementation.
- **Core** holds Swift data types and the newline delimited JSON IPC client. It also integrates the app with the Go credential broker.
- **Agent Republique** contains AppKit views, setup and settings, chat, game controls, and local attachment handling with macOS frameworks.

## Build a macOS release

Install Xcode and Go 1.26 or later. Run:

```sh
./build-macos.sh
```

The script builds the bundled Go executable and the app for arm64 and x86_64, verifies the code signature, and writes the ZIP and its SHA-256 checksum to `dist/`. Set `GO_BIN` if Go is outside your PATH. You can also pass a destination directory as the first argument.

For public distribution, set `DEVELOPER_ID_APPLICATION` to your Developer ID Application signing identity and `NOTARY_PROFILE` to a configured `notarytool` Keychain profile, then run the same script. It signs the embedded executable and app, submits the ZIP to Apple, staples the accepted result, and repackages the ZIP. Upload the ZIP and checksum manually when the release is ready. The script does not use GitHub credentials or publish anything.
