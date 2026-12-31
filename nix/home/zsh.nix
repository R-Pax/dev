{ ... }:
{
  home.sessionVariables = {
    LANG = "C.UTF-8";
    LC_CTYPE = "C.UTF-8";
    EDITOR = "nvim";
  };
  home.sessionPath = [ "$HOME/.local/bin" ];

  programs.zsh = {
    enable = true;
    initContent = ''
      # tmux
      mux() {
          [[ -n "$TMUX" ]] && return
          local session="ghostty-$$"
          tmux new-session -d -s "$session"
          exec tmux attach-session -t "$session"
      }

      # Show the current directory above the prompt until typing starts.
      typeset -g _cwd_prompt_typing=0
      _cwd_prompt_full=$'%{\e[3m%}%F{#7d7d7d}  %~%f%{\e[23m%}\n%F{yellow}%f $ '
      _cwd_prompt_brief='%F{yellow}%f $ '
      PROMPT="$_cwd_prompt_full"

      _cwd_prompt_precmd() {
        PROMPT="$_cwd_prompt_full"
        _cwd_prompt_typing=0
      }
      precmd_functions+=( _cwd_prompt_precmd )

      _cwd_prompt_redraw() {
        if [[ -n $BUFFER ]] && (( ! _cwd_prompt_typing )); then
          _cwd_prompt_typing=1
          PROMPT="$_cwd_prompt_brief"
          zle .reset-prompt
        fi
        return 0
      }

      autoload -Uz add-zle-hook-widget
      add-zle-hook-widget zle-line-pre-redraw _cwd_prompt_redraw

      # Git status right prompt
      autoload -Uz vcs_info
      precmd_vcs_info() {
          vcs_info
          if [[ -n "$vcs_info_msg_0_" ]]; then
              RPROMPT="%F{yellow} $vcs_info_msg_0_%f"
          else
              RPROMPT=""
          fi
      }
      precmd_functions+=( precmd_vcs_info )
      zstyle ':vcs_info:git:*' formats '%b'
      setopt prompt_subst
    '';
  };
}
