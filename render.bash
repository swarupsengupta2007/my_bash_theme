# Shared by theme.bash (the live prompt) and config.bash (the configurator):
# configuration parsing, and laying out one bar that always fits its width.
# Nothing in here forks.

_bt_conf=${BT_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/my_bash_theme/theme.conf}

_bt_components=(dir vcs status duration time jobs user host venv)
# Dropped in this order when the terminal is too narrow; dir and vcs are
# shortened instead, and only disappear once nothing else is left.
_bt_drop_order=(time user host venv jobs duration status)

declare -gA _bt_marks=() _bt_v=() _bt_fg=() _bt_bg=() _bt_icon=() _bt_w=()
declare -gA _bt_sym=() _bt_tail=() _bt_tail_w=()
_bt_icon[status]=$'\xe2\x9c\x98 '
_bt_icon[jobs]='& '
declare -gA _bt_icon_w=([status]=2 [jobs]=2)
_bt_ellipsis=$'\xe2\x80\xa6' _bt_up=$'\xe2\x86\x91' _bt_down=$'\xe2\x86\x93'

# Characters below U+10000 that terminals draw two columns wide, outside the
# ranges in _bt_width.
declare -gA _bt_wide=()
for REPLY in 231a 231b 23e9 23ea 23eb 23ec 23f0 23f3 25fd 25fe 2614 2615 {2648..2653} \
    264a 264b 264c 264d 264e 264f 267f 2693 26a1 26aa 26ab 26bd 26be 26c4 26c5 26ce 26d4 \
    26ea 26f2 26f3 26f5 26fa 26fd 2705 270a 270b 2728 274c 274e 2753 2754 2755 2757 2795 \
    2796 2797 27b0 27bf 2b1b 2b1c 2b50 2b55; do
    _bt_wide[$((16#$REPLY))]=1
done

_bt_defaults() {
    _bt_left=(dir vcs)
    _bt_right=()
    _bt_symbol=$'\xe2\x9d\xaf'
    _bt_style=arrow
    _bt_reflow=auto
    _bt_accepted_set= _bt_suggest_set=
    _bt_sym=([git]=$'\xee\x82\xa0' [svn]=svn)
    _bt_changes=count
    _bt_marks=([exit]=hide [eof]=hide [elapsed]=hide)
    _bt_fg=([dir]=252 [vcs]=252 [status]=255 [duration]=234 [time]=252
        [jobs]=234 [user]=252 [host]=252 [venv]=234 [symbol]=- [accepted]=2 [suggest]=8)
    _bt_bg=([dir]=240 [vcs]=240 [status]=160 [duration]=179 [time]=238
        [jobs]=110 [user]=24 [host]=24 [venv]=108 [symbol]=- [accepted]=- [suggest]=-)
}

_bt_is_color() {
    [[ $1 == - || $1 =~ ^#[0-9a-fA-F]{6}$ ]] && return 0
    [[ $1 =~ ^[0-9]{1,3}$ ]] && ((10#$1 <= 255))
}

# Uses $1 as the prompt symbol, or as that of $2 (git or svn): any text, on one
# line and at most 12 columns.
_bt_set_symbol() {
    local s=${1//[[:cntrl:]]/} REPLY
    read -r s <<<"$s"
    while _bt_width "$s"; ((REPLY > 12)); do s=${s%?}; done
    [[ $s ]] || return
    if [[ ${2-} ]]; then _bt_sym[$2]=$s; else _bt_symbol=$s; fi
}

# The vcs component for a working copy of kind $1 (git or svn) on branch $2 with
# the counts $3: ahead, behind, staged, modified, untracked, conflicts.
_bt_set_vcs() {
    local - REPLY a b s m u c t= IFS=' '
    set -f
    _bt_v[vcs]=$2
    _bt_icon[vcs]="${_bt_sym[$1]} "
    _bt_width "${_bt_icon[vcs]}"
    _bt_icon_w[vcs]=$REPLY
    set -- $3
    a=${1-} b=${2-} s=${3-} m=${4-} u=${5-} c=${6-}
    if [[ $c && $_bt_changes == count ]]; then
        ((a)) && t+=" $_bt_up$a"
        ((b)) && t+=" $_bt_down$b"
        ((s)) && t+=" +$s"
        ((m)) && t+=" ~$m"
        ((u)) && t+=" ?$u"
        ((c)) && t+=" !$c"
    elif [[ $c && $_bt_changes == mark ]]; then
        ((s + m + u + c)) && t+='*'
        ((a)) && t+=$_bt_up
        ((b)) && t+=$_bt_down
        t=${t:+ $t}
    fi
    _bt_tail[vcs]=$t _bt_tail_w[vcs]=${#t}
}

# Reads configuration text. It is data, never evaluated: unknown keys,
# components and colors are ignored.
_bt_parse() {
    _bt_defaults
    local line key val c seen=' '
    local -a words
    while IFS= read -r line; do
        [[ $line == *=* && $line != '#'* ]] || continue
        key=${line%%=*} val=${line#*=}
        key=${key//[[:space:]]/}
        # The name of vcs before it knew Subversion.
        key=${key/#git./vcs.}
        read -r val <<<"$val"
        case $key in
        left | right)
            read -ra words <<<"$val"
            [[ $key == left ]] && _bt_left=() || _bt_right=()
            for c in "${words[@]}"; do
                [[ $c == git ]] && c=vcs
                [[ " ${_bt_components[*]} " == *" $c "* && $seen != *" $c "* ]] || continue
                seen+="$c "
                [[ $key == left ]] && _bt_left+=("$c") || _bt_right+=("$c")
            done
            ;;
        ble.exit | ble.eof | ble.elapsed) [[ $val == @(show|hide) ]] && _bt_marks[${key#ble.}]=$val ;;
        vcs.git | vcs.svn) _bt_set_symbol "$val" "${key#vcs.}" ;;
        vcs.changes) [[ $val == @(count|mark|hide) ]] && _bt_changes=$val ;;
        symbol) _bt_set_symbol "$val" && _bt_accepted_set=1 ;;
        style) [[ $val == @(arrow|round|flat) ]] && _bt_style=$val ;;
        reflow) [[ $val == @(auto|on|off) ]] && _bt_reflow=$val ;;
        *.fg)
            c=${key%.fg}
            [[ ${_bt_fg[$c]+x} ]] && _bt_is_color "$val" || continue
            _bt_fg[$c]=$val
            [[ $c == accepted ]] && _bt_accepted_set=1
            [[ $c == suggest ]] && _bt_suggest_set=1
            ;;
        *.bg)
            c=${key%.bg}
            [[ $c != @(symbol|accepted) && ${_bt_bg[$c]+x} ]] && _bt_is_color "$val" || continue
            _bt_bg[$c]=$val
            [[ $c == suggest ]] && _bt_suggest_set=1
            ;;
        esac
    done <<<"$1"
}

# Picks up configuration changes, so every open shell follows a save.
_bt_load() {
    local raw=
    [[ -r $_bt_conf && -f $_bt_conf ]] && IFS= read -r -d '' raw <"$_bt_conf"
    [[ ${_bt_raw+x} && $raw == "$_bt_raw" ]] && return 1
    _bt_raw=$raw
    _bt_parse "$raw"
}

# Display width of $1 -> REPLY
_bt_width() {
    REPLY=${#1}
    [[ $1 == *[!\ -~]* ]] || return 0
    local i c
    for ((i = 0; i < ${#1}; i++)); do
        printf -v c %d "'${1:i:1}"
        ((c < 0x300)) && continue
        if ((c <= 0x36f || c >= 0x200b && c <= 0x200f || c >= 0xfe00 && c <= 0xfe0f || c >= 0x20d0 && c <= 0x20ff)); then
            ((REPLY--))
        elif ((c >= 0x1100 && c <= 0x115f || c >= 0x2e80 && c <= 0xa4cf || c >= 0xac00 && c <= 0xd7a3 || c >= 0xf900 && c <= 0xfaff || c >= 0xfe30 && c <= 0xfe6f || c >= 0xff00 && c <= 0xff60 || c >= 0xffe0 && c <= 0xffe6 || c >= 0x1f300 && c <= 0x1faff || c >= 0x20000 && c <= 0x3fffd)) || [[ ${_bt_wide[$c]-} ]]; then
            ((REPLY++))
        fi
    done
}

# Shortens component $1 to at most $2 columns: a path keeps its end, a branch
# its start.
_bt_shorten() {
    local s=${_bt_v[$1]} max=$2 REPLY
    ((_bt_w[$1] <= max)) && return
    if [[ $1 == dir ]]; then
        # The string is never narrower than its length minus combining marks,
        # so cutting to max-1 characters first keeps the loop short.
        ((${#s} > max - 1)) && s=${s:${#s}-(max - 1)}
        while _bt_width "$s"; ((REPLY > max - 1)); do s=${s:1}; done
        [[ $s == */* ]] && s=/${s#*/}
        s=$_bt_ellipsis$s
    else
        s=${s:0:max-1}
        while _bt_width "$s"; ((REPLY > max - 1)); do s=${s%?}; done
        s+=$_bt_ellipsis
    fi
    _bt_width "$s"
    _bt_v[$1]=$s _bt_w[$1]=$REPLY
}

# Width of the components in $2.. on side $1 -> REPLY
_bt_measure() {
    local side=$1 prev=- c bg g=1 first=1
    shift
    REPLY=0
    [[ $_bt_style == flat ]] && g=0
    for c; do
        bg=${_bt_bg[$c]}
        if [[ $first && ($side == left || $bg == -) ]]; then
            ((REPLY += 2))
        elif [[ ! $first && $bg == "$prev" ]]; then
            ((REPLY += 1))
        else
            ((REPLY += 2 + g))
        fi
        ((REPLY += _bt_w[$c] + ${_bt_icon_w[$c]:-0} + ${_bt_tail_w[$c]:-0}))
        prev=$bg first=
    done
    [[ $side == left && $prev != - ]] && ((REPLY += g))
    return 0
}

# Appends "select colors fg=$1 bg=$2" to _bt_ps1.
_bt_sgr() {
    local s=0 c k=38
    for c; do
        case $c in
        -) ;;
        '#'*) s+=";$k;2;$((16#${c:1:2}));$((16#${c:3:2}));$((16#${c:5:2}))" ;;
        *) s+=";$k;5;$c" ;;
        esac
        k=48
    done
    _bt_ps1+='\[\e['$s'm\]'
}

_bt_draw_side() {
    local side=$1 prev=- pfg= c fg bg first=1 ltr rtl
    shift
    case $_bt_style in
    arrow) ltr=$'\xee\x82\xb0' rtl=$'\xee\x82\xb2' ;;
    round) ltr=$'\xee\x82\xb4' rtl=$'\xee\x82\xb6' ;;
    *) ltr= rtl= ;;
    esac
    for c; do
        fg=${_bt_fg[$c]} bg=${_bt_bg[$c]}
        if [[ $first && ($side == left || $bg == -) ]] || [[ ! $first && $bg == "$prev" ]]; then
            [[ ! $first && $fg == "$pfg" ]] || _bt_sgr "$fg" "$bg"
            [[ $first ]] && _bt_ps1+=' '
        else
            if [[ ! $ltr ]]; then
                :
            elif [[ $bg == - || ($side == left && $prev != -) ]]; then
                _bt_sgr "$prev" "$bg"
                _bt_ps1+=$ltr
            else
                _bt_sgr "$bg" "$prev"
                _bt_ps1+=$rtl
            fi
            _bt_sgr "$fg" "$bg"
            _bt_ps1+=' '
        fi
        # Values are referenced, not inlined, so their contents never expand.
        _bt_ps1+="\${_bt_icon[$c]-}\${_bt_v[$c]}\${_bt_tail[$c]-} "
        prev=$bg pfg=$fg first=
    done
    if [[ $side == left && $prev != - && $ltr ]]; then
        _bt_sgr "$prev" -
        _bt_ps1+=$ltr
    fi
    [[ $first ]] || _bt_ps1+='\[\e[0m\]'
}

# Lays out the components that have a value in _bt_v within $1 columns.
# Sets _bt_ps1 (the whole prompt) and _bt_bar_w (columns the bar occupies).
_bt_render() {
    local cols=$1 REPLY c lw rw over room mind=16 ming=10 drop=0
    local -a L=() R=() keep
    for c in "${_bt_left[@]}"; do [[ ${_bt_v[$c]} ]] && L+=("$c"); done
    for c in "${_bt_right[@]}"; do [[ ${_bt_v[$c]} ]] && R+=("$c"); done
    for c in "${L[@]}" "${R[@]}"; do
        _bt_v[$c]=${_bt_v[$c]//[[:cntrl:]]/?}
        _bt_width "${_bt_v[$c]}"
        _bt_w[$c]=$REPLY
    done

    local -a order=("${_bt_drop_order[@]}" - vcs dir)
    while :; do
        _bt_measure left "${L[@]}"; lw=$REPLY
        _bt_measure right "${R[@]}"; rw=$REPLY
        ((over = lw + rw + (lw && rw) - cols))
        ((over <= 0)) && break
        room=0
        local room_d=0 room_g=0
        for c in "${L[@]}" "${R[@]}"; do
            [[ $c == dir ]] && ((_bt_w[dir] > mind)) && room_d=$((_bt_w[dir] - mind))
            [[ $c == vcs ]] && ((_bt_w[vcs] > ming)) && room_g=$((_bt_w[vcs] - ming))
        done
        if ((over <= room_d + room_g)); then
            if ((over <= room_d)); then
                _bt_shorten dir $((_bt_w[dir] - over))
            else
                _bt_shorten vcs $((_bt_w[vcs] - (over - room_d)))
                ((room_d)) && _bt_shorten dir "$mind"
            fi
            # Cutting a path at a slash can free more than asked for.
            continue
        fi
        c=${order[drop++]-}
        [[ $c ]] || { L=() R=() lw=0 rw=0; break; }
        # Nothing optional is left: squeeze harder before dropping more.
        [[ $c == - ]] && mind=4 ming=4 _bt_tail[vcs]= _bt_tail_w[vcs]=0 && continue
        keep=(); for REPLY in "${L[@]}"; do [[ $REPLY == "$c" ]] || keep+=("$REPLY"); done; L=("${keep[@]}")
        keep=(); for REPLY in "${R[@]}"; do [[ $REPLY == "$c" ]] || keep+=("$REPLY"); done; R=("${keep[@]}")
    done

    _bt_ps1=
    ((${#L[@]})) && _bt_draw_side left "${L[@]}"
    _bt_bar_w=$lw
    if ((${#R[@]})); then
        local pad
        printf -v pad '%*s' $((cols - lw - rw)) ''
        _bt_ps1+=$pad
        _bt_draw_side right "${R[@]}"
        _bt_bar_w=$cols
    fi
    [[ $_bt_ps1 ]] && _bt_ps1+='\n'
    if [[ ${_bt_fg[symbol]} == - ]]; then
        _bt_ps1+='${_bt_symbol} '
    else
        _bt_sgr "${_bt_fg[symbol]}" -
        _bt_ps1+='${_bt_symbol}\[\e[0m\] '
    fi
}
