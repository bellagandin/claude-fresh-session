---
name: fresh-session
description: Start over with a fresh context without losing the thread. Writes a short handoff, then either runs /clear in this session (by itself in tmux, iTerm2, Ghostty, Terminal.app or kitty) or opens a new terminal tab with a new Claude Code session that starts from the handoff. Use when a prompt says "/fresh-session [clear|tab] [name]", or asks to "clear and continue", "clear the context but keep going", or "the context is too big, start fresh", or when a long session gets slow, costly in tokens or close to its context limit and the user wants a clean context instead of /compact. To keep this chat and continue in a new tab, prefer hand-off-to-new-session.
---

# Fresh session

`/fresh-session [clear|tab] [name]`. Default `clear`. Claude Code can't run `/clear` or open a session from a tool, so the bundled `session-handoff.sh` does it from outside: a Stop hook types `/clear` into this terminal once the turn ends, and the SessionStart `clear` hook loads the handoff and types a "continue" prompt.

- `clear`: same terminal, empty context, starts from the handoff. Automatic in tmux, iTerm2, Ghostty 1.3+, Terminal.app and kitty with `listen_on`; elsewhere (Warp too) the user types `/clear` and the handoff still loads.
- `tab`: same as the hand-off-to-new-session skill, kept here for `/fresh-session tab`. This chat stays as it is; a new tab (tmux window, iTerm2/Ghostty/Warp/WezTerm/kitty tab, Terminal.app window) runs `claude -n <name>` with a first prompt that points at the handoff. Use when the user wants to keep this chat, or work in parallel.

## Steps

1. Run one command that passes the handoff on standard input, at most 40 lines, facts the next chat can't get cheaply, with no command output pasted in:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/hooks/session-handoff.sh" clear --stdin <<'HANDOFF'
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
   - For `tab`, use `tab --stdin --name <kebab-name>` instead of `clear --stdin`. Pass extra `claude` flags after `--` (e.g. `-- --permission-mode plan`) only when the user asks for them.
   - For `clear`, add `--no-continue` when the user wants to type the next prompt themselves.
   - If the user named the next task, put it under Next. A plan file goes in as its path, not its text.
2. Tell the user, in one line, what the command printed (for clear: that /clear runs when this turn ends, or that they should type /clear). Then end the turn at once with no other tool call: the Stop hook fires only when the turn ends.

## Rules

- Never type `/clear` or keystrokes any other way, and never run the script's `stop-hook` or `clear-hook` yourself.
- The next chat reads the handoff as claims to check, not facts: write only what you saw or the user said.
- If the script prints that it couldn't open a tab, pass its `bash …launch.sh` line to the user to run in a new tab.
