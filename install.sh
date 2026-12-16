#!/usr/bin/env bash
# install.sh: install /fresh-session without the plugin system, for every project (into ~/.claude), or for one project with --project <dir>.
# Copies the skill and the hook script, then adds the two hooks to that settings.json (a backup is kept as
# settings.json.bak). Running it again updates the files and doesn't add the hooks twice. Needs python3.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
target="$HOME/.claude"
script_ref='$HOME/.claude/hooks/session-handoff.sh'
skill_ref="$HOME/.claude/hooks/session-handoff.sh"
settings_name="settings.json"

if [ "${1:-}" = "--project" ]; then
  [ -n "${2:-}" ] || { echo "usage: install.sh [--project <dir>]" >&2; exit 1; }
  target="$(cd "$2" && pwd)/.claude"
  script_ref='$CLAUDE_PROJECT_DIR/.claude/hooks/session-handoff.sh'
  skill_ref=".claude/hooks/session-handoff.sh"
fi

mkdir -p "$target/hooks" "$target/skills/fresh-session"
cp "$here/hooks/session-handoff.sh" "$target/hooks/session-handoff.sh"
chmod +x "$target/hooks/session-handoff.sh"
# The skill names the script by the plugin's path; point it at the copied script instead.
sed "s|\${CLAUDE_PLUGIN_ROOT}/hooks/session-handoff.sh|$skill_ref|g" \
  "$here/skills/fresh-session/SKILL.md" >"$target/skills/fresh-session/SKILL.md"
# hand-off-to-new-session needs no hooks: copy its folder as is.
mkdir -p "$target/skills/hand-off-to-new-session/scripts"
cp "$here/skills/hand-off-to-new-session/SKILL.md" "$target/skills/hand-off-to-new-session/SKILL.md"
cp "$here/skills/hand-off-to-new-session/scripts/new-session.sh" "$target/skills/hand-off-to-new-session/scripts/new-session.sh"
chmod +x "$target/skills/hand-off-to-new-session/scripts/new-session.sh"

settings="$target/$settings_name"
[ -f "$settings" ] && cp "$settings" "$settings.bak"

python3 - "$settings" "$script_ref" <<'PY'
import json, os, sys

path, ref = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(path):
    with open(path) as f:
        text = f.read().strip()
    data = json.loads(text) if text else {}

hooks = data.setdefault("hooks", {})

def add(event, matcher, sub):
    command = f'bash "{ref}" {sub}'
    groups = hooks.setdefault(event, [])
    for group in groups:
        for hook in group.get("hooks", []):
            if "session-handoff.sh" in hook.get("command", "") and hook["command"].endswith(sub):
                hook["command"] = command
                return
    group = {"hooks": [{"type": "command", "command": command}]}
    if matcher:
        group = {"matcher": matcher, **group}
    groups.append(group)

add("Stop", None, "stop-hook")
add("SessionStart", "clear", "clear-hook")

with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY

echo "Installed /fresh-session and /hand-off-to-new-session in $target."
echo "Restart Claude Code (or open /hooks) so it picks up the new hooks."
