[[ $- == *i* ]] || return 0

_bt_root=${BASH_SOURCE[0]%/*}
[[ $_bt_root == /* ]] || _bt_root=$PWD/$_bt_root

source -- "$_bt_root/render.bash"

bt-config() { BT_VCS=$_bt_vcs BT_BRANCH=${_bt_v[vcs]-} BT_CONFIG=$_bt_conf command bash "$_bt_root/config.bash" "$@"; }

_bt_now() { printf -v REPLY '%(%H:%M)T' -1; }

# Optional components. Only the ones on the bar are computed.
_bt_optional() {
    local c s REPLY
    for c in "${_bt_left[@]}" "${_bt_right[@]}"; do
        case $c in
        status) ((_bt_exit)) && _bt_v[status]=$_bt_exit ;;
        duration)
            ((s = _bt_elapsed / 1000000))
            if ((s >= 3600)); then
                printf -v '_bt_v[duration]' '%dh%02dm' $((s / 3600)) $((s / 60 % 60))
            elif ((s >= 60)); then
                printf -v '_bt_v[duration]' '%dm%02ds' $((s / 60)) $((s % 60))
            elif ((s >= 2)); then
                _bt_v[duration]=${s}s
            fi
            ;;
        time) _bt_now; _bt_v[time]=$REPLY ;;
        jobs) s='\j' s=${s@P}; ((s)) && _bt_v[jobs]=$s ;;
        user) _bt_v[user]=${USER:-$LOGNAME} ;;
        host) _bt_v[host]=${HOSTNAME%%.*} ;;
        venv)
            s=${VIRTUAL_ENV:-${CONDA_DEFAULT_ENV-}}
            [[ $s == */.venv || $s == */venv ]] && s=${s%/*}
            _bt_v[venv]=${s##*/}
            ;;
        esac
    done
}

_bt_prompt() {
    _bt_exit=$?
    builtin history -a
    if _bt_load && [[ ${BLE_VERSION-} ]]; then
        [[ $_bt_accepted_set ]] && _bt_set_accepted
        [[ $_bt_suggest_set ]] && _bt_set_suggest
        _bt_set_marks
    fi

    # A resize runs this again for the same command: keep its duration.
    if [[ $_bt_started ]]; then
        _bt_elapsed=$((${EPOCHREALTIME/[.,]/} - _bt_started))
    elif [[ $COLUMNS == "${_bt_cols-}" ]]; then
        _bt_elapsed=0
    fi
    [[ ${_ble_edit_attached-} == 1 ]] && _bt_ble_fix_row
    _bt_started= _bt_cols=$COLUMNS _bt_at_prompt=1
    _bt_find_vcs
    [[ $_bt_vcs_file ]] || _bt_vcs_ask
    _bt_build
    PS1=$_bt_ps1
    if [[ ${BLE_VERSION-} ]]; then
        _bt_start_clock
        if [[ $_bt_vcs_file ]]; then
            # Starting a program takes a while too: do it once the prompt is drawn.
            ble/util/idle.cancel _bt_vcs_ask
            [[ $_bt_vcs ]] && ble/util/idle.push _bt_vcs_ask
        fi
    fi
    return 0
}

