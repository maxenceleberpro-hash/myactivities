<div align="center">

<img src="docs/images/icon.png" width="120" alt="Myactivities icon: a gauge">

# Myactivities

**Your Mac is slow. Find out what is responsible, and stop it in one click.**

A native menu bar app for people who build software, with a command line and an MCP server for your AI assistant.

[![CI](https://github.com/maxenceleberpro-hash/myactivities/actions/workflows/ci.yml/badge.svg)](https://github.com/maxenceleberpro-hash/myactivities/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 27](https://img.shields.io/badge/macOS-27%2B-black)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138)
[![PRs welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](CONTRIBUTING.md)

[Install](#install) · [Use it with your AI](#use-it-with-your-ai) · [Contribute](CONTRIBUTING.md) · [Français](README.fr.md)

<img src="docs/images/app.gif" width="420" alt="The Myactivities menu in three states: running normally, processor under heavy load, memory under pressure">

</div>

## Activity Monitor shows processes. This shows causes.

Nine Claude Code sessions, two simulators, a Docker project nobody has touched for two days and a dev server left on port 3000: in Activity Monitor, that is several hundred lines called `node`, `claude` and `com.apple.Virtualization`.

Myactivities groups them under what you actually launched, says which resource is short, and names who is using it. When something can be stopped safely, there is a button. When it can't, it tells you why.

| It recognises | It tells you | You can |
|---|---|---|
| **Claude Code sessions** | Project, working or waiting, servers they started | Choose which ones to stop |
| **iOS simulators** | Name, memory, idle for how long | Shut them down |
| **Dev servers** | Project folder, port, open connections | Stop them |
| **Docker projects** | Containers, memory, connections | Stop one project |
| **Apps** | Real memory use, last time in front | Quit them, normally |
| **Orphans** | Headless browsers whose launcher has ended | Stop them |
| **macOS work** | Spotlight, photo analysis, iCloud sync, backups | Nothing: it explains, and it passes |

A ten-second spike doesn't raise an alarm. A load has to last a minute before the icon changes.

<table>
<tr>
<td width="50%"><img src="docs/images/memory-dark.png" alt="Memory under pressure: idle items are listed first, with buttons to stop them"></td>
<td width="50%"><img src="docs/images/journal.png" alt="The journal: what ran in the background, what was used, and what macOS did"></td>
</tr>
<tr>
<td align="center"><b>Idle items first</b><br>When memory is short, what isn't being used comes first.</td>
<td align="center"><b>Seven-day journal</b><br>What used the Mac over time, and whether you ever touched it.</td>
</tr>
</table>

<img src="docs/images/storage.png" alt="The Storage window: a treemap of a home folder next to the list of its largest folders">

**Storage window.** See where the space went. It can't delete anything, by design.

## Use it with your AI

The same diagnosis is available as a command line and an [MCP](https://modelcontextprotocol.io) server. Ask *"why is my Mac slow?"* and your assistant looks at real measurements.

<img src="docs/images/cli.gif" width="720" alt="Terminal: myactivities status, then the same question asked to an AI assistant">

**Claude Code**

```bash
claude mcp add --scope user myactivities -- ~/.local/bin/myactivities mcp
```

**Any other MCP client** (use the full path, clients rarely expand `~`):

```json
{
  "mcpServers": {
    "myactivities": { "command": "/Users/you/.local/bin/myactivities", "args": ["mcp"] }
  }
}
```

**Any AI with a command line**, no MCP needed:

```bash
myactivities status --observe 60 --json | claude -p "What should I close first, and why?"
```

The command line and the MCP server are **read-only**. An assistant can tell you what to stop; only you can stop it. Commands, JSON format and the four MCP tools are described in [docs/AI.md](docs/AI.md).

## Install

You need **macOS 27** and **Xcode 27**. There is no signed download yet: the app is built from source, which takes a few minutes.

```bash
git clone https://github.com/maxenceleberpro-hash/myactivities.git && cd myactivities
```

**The menu bar app**

```bash
brew install xcodegen
```

```bash
scripts/installer-app.sh
```

It builds the app, signs it for this Mac only and puts it in Applications. No Apple account needed.

**The command line**

```bash
scripts/installer-cli.sh
```

It goes to `~/.local/bin`. Try it with made-up data first: `myactivities status --demo`.

## Privacy

- **Nothing leaves your Mac.** No account, no analytics, and the code makes no network request. Docker is reached through its local socket.
- **No administrator password**, ever.
- **It never deletes a file**, except its own journal after seven days and its own previous version when it updates.
- Launch arguments are never recorded, because they can contain secrets.
- If you connect an AI assistant, **it sees the names of your projects, apps and folders**, and so does the company running it. That is your call to make.

## Good to know

- The app's interface is in **French only** for now. The command line is in English. [Translating the app](https://github.com/maxenceleberpro-hash/myactivities/issues) is the most useful contribution you can make today.
- "Idle" is an observation, not a verdict. A container with no connection may still be working. The app says what it bases itself on and never stops anything by itself.
- Grouping processes by app and reading GPU load rely on undocumented macOS functions. If Apple removes them, the app falls back or hides the line.
- It can't be on the Mac App Store: inside Apple's sandbox, it wouldn't see any process.

## Contribute

Pull requests are welcome, including your first one, and including those written with an AI assistant: [AGENTS.md](AGENTS.md) gives it the rules. Teaching the app to recognise one more tool is often a few lines and a test. Start with [CONTRIBUTING.md](CONTRIBUTING.md) or a [good first issue](https://github.com/maxenceleberpro-hash/myactivities/labels/good%20first%20issue).

If it helped you find the culprit, a ⭐ helps others find the project.

## Credits

Made by [Maxence Le Ber](https://www.maxidesign.fr). The Storage window borrows its idea, not its code, from [Stockage](https://github.com/YannHY/stockage). Released under the [MIT license](LICENSE).

Myactivities is an independent project. It is not affiliated with Apple, Anthropic or Docker.
