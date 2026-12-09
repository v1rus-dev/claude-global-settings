#!/usr/bin/env bash
# Apply the shared Claude Code settings from this repo to ~/.claude. Safe to re-run.
#
#   ./bootstrap.sh              apply: merge settings.json, install CLAUDE.md, plugins, MCP servers
#   ./bootstrap.sh --dry-run    show what would change, touch nothing
#   ./bootstrap.sh --no-install merge files only; skip `claude plugin` / `claude mcp` calls
#   ./bootstrap.sh --force      also replace values that were set outside this repo
#
# ~/.claude is NOT a clone of this repo. The script never runs git and never replaces
# settings.json wholesale: keys from this repo are merged into the live file, and every key it
# does not declare (hooks written by Orca or other tools, local preferences) stays as it is,
# and a value set outside this repo is not replaced without --force.
# Files it changes are backed up first to ~/.claude/backups/bootstrap-<timestamp>/.
# Works with the bash 3.2 that macOS ships, and on Linux. Needs python3; plugins and MCP
# servers also need the `claude` CLI on PATH.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
DRY_RUN=0
INSTALL=1
FORCE=0

for arg in "$@"; do
  case "$arg" in
    --dry-run)    DRY_RUN=1 ;;
    --no-install) INSTALL=0 ;;
    --force)      FORCE=1 ;;
    -h|--help)    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

command -v python3 >/dev/null 2>&1 || { echo "python3 is required." >&2; exit 1; }

STATE_FILE="$CLAUDE_DIR/.claude-global-settings.applied.json"   # values bootstrap applied
BACKUP_DIR="$CLAUDE_DIR/backups/bootstrap-$(date +%Y%m%d-%H%M%S)-$$"
BACKED_UP=0
backup() {  # backup <file>: copy once into this run's backup dir
  [ -f "$1" ] || return 0
  mkdir -p "$BACKUP_DIR"
  [ -f "$BACKUP_DIR/$(basename "$1")" ] || cp -p "$1" "$BACKUP_DIR/"
  BACKED_UP=1
}

say() { printf '%s\n' "$*"; }

