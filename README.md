# claude-fresh-session

Start over with a fresh context from inside a [Claude Code](https://code.claude.com) session, without losing the thread.

Long sessions get slow and expensive, because every turn re-reads the whole conversation. `/clear` fixes that but forgets everything, and Claude can't run `/clear` or open a new session by itself. This plugin has Claude write a short handoff (what's done, what's open, where to look, the next step) and then start over from it, in one of two ways:

| You want to | Type | What happens |
|---|---|---|
| Keep going in **this** session with an empty context | `/fresh-session` (or `/fresh-session clear`) | This session clears and carries on from the handoff. In tmux, iTerm2, Ghostty, Terminal.app and kitty that happens by itself when Claude's turn ends. In other terminals, Warp included, you type `/clear` and the handoff still loads. |
| Keep this chat and continue in a **new** session | `/hand-off-to-new-session <name>` | A new terminal tab opens running `claude -n <name>`, whose first prompt points at the handoff. Needs no hooks, so it also works as a plain skill without the plugin. |

You don't have to type the command: asking "clear the context but keep going" or "hand this off to a new session in a new tab" works too. `/fresh-session tab <name>` is the same as `/hand-off-to-new-session <name>`.

### What it looks like

In tmux, after a long session:

1. You type `/fresh-session`.
2. Claude writes the handoff, says `/clear` will run when its turn ends, and stops.
3. `/clear` runs by itself, and the new chat opens with the handoff and a "continue from the handoff" prompt, so Claude picks up the next step.

## Requirements

- macOS or Linux, with bash and the `claude` command on your `PATH`. The scripts are bash, so native Windows isn't supported.
- For the automatic `/clear`: tmux, or on macOS iTerm2, Ghostty 1.3 or later, Terminal.app, or kitty with remote control on. Elsewhere you type `/clear` yourself. See the [terminal table](#terminals).
- python3, only for `install.sh`.

Tested so far in tmux on Linux. The other terminals in the [terminal table](#terminals) follow their documented commands and pass `tests/terminals.sh`, which runs the scripts against stand-ins for each terminal's commands, but haven't been tried in the real app yet. If one doesn't work for you, please [open an issue](https://github.com/bellagandin/claude-fresh-session/issues).

## Install

As a Claude Code plugin (recommended), in any Claude Code session:

```
/plugin marketplace add bellagandin/claude-fresh-session
/plugin install fresh-session@fresh-session
```

Or from your shell:

```bash
claude plugin marketplace add bellagandin/claude-fresh-session
claude plugin install fresh-session@fresh-session
```

The plugin brings two hooks. If the install summary doesn't say `Plugin is now active.`, run `/reload-plugins` or start a new session so they load, then type `/fresh-session`. If another command already uses a short name, the plugin's skills also answer to `/fresh-session:fresh-session` and `/fresh-session:hand-off-to-new-session`.

Without the plugin system, copy the files into `~/.claude` instead:

```bash
git clone https://github.com/bellagandin/claude-fresh-session.git
cd claude-fresh-session
./install.sh                      # for every project, in ~/.claude
./install.sh --project ~/code/app # or for one project, in its .claude/
```

`install.sh` copies both skills (`fresh-session` and `hand-off-to-new-session`) and `hooks/session-handoff.sh`, and adds two hooks to `settings.json`. The first run saves your original as `settings.json.bak`, and later runs keep that backup. Running it again updates the files without adding the hooks twice. To do it by hand, copy those files and merge [`settings.example.json`](settings.example.json) into `~/.claude/settings.json`. Use the plugin or `install.sh`, not both, or you get two copies of each skill and hook.

### Just the new-session skill, no plugin or hooks

`hand-off-to-new-session` is self-contained, so you can copy its folder alone, from the cloned repository:

```bash
cp -r skills/hand-off-to-new-session ~/.claude/skills/
```

That gives you the new-tab handoff. Clearing the same session (`/fresh-session`) still needs the plugin or `install.sh`: it relies on a Stop hook and a SessionStart hook that keep working across `/clear`, and hooks declared inside a skill are removed when `/clear` runs ([hooks reference](https://code.claude.com/docs/en/hooks)).

## Uninstall

Plugin:

```
/plugin uninstall fresh-session@fresh-session
/plugin marketplace remove fresh-session
```

`install.sh`: delete `skills/fresh-session/`, `skills/hand-off-to-new-session/` and `hooks/session-handoff.sh` from `~/.claude` (or the project's `.claude/`), and remove the two hook entries that run `session-handoff.sh` from that `settings.json`. Or, if you haven't changed `settings.json` since installing, put back `settings.json.bak`, the file as it was before the first install. If there's no `.bak`, there was no `settings.json` before.

Either way, handoffs you already wrote stay in `<project>/.claude/handoff/` until you delete that folder. If you used it in Warp, also delete `~/.warp/tab_configs/claude_fresh_session.toml`.

## How it works

Claude Code has no tool, skill or hook output that runs `/clear` or starts a session ([hooks reference](https://code.claude.com/docs/en/hooks)), so `hooks/session-handoff.sh` does it from outside:

1. The skill runs `session-handoff.sh clear --stdin` with the handoff. The script saves it and arms a `/clear` for this terminal pane.
2. When Claude's turn ends, the **Stop** hook types `/clear` into the same pane: `tmux send-keys` in tmux, AppleScript in iTerm2, Ghostty and Terminal.app, and remote control (`kitten @ send-text`) in kitty. It only fires for the Claude process that armed it, so a headless `claude -p` started from the same pane can't trigger it.
3. The **SessionStart** hook with matcher `clear` prints the handoff, which Claude Code adds to the fresh context, then types a short "continue from the handoff" prompt.

In a terminal without a way in, like Warp, there's nothing to type into the pane, so step 2 is yours: type `/clear` within 60 minutes and step 3 still runs.

For a new session, the script writes a small launcher and opens it in a new tab or window.

### Terminals

| Terminal | `/clear` typed for you | New session opens in | Tested |
|---|---|---|---|
| tmux (inside any terminal) | yes, `tmux send-keys` | new tmux window | yes, on Linux |
| iTerm2 | yes, AppleScript | new tab | not yet |
| Ghostty 1.3 or later, macOS | yes, AppleScript | new tab | not yet |
| Ghostty before 1.3, or on Linux | no, you type it | new window | not yet |
| Terminal.app | yes, AppleScript `do script` | new window (Terminal.app can't open a tab from a script) | not yet |
| Warp | no, Warp has no way in for a script, so you type it | new tab, through a Warp Tab Config | not yet |
| kitty | yes, with `allow_remote_control` and `listen_on` set | new tab (needs `allow_remote_control`) | not yet |
| WezTerm | no, you type it | new tab (`wezterm cli spawn`) | not yet |
| VS Code, Cursor, others on macOS | no, you type it | new Terminal.app window | not yet |
| other terminals on Linux, when `gnome-terminal` is installed | no, you type it | new GNOME Terminal tab | not yet |
| anything else | no, you type it | prints the command to run | |

How the plugin finds the pane: tmux, iTerm2 and kitty tell it through environment variables. Terminal.app is matched by the tab's tty. Ghostty has no such variable, so when you run `/fresh-session` the plugin picks the focused Ghostty terminal if it's in this project's folder, or else the only Ghostty terminal in that folder; if it can't tell, `/clear` is yours to type.

For kitty, add these to `kitty.conf` and restart kitty:

```
allow_remote_control yes
listen_on unix:/tmp/kitty
```

`listen_on` matters for `/clear`: without it kitty answers over the terminal itself, and its answer would land in Claude Code's input, so the plugin leaves `/clear` to you.

## Options

You can run the scripts yourself from a shell. They're in the cloned repository, or in `~/.claude/hooks/` and `~/.claude/skills/hand-off-to-new-session/scripts/` after `install.sh`:

```bash
session-handoff.sh clear [--stdin] [--manual] [--no-continue]
session-handoff.sh tab   [--stdin] [--name <name>] [--prompt <text>] [--no-handoff] [-- <claude args>]
session-handoff.sh path        # where the handoff file goes
new-session.sh [--stdin] [--name <name>] [--prompt <text>] [--no-handoff] [-- <claude args>]
```

- `--no-continue`: clear, load the handoff, and wait for your prompt instead of continuing.
- `--manual`: don't type `/clear`; you type it.
- `tab --no-handoff --name scratch`: a plain new session in a new tab, handy from your own shell.
- `tab ... -- --permission-mode plan --model sonnet`: extra flags for the new `claude`.

Handoffs live in `<project>/.claude/handoff/` (it gets its own `.gitignore`), or in `$CLAUDE_HANDOFF_DIR`. Loaded handoffs move to `used/`.

## Troubleshooting

- **`/clear` didn't run by itself:** that's expected in the terminals the [table](#terminals) marks "no", so type `/clear` within 60 minutes. In Ghostty, check that you have 1.3 or later. In kitty, check `listen_on`. Otherwise run `/hooks` and check that the Stop and SessionStart hooks from this plugin are listed; if not, run `/reload-plugins` or start a new session.
- **macOS asks whether your terminal may control iTerm2, Ghostty or Terminal:** allow it, because that's how the script types `/clear` or opens the window. You can change it later in System Settings > Privacy & Security > Automation.
- **The new chat started without the handoff:** the handoff loads only after a `/clear` in the same terminal pane, within 60 minutes. Ask the new chat to read the handoff, which is still waiting in `.claude/handoff/armed/`.
- **No tab opened:** Claude shows a `bash …launch.sh` line; run it in a new tab yourself. In kitty, turn on `allow_remote_control`.
- **Warp shows a "Claude handoff" Tab Config:** that's the file the plugin uses to open a tab in Warp, `~/.warp/tab_configs/claude_fresh_session.toml`. It's rewritten for each new session, and you can delete it any time.

## Limits

- Typing into the pane is a workaround, not a Claude Code feature: if you type in that pane in the 1.5 seconds after Claude's turn ends, the two can mix.
- `clear` is only automatic in the terminals the [table](#terminals) marks "yes".
- Terminal.app's `do script` sends the text and Return together, and Ghostty's `input text` pastes, so a terminal that handles pasted text differently might need a Return from you. Neither has been tried yet.
- The handoff is only as good as what Claude writes; the next session treats it as claims to check.

## Tests

`evals/` holds six [plugin eval](https://code.claude.com/docs/en/plugin-evals) cases that check Claude picks the right skill: two requests that should run `fresh-session`, two that should run `hand-off-to-new-session`, and two that should run neither. The cases allow no Bash, so nothing is typed into a terminal or opened. From the repository root:

```bash
claude plugin eval . --ablation none
```

The first run asks you to trust the plugin directory. Each case runs three times, and every run is a real model call on your account. Add `--runs 1` for a quick pass, or drop `--ablation none` to also run each case without the plugin. Results go to `evals/results/`, which is git-ignored.

These evals check only which skill Claude picks. For the scripts, `bash tests/terminals.sh` runs them against stand-ins for `osascript`, `kitten`, `tmux`, `open` and friends, and checks what each terminal would be sent. It runs on Linux or macOS and touches no real terminal, so it can't tell whether a real terminal accepts what it's sent.

## License and security

[MIT](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
