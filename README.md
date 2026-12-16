# claude-fresh-session

Start over with a fresh context from inside a [Claude Code](https://code.claude.com) session, without losing the thread.

Long sessions get slow and expensive, because every turn re-reads the whole conversation. `/clear` fixes that but forgets everything, and Claude can't run `/clear` or open a new session by itself. `/fresh-session` makes Claude write a short handoff (what's done, what's open, where to look, the next step) and then:

- **`/fresh-session`** or **`/fresh-session clear`**: clears this session and carries on from the handoff. In tmux and iTerm2 this happens by itself when Claude's turn ends. In other terminals you type `/clear` and the handoff still loads.
- **`/fresh-session tab <name>`**: keeps this session and opens a new terminal tab running `claude -n <name>`, whose first prompt points at the handoff.
- **`/hand-off-to-new-session <name>`**: the same new-tab handoff as its own skill. Claude picks it when you ask to continue in a new session, and it needs no hooks, so it also works as a plain skill without the plugin.

## Install

As a Claude Code plugin (recommended), in any Claude Code session:

```
/plugin marketplace add bellagandin/claude-fresh-session
/plugin install fresh-session@fresh-session
```

Then restart Claude Code so the two hooks load, and type `/fresh-session`.

Without the plugin system, copy the files into `~/.claude` instead:

```bash
git clone https://github.com/bellagandin/claude-fresh-session.git
cd claude-fresh-session
./install.sh                      # for every project, in ~/.claude
./install.sh --project ~/code/app # or for one project, in its .claude/
```

`install.sh` copies `skills/fresh-session/SKILL.md` and `hooks/session-handoff.sh`, and adds two hooks to `settings.json` (keeping a `settings.json.bak`). To do it by hand, copy the two files and merge [`settings.example.json`](settings.example.json) into `~/.claude/settings.json`. Use one way, not both.

Requires bash, python3 (for `install.sh` only) and the `claude` command on your `PATH`.

### Just the new-session skill, no plugin or hooks

`hand-off-to-new-session` is self-contained, so you can copy its folder alone:

```bash
cp -r skills/hand-off-to-new-session ~/.claude/skills/
```

That gives you the new-tab handoff. Clearing the same session (`/fresh-session`) still needs the plugin or `install.sh`: it relies on a Stop hook and a SessionStart hook that keep working across `/clear`, and hooks declared inside a skill are removed when `/clear` runs ([hooks reference](https://code.claude.com/docs/en/hooks)).

## How it works

Claude Code has no tool, skill or hook output that runs `/clear` or starts a session ([hooks reference](https://code.claude.com/docs/en/hooks)), so `hooks/session-handoff.sh` does it from outside:

1. The skill runs `session-handoff.sh clear --stdin` with the handoff. The script saves it and arms a `/clear` for this terminal pane.
2. When Claude's turn ends, the **Stop** hook types `/clear` into the same pane: `tmux send-keys` in tmux, AppleScript `write text` in iTerm2. It only fires for the Claude process that armed it, so a headless `claude -p` started from the same pane can't trigger it.
3. The **SessionStart** hook with matcher `clear` prints the handoff, which Claude Code adds to the fresh context, then types a short "continue from the handoff" prompt.

Without tmux or iTerm2 there's nothing to type into the pane, so step 2 is yours: type `/clear` within 60 minutes and step 3 still runs.

For `tab`, the script writes a small launcher and opens it in a new tab or window:

| Terminal | Opens |
|---|---|
| tmux (any terminal) | new tmux window |
| iTerm2 | new tab |
| WezTerm | new tab (`wezterm cli spawn`) |
| kitty | new tab (needs `allow_remote_control`) |
| Ghostty | new window |
| Terminal.app, VS Code, Cursor, others on macOS | new Terminal.app window |
| GNOME Terminal | new tab |
| anything else | prints the command to run |

## Options

```bash
session-handoff.sh clear [--stdin] [--manual] [--no-continue]
session-handoff.sh tab   [--stdin] [--name <name>] [--prompt <text>] [--no-handoff] [-- <claude args>]
session-handoff.sh path        # where the handoff file goes
```

- `--no-continue`: clear, load the handoff, and wait for your prompt instead of continuing.
- `--manual`: don't type `/clear`; you type it.
- `tab --no-handoff --name scratch`: a plain new session in a new tab, handy from your own shell.
- `tab ... -- --permission-mode plan --model sonnet`: extra flags for the new `claude`.

Handoffs live in `<project>/.claude/handoff/` (it gets its own `.gitignore`), or in `$CLAUDE_HANDOFF_DIR`. Loaded handoffs move to `used/`.

## Limits

- Typing into the pane is a workaround, not a Claude Code feature: if you type in that pane in the 1.5 seconds after Claude's turn ends, the two can mix.
- `clear` is only automatic in tmux and iTerm2.
- The handoff is only as good as what Claude writes; the next session treats it as claims to check.

## Tests

`evals/` holds six [plugin eval](https://code.claude.com/docs/en/plugin-evals.md) cases that check Claude picks the right skill: two requests that should run `fresh-session`, two that should run `hand-off-to-new-session`, and two that should run neither. The cases allow no Bash, so nothing is typed into a terminal or opened. From the repository root:

```bash
claude plugin eval . --ablation none
```

Each case runs three times, and every run is a real model call on your account. Add `--runs 1` for a quick pass, or drop `--ablation none` to also run each case without the plugin. Results go to `evals/results/`, which is git-ignored.

## License and security

[MIT](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
