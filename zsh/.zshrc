# zmodload zsh/zprof

# zsh options
setopt hist_expire_dups_first # Expire older duplicate history entries first
setopt hist_ignore_dups # Ignore duplicate history entries
setopt hist_ignore_space # Ignore commands starting with a space
setopt hist_verify # Show history command before executing
setopt share_history # Share history between all sessions

export EDITOR=nvim
export VISUAL=$EDITOR

# Aliases
alias ls="${aliases[ls]:-ls} --color=auto"
if [[ "$OSTYPE" == "darwin"* ]]; then
  alias la='ls -laO'
else
  alias la='ls -la'
fi
alias grep="${aliases[grep]:-grep} --color=auto"
alias dockerrm='docker rm -v $(docker ps -a -q)'
alias dockerrmi='docker rmi $(docker images -q)'
alias dockerrmid='docker rmi $(docker images -q -f "dangling=true")'

# Only add homebrew completions if running macOS
if [[ "$OSTYPE" == "darwin"* ]]; then
  if [[ "$CPUTYPE" == 'arm64' ]]; then
    export HOMEBREW_PREFIX="/opt/homebrew"
    fpath=(/opt/homebrew/share/zsh/site-functions $fpath)
  else
    export HOMEBREW_PREFIX="/usr/local"
    fpath=(/usr/local/share/zsh/site-functions $fpath)
  fi
fi

# Set zstyle options for completion caching BEFORE compinit
zstyle ':completion:*' use-cache on # Use a cache
zstyle ':completion:*' cache-path ~/.cache/zsh # Set the cache location
zstyle ':completion:*' menu select $  # Enables a menu for multiple completions and automatically shows them
zstyle ':completion:*' list-prompt ''  # Removes the prompt
zstyle ':completion:*' list-lines 0  # Show all possibilities

# Reuse the compiled dump until the completion search path changes.
autoload -Uz compinit
() {
  local dump="${ZDOTDIR:-$HOME}/.zcompdump"
  local context_file="$dump.context"
  local dir context staging lock_fd
  local -a missing_dirs
  local -i refresh=0

  for dir in "${fpath[@]}"; do
    if [[ ! -d $dir ]]; then
      missing_dirs+=("$dir")
    elif [[ $dir -nt $context_file ]]; then
      refresh=1
    fi
  done
  context="$ZSH_VERSION | ${(j: :)${(@q)fpath}} | ${(j: :)${(@q)missing_dirs}}"

  if (( ! refresh )) && [[ -f $dump && -r $context_file && $context == "$(<"$context_file")" ]]; then
    compinit -C -d "$dump"
    return
  fi

  # Serialize cache updates from shells starting at the same time.
  if ! zmodload zsh/system || ! : >> "$dump.lock" || ! zsystem flock -t 5 -f lock_fd "$dump.lock"; then
    compinit -D -d "$dump"
    return
  fi

  {
    # Timestamp the context before scanning so changes during the scan trigger a refresh too.
    if ! staging=$(mktemp -d "${dump}.XXXXXX") || ! print -r -- "$context" > "$staging/context"; then
      compinit -D -d "$dump"
      return
    fi

    compinit -d "$staging/.zcompdump" || return
    _comp_dumpfile=$dump
    [[ -f $staging/.zcompdump ]] || return
    if ! zcompile "$staging/.zcompdump" 2>/dev/null; then
      rm -f -- "$staging/.zcompdump.zwc"
    fi

    # Publish the context last so a partial update is retried on the next startup.
    rm -f -- "$context_file" "$dump.zwc" && mv -f -- "$staging/.zcompdump" "$dump" || return
    if [[ -f $staging/.zcompdump.zwc ]]; then
      mv -f -- "$staging/.zcompdump.zwc" "$dump.zwc" || return
    fi
    mv -f -- "$staging/context" "$context_file"
  } always {
    [[ -z $staging ]] || rm -rf -- "$staging"
    zsystem flock -u "$lock_fd"
  }
}