# Looks for a working copy around the current directory, without running
# anything -> _bt_vcs (git, svn or empty), _bt_vcs_root, _bt_head (git branch)
_bt_find_vcs() {
    _bt_vcs= _bt_vcs_root= _bt_head=
    [[ " ${_bt_left[*]} ${_bt_right[*]} " == *' vcs '* ]] || return 0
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
        if [[ -d $d/.svn ]]; then
            _bt_vcs=svn _bt_vcs_root=${d:-/}
            return 0
        fi
        [[ -n $d ]] || return 0
        d=${d%/*}
    done
    [[ -n $gitdir ]] && read -r head 2>/dev/null <"$gitdir/HEAD" || return 0
    case $head in
    'ref: refs/heads/'*) _bt_head=${head#ref: refs/heads/} ;;
    'ref: '*) _bt_head=${head#ref: } ;;
    *) _bt_head=${head:0:7} ;;
    esac
    _bt_vcs=git _bt_vcs_root=${d:-/}
}

# What "bt vcs" last reported -> REPLY. Fails if that is already in _bt_vcs_raw.
_bt_vcs_read() {
    REPLY=
    [[ $_bt_vcs_file && -r $_bt_vcs_file ]] || return 1
    IFS= read -rd '' REPLY <"$_bt_vcs_file"
    [[ $REPLY != "$_bt_vcs_raw" ]] || return 1
    # Lets "bt vcs" know that it need not signal.
    printf '%s' "${REPLY%%$'\n'*}" >|"$_bt_vcs_file.seen"
}

# Asks for the changes in the working copy. ble.sh can redraw the prompt, so
# there the answer comes later, in a file; otherwise wait for it, but not long.
_bt_vcs_ask() {
    local REPLY
    [[ $_bt_vcs && ($_bt_vcs == svn || $_bt_changes != hide) ]] && _bt_find_bt || return 0
    if [[ $_bt_vcs_file ]]; then
        _bt_watch
        : "$("$REPLY" vcs "$_bt_vcs" "$_bt_vcs_root" $$ "$_bt_vcs_file" 2>/dev/null)"
    else
        _bt_vcs_raw=$("$REPLY" vcs "$_bt_vcs" "$_bt_vcs_root" 300 2>/dev/null)
    fi
}

# Collects the components and lays them out -> _bt_ps1
_bt_build() {
    _bt_v=()
    if [[ $PWD == "$HOME" ]]; then
        _bt_v[dir]='~'
    elif [[ $PWD == "$HOME"/* ]]; then
        _bt_v[dir]="~${PWD#"$HOME"}"
    else
        _bt_v[dir]=$PWD
    fi

    if [[ $_bt_vcs ]]; then
        _bt_vcs_read && _bt_vcs_raw=$REPLY
        # An id, the counts, the branch, and which working copy it is about.
        # Here-strings would be shorter, but take milliseconds.
        local nl=$'\n' key=${_bt_vcs_raw#*$'\n'}
        local counts=${key%%"$nl"*} branch
        key=${key#*"$nl"} branch=${key%%"$nl"*} key=${key#*"$nl"}
        [[ $key == "$_bt_vcs:$_bt_vcs_root" ]] || counts= branch=$_bt_ellipsis
        [[ $_bt_vcs == git ]] && branch=$_bt_head
        _bt_set_vcs "$_bt_vcs" "${branch:-?}" "$counts"
    fi

    _bt_optional
    _bt_render "${COLUMNS:-80}"
}

# The compiled helper: installed by install.sh, or built by make -> REPLY
_bt_find_bt() {
    REPLY=$HOME/.local/bin/bt
    [[ -x $REPLY ]] || REPLY=$_bt_root/bin/bt
    [[ -x $REPLY ]]
}

_bt_fzf_history() {
    local out REPLY
    _bt_find_bt
    out=$(
        set +o pipefail
        builtin fc -lr -2147483648 2>/dev/null |
            "$REPLY" hist |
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

# Does the terminal rewrap drawn lines when its width changes?
_bt_reflows() {
    case $_bt_reflow in
    on) return 0 ;;
    off) return 1 ;;
    esac
    [[ ${XTERM_VERSION-} || ${TERM-} == @(linux|screen)* && ! ${TMUX-} ]] && return 1
    return 0
}

# Rows taken by $1 columns of text in a terminal $2 wide -> REPLY
_bt_rows() { ((REPLY = $1 > $2 ? ($1 + $2 - 1) / $2 : 1)); }

# ble.sh redraws after a resize from where it believes the prompt starts. A
# full-width bar that the terminal has already rewrapped breaks that belief and
# leaves pieces of the old bar behind, so put the real cursor row in first.
# Runs before either redraw path: the resize hook, or a redraw for a key press
# that noticed the new width earlier.
_bt_ble_fix_row() {
    ((_ble_textarea_panel == 0 && _ble_canvas_y >= 1 && _bt_bar_w && COLUMNS != _bt_cols)) || return 0
    [[ ! $_ble_canvas_panel_bottom ]] && _bt_reflows || return 0
    local REPLY y x=${_ble_prompt_ps1_data[3]:-2} text=${_ble_edit_str::_ble_edit_ind} line
    _bt_rows "$_bt_bar_w" "$COLUMNS"; y=$REPLY
    if [[ $text == *$'\n'* ]]; then
        while [[ $text == *$'\n'* ]]; do
            line=${text%%$'\n'*} text=${text#*$'\n'}
            _bt_width "$line"
            _bt_rows $((x + REPLY)) "$COLUMNS"
            ((y += REPLY, x = 0))
        done
        _bt_width "$text"
        ((x += REPLY))
    else
        ((x = (_ble_canvas_y - 1) * _bt_cols + _ble_canvas_x))
    fi
    # After a line that ends exactly at the edge the cursor stays on its last
    # cell; counting one more row would erase output above the bar.
    [[ ${_ble_edit_str:_ble_edit_ind:1} == [!$'\n']* ]] || ((x > 0 && x--))
    ((_ble_canvas_y = y + x / COLUMNS))
}

_bt_ble_winch() {
    if ((_ble_textarea_panel != 0 || _ble_canvas_y < 1 || !_bt_bar_w)) || [[ $_ble_canvas_panel_bottom ]]; then
        ble/function#advice/do
        return
    fi
    _bt_ble_fix_row
    local -a DRAW_BUFF=()
    ble/canvas/panel#goto.draw 0 0 0
    ble/canvas/bflush.draw
}

# Plain readline redraws only the input line; replace the bar above it. The
# cursor is taken to be on the first row of the input.
_bt_readline_winch() {
    # While a command is running there is no bar to repair.
    ((_bt_at_prompt && _bt_bar_w && COLUMNS != _bt_cols)) || return 0
    local REPLY=1 bar rows row= col=
    _bt_reflows && _bt_rows "$_bt_bar_w" "$COLUMNS"
    rows=$REPLY
    _bt_prompt
    ((_bt_bar_w)) || return 0
    bar=${PS1%%'\n'*} bar=${bar@P} bar=${bar//[$'\001\002']/}
    # Rewrapping can push the old bar off the top, so ask where the cursor is.
    IFS='[;' read -rs -t 0.3 -d R -p $'\e[6n' _ row col </dev/tty 2>/dev/tty
    [[ $row == +([0-9]) && $col == +([0-9]) ]] || return 0
    ((rows > row - 1 && (rows = row - 1)))
    ((rows)) && printf '\e[%dA\e[%dM' "$rows" "$rows"
    printf '\e[L\r%s\r\n\e[%dG' "$bar" "$col"
}

_bt_set_accepted() {
    local _bt_ps1=
    _bt_sgr "${_bt_fg[accepted]}" -
    bleopt prompt_ps1_final="$_bt_ps1"'${_bt_symbol}\[\e[0m\] '
}

# The text ble.sh suggests after the cursor.
_bt_set_suggest() {
    local spec=
    [[ ${_bt_fg[suggest]} != - ]] && spec=fg=${_bt_fg[suggest]}
    [[ ${_bt_bg[suggest]} != - ]] && spec+=${spec:+,}bg=${_bt_bg[suggest]}
    ble-face "auto_complete=${spec:-none}"
}

# The clock: "bt tick" sends SIGWINCH when the minute changes, and the prompt is
# redrawn in place. One helper per shell, started when the clock is first shown.
_bt_start_clock() {
    [[ $_bt_clock != off && $_bt_signals != off && " ${_bt_left[*]} ${_bt_right[*]} " == *' time '* ]] || return 0
    if [[ ! $_bt_clock ]]; then
        local REPLY
        _bt_find_bt || { _bt_clock=off; return 0; }
        ("$REPLY" tick $$ 2>/dev/null &)
        _bt_clock=on
    fi
    _bt_watch
}

# Tells "bt tick" and "bt vcs" that the prompt is showing and may be signalled;
# PREEXEC takes it back.
_bt_watch() {
    [[ $_bt_signals == off ]] && return
    builtin trap : URG
    _bt_signals=on
}

# Is the terminal still the size that was last drawn for? Asks the terminal,
# since a resize may have arrived together with the clock's signal.
_bt_same_size() {
    ble/term/update-winsize
    [[ $COLUMNS == "${_ble_app_winsize[0]-}" && $LINES == "${_ble_app_winsize[1]-}" ]]
}

# SIGWINCH without a new size is from bt; anything else is for ble.sh.
_bt_ble_sigwinch() {
    [[ $_bt_signals == on ]] && _bt_tick || ble/function#advice/do
}

# Is there a new time, or news of the working copy on the bar?
_bt_is_stale() {
    local REPLY
    if [[ ${_bt_v[time]-} ]]; then
        _bt_now
        [[ $REPLY != "${_bt_v[time]}" ]] && return 0
    fi
    [[ $_bt_vcs ]] && _bt_vcs_read
}

# Redraws the bar. Fails if it has not changed or the prompt is not showing.
_bt_tick() {
    ((_ble_edit_attached && BASHPID == $$)) && [[ $_ble_term_state == internal && ! $_ble_app_onwinch_Suppress ]] &&
        ! ble/edit/is-command-layout && _bt_same_size || return 1
    if [[ $_ble_decode_hook_Processing ]]; then
        _bt_is_stale || return 1
        # ble.sh is in the middle of something; have it redraw once it is idle.
        ble/util/idle.cancel _bt_tick_update
        ble/util/idle.push _bt_tick_update
        # Already in its idle loop: make it look at the new task.
        [[ ${_ble_idle_is_first+x} ]] && _ble_idle_waiting=1
        return 0
    fi
    _bt_tick_update && ble/application/render 2>&"$_ble_util_fd_tui_stderr"
}

# Puts the news in the prompt; ble.sh draws it on its next render.
_bt_tick_update() {
    # Leave it alone if a resize is about to redraw, or if something else has
    # changed PS1 since.
    [[ $_ble_edit_PS1 == "$_bt_ps1" ]] && ((_ble_textarea_panel == 0)) &&
        _bt_same_size && [[ $COLUMNS == "$_bt_cols" ]] || return 1
    _bt_is_stale || return 1
    _bt_build
    _ble_edit_PS1=$_bt_ps1
    ((++_ble_prompt_version))
}

# Hides ble.sh's own "[ble: ...]" messages, or puts back what was configured.
declare -gA _bt_mark_was
_bt_set_marks() {
    local m opt
    for m in exit:exec_errexit_mark eof:prompt_eol_mark elapsed:exec_elapsed_mark; do
        opt=${m#*:} m=${m%%:*}
        local -n value=bleopt_$opt
        if [[ ${_bt_marks[$m]} == hide ]]; then
            [[ ${_bt_mark_was[$m]+x} ]] || _bt_mark_was[$m]=$value
            bleopt "$opt="
        elif [[ ${_bt_mark_was[$m]+x} ]]; then
            bleopt "$opt=${_bt_mark_was[$m]}"
            unset -v "_bt_mark_was[$m]"
        fi
        unset -n value
    done
}

_bt_clock= _bt_signals=
[[ $(trap -p URG) ]] && _bt_signals=off
_bt_vcs= _bt_vcs_root= _bt_vcs_raw= _bt_vcs_file= _bt_head=
_bt_exit=0 _bt_started= _bt_elapsed=0 _bt_at_prompt=0 _bt_bar_w=0 _bt_cols=0
if [[ ${BLE_VERSION-} ]]; then
    bleopt prompt_ps1_final='\[\e[32m\]'$'\xe2\x9d\xaf''\[\e[0m\] '
    ble-face auto_complete=fg=8
    # ble.sh removes the files in there that start with its process id.
    [[ ${_ble_base_run-} && -w $_ble_base_run ]] && _bt_vcs_file=$_ble_base_run/$$.bt-vcs
    blehook PREEXEC!='[[ $_bt_signals == on ]] && builtin trap - URG && _bt_signals=; _bt_started=${EPOCHREALTIME/[.,]/}'
    ble/function#advice around ble/application/onwinch/panel.process-redraw-here _bt_ble_winch
    ble/function#advice around ble-edit/attach/TRAPWINCH _bt_ble_sigwinch
    ble-bind -m emacs -f up 'history-substring-search-backward point=end'
    ble-bind -m emacs -f down 'history-substring-search-forward point=end'
    ble-bind -m emacs -x C-r _bt_fzf_history
else
    [[ ${PS0-} == *_bt_started* ]] ||
        PS0='${_bt_none[_bt_at_prompt=0,_bt_started=${EPOCHREALTIME/[.,]/}]-}'${PS0-}
    [[ $(trap -p WINCH) ]] || trap _bt_readline_winch WINCH
    bind '"\e[A": history-search-backward'
    bind '"\e[B": history-search-forward'
    bind -x '"\C-r": _bt_fzf_history'
fi
