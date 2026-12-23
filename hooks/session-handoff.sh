#!/usr/bin/env bash
# session-handoff.sh: start over with a fresh context from inside a Claude Code session.
#
# Claude Code has no tool, skill or hook output that runs /clear or opens a session, so this script does the next
# best thing: the session writes a short handoff, and either
#   clear  types /clear into this session's own terminal pane once the turn ends (tmux, iTerm2, Ghostty 1.3+,
#          Terminal.app, kitty with listen_on), then the SessionStart "clear" hook loads the handoff and types a
#          "continue" prompt. In other terminals (Warp too) you type /clear yourself and the hook still loads it.
#   tab    opens a new terminal tab in the same folder running `claude -n <name> "<prompt>"`, the prompt pointing at
#          the handoff (tmux, iTerm2, Ghostty, Warp, WezTerm, kitty; Terminal.app and others get a new window).
#
# Usage (the fresh-session skill calls it; you can run it yourself too):
#   session-handoff.sh clear [--stdin] [--manual] [--no-continue]
#   session-handoff.sh tab [--stdin] [--name <name>] [--prompt <text>] [--no-handoff] [-- <claude args>]
#   session-handoff.sh path          # prints where the handoff file goes
#   session-handoff.sh stop-hook     # Stop hook: fires an armed /clear
#   session-handoff.sh clear-hook    # SessionStart "clear" hook: loads an armed handoff
# --stdin reads the handoff from standard input instead of the handoff file.
#
# Files live in $CLAUDE_HANDOFF_DIR, by default <project>/.claude/handoff (it gets its own .gitignore):
# next.md is the handoff; armed/<key>.* wait for this terminal's /clear; <stamp>.md and <stamp>.launch.sh belong to
# a tab; used/ keeps loaded handoffs. Hooks never fail the session: every hook path exits 0.

set -u

dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"
# Where the current Claude is working (it may be a subfolder of the project): the new tab starts here.
here="$PWD"
base="${CLAUDE_HANDOFF_DIR:-$dir/.claude/handoff}"
armed="$base/armed"
handoff="$base/next.md"
# How long an armed handoff stays valid for a /clear typed by hand.
max_age_min=60
continue_prompt='Continue from the handoff above: treat its claims as things to check, then do its Next step.'

say() { printf '%s\n' "$*"; }
warn() { printf 'session-handoff: %s\n' "$*" >&2; }

# Which terminal pane this session runs in, as a file-safe key, and how to type into it.
pane_key() {
  if [ -n "${TMUX:-}" ] && [ -n "${TMUX_PANE:-}" ] && command -v tmux >/dev/null 2>&1; then
    say "tmux-${TMUX_PANE#%}"
  elif [ "${TERM_PROGRAM:-}" = "iTerm.app" ] && [ -n "${ITERM_SESSION_ID:-}" ]; then
    say "iterm-${ITERM_SESSION_ID#*:}"
  elif [ -n "${KITTY_WINDOW_ID:-}" ] && [ -n "${KITTY_LISTEN_ON:-}" ] && [ -n "$(kitty_bin)" ]; then
    # Only through kitty's socket (listen_on): over the tty, kitty's reply would land in Claude Code's input.
    say "kitty-${KITTY_WINDOW_ID}"
  elif [ "$(uname)" = Darwin ] && [ "${TERM_PROGRAM:-}" = ghostty ] && [ -n "$(claude_tty)" ]; then
    say "ghostty-$(claude_tty)"
  elif [ "$(uname)" = Darwin ] && [ "${TERM_PROGRAM:-}" = Apple_Terminal ] && [ -n "$(claude_tty)" ]; then
    say "terminal-$(claude_tty)"
  else
    say "manual"
  fi
}

# kitty's remote-control command: kitten (kitty 0.28+) or kitty itself, on PATH or in the macOS app bundle.
kitty_bin() {
  local b
  for b in kitten kitty /Applications/kitty.app/Contents/MacOS/kitten /Applications/kitty.app/Contents/MacOS/kitty; do
    if command -v "$b" >/dev/null 2>&1; then
      say "$b"
      return 0
    fi
  done
}

# The terminal device of the Claude Code process (ttys003 on macOS), or nothing when there is none.
claude_tty() {
  local pid t
  pid=$(claude_pid)
  t=$(ps -o tty= -p "${pid:-$$}" 2>/dev/null | tr -d ' ')
  case "$t" in "" | "?" | "??") return 0 ;; esac
  say "${t//\//-}"
}

