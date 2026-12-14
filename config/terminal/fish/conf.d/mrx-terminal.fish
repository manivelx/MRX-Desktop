# MRX terminal (from the Nought fish config, MIT). Sourced before config.fish,
# so your own aliases still win.
if not status is-interactive
    exit
end

set -g fish_greeting

if test "$TERM" != linux; and command -q starship
    if not set -q STARSHIP_SESSION_KEY
        function starship_transient_prompt_func
            starship module character
        end
        starship init fish | source
        if functions -q enable_transience
            enable_transience
        end
    end
end

# Kitty's default clear leaves the scrollback; this wipes it.
alias clear "printf '\033[2J\033[3J\033[1;1H'"
alias celar clear
alias claer clear
alias pamcan pacman

if command -q eza; and test "$TERM" != linux
    alias ls 'eza --icons=auto'
end

if test "$TERM" = xterm-kitty
    alias ssh 'kitten ssh'
end

if command -q fastfetch
    alias neofetch fastfetch
end

# Nought palette for the shell itself: white text, grey for the quiet parts, red only where it matters.
if status is-interactive
    set -g fish_color_normal e6e6e6
    set -g fish_color_command ffffff --bold
    set -g fish_color_param c8c8c8
    set -g fish_color_option c8c8c8
    set -g fish_color_quote 9a9a9a
    set -g fish_color_comment 5c5c5c
    set -g fish_color_error d71921
    set -g fish_color_operator d71921
    set -g fish_color_escape d71921
    set -g fish_color_end 8f8f8f
    set -g fish_color_redirection e8e8e8
    set -g fish_color_autosuggestion 5c5c5c
    set -g fish_color_valid_path --underline
    set -g fish_color_selection --background=212121
    set -g fish_pager_color_prefix d71921 --bold
    set -g fish_pager_color_completion c8c8c8
    set -g fish_pager_color_description 7c7c7c
    set -g fish_pager_color_progress 7c7c7c
    set -gx EZA_COLORS "di=1;37:ln=36:ex=1;31:fi=0;37:*.md=0;37:uu=0;37:da=90:sn=37:sb=90:ur=37:uw=31:ux=37:ue=37"
end