# --- settings.json: deep merge, everything the repo does not declare is kept ----------------
# Values bootstrap applied are recorded in $STATE_FILE. A repo value replaces a live one only
# when the live value is still the one bootstrap applied last time (or with --force): a value
# another tool or the user set by hand is kept and reported. Keys owned by other tools (hooks,
# statusLine) must not be declared in this repo at all.
merge_settings() {
  local repo_file="$REPO_DIR/settings.json" live_file="$CLAUDE_DIR/settings.json"
  local merged state_out
  merged="$(mktemp)"; state_out="$(mktemp)"
  # Exit 0 = changed (merged written), 3 = already up to date, 5 = repo declares a reserved key.
  set +e
  python3 - "$repo_file" "$live_file" "$merged" "$STATE_FILE" "$state_out" "$FORCE" <<'PY'
import json, os, sys

repo_path, live_path, out_path, state_path, state_out, force = sys.argv[1:7]
force = force == "1"
repo = json.load(open(repo_path))

RESERVED = ("hooks", "statusLine")   # written by other tools; this repo never declares them
bad = [k for k in RESERVED if k in repo]
if bad:
    print(f"  {repo_path} declares {', '.join(bad)}: these keys belong to other tools "
          "(ship hooks in a plugin instead); nothing was changed", file=sys.stderr)
    sys.exit(5)

try:
    live = json.load(open(live_path)) if os.path.exists(live_path) else {}
except ValueError as e:
    print(f"  {live_path}: invalid JSON ({e}); fix it by hand, nothing was changed", file=sys.stderr)
    sys.exit(4)
try:
    applied = json.load(open(state_path)) if os.path.exists(state_path) else {}
except ValueError:
    applied = {}

changes, kept = [], []

def merge(dst, src, path):
    for key, val in src.items():
        here = f"{path}.{key}" if path else key
        if isinstance(val, dict) and isinstance(dst.get(key), dict):
            merge(dst[key], val, here)
        elif isinstance(val, list) and isinstance(dst.get(key), list):
            for item in val:                      # union, keep live order, no duplicates
                if item not in dst[key]:
                    dst[key].append(item)
                    changes.append(f"  + {here}[]: {json.dumps(item)[:80]}")
        elif key not in dst:
            dst[key] = val
            applied[here] = val
            changes.append(f"  + {here} = {json.dumps(val)[:80]}")
        elif dst[key] == val:
            applied[here] = val
        elif force or (here in applied and applied[here] == dst[key]):
            dst[key] = val
            applied[here] = val
            changes.append(f"  ~ {here} = {json.dumps(val)[:80]}")
        else:
            kept.append(f"  ! {here}: kept live {json.dumps(dst[key])[:60]}, "
                        f"repo wants {json.dumps(val)[:60]} (set elsewhere; --force to replace)")

merge(live, repo, "")
with open(state_out, "w") as f:
    json.dump(applied, f, indent=2, ensure_ascii=False, sort_keys=True)
    f.write("\n")
if kept:
    print("\n".join(kept))
if not changes:
    sys.exit(3)
print("\n".join(changes))
with open(out_path, "w") as f:
    json.dump(live, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
  local rc=$?
  set -e
  if [ "$rc" -eq 3 ]; then
    say "settings.json: up to date"
  elif [ "$rc" -eq 0 ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      say "settings.json: would change (dry run)"
    else
      mkdir -p "$CLAUDE_DIR"
      backup "$live_file"
      cat "$merged" > "$live_file"   # rewrite in place: keeps the file's mode and owner
      say "settings.json: merged"
    fi
  else
    rm -f "$merged" "$state_out"
    say "settings.json: merge failed" >&2
    exit 1
  fi
  if [ "$DRY_RUN" -eq 0 ] && ! { [ -f "$STATE_FILE" ] && cmp -s "$state_out" "$STATE_FILE"; }; then
    mkdir -p "$CLAUDE_DIR"
    cat "$state_out" > "$STATE_FILE"
  fi
  rm -f "$merged" "$state_out"
}

# --- CLAUDE.md: repo-owned, replaced when different (old copy backed up) --------------------
install_claude_md() {
  local src="$REPO_DIR/CLAUDE.md" dst="$CLAUDE_DIR/CLAUDE.md"
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    say "CLAUDE.md: up to date"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "CLAUDE.md: would install (dry run)"
  else
    mkdir -p "$CLAUDE_DIR"
    backup "$dst"
    cp "$src" "$dst"
    say "CLAUDE.md: installed"
  fi
}

# --- plugins: marketplaces from extraKnownMarketplaces, plugins from enabledPlugins ----------
install_plugins() {
  local markets plugins name src id
  markets="$(claude plugin marketplace list 2>/dev/null || true)"
  # A marketplace already registered under the same name (e.g. a local checkout added by hand
  # for testing) is left alone.
  while IFS=$'\t' read -r name src; do
    [ -n "$name" ] || continue
    if printf '%s\n' "$markets" | grep -qw -- "$name"; then
      say "  marketplace $name: present"
    elif [ "$DRY_RUN" -eq 1 ]; then
      say "  marketplace $name: would add $src"
    else
      say "  marketplace $name: adding $src"
      claude plugin marketplace add "$src" || say "  marketplace $name: FAILED (continuing)"
    fi
  done < <(python3 - "$REPO_DIR/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for name, m in (d.get("extraKnownMarketplaces") or {}).items():
    s = m.get("source") or {}
    src = s.get("repo") if s.get("source") == "github" else s.get("url") or s.get("path")
    if src:
        print(name, src, sep="\t")
PY
)

  plugins="$(claude plugin list 2>/dev/null || true)"
  while read -r id; do
    [ -n "$id" ] || continue
    if printf '%s\n' "$plugins" | grep -qF -- "$id"; then
      say "  plugin $id: present"
    elif [ "$DRY_RUN" -eq 1 ]; then
      say "  plugin $id: would install"
    else
      say "  plugin $id: installing"
      claude plugin install "$id" || say "  plugin $id: FAILED (continuing)"
    fi
  done < <(python3 - "$REPO_DIR/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for pid, on in (d.get("enabledPlugins") or {}).items():
    if on:
        print(pid)
PY
)
}

# --- MCP servers: user scope, from mcp-servers.json -----------------------------------------
install_mcp_servers() {
  local name cmd
  [ -f "$REPO_DIR/mcp-servers.json" ] || return 0
  while IFS=$'\t' read -r name cmd; do
    [ -n "$name" ] || continue
    if claude mcp get "$name" >/dev/null 2>&1; then
      say "  mcp $name: present"
    elif [ "$DRY_RUN" -eq 1 ]; then
      say "  mcp $name: would add ($cmd)"
    else
      say "  mcp $name: adding"
      # cmd is a command plus its args: word splitting is intended.
      # shellcheck disable=SC2086
      claude mcp add --scope user --transport stdio "$name" -- $cmd \
        || say "  mcp $name: FAILED (continuing)"
    fi
  done < <(python3 - "$REPO_DIR/mcp-servers.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for name, s in (d.get("mcpServers") or {}).items():
    print(name, " ".join([s["command"]] + s.get("args", [])), sep="\t")
PY
)
}

say "Claude Code settings: $REPO_DIR -> $CLAUDE_DIR$( [ "$DRY_RUN" -eq 1 ] && echo ' (dry run)')"
merge_settings
install_claude_md

if [ "$INSTALL" -eq 1 ]; then
  if command -v claude >/dev/null 2>&1; then
    say "Plugins:"
    install_plugins
    say "MCP servers:"
    install_mcp_servers
  else
    say "Skipping plugins and MCP servers: 'claude' is not on PATH."
  fi
fi

[ "$BACKED_UP" -eq 0 ] || say "Backup of changed files: $BACKUP_DIR"
say "Done."