# Ghostty (1.3+) has no environment variable for its terminal, so ask it which terminal runs in this folder: the
# focused one if its folder matches, else the only one with that folder. Prints the terminal's id, or nothing.
ghostty_terminal_id() {
  local listing want kind id wd focused="" match="" count=0
  listing=$(osascript - 2>/dev/null <<"APPLESCRIPT"
set sep to character id 9
set out to ""
tell application "Ghostty"
  try
    set ft to focused terminal of selected tab of front window
    set out to out & "focused" & sep & (id of ft as text) & sep & (working directory of ft as text) & linefeed
  end try
  repeat with t in terminals
    try
      set out to out & "any" & sep & (id of t as text) & sep & (working directory of t as text) & linefeed
    end try
  end repeat
end tell
return out
APPLESCRIPT
  ) || return 0
  want=$(norm_dir "$dir")
  while IFS=$'\t' read -r kind id wd; do
    [ -n "$id" ] || continue
    [ "$(norm_dir "$wd")" = "$want" ] || continue
    if [ "$kind" = focused ]; then
      focused="$id"
    else
      match="$id"
      count=$((count + 1))
    fi
  done <<<"$listing"
  if [ -n "$focused" ]; then
    say "$focused"
  elif [ "$count" = 1 ]; then
    say "$match"
  fi
}

# A folder as Ghostty may report it (file:// URL, trailing slash) in plain form.
norm_dir() {
  local d="${1#file://}"
  d="${d#localhost}"
  d="${d%/}"
  say "${d:-/}"
}

# Type text into the pane named by key, then press Return. Runs detached, so the caller can exit at once.
type_later() { # key delay_seconds text
  local key="$1" delay="$2" text="$3"
  case "$key" in
    tmux-*)
      nohup bash -c 'sleep "$1"; tmux send-keys -t "%$2" -l "$3"; sleep 0.4; tmux send-keys -t "%$2" Enter' \
        _ "$delay" "${key#tmux-}" "$text" >/dev/null 2>&1 &
      ;;
    iterm-*)
      # write text without its newline, then an empty write text for Return, so the text is not pasted as one block.
      nohup bash -c 'sleep "$1"; osascript - "$2" "$3" <<"APPLESCRIPT"
on run argv
  set targetId to item 1 of argv
  set theText to item 2 of argv
  tell application "iTerm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if unique id of s is targetId then
            tell s to write text theText newline no
            delay 0.4
            tell s to write text ""
            return
          end if
        end repeat
      end repeat
    end repeat
  end tell
end run
APPLESCRIPT' _ "$delay" "${key#iterm-}" "$text" >/dev/null 2>&1 &
      ;;
    kitty-*)
      # send-text reads Python-style escapes, so backslashes in the text are doubled and \r is Return.
      nohup bash -c 'sleep "$1"; "$2" @ send-text --match "id:$3" -- "$4"; sleep 0.4; "$2" @ send-text --match "id:$3" -- "\r"' \
        _ "$delay" "$(kitty_bin)" "${key#kitty-}" "${text//\\/\\\\}" >/dev/null 2>&1 &
      ;;
    ghostty-*)
      local target
      target=$(cat "$armed/$key.target" 2>/dev/null)
      [ -n "$target" ] || return 1
      # input text pastes, so Return goes separately as a key press.
      nohup bash -c 'sleep "$1"; osascript - "$2" "$3" <<"APPLESCRIPT"
on run argv
  set targetId to item 1 of argv
  set theText to item 2 of argv
  tell application "Ghostty"
    repeat with t in terminals
      if (id of t as text) is targetId then
        input text theText to t
        delay 0.4
        send key "enter" to t
        return
      end if
    end repeat
  end tell
end run
APPLESCRIPT' _ "$delay" "$target" "$text" >/dev/null 2>&1 &
      ;;
    terminal-*)
      # Terminal.app's do script types the text and a Return into the tab whose tty matches.
      nohup bash -c 'sleep "$1"; osascript - "$2" "$3" <<"APPLESCRIPT"
on run argv
  set targetTty to item 1 of argv
  set theText to item 2 of argv
  tell application "Terminal"
    repeat with w in windows
      repeat with t in tabs of w
        if tty of t is targetTty then
          do script theText in t
          return
        end if
      end repeat
    end repeat
  end tell