# Mise
if [[ -x "$HOME/.local/bin/mise" ]]; then
  mise_activation_cache="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/mise-activate.zsh"
  if () {
    local cache=$1 mise_bin="$HOME/.local/bin/mise"
    local cache_key header activation staging
    local -A mise_stat

    # Detect binary replacement even if the new executable has an older mtime.
    zmodload -F zsh/stat b:zstat && zstat -H mise_stat -- "$mise_bin" || return 1
    cache_key="# mise zsh ${(q)mise_bin} ${mise_stat[device]}:${mise_stat[inode]}:${mise_stat[mtime]}:${mise_stat[ctime]}:${mise_stat[size]}"
    if [[ -s $cache && ! $mise_bin -nt $cache ]] && IFS= read -r header < "$cache" && [[ $header == "$cache_key" ]]; then
      return 0
    fi

    activation=$("$mise_bin" activate zsh) && [[ -n $activation ]] || return 1
    mkdir -p -- "${cache:h}" && staging=$(mktemp "${cache}.XXXXXX") || return 1
    # Publish atomically so concurrent shells never source a partial script.
    if print -r -- "$cache_key"$'\n'"$activation" > "$staging" && mv -f -- "$staging" "$cache"; then
      return 0
    fi
    rm -f -- "$staging"
    return 1
  } "$mise_activation_cache"; then
    source "$mise_activation_cache"
  elif mise_activation_script=$("$HOME/.local/bin/mise" activate zsh); then
    eval "$mise_activation_script"
  fi
  unset mise_activation_cache mise_activation_script
fi

# Go
export GOPATH="$HOME/.go"

# fzf -- key bindings and fuzzy completion
# Source homebrew widget directly for faster startup.
fzf_homebrew_dir="${HOMEBREW_PREFIX:+$HOMEBREW_PREFIX/opt/fzf}"
if [[ -n $fzf_homebrew_dir && ${commands[fzf]-} -ef "$fzf_homebrew_dir/bin/fzf" &&
      -r "$fzf_homebrew_dir/shell/key-bindings.zsh" && -r "$fzf_homebrew_dir/shell/completion.zsh" ]]; then
  source "$fzf_homebrew_dir/shell/key-bindings.zsh"
  source "$fzf_homebrew_dir/shell/completion.zsh"
elif (( ${+commands[fzf]} )); then
  # Fall back to setup script if homebrew isn't avaiable.
  source <(fzf --zsh)
fi
unset fzf_homebrew_dir
export FZF_DEFAULT_OPTS="--style full --preview 'fzf-preview.sh {}' --bind 'ctrl-y:become(nvim {})'"

# zoxide
if (( ${+commands[zoxide]} )); then
  zoxide_init_cache="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zoxide-init.zsh"
  if _zsh_cache_init_script "$zoxide_init_cache" "${commands[zoxide]}" init zsh; then
    source "$zoxide_init_cache"
  elif zoxide_init_script=$(zoxide init zsh); then
    eval "$zoxide_init_script"
  fi
  unset zoxide_init_cache zoxide_init_script
fi

# Starship Prompt
if (( ${+commands[starship]} )); then
  starship_init_cache="${XDG_CACHE_HOME:-$HOME/.cache}/zsh/starship-init.zsh"
  if _zsh_cache_init_script "$starship_init_cache" "${commands[starship]}" init zsh; then
    source "$starship_init_cache"
  elif starship_init_script=$(starship init zsh); then
    eval "$starship_init_script"
  fi
  unset starship_init_cache starship_init_script
fi
unfunction _zsh_cache_init_script

# zsh plugins
# Load each plugin from the first location where it's installed.
for plugin in zsh-autosuggestions zsh-syntax-highlighting zsh-history-substring-search; do
  for plugin_root in \
    ${HOMEBREW_PREFIX:+"$HOMEBREW_PREFIX/share"} \
    /usr/share \
    /usr/share/zsh/plugins \
    "${XDG_DATA_HOME:-$HOME/.local/share}/zsh/plugins"
  do
    plugin_file="$plugin_root/$plugin/$plugin.zsh"
    if [[ -f "$plugin_file" && -r "$plugin_file" ]]; then
      source "$plugin_file"
      break
    fi
  done
done
unset plugin plugin_root plugin_file

# Keep the default keybindings if history substring search isn't installed.
if (( ${+widgets[history-substring-search-up]} && ${+widgets[history-substring-search-down]} )); then
  bindkey '^[[A' history-substring-search-up
  bindkey '^[[B' history-substring-search-down
  bindkey -M emacs '^P' history-substring-search-up
  bindkey -M emacs '^N' history-substring-search-down
  bindkey -M vicmd 'k' history-substring-search-up
  bindkey -M vicmd 'j' history-substring-search-down
fi

# zprof
