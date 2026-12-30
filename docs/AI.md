# Command line and AI assistants

`myactivities` measures the Mac by itself. The app doesn't need to be running, except for the journal, which it records.

**Everything here is read-only.** No command and no MCP tool can stop, delete or change anything.

## Commands

| Command | What it answers |
|---|---|
| `myactivities` or `status` | What state is this Mac in, and what is responsible? |
| `top --by cpu\|memory` | Everything running, grouped |
| `sessions` | Which Claude Code sessions are working, waiting or inactive? |
| `journal --period hour\|today\|week` | What used the Mac over time? |
| `disk <folder>` | What takes up space here? |
| `watch --interval 5` | One measurement after another, one JSON object per line with `--json` |
| `mcp` | MCP server over stdio |

Add `--json` for structured output and `--demo` for made-up data. Exit codes: `0` done, `1` failed, `2` wrong usage.

## The observation time matters

A single look can't tell a spike from a problem. The app only raises the processor level when a load lasts a minute, and the command line follows the same rule:

- With the default 5 seconds, `verdict.level` is `undetermined` unless something is already certain, such as a full disk. **This does not mean that all is well.** `cpu.usage` is still accurate.
- With `--observe 60`, the level is confirmed and `verdict.complete` is `true`.

Idle times follow the same logic. For Claude Code sessions they come from Claude Code and are right at once. For everything else they start with the observation, so they are only given after 60 seconds, as a minimum. The journal answers better: look for `"unused": true`.

## JSON

Keys and codes are in English, sizes in bytes, shares from 0 to 1. `schemaVersion` changes if a field is removed or changes meaning. Optional fields are left out when unknown.

```json
{
  "schemaVersion": 1,
  "observedSeconds": 60,
  "verdict": { "level": "critical", "cause": "cpu", "complete": true },
  "cpu": { "usage": 0.86, "gpuUsage": 0.12, "level": "critical", "thermallyThrottled": false },
  "items": [
    {
      "id": "session:4101",
      "kind": "claude_session",
      "name": "Checkout redesign",
      "project": "Atlas",
      "state": "working",
      "cpu": 0.24,
      "memoryBytes": 671088640,
      "hosts": ["server:Atlas:3000"],
      "canStop": true
    }
  ]
}
```

| Field | Meaning |
|---|---|
| `verdict.level` | `normal`, `elevated`, `critical` or `undetermined` |
| `kind` | `app`, `claude_session`, `dev_server`, `simulator`, `build`, `orphan`, `process`, `macos` |
| `cpu` | Share of the whole chip, not of one core |
| `hosts` | What would stop along with this item |
| `canStop` | The app would offer to stop it |
| `protectedBecause` | Why it wouldn't: `frontmost`, `using_audio`, `preventing_sleep`, `relaunched_by_macos`, `macos` |

## MCP server

| Tool | Purpose |
|---|---|
| `mac_status` | Overall level, cause and responsible items |
| `claude_sessions` | Sessions, with their state and the servers they started |
| `usage_journal` | Consumption over the hour, the day or the week |
| `disk_usage` | Largest children and files of a folder |

The server speaks protocol `2026-07-28` and, through `initialize`, `2025-11-25` and earlier. It measures only when asked, so an idle connection costs nothing.

Claude Code:

```bash
claude mcp add --scope user myactivities -- /Applications/Myactivities.app/Contents/Helpers/myactivities mcp
```

To try it without showing your own data, add `--demo` after `mcp`.

## What the assistant sees

Names of apps, projects, sessions, containers, folders and files, sizes and durations. Never the contents of a file, never launch arguments, never the text of a conversation. If your project names are confidential, remember that they go to the company running the assistant.

## Ideas

Ask for a diagnosis at the end of the day:

```bash
myactivities journal --json | claude -p "What ran today without being used?"
```

Keep a trace during a benchmark:

```bash
myactivities watch --json --interval 10 > trace.jsonl
```