end run
APPLESCRIPT' _ "$delay" "/dev/${key#terminal-}" "$text" >/dev/null 2>&1 &
      ;;
    *) return 1 ;;
  esac
  disown 2>/dev/null || true
}

# The Claude Code process this script runs under (the Bash tool and hooks are its children), or nothing when unsure.
# A headless `claude -p` started from the same pane (a script or runner) has its own process, so its Stop hook can't fire
# a /clear armed by the interactive session.
claude_pid() {
  local p="$PPID" i cmd first
  for i in 1 2 3 4 5 6; do
    cmd=$(ps -o command= -p "$p" 2>/dev/null) || return 0
    first="${cmd%% *}"
    case "${first##*/}:$cmd" in
      claude:* | *@anthropic-ai/claude-code*) say "$p"; return 0 ;;
    esac
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ') || return 0
    [ -n "$p" ] && [ "$p" -gt 1 ] || return 0
  done
}

prepare_base() {
  mkdir -p "$base"
  [ -f "$base/.gitignore" ] || printf '*\n' >"$base/.gitignore"
}

need_handoff() { # from_stdin
  prepare_base
  if [ "${1:-0}" = 1 ]; then
    cat >"$handoff"
  fi
  if [ ! -s "$handoff" ]; then
    warn "no handoff at $handoff: write it first or pass it with --stdin."
    exit 1
  fi
}

cmd_clear() {
  local manual=0 cont=1 from_stdin=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --stdin) from_stdin=1 ;;
      --manual) manual=1 ;;
      --no-continue) cont=0 ;;
      *) warn "unknown option $1"; exit 1 ;;
    esac
    shift
  done
  need_handoff "$from_stdin"
  local key target
  key=$(pane_key)
  [ "$manual" = 1 ] && key=manual
  mkdir -p "$armed"
  if [ "${key%%-*}" = ghostty ]; then
    target=$(ghostty_terminal_id)
    if [ -n "$target" ]; then
      printf '%s\n' "$target" >"$armed/$key.target"
    else
      warn "couldn't tell which Ghostty terminal this is (Ghostty 1.3 or later is needed), so /clear is yours to type."
      key=manual
    fi
  fi
  mv "$handoff" "$armed/$key.md"
  if [ "$key" = manual ]; then
    : >"$armed/$key.manual"
    say "Handoff saved. Type /clear in this session within ${max_age_min} minutes and the fresh chat starts with it."
  else
    claude_pid >"$armed/$key.auto"
    [ "$cont" = 1 ] && : >"$armed/$key.continue"
    if [ "$cont" = 1 ]; then
      say "Handoff saved. When this turn ends, /clear runs by itself and the fresh chat continues from the handoff."
    else
      say "Handoff saved. When this turn ends, /clear runs by itself and the fresh chat waits for your prompt."
    fi
  fi
}

cmd_stop_hook() {
  cat >/dev/null 2>&1 || true
  local key
  key=$(pane_key)
  [ "$key" = manual ] && exit 0
  [ -f "$armed/$key.auto" ] || exit 0
  local want got
  want=$(cat "$armed/$key.auto" 2>/dev/null)
  got=$(claude_pid)
  # Another Claude process in this pane (a headless run) ended a turn: not ours.
  if [ -n "$want" ] && [ -n "$got" ] && [ "$want" != "$got" ]; then exit 0; fi
  rm -f "$armed/$key.auto"
  type_later "$key" 1.5 "/clear" || true
  exit 0
}

cmd_clear_hook() {
  cat >/dev/null 2>&1 || true
  local key file
  key=$(pane_key)
  file="$armed/$key.md"
  if [ ! -f "$file" ]; then
    # A handoff armed by hand (or from another terminal kind) counts only while it is recent.
    key=manual
    file="$armed/manual.md"
    [ -f "$file" ] || exit 0
    if [ -z "$(find "$file" -mmin "-$max_age_min" 2>/dev/null)" ]; then
      exit 0
    fi
  fi
  say "A handoff written by the previous chat in this terminal, just before /clear (its claims are unchecked):"
  say ""
  cat "$file"
  mkdir -p "$base/used"
  mv "$file" "$base/used/$(date +%Y%m%d-%H%M%S)-$key.md" 2>/dev/null || rm -f "$file"
  rm -f "$armed/$key.manual" "$armed/$key.auto"
  if [ -f "$armed/$key.continue" ]; then
    rm -f "$armed/$key.continue"
    type_later "$key" 2 "$continue_prompt" || true
  fi
  rm -f "$armed/$key.target"
  exit 0
}

