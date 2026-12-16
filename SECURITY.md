# Security policy

## Reporting a problem

Please don't open a public issue for a security problem. Report it privately through GitHub instead: open the repository's **Security** tab and choose **Report a vulnerability**. You'll get an answer there.

Useful to include: what you ran, your OS, terminal and shell, and what happened.

## What's in scope

- `hooks/session-handoff.sh`, which types into your own terminal pane (tmux `send-keys`, AppleScript in iTerm2, Ghostty and Terminal.app, kitty remote control) and opens new tabs that run `claude`.
- `skills/hand-off-to-new-session/scripts/new-session.sh`, which opens new tabs that run `claude`.
- `install.sh`, which copies files into `~/.claude` (or a project's `.claude`) and edits `settings.json`, keeping a `settings.json.bak`.

Only the latest commit on `main` is supported.

## What the tool does and doesn't do

- It never sends anything over the network and needs no keys or tokens.
- It only types `/clear` and a fixed "continue" prompt, and only into the pane of the Claude Code process that armed it.
- In Warp it writes one file outside your project, `~/.warp/tab_configs/claude_fresh_session.toml`, which tells Warp what to run in the new tab.
- Handoff files stay in your project's `.claude/handoff/` folder, which gets its own `.gitignore` so they aren't committed. They can contain whatever the session wrote about your work, so treat them like any other local notes.
