#!/usr/bin/env bash
# install.sh: install /fresh-session without the plugin system, for every project (into ~/.claude), or for one project with --project <dir>.
# Copies both skills and the hook script, then adds the two hooks to that settings.json. The first run keeps the
# original as settings.json.bak, and later runs leave that backup alone. Running it again updates the files and
# doesn't add the hooks twice. Needs python3.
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
  # Claude Code fills in ${CLAUDE_PROJECT_DIR} in a skill's text, so the path holds wherever Claude has cd'd to.
  skill_ref='${CLAUDE_PROJECT_DIR}/.claude/hooks/session-handoff.sh'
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
python3 - "$settings" "$script_ref" <<'PY'
import json, os, sys

path, ref = sys.argv[1], sys.argv[2]
backup = path + ".bak"
data = {}
original = None
if os.path.exists(path):
    with open(path) as f:
        original = f.read()
    text = original.strip()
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

new = json.dumps(data, indent=2) + "\n"
if new != original:
    # Back up only the settings as they were before install.sh first changed them: once a .bak exists, or when
    # nothing changes (a re-run), the backup stays as it is.
    if original is not None and not os.path.exists(backup):
        with open(backup, "w") as f:
            f.write(original)
    with open(path, "w") as f:
        f.write(new)
PY

echo "Installed /fresh-session and /hand-off-to-new-session in $target."
echo "Restart Claude Code (or open /hooks) so it picks up the new hooks."
