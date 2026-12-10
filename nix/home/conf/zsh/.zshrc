export LANG=C.UTF-8
export LC_CTYPE=C.UTF-8
export EDITOR=/usr/bin/nvim

# tmux 
mux() {
    [[ -n "$TMUX" ]] && return

    local session="ghostty-$$"

    tmux new-session -d -s "$session" -n ""
    tmux send-keys -t "$session:1" 'nvim Documents' C-m

    exec tmux attach-session -t "$session"
}

# Prompt
PROMPT='%F{yellow}%f $ '

# Git status rightprompt
autoload -Uz vcs_info

precmd_vcs_info() {
    vcs_info

    if [[ -n "$vcs_info_msg_0_" ]]; then 
        RPROMPT="%F{yellow} ${vcs_info_msg_0_}%f"
    else
        RPROMPT=""
    fi
}

precmd_functions+=( precmd_vcs_info )

zstyle ':vcs_info:git:*' formats '%b'
setopt prompt_subst

mux
