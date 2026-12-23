#!/usr/bin/env bash
# new-session.sh: hand the work over to a new Claude Code session in a new terminal tab.
#
# Needs no hooks, so it works as a plain skill (copied into ~/.claude/skills) as well as inside the fresh-session
# plugin. It saves the handoff, then opens a new tab in the same folder running `claude -n <name> "<prompt>"`, the
# prompt pointing at the handoff (tmux, iTerm2, Ghostty, Warp, WezTerm, kitty, GNOME Terminal; Terminal.app and other
# macOS terminals get a new window). This chat stays as it is.
#
# Usage (the hand-off-to-new-session skill calls it; you can run it yourself too):
#   new-session.sh [--stdin] [--name <name>] [--prompt <text>] [--no-handoff] [-- <claude args>]
#   new-session.sh path       # prints where the handoff file goes
# --stdin reads the handoff from standard input instead of the handoff file.
#
# Files live in $CLAUDE_HANDOFF_DIR, by default <project>/.claude/handoff (it gets its own .gitignore):
# <stamp>.md is the handoff, <stamp>.prompt.txt and <stamp>.launch.sh start the new session.
# NEW_SESSION_NO_OPEN=1 writes the launcher and prints it without opening a tab (for testing).

set -u

dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"
# Where the current Claude is working (it may be a subfolder of the project): the new tab starts here.
here="$PWD"
base="${CLAUDE_HANDOFF_DIR:-$dir/.claude/handoff}"
handoff="$base/next.md"

say() { printf '%s\n' "$*"; }
warn() { printf 'new-session: %s\n' "$*" >&2; }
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
# A TOML basic string: backslashes and double quotes escaped.
toml_str() {
  local s="${1//\\/\\\\}"
  printf '"%s"' "${s//\"/\\\"}"
}

prepare_base() {
  mkdir -p "$base"
  [ -f "$base/.gitignore" ] || printf '*\n' >"$base/.gitignore"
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

cmd_new() {
  local name="" prompt="" use_handoff=1 from_stdin=0 no_open="${NEW_SESSION_NO_OPEN:-0}"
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
    [ "$from_stdin" = 1 ] && cat >"$handoff"
    if [ ! -s "$handoff" ]; then
      warn "no handoff at $handoff: write it first or pass it with --stdin."
      exit 1
    fi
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
  if [ "$no_open" = 1 ] || ! open_tab "$launcher" "$name"; then
    say "Couldn't open a tab from this terminal. Run this in a new tab yourself:"
    say "  bash $(q "$launcher")"
  fi
}

case "${1:-}" in
  path) say "$handoff" ;;
  -h | --help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) cmd_new "$@" ;;
esac
