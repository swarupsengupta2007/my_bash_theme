[[ $- == *i* ]] || return 0

_bt_root=${BASH_SOURCE[0]%/*}
[[ $_bt_root == /* ]] || _bt_root=$PWD/$_bt_root

_bt_ps1_plain='\[\e[0;38;5;252;48;5;240m\] ${_bt_cwd} \[\e[0;38;5;240m\]'$'\xee\x82\xb0''\[\e[0m\]\n'$'\xe2\x9d\xaf'' '
_bt_ps1_git='\[\e[0;38;5;252;48;5;240m\] ${_bt_cwd} '$'\xee\x82\xa0'' ${_bt_branch} \[\e[0;38;5;240m\]'$'\xee\x82\xb0''\[\e[0m\]\n'$'\xe2\x9d\xaf'' '

_bt_prompt() {
    builtin history -a
    if [[ $PWD == "$HOME" ]]; then
        _bt_cwd='~'
    elif [[ $PWD == "$HOME"/* ]]; then
        _bt_cwd="~${PWD#"$HOME"}"
    else
        _bt_cwd=$PWD
    fi

    local d=$PWD gitdir= head=
    while :; do
        if [[ -f $d/.git/HEAD ]]; then
            gitdir=$d/.git
            break
        fi
        if [[ -f $d/.git ]]; then
            if read -r head 2>/dev/null <"$d/.git" && [[ $head == 'gitdir: '* ]]; then
                gitdir=${head#gitdir: }
                [[ $gitdir == /* ]] || gitdir=$d/$gitdir
            fi
            break
        fi
        [[ -n $d ]] || break
        d=${d%/*}
    done

    _bt_branch=
    if [[ -n $gitdir ]] && read -r head 2>/dev/null <"$gitdir/HEAD"; then
        case $head in
        'ref: refs/heads/'*) _bt_branch=${head#ref: refs/heads/} ;;
        'ref: '*) _bt_branch=${head#ref: } ;;
        *) _bt_branch=${head:0:7} ;;
        esac
    fi

    if [[ -n $_bt_branch ]]; then
        PS1=$_bt_ps1_git
    else
        PS1=$_bt_ps1_plain
    fi
}

_bt_fzf_history() {
    local out
    out=$(
        set +o pipefail
        builtin fc -lr -2147483648 2>/dev/null |
            "$_bt_root/bin/bt-hist" |
            FZF_DEFAULT_OPTS="--height ${FZF_TMUX_HEIGHT:-40%} --min-height 20+ --bind=ctrl-z:ignore ${FZF_DEFAULT_OPTS-} -n2..,.. --scheme=history --bind=ctrl-r:toggle-sort --wrap-sign '"$'\t\xe2\x86\xb3'" ' --highlight-line --sync ${FZF_CTRL_R_OPTS-} +m --read0" \
                command fzf --query "$READLINE_LINE"
    ) || return 0
    out=${out#*$'\t'}
    READLINE_LINE=${out//$'\n\t'/$'\n'}
    READLINE_POINT=0x7fffffff
}

_bt_have=
for _bt_c in "${PROMPT_COMMAND[@]}"; do
    [[ $_bt_c == _bt_prompt ]] && _bt_have=1
done
[[ -n $_bt_have ]] || PROMPT_COMMAND+=(_bt_prompt)
unset -v _bt_have _bt_c

if [[ ${BLE_VERSION-} ]]; then
    bleopt prompt_ps1_final='\[\e[32m\]'$'\xe2\x9d\xaf''\[\e[0m\] '
    ble-bind -m emacs -f up history-substring-search-backward
    ble-bind -m emacs -f down history-substring-search-forward
    ble-bind -m emacs -x C-r _bt_fzf_history
else
    bind '"\e[A": history-search-backward'
    bind '"\e[B": history-search-forward'
    bind -x '"\C-r": _bt_fzf_history'
fi
