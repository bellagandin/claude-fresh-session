---
name: hand-off-to-new-session
description: Hand the current work over to a brand-new Claude Code session in a new terminal tab, keeping this chat as it is. Writes a short handoff, then opens a tab running `claude -n <name>` whose first prompt points at it. Use when a prompt says "/hand-off-to-new-session [name]", or asks to "hand this off to a new session", "continue this in a new tab/session", "open a new session for this", "start a parallel session on X", or "spin off a fresh chat with what we have". To clear this same session instead, use fresh-session.
argument-hint: "[name]"
---

# Hand off to a new session

`/hand-off-to-new-session [name]`. This chat stays open; a new terminal tab (tmux window, iTerm2/Ghostty/Warp/WezTerm/kitty/GNOME Terminal tab, Terminal.app window) starts a new Claude Code session in the same folder with an empty context and a first prompt that points at the handoff. It needs no hooks, so it works as a plain skill or inside the fresh-session plugin.

## Steps

1. Pick a short kebab-case name for the new session: the one the user gave, else a few words for the next task.
2. Run one command that passes the handoff on standard input, at most 40 lines, facts the next chat can't get cheaply, with no command output pasted in:
   ```bash
   bash "${CLAUDE_SKILL_DIR}/scripts/new-session.sh" --stdin --name <kebab-name> <<'HANDOFF'
   # Handoff: <one line on the goal>
   ## Done
   - <what is finished, with PR or commit if any>
   ## Open
   - <what is half done or broken, and why>
   ## Where to look
   - `path/file.ts:120-180`: <why>
   ## Decisions
   - <what the user decided, in their words, and anything they ruled out>
   ## Next
   - <the one next step, concrete enough to start without asking>
   HANDOFF
   ```
   - If the user named the next task, put it under Next. A plan file goes in as its path, not its text.
   - Pass extra `claude` flags after `--` (e.g. `-- --permission-mode plan`) only when the user asks for them.
3. Tell the user in one line what the command printed: which tab or window opened, or, if it couldn't open one, the `bash …launch.sh` line for them to run in a new tab.

## Rules

- Never type into a terminal or open a tab any other way, and don't start `claude` yourself.
- The next chat reads the handoff as claims to check, not facts: write only what you saw or the user said.
- Keep working in this chat afterwards only if the user asks; the new session owns the handed-over task.
