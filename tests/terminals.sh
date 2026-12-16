#!/usr/bin/env bash
# tests/terminals.sh: checks what the scripts send to each terminal, with stand-ins for the terminals' own commands.
#
# Runs on Linux or macOS and touches no real terminal: osascript, kitten, open, tmux, wezterm, uname, ps and claude
# are replaced by stubs that log their arguments (and AppleScript) to a temp folder. It proves the scripts pick the
# right terminal and pass the right commands; it can't prove a real terminal accepts them.
#
#   bash tests/terminals.sh

set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
hook="$root/hooks/session-handoff.sh"
newsession="$root/skills/hand-off-to-new-session/scripts/new-session.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stub="$tmp/bin"
mkdir -p "$stub"
real_ps=$(command -v ps)

pass=0 fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '     %s\n' "$2"; }
has() { # name file text
  if grep -qF -- "$3" "$2" 2>/dev/null; then ok "$1"; else bad "$1" "no '$3' in $(basename "$2")"; fi
}
hasnt() { # name file text
  if grep -qF -- "$3" "$2" 2>/dev/null; then bad "$1" "unexpected '$3' in $(basename "$2")"; else ok "$1"; fi
}

# Stubs. Each logs one line to $LOG/calls; osascript also keeps its script.
cat >"$stub/logcall" <<'EOF'
#!/usr/bin/env bash
{ printf '%s' "$1"; shift; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'; } >>"$LOG/calls"
EOF
for c in kitten tmux wezterm open; do
  printf '#!/usr/bin/env bash\n"%s/logcall" %s "$@"\n' "$stub" "$c" >"$stub/$c"
done
cat >"$stub/osascript" <<'EOF'
#!/usr/bin/env bash
"$(dirname "$0")/logcall" osascript "$@"
n=$(ls "$LOG" | grep -c '^script')
cat >"$LOG/script$n.applescript"
if grep -q '"focused"' "$LOG/script$n.applescript"; then printf '%b' "${FAKE_GHOSTTY_LISTING:-}"; fi
exit "${FAKE_OSASCRIPT_RC:-0}"
EOF
printf '#!/usr/bin/env bash\necho "${FAKE_UNAME:-Linux}"\n' >"$stub/uname"
cat >"$stub/ps" <<EOF
#!/usr/bin/env bash
case "\$*" in *tty=*) echo "\${FAKE_TTY:-}" ;; *) exec "$real_ps" "\$@" ;; esac
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$stub/claude"
chmod +x "$stub"/*

project="$tmp/my 'project' dir"
mkdir -p "$project"

# Run a script in a clean environment: run <log> <var=value...> -- <script args...>
run() {
  local log="$1"; shift
  local -a vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  mkdir -p "$log"
  : >"$log/calls"
  (cd "$project" && env -i PATH="$stub:/usr/bin:/bin" HOME="$tmp/home" LOG="$log" \
    CLAUDE_PROJECT_DIR="$project" ${vars[@]+"${vars[@]}"} bash "$@") >"$log/out" 2>&1
}
handoff='# Handoff: test
## Next
- check C:\path stays as typed'

# Arm a /clear, end the turn, then run the SessionStart hook, waiting for the typed text each time.
clear_cycle() { # log vars...
  local log="$1"; shift
  printf '%s\n' "$handoff" | run "$log" "$@" -- "$hook" clear --stdin
  cp "$log/out" "$log/arm.out"
  run "$log.stop" "$@" -- "$hook" stop-hook </dev/null
  sleep 2.5
  cat "$log.stop/calls" >>"$log/calls"
  cat "$log.stop"/script*.applescript >>"$log/typed.applescript" 2>/dev/null
  run "$log.start" "$@" -- "$hook" clear-hook </dev/null
  cp "$log.start/out" "$log/start.out"
  sleep 3
  cat "$log.start/calls" >>"$log/calls"
  cat "$log.start"/script*.applescript >>"$log/typed.applescript" 2>/dev/null
}

echo "# automatic /clear"

clear_cycle "$tmp/kitty" TERM=xterm-kitty KITTY_WINDOW_ID=7 KITTY_LISTEN_ON=unix:/tmp/kitty
has "kitty: armed for the pane" "$tmp/kitty/arm.out" "/clear runs by itself"
has "kitty: types /clear into window 7" "$tmp/kitty/calls" "kitten [@] [send-text] [--match] [id:7] [--] [/clear]"
has "kitty: presses Return" "$tmp/kitty/calls" "kitten [@] [send-text] [--match] [id:7] [--] [\\r]"
has "kitty: handoff loads after /clear" "$tmp/kitty/start.out" "check C:\\path stays as typed"
has "kitty: types the continue prompt" "$tmp/kitty/calls" "[Continue from the handoff above"

clear_cycle "$tmp/kitty-tty" TERM=xterm-kitty KITTY_WINDOW_ID=7
has "kitty without listen_on: falls back to typing /clear yourself" "$tmp/kitty-tty/arm.out" "Type /clear"
hasnt "kitty without listen_on: types nothing" "$tmp/kitty-tty/calls" "send-text"

listing='focused\t42\t'"$project"'/\nany\t41\t/somewhere/else\nany\t42\tfile://'"$project"'\n'
clear_cycle "$tmp/ghostty" FAKE_UNAME=Darwin FAKE_TTY=ttys009 TERM_PROGRAM=ghostty FAKE_GHOSTTY_LISTING="$listing"
has "ghostty: armed for the pane" "$tmp/ghostty/arm.out" "/clear runs by itself"
has "ghostty: types /clear into terminal 42" "$tmp/ghostty/calls" "osascript [-] [42] [/clear]"
has "ghostty: uses input text and an Enter key" "$tmp/ghostty/typed.applescript" 'send key "enter" to t'
has "ghostty: types the continue prompt" "$tmp/ghostty/calls" "osascript [-] [42] [Continue from the handoff above"
has "ghostty: handoff loads after /clear" "$tmp/ghostty/start.out" "check C:\\path stays as typed"

listing='any\t41\t/a\nany\t43\t'"$project"'\n'
clear_cycle "$tmp/ghostty-unfocused" FAKE_UNAME=Darwin FAKE_TTY=ttys009 TERM_PROGRAM=ghostty FAKE_GHOSTTY_LISTING="$listing"
has "ghostty: finds the only terminal in this folder" "$tmp/ghostty-unfocused/calls" "osascript [-] [43] [/clear]"

listing='any\t41\t'"$project"'\nany\t43\t'"$project"'\n'
clear_cycle "$tmp/ghostty-ambiguous" FAKE_UNAME=Darwin FAKE_TTY=ttys009 TERM_PROGRAM=ghostty FAKE_GHOSTTY_LISTING="$listing"
has "ghostty: two unfocused matches, so /clear is yours" "$tmp/ghostty-ambiguous/arm.out" "Type /clear"

clear_cycle "$tmp/ghostty-old" FAKE_UNAME=Darwin FAKE_TTY=ttys009 TERM_PROGRAM=ghostty FAKE_OSASCRIPT_RC=1
has "ghostty before 1.3: says why and leaves /clear to you" "$tmp/ghostty-old/arm.out" "Ghostty 1.3 or later"
has "ghostty before 1.3: handoff still loads after a typed /clear" "$tmp/ghostty-old/start.out" "check C:\\path stays as typed"

clear_cycle "$tmp/terminal" FAKE_UNAME=Darwin FAKE_TTY=ttys005 TERM_PROGRAM=Apple_Terminal
has "Terminal.app: armed for the pane" "$tmp/terminal/arm.out" "/clear runs by itself"
has "Terminal.app: types /clear into the tab on ttys005" "$tmp/terminal/calls" "osascript [-] [/dev/ttys005] [/clear]"
has "Terminal.app: uses do script in that tab" "$tmp/terminal/typed.applescript" "do script theText in t"

clear_cycle "$tmp/warp" FAKE_UNAME=Darwin FAKE_TTY=ttys006 TERM_PROGRAM=WarpTerminal
has "Warp: /clear is yours to type" "$tmp/warp/arm.out" "Type /clear"
has "Warp: handoff loads after a typed /clear" "$tmp/warp/start.out" "check C:\\path stays as typed"

clear_cycle "$tmp/tmux" TMUX=/tmp/tmux-1/default,1,0 TMUX_PANE=%3
has "tmux (unchanged): types /clear into pane %3" "$tmp/tmux/calls" "tmux [send-keys] [-t] [%3] [-l] [/clear]"

echo "# new session in a new tab"

printf '%s\n' "$handoff" | run "$tmp/tab-warp" FAKE_UNAME=Darwin TERM_PROGRAM=WarpTerminal -- "$newsession" --stdin --name warp-test
cfg="$tmp/home/.warp/tab_configs/claude_fresh_session.toml"
has "Warp: says it opened a tab" "$tmp/tab-warp/out" "Opened a new Warp tab."
has "Warp: opens the Tab Config" "$tmp/tab-warp/calls" "open [warp://tab_config/claude_fresh_session]"
if python3 - "$cfg" "$project" <<'PY'; then ok "Warp: Tab Config is valid TOML with this folder and a launcher that bash can read"; else bad "Warp: Tab Config"; fi
import sys, shlex, subprocess
try:
    import tomllib  # Python 3.11+
except ImportError:
    print("     (no tomllib in this Python, so only the launcher is checked)")
    words = shlex.split(open(sys.argv[1]).read().split("commands = [", 1)[1].rsplit("]", 1)[0].strip('"').replace("\\\\", "\\"))
    subprocess.run(["bash", "-n", words[1]], check=True)
    sys.exit(0)
cfg = tomllib.load(open(sys.argv[1], "rb"))
pane = cfg["panes"][0]
assert pane["directory"] == sys.argv[2], pane["directory"]
cmd = pane["commands"][0]
words = shlex.split(cmd)
assert words[0] == "bash" and words[1].endswith(".launch.sh"), words
subprocess.run(["bash", "-n", words[1]], check=True)
PY

printf '%s\n' "$handoff" | run "$tmp/tab-ghostty" FAKE_UNAME=Darwin TERM_PROGRAM=ghostty -- "$hook" tab --stdin --name g
has "Ghostty: says it opened a tab" "$tmp/tab-ghostty/out" "Opened a new Ghostty tab."
has "Ghostty: passes this folder" "$tmp/tab-ghostty/calls" "[$project]"
has "Ghostty: types the launcher as input" "$tmp/tab-ghostty/script0.applescript" "set initial input of cfg"
hasnt "Ghostty: no -e window when the tab worked" "$tmp/tab-ghostty/calls" "open [-na]"

printf '%s\n' "$handoff" | run "$tmp/tab-ghostty-old" FAKE_UNAME=Darwin TERM_PROGRAM=ghostty FAKE_OSASCRIPT_RC=1 -- "$hook" tab --stdin --name g
has "Ghostty before 1.3: falls back to a new window" "$tmp/tab-ghostty-old/calls" "open [-na] [Ghostty]"

printf '%s\n' "$handoff" | run "$tmp/tab-kitty" TERM=xterm-kitty KITTY_WINDOW_ID=7 -- "$newsession" --stdin --name k
has "kitty: opens a tab" "$tmp/tab-kitty/calls" "kitten [@] [launch] [--type=tab]"

printf '%s\n' "$handoff" | run "$tmp/tab-terminal" FAKE_UNAME=Darwin TERM_PROGRAM=Apple_Terminal -- "$newsession" --stdin --name t
has "Terminal.app: opens a window with the launcher" "$tmp/tab-terminal/script0.applescript" "do script (item 1 of argv)"

for s in "$hook" "$newsession"; do
  if bash -n "$s"; then ok "syntax: $(basename "$s")"; else bad "syntax: $(basename "$s")"; fi
done

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
