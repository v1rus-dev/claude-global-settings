# Claude Code Global Settings

Shared [Claude Code](https://claude.ai/claude-code) settings, applied to a machine with
`bootstrap.sh`. `~/.claude` itself is not a clone of this repo.

## What's here

- `settings.json` — shared preferences, enabled plugins and their marketplaces. No hooks and
  nothing machine-specific: tools such as Orca write their own hooks into the live file.
- `CLAUDE.md` — global notes loaded every session (kept minimal).
- `mcp-servers.json` — user-scope MCP servers to register.
- `bootstrap.sh` — applies the above.

Engineering standards (rules, agents, skills, commands, safety hooks) are not kept here: they ship
as the `v1rus-dev` Claude Code plugins
([`v1rus-dev/v1rus-claude-plugins`](https://github.com/v1rus-dev/v1rus-claude-plugins)).

## Apply on a machine

```bash
git clone https://github.com/v1rus-dev/claude-global-settings.git ~/develop/claude-global-settings
cd ~/develop/claude-global-settings
./bootstrap.sh --dry-run   # see what would change
./bootstrap.sh
```

What it does (safe to re-run; macOS and Linux; needs `python3`, plus the `claude` CLI for step 3):

1. **Merges `settings.json`** into `~/.claude/settings.json`: keys from this repo are added or
   updated, every other key in the live file is kept (Orca hooks, local preferences). A value
   set outside this repo (by hand or by another tool) is kept and reported; `--force` replaces
   it. What bootstrap applied is recorded in `~/.claude/.claude-global-settings.applied.json`,
   so a value it set itself is still updated when this repo changes it.
2. **Installs `CLAUDE.md`** if it differs.
3. **Adds missing marketplaces and installs missing plugins** from `settings.json`, and
   **registers MCP servers** from `mcp-servers.json` (skip with `--no-install`).

Files it changes are backed up first to `~/.claude/backups/bootstrap-<timestamp>/`. It never runs
git and never replaces the live settings wholesale.

To try plugins from a local checkout before they are pushed, register that checkout under the same
marketplace name first; bootstrap leaves an already-registered marketplace alone:

```bash
claude plugin marketplace add ~/develop/v1rus-claude-plugins
```

## Changing settings

Edit the file here, commit, push, and run `./bootstrap.sh` on each machine. Never declare `hooks`
or `statusLine` here: other tools write them into the live file, and bootstrap refuses a repo that
declares them (hooks ship in plugins). Do not copy the live
`~/.claude/settings.json` back into this repo: it carries tool-generated hooks and machine-specific
keys.