q() { printf '%q' "$1"; }

# The newest transcript of this folder's sessions holds the /rename title ("custom-title") and the /color
# ("agent-color"). Sets sess_title and sess_color (empty when unset or unreadable).
sess_title="" sess_color=""
read_session_meta() {
  local pdir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$(printf '%s' "$dir" | sed 's/[^A-Za-z0-9]/-/g')" f
  f=$(ls -t "$pdir"/*.jsonl 2>/dev/null | head -n 1)
  [ -n "$f" ] || return 0
  sess_title=$(grep '"type":"custom-title"' "$f" | tail -n 1 | sed -n 's/.*"customTitle":"\([^"]*\)".*/\1/p')
  sess_color=$(grep '"type":"agent-color"' "$f" | tail -n 1 | sed -n 's/.*"agentColor":"\([^"]*\)".*/\1/p')
  case "$sess_color" in *[!A-Za-z0-9_-]*) sess_color="" ;; esac
}
# A TOML basic string: backslashes and double quotes escaped.
toml_str() {
  local s="${1//\\/\\\\}"
  printf '"%s"' "${s//\"/\\\"}"
}

# Open a new tab (or window) in the terminal this session runs in, running the launcher script.
open_tab() { # launcher name
  local launcher="$1" name="$2"
  if [ -n "${TMUX:-}" ] && command -v tmux >/dev/null 2>&1; then
    tmux new-window -c "$here" -n "$name" "bash $(q "$launcher")" && say "Opened tmux window '$name'." && return 0
  fi
  case "${TERM_PROGRAM:-}" in
    iTerm.app)
      # The tab goes in the window that holds this session, not whichever window is in front.
      osascript - "bash $(q "$launcher")" "${ITERM_SESSION_ID#*:}" <<'APPLESCRIPT' && say "Opened a new iTerm2 tab." && return 0
on run argv
  tell application "iTerm2"
    if (count of windows) is 0 then create window with default profile
    set targetWindow to current window
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if unique id of s is (item 2 of argv) then set targetWindow to w
        end repeat
      end repeat
    end repeat
    tell targetWindow
      set newTab to (create tab with default profile)
      tell current session of newTab to write text (item 1 of argv)
    end tell
  end tell
end run
APPLESCRIPT
      ;;
    WarpTerminal)
      # Warp has no way to type into a tab, but a Tab Config can run a command in a new tab. The plugin keeps one,
      # claude_fresh_session.toml, and rewrites it for each new session.
      local wdir="$HOME/.warp" scheme=warp
      if [ ! -d "$wdir" ] && [ -d "$HOME/.warp-preview" ]; then wdir="$HOME/.warp-preview" scheme=warppreview; fi
      if mkdir -p "$wdir/tab_configs" && {
        say 'name = "Claude handoff"'
        say ''
        say '[[panes]]'
        say 'id = "main"'
        say 'type = "terminal"'
        say "directory = $(toml_str "$here")"
        say "commands = [$(toml_str "bash $(q "$launcher")")]"
      } >"$wdir/tab_configs/claude_fresh_session.toml" &&
        open "$scheme://tab_config/claude_fresh_session"; then
        say "Opened a new Warp tab." && return 0
      fi
      ;;
    WezTerm)
      wezterm cli spawn --cwd "$here" -- bash "$launcher" >/dev/null && say "Opened a new WezTerm tab." && return 0
      ;;
    ghostty)
      if [ "$(uname)" = Darwin ]; then
        # Ghostty 1.3+ opens a tab by AppleScript. The launcher goes in as typed input, so the login shell and its PATH
        # load first (-e would skip them). Older Ghostty gets a new window.
        # The tab goes in the window that holds this session (found by its terminal id), else the front window.
        osascript - "$here" "bash $(q "$launcher")" "$(ghostty_terminal_id)" >/dev/null 2>&1 <<'APPLESCRIPT' && say "Opened a new Ghostty tab." && return 0
