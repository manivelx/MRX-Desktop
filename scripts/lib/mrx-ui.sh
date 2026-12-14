# shellcheck shell=bash
# Small terminal UI for the MRX scripts: colours, banner, steps, yes/no questions, spinner.
# Source it:  . "$(dirname "$0")/lib/mrx-ui.sh"
# Plain output is used when stdout is not a terminal or NO_COLOR is set. MRX_ASSUME_YES=1
# answers every question with its default "yes" (the --yes flag of the installer sets it).

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  UI_COLOR=1
  C_RED=$'\e[38;2;215;25;33m'; C_DIM=$'\e[38;5;245m'; C_OK=$'\e[38;5;114m'; C_WARN=$'\e[38;5;179m'
  C_BOLD=$'\e[1m'; C_OFF=$'\e[0m'; C_HIDE=$'\e[?25l'; C_SHOW=$'\e[?25h'
else
  UI_COLOR=0; C_RED=""; C_DIM=""; C_OK=""; C_WARN=""; C_BOLD=""; C_OFF=""; C_HIDE=""; C_SHOW=""
fi
UI_STEP_NOW=0; UI_STEP_ALL=0

ui_banner() { # title [subtitle]
  local title="$1" sub="${2:-}" w=58
  local line="" i
  # The box grows with its text, so a long subtitle stays inside it.
  (( ${#title} + 4 > w )) && w=$(( ${#title} + 4 ))
  (( ${#sub} + 4 > w )) && w=$(( ${#sub} + 4 ))
  for ((i = 0; i < w; i++)); do line+="─"; done
  printf '\n%s╭%s╮%s\n' "$C_RED" "$line" "$C_OFF"
  printf '%s│%s  %s%-*s%s%s│%s\n' "$C_RED" "$C_OFF" "$C_BOLD" $((w-2)) "$title" "$C_OFF" "$C_RED" "$C_OFF"
  [[ -n "$sub" ]] && printf '%s│%s  %s%-*s%s%s│%s\n' "$C_RED" "$C_OFF" "$C_DIM" $((w-2)) "$sub" "$C_OFF" "$C_RED" "$C_OFF"
  printf '%s╰%s╯%s\n\n' "$C_RED" "$line" "$C_OFF"
}
ui_steps() { UI_STEP_ALL="$1"; UI_STEP_NOW=0; }
ui_step() { # text
  UI_STEP_NOW=$((UI_STEP_NOW + 1))
  local bar="" i
  if [[ "$UI_STEP_ALL" -gt 0 ]]; then
    for ((i = 1; i <= UI_STEP_ALL; i++)); do [[ $i -le $UI_STEP_NOW ]] && bar+="■" || bar+="□"; done
    printf '\n%s%s%s %s[%d/%d]%s %s%s%s\n' "$C_RED" "$bar" "$C_OFF" "$C_DIM" "$UI_STEP_NOW" "$UI_STEP_ALL" "$C_OFF" "$C_BOLD" "$1" "$C_OFF"
  else
    printf '\n%s▸%s %s%s%s\n' "$C_RED" "$C_OFF" "$C_BOLD" "$1" "$C_OFF"
  fi
}
ui_ok()   { printf '  %s✔%s %s\n' "$C_OK" "$C_OFF" "$*"; }
ui_warn() { printf '  %s!%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
ui_err()  { printf '  %s✘%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; }
ui_info() { printf '  %s•%s %s\n' "$C_DIM" "$C_OFF" "$*"; }
ui_item() { printf '    %s%-22s%s %s\n' "$C_BOLD" "$1" "$C_OFF" "${2:-}"; }

# ui_ask "Question" [default y|n]  -> returns 0 for yes
ui_ask() {
  local question="$1" default="${2:-y}" hint answer
  [[ "$default" == y ]] && hint="[Y/n]" || hint="[y/N]"
  if [[ "${MRX_ASSUME_YES:-0}" == 1 ]]; then
    printf '  %s?%s %s %s%s yes (--yes)%s\n' "$C_RED" "$C_OFF" "$question" "$C_DIM" "$hint" "$C_OFF"
    return 0
  fi
  if [[ ! -t 0 ]]; then  # nobody to ask: take the safe default
    [[ "$default" == y ]]; return
  fi
  while true; do
    read -r -p "  ${C_RED}?${C_OFF} ${question} ${C_DIM}${hint}${C_OFF} " answer || return 1
    case "${answer,,}" in
      "") [[ "$default" == y ]]; return ;;
      y|yes) return 0 ;;
      n|no) return 1 ;;
      *) echo "    please answer y or n" ;;
    esac
  done
}

# ui_run "what it does" command args...   shows a spinner, prints the log only on failure
ui_run() {
  local label="$1"; shift
  local log; log="$(mktemp)"
  if [[ "$UI_COLOR" == 1 && -t 1 ]]; then
    "$@" >"$log" 2>&1 &
    local pid=$! i=0 frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    printf '%s' "$C_HIDE"
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s %s' "$C_RED" "${frames:i++%${#frames}:1}" "$C_OFF" "$label"
      sleep 0.1
    done
    printf '%s' "$C_SHOW"
    wait "$pid"; local rc=$?
    printf '\r\e[K'
    if [[ $rc -eq 0 ]]; then ui_ok "$label"; else ui_err "$label (exit $rc)"; sed 's/^/      /' "$log" | tail -n 25 >&2; fi
    rm -f "$log"; return $rc
  fi
  if "$@" >"$log" 2>&1; then ui_ok "$label"; rm -f "$log"; return 0; fi
  ui_err "$label"; tail -n 25 "$log" | sed 's/^/      /' >&2; rm -f "$log"; return 1
}