on run argv
  tell application "Ghostty"
    set cfg to new surface configuration
    set initial working directory of cfg to (item 1 of argv)
    set initial input of cfg to (item 2 of argv) & linefeed
    if (count of windows) is 0 then
      new window with configuration cfg
      return
    end if
    set targetWindow to front window
    if (item 3 of argv) is not "" then
      repeat with w in windows
        repeat with tb in tabs of w
          repeat with t in terminals of tb
            if (id of t as text) is (item 3 of argv) then set targetWindow to w
          end repeat
        end repeat
      end repeat
    end if
    new tab in targetWindow with configuration cfg
  end tell
end run
APPLESCRIPT
        open -na Ghostty --args --working-directory="$here" -e bash "$launcher" && say "Opened a new Ghostty window." && return 0
      else
        nohup ghostty --working-directory="$here" -e bash "$launcher" >/dev/null 2>&1 &
        say "Opened a new Ghostty window." && return 0
      fi
      ;;
  esac
  if [ -n "${KITTY_WINDOW_ID:-}" ] && [ -n "$(kitty_bin)" ]; then
    "$(kitty_bin)" @ launch --type=tab --cwd "$here" bash "$launcher" >/dev/null 2>&1 && say "Opened a new kitty tab." && return 0
  fi
  if [ "$(uname)" = Darwin ]; then
    osascript - "bash $(q "$launcher")" <<'APPLESCRIPT' && say "Opened a new Terminal window (this terminal can't open a tab from a script)." && return 0
on run argv
  tell application "Terminal"
    activate
    do script (item 1 of argv)
  end tell
end run
APPLESCRIPT
  elif command -v gnome-terminal >/dev/null 2>&1; then
    gnome-terminal --tab --working-directory="$here" -- bash "$launcher" && say "Opened a new GNOME Terminal tab." && return 0
  fi
  return 1
}

cmd_tab() {
  local name="" prompt="" use_handoff=1 from_stdin=0
  local -a extra=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --name) name="${2:-}"; shift ;;
      --prompt) prompt="${2:-}"; shift ;;
      --stdin) from_stdin=1 ;;
      --no-handoff) use_handoff=0 ;;
      --) shift; extra=("$@"); break ;;
      *) warn "unknown option $1"; exit 1 ;;
    esac
    shift
  done
  if ! command -v claude >/dev/null 2>&1; then
    warn "the claude command is not on PATH."
    exit 1
  fi
  local stamp
  stamp=$(date +%Y%m%d-%H%M%S)
  read_session_meta
  if [ -z "$name" ]; then
    if [ -n "$sess_title" ]; then name="$sess_title-2"; else name="handoff-$stamp"; fi
  fi
  prepare_base
  if [ "$use_handoff" = 1 ]; then
    need_handoff "$from_stdin"
    mv "$handoff" "$base/$stamp.md"
    local rel="${base#"$dir"/}/$stamp.md"
    [ "$here" = "$dir" ] || rel="$base/$stamp.md"
    prompt="${prompt:+$prompt

}Another chat handed this work over in $rel: read it first, treat its claims as things to check, then do its Next step."
  fi
  if [ -n "$sess_color" ]; then
    prompt="${prompt:+$prompt

}First run /color $sess_color so this session matches the colour of the one it came from."
  fi
  local launcher="$base/$stamp.launch.sh" prompt_file="$base/$stamp.prompt.txt"
  printf '%s' "$prompt" >"$prompt_file"
  {
    say '#!/usr/bin/env bash'
    say "cd $(q "$here") || exit 1"
    say "prompt=\$(cat $(q "$prompt_file"))"
    local args="" a
    for a in ${extra[@]+"${extra[@]}"}; do args+=" $(q "$a")"; done
    say "if [ -n \"\$prompt\" ]; then exec claude -n $(q "$name")$args \"\$prompt\"; else exec claude -n $(q "$name")$args; fi"
  } >"$launcher"
  chmod +x "$launcher"
  if ! open_tab "$launcher" "$name"; then
    say "Couldn't open a tab from this terminal. Run this in a new tab yourself:"
    say "  bash $(q "$launcher")"
  fi
}

case "${1:-}" in
  clear) shift; cmd_clear "$@" ;;
  tab) shift; cmd_tab "$@" ;;
  stop-hook) cmd_stop_hook ;;
  clear-hook) cmd_clear_hook ;;
  path) say "$handoff" ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
