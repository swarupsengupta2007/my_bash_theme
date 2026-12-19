#!/usr/bin/env bash
# bt-config: full-screen configurator for my_bash_theme. The preview is drawn
# by the same code as the prompt (render.bash).

root=${BASH_SOURCE[0]%/*}
[[ $root == "${BASH_SOURCE[0]}" ]] && root=.
source -- "$root/render.bash" || exit 1

if (($#)); then
    printf 'usage: bt-config\n\nChoose the colors, components and positions of the prompt.\nSettings are stored in %s\n' "$_bt_conf"
    [[ $1 == -h || $1 == --help ]]
    exit
fi
[[ -t 0 && -t 1 ]] || { echo 'bt-config: needs a terminal' >&2; exit 1; }

declare -A about=(
    [dir]='working directory' [vcs]='git or svn: symbol, branch and changes' [status]='exit code, when not 0'
    [duration]='run time, from 2 seconds' [time]='clock' [jobs]='background jobs'
    [user]='user name' [host]='host name' [venv]='Python environment'
    [exit]='[ble: exit 1] after a failed command' [eof]='[ble: EOF] after output without a final newline'
    [elapsed]='[ble: elapsed 12s] after 10 seconds of CPU time'
    [symbol]='input line' [accepted]='after Enter (ble.sh only)'
    [git]='in a git repository' [svn]='in a Subversion working copy'
    [suggest]='completion after the cursor (ble.sh only)'
)

# --- settings ---------------------------------------------------------------

# Current settings as file contents -> REPLY
serialize() {
    local c
    REPLY='# my_bash_theme settings, written by bt-config.
# Colors: 0-255, #rrggbb, or - for none. Components not listed are hidden.
'
    REPLY+="left=${_bt_left[*]}"$'\n'"right=${_bt_right[*]}"$'\n'
    REPLY+="symbol=$_bt_symbol"$'\n'"style=$_bt_style"$'\n'"reflow=$_bt_reflow"$'\n'
    for c in "${_bt_components[@]}"; do
        REPLY+="$c.fg=${_bt_fg[$c]}"$'\n'"$c.bg=${_bt_bg[$c]}"$'\n'
    done
    REPLY+="vcs.git=${_bt_sym[git]}"$'\n'"vcs.svn=${_bt_sym[svn]}"$'\n'"vcs.changes=$_bt_changes"$'\n'
    REPLY+="symbol.fg=${_bt_fg[symbol]}"$'\n'"accepted.fg=${_bt_fg[accepted]}"$'\n'
    REPLY+="suggest.fg=${_bt_fg[suggest]}"$'\n'"suggest.bg=${_bt_bg[suggest]}"$'\n'
    for c in exit eof elapsed; do REPLY+="ble.$c=${_bt_marks[$c]}"$'\n'; done
}

is_modified() {
    local REPLY
    serialize
    [[ $REPLY != "$saved" ]]
}

save() {
    local REPLY file tmp
    serialize
    # Follow a symlink, so a file kept in a dotfiles repository stays there.
    file=$(readlink -f -- "$_bt_conf") && [[ $file ]] || file=$_bt_conf
    if mkdir -p -- "${file%/*}" && tmp=$(mktemp "$file.XXXXXX") &&
        printf '%s' "$REPLY" >"$tmp" && mv -f -- "$tmp" "$file"; then
        saved=$REPLY
        message='Saved. Open shells use it from their next prompt.'
    else
        [[ ${tmp-} ]] && rm -f -- "$tmp"
        message="Could not write $file"
        return 1
    fi
} 2>/dev/null

# Rows in display order: bar order first, then what is hidden.
list_rows() {
    local c
    rows=("${_bt_left[@]}" "${_bt_right[@]}")
    for c in "${_bt_components[@]}"; do
        [[ " ${rows[*]} " == *" $c "* ]] || rows+=("$c")
    done
    rows+=(git svn changes symbol accepted suggest exit eof elapsed)
}

select_row() {
    local i
    list_rows
    for i in "${!rows[@]}"; do [[ ${rows[i]} == "$1" ]] && sel=$i; done
}

side_of() {
    case " $1 " in
    ' symbol ' | ' accepted ') REPLY=fixed ;;
    ' git ' | ' svn ' | ' changes ') REPLY=vcs ;;
    ' suggest ') REPLY=typing ;;
    ' exit ' | ' eof ' | ' elapsed ') REPLY=marks ;;
    *) if [[ " ${_bt_left[*]} " == *" $1 "* ]]; then REPLY=left
        elif [[ " ${_bt_right[*]} " == *" $1 "* ]]; then REPLY=right
        else REPLY=hidden; fi ;;
    esac
}

remove() {
    local c
    local -a l=() r=()
    for c in "${_bt_left[@]}"; do [[ $c == "$1" ]] || l+=("$c"); done
    for c in "${_bt_right[@]}"; do [[ $c == "$1" ]] || r+=("$c"); done
    _bt_left=("${l[@]}") _bt_right=("${r[@]}")
}

# One step along the bar; crosses between the two sides.
move() {
    local c=${rows[sel]} dir=$1 REPLY i
    side_of "$c"
    case $REPLY:$dir in
    fixed:* | vcs:* | typing:* | marks:*) return ;;
    hidden:-1) _bt_left+=("$c") ;;
    hidden:1) _bt_right+=("$c") ;;
    *)
        local -n list=_bt_$REPLY
        for i in "${!list[@]}"; do [[ ${list[i]} == "$c" ]] && break; done
        if ((i + dir >= 0 && i + dir < ${#list[@]})); then
            list[i]=${list[i + dir]} list[i + dir]=$c
        elif [[ $REPLY == left && $dir == 1 ]]; then
            remove "$c"; _bt_right=("$c" "${_bt_right[@]}")
        elif [[ $REPLY == right && $dir == -1 ]]; then
            remove "$c"; _bt_left+=("$c")
        fi
        ;;
    esac
    select_row "$c"
}

toggle() {
    local c=${rows[sel]} REPLY
    side_of "$c"
    case $REPLY in
    vcs)
        [[ $c == changes ]] || return
        case $_bt_changes in
        count) _bt_changes=mark ;;
        mark) _bt_changes=hide ;;
        *) _bt_changes=count ;;
        esac
        ;;
    fixed | typing) ;;
    marks) [[ ${_bt_marks[$c]} == hide ]] && _bt_marks[$c]=show || _bt_marks[$c]=hide ;;
    hidden) _bt_left+=("$c"); select_row "$c" ;;
    *) remove "$c"; select_row "$c" ;;
    esac
}

# --- drawing ----------------------------------------------------------------
# A frame is collected in $frame and written at once. Every line is cut to the
# terminal width, so nothing wraps at any size.

dim='2' bold='1' key='1;36'

line() { frame+=$'\e['"$((++y));1H"$'\e[0m\e[2K'; left=$COLUMNS; }

# put SGR TEXT
put() {
    local t=$2 REPLY
    ((left > 0)) || return
    _bt_width "$t"
    while ((REPLY > left)); do t=${t:0:${#t}-1}; _bt_width "$t"; done
    ((left -= REPLY))
    frame+=$'\e[0;'"$1m$t"
}

# Color as SGR parameters; $1 is 38 (text) or 48 (background) -> REPLY
params() {
    case $2 in
    -) REPLY=$(($1 + 1)) ;;
    '#'*) REPLY="$1;2;$((16#${2:1:2}));$((16#${2:3:2}));$((16#${2:5:2}))" ;;
    *) REPLY="$1;5;$2" ;;
    esac
}

draw_preview() {
    local out REPLY
    local s=${dir:-?}
    _bt_v=([dir]=$s [status]=1 [duration]=12s [jobs]=2
        [user]=${USER:-user} [host]=${HOSTNAME%%.*} [venv]=venv)
    printf -v '_bt_v[time]' '%(%H:%M)T' -1
    # The kind of working copy being set up, or else the one we are in.
    case ${rows[sel]} in
    "${BT_VCS:-git}" | git | svn) s=${rows[sel]} ;;
    *) s=${BT_VCS:-git} ;;
    esac
    [[ $s == "${BT_VCS-}" ]] && out=${BT_BRANCH-} || out=
    [[ $s == svn ]] && : "${out:=trunk}"
    _bt_set_vcs "$s" "${out:-main}" '1 0 2 3 1 0'
    params 38 "${_bt_fg[accepted]}"
    line; put "$REPLY" "$_bt_symbol"
    _bt_render "$COLUMNS"
    out=${_bt_ps1@P} out=${out//[$'\001\002']/}
    if [[ $out == *$'\n'* ]]; then
        line; frame+=${out%%$'\n'*}
    fi
    params 38 "${_bt_fg[symbol]}"
    line; put "$REPLY" "$_bt_symbol "; put 0 'ls'; put 7 ' '
    params 38 "${_bt_fg[suggest]}"; out=$REPLY
    params 48 "${_bt_bg[suggest]}"
    put "$out;$REPLY" 'projects/'
}

# Prints lines of "key=description" pairs, wrapped between pairs.
keys_help() {
    local pair k d
    line
    for pair; do
        k=${pair%%=*} d=${pair#*=}
        ((left < COLUMNS && ${#k} + ${#d} + 1 > left)) && line
        put "$key" "$k"; put "$dim" " $d  "
    done
}

# Rows keys_help will need for the same arguments -> REPLY
keys_rows() {
    local pair w=0
    REPLY=1
    for pair; do
        ((w && w + ${#pair} > COLUMNS)) && ((REPLY++, w = 0))
        ((w += ${#pair} + 2))
    done
}

frame_start() {
    y=0 frame=$'\e[?2026h'
    line; put "$bold" 'my_bash_theme'
    is_modified && put '33' '  not saved'
    draw_preview
    line; put "$dim" "${rule:0:COLUMNS}"
}

frame_end() {
    ((y < LINES)) && frame+=$'\e['"$((y + 1));1H"$'\e[0m\e[J'
    printf '%s\e[0m\e[?2026l' "$frame"
}

color_field() {
    local label=$1 value=$2 kind=$3 REPLY
    put "$dim" "$label "
    params 48 "$value"
    [[ $value == - ]] && put "$dim" '--' || put "$REPLY" '  '
    printf -v value ' %-8s' "${value/#-/none}"
    put 0 "$value"
}

draw_main() {
    local -a help=("↑↓=select" "←→=move on the bar" "space=show/hide" "t=text color" "b=background"
        "p=symbol" "s=style: $_bt_style" "r=reset" "w=save" "q=quit")
    local -a kind=() what=()
    local i c REPLY last= room at=0 mark
    frame_start
    for i in "${!rows[@]}"; do
        c=${rows[i]}
        side_of "$c"
        [[ $REPLY != "$last" ]] && kind+=(head) what+=("$REPLY")
        last=$REPLY
        ((i == sel)) && at=${#kind[@]}
        kind+=("$i") what+=("$c")
    done

    keys_rows "${help[@]}"
    ((room = LINES - y - REPLY - 1))
    ((room < 1)) && room=1
    ((at < top)) && top=$at
    ((at >= top + room)) && top=$((at - room + 1))
    ((top > ${#kind[@]} - room)) && top=$((${#kind[@]} - room))
    ((top < 0)) && top=0
    # Keep a group's heading in view with its first row.
    ((top > 0 && top == at && room > 1)) && [[ ${kind[top - 1]} == head ]] && ((top--))

    for ((i = top; i < top + room && i < ${#kind[@]}; i++)); do
        c=${what[i]}
        line
        if [[ ${kind[i]} == head ]]; then
            case $c in
            left) put "$bold" 'Left' ;;
            right) put "$bold" 'Right' ;;
            hidden) put "$bold" 'Hidden' ;;
            fixed) put "$bold" "Prompt symbol $_bt_symbol" ;;
            vcs) put "$bold" 'Git and Subversion' ;;
            typing) put "$bold" 'Suggestion while typing' ;;
            marks) put "$bold" 'Messages from ble.sh' ;;
            esac
            continue
        fi
        mark='  '
        ((i == at)) && mark='> '
        printf -v mark '%s%-10s' "$mark" "$c"
        ((i == at)) && put 7 "$mark" || put 0 "$mark"
        put 0 '  '
        if [[ ${_bt_sym[$c]+x} ]]; then
            put 0 'symbol '; put "$bold" "${_bt_sym[$c]}"; put "$dim" "  ${about[$c]}"
            continue
        elif [[ $c == changes ]]; then
            case $_bt_changes in
            count) put 0 'counted'; put "$dim" "  ahead ${_bt_up}1  behind ${_bt_down}1  staged +1  modified ~1  untracked ?1  conflicts !1" ;;
            mark) put 0 'marked '; put "$dim" "  * for any change, $_bt_up ahead, $_bt_down behind" ;;
            *) put "$dim" 'hidden   only the branch' ;;
            esac
            continue
        elif [[ ${_bt_marks[$c]+x} ]]; then
            [[ ${_bt_marks[$c]} == show ]] && put 0 'shown ' || put "$dim" 'hidden'
            put "$dim" "  ${about[$c]}"
            continue
        fi
        color_field text "${_bt_fg[$c]}"
        if [[ $c == @(symbol|accepted) ]]; then
            put 0 '                '
        else
            color_field back "${_bt_bg[$c]}"
        fi
        put "$dim" " ${about[$c]}"
    done
    line; put 33 "$message"
    ((y + 1 <= LINES)) && keys_help "${help[@]}"
    frame_end
}

# --- input ------------------------------------------------------------------

# Collects a bracketed paste -> PASTE, without its control characters, so line
# breaks in it never act as keys.
read_paste() {
    local c
    PASTE=
    while IFS= read -rsN1 -t 1 c; do
        PASTE+=$c
        [[ $PASTE == *$'\e[201~' ]] && break
    done
    PASTE=${PASTE%$'\e[201~'}
    PASTE=${PASTE//[[:cntrl:]]/}
}

# Waits for a key -> KEY; returns 1 when the terminal was resized instead.
get_key() {
    local rest c
    while :; do
        if ((resized)); then
            resized=0
            (:) # makes checkwinsize refresh LINES and COLUMNS
            return 1
        fi
        if [[ $pending ]]; then KEY=$pending pending=; break; fi
        IFS= read -rsN1 -t 0.2 KEY && break
        (($? > 128)) || ((resized)) || { KEY=eof; return 0; }
    done
    case $KEY in
    $'\e')
        rest=
        while IFS= read -rsN1 -t 0.03 c; do
            # Esc pressed twice, not the start of a sequence.
            [[ $c == $'\e' ]] && { pending=$c; break; }
            rest+=$c
            [[ $rest == [[O] || $rest == [* && $c != [A-Za-z~] ]] || break
        done
        case $rest in
        '') KEY=esc ;;
        '[A' | OA) KEY=up ;;
        '[B' | OB) KEY=down ;;
        '[C' | OC) KEY=right ;;
        '[D' | OD) KEY=left ;;
        '[200~') read_paste; KEY=paste ;;
        *) KEY=other ;;
        esac
        ;;
    $'\n' | $'\r') KEY=enter ;;
    $'\177' | $'\b') KEY=backspace ;;
    esac
    return 0
}

# Picks a color for ${!1}[$2] (the array name is _bt_fg or _bt_bg).
pick_color() {
    local c=$2 title
    local -n slot=$1
    local old=${slot[$c]} cur=0 ptop=0 typed= typing= i v r room w fg note=
    [[ $1 == _bt_fg ]] && title="Text color: $c" || title="Background: $c"
    [[ $old =~ ^[0-9]+$ ]] && cur=$((10#$old))
    local -a help=("arrows=choose" "n=none" "#=type a value" "enter=accept" "esc=cancel")
    while :; do
        frame_start
        line; put "$bold" "$title"; put 0 "  ${slot[$c]/#-/none}"
        if [[ $typing ]]; then
            line; put 0 '0-255 or #rrggbb: '; put "$bold" "$typed"; put 7 ' '; put 33 "  $note"
        else
            local REPLY
            keys_rows "${help[@]}"
            ((room = LINES - y - REPLY, r = cur / 16))
            ((room < 1)) && room=1
            ((room > 16)) && room=16
            ((r < ptop)) && ptop=$r
            ((r >= ptop + room)) && ptop=$((r - room + 1))
            ((ptop > 16 - room)) && ptop=$((16 - room))
            w=4
            ((COLUMNS < 64)) && w=2
            ((COLUMNS < 32)) && w=1
            for ((r = ptop; r < ptop + room; r++)); do
                line
                for ((i = r * 16; i < r * 16 + 16; i++)); do
                    # Black or white text, whichever reads on this color.
                    if ((i < 16)); then ((v = i == 7 || i >= 9 && i != 12))
                    elif ((i < 232)); then ((v = (i - 16) / 36 * 2 + (i - 16) / 6 % 6 * 5 + (i - 16) % 6 > 17))
                    else ((v = i > 243)); fi
                    ((v)) && fg=16 || fg=231
                    case $w in
                    4) printf -v v '%4d' "$i" ;;
                    2) v='  ' ;;
                    *) v=' ' ;;
                    esac
                    if ((i == cur)); then
                        [[ $w == 4 ]] && v=">${v:1}" || { v='<>'; v=${v:0:w}; }
                        put "1;38;5;$fg;48;5;$i" "$v"
                    else
                        put "38;5;$fg;48;5;$i" "$v"
                    fi
                done
            done
            keys_help "${help[@]}"
        fi
        frame_end

        get_key || continue
        if [[ $typing ]]; then
            case $KEY in
            enter)
                if [[ $typed ]] && _bt_is_color "$typed" && [[ $typed != - ]]; then
                    [[ $typed == '#'* ]] || { typed=$((10#$typed)); cur=$typed; }
                    slot[$c]=$typed
                    return
                fi
                note='not a color'
                ;;
            esc) typing= ;;
            eof) slot[$c]=$old; return ;;
            backspace) typed=${typed%?} note= ;;
            paste) typed=${PASTE//[[:space:]]/} typed=${typed:0:7} note= ;;
            [0-9a-fA-F#]) ((${#typed} < 7)) && typed+=$KEY note= ;;
            esac
            continue
        fi
        case $KEY in
        up | k) i=$((cur - 16)) ;;
        down | j) i=$((cur + 16)) ;;
        left | h) i=$((cur - 1)) ;;
        right | l) i=$((cur + 1)) ;;
        n) slot[$c]=-; continue ;;
        '#') typing=1 typed='#' note=; continue ;;
        [0-9]) typing=1 typed=$KEY note=; continue ;;
        enter) return ;;
        esc | q | eof) slot[$c]=$old; return ;;
        *) continue ;;
        esac
        ((i >= 0 && i <= 255)) && cur=$i
        slot[$c]=$cur
    done
}

symbols=(❯ ❱ › » '>' '❯❯' '>>' '$' '%' '#' λ ψ → ➜ ➤ ⇒ ⇝ ↳ ▶ ▸ ▹ ▷ ● ○ ◆ ◇ ■ ★ ✦ • '~' ':' '|' ┃ ╰─ '=>'
    $'\xee\x82\xb0' $'\xee\x82\xb1')

symbols_git=($'\xee\x82\xa0' $'\xef\x87\x93' $'\xef\x87\x92' $'\xee\x9c\x82' $'\xee\x9c\xa5' $'\xef\x90\x98' $'\xef\x84\xa6' ⎇ ± git)
symbols_svn=(svn $'\xee\xa2\xb5' $'\xee\x82\xa0' $'\xee\x9c\xa5' $'\xef\x84\xa6' ⎇ ± SVN)

# Picks the prompt symbol, or the symbol of $1 (git or svn).
pick_symbol() {
    local kind=${1-}
    local -n slot=_bt_symbol list=symbols
    [[ $kind ]] && { unset -n slot list; local -n slot="_bt_sym[$kind]" list=symbols_$kind; }
    local title="${kind:-Prompt} symbol"
    local old=$slot cur=0 typed= typing= i n r room top=0 per mark
    local -a help=("arrows=choose" "c=type or paste your own" "enter=accept" "esc=cancel")
    for i in "${!list[@]}"; do [[ ${list[i]} == "$old" ]] && cur=$i; done
    while :; do
        frame_start
        line; put "$bold" "$title"
        # Each cell is 5 columns; a multiple of it fits on a line.
        ((per = COLUMNS / 5, per = per < 1 ? 1 : per > 10 ? 10 : per, n = (${#list[@]} + per - 1) / per))
        if [[ $typing ]]; then
            line; put 0 'Type or paste: '; put "$bold" "$typed"; put 7 ' '
            keys_help "enter=accept" "esc=back"
        else
            local REPLY
            keys_rows "${help[@]}"
            ((room = LINES - y - REPLY, r = cur / per))
            ((room < 1)) && room=1
            ((r < top)) && top=$r
            ((r >= top + room)) && top=$((r - room + 1))
            ((top > 0 && top > n - room)) && top=$((n > room ? n - room : 0))
            for ((r = top; r < top + room && r < n; r++)); do
                line
                for ((i = r * per; i < (r + 1) * per && i < ${#list[@]}; i++)); do
                    _bt_width "${list[i]}"
                    printf -v mark ' %s%*s' "${list[i]}" $((4 - REPLY)) ''
                    ((i == cur)) && put 7 "$mark" || put 0 "$mark"
                done
            done
            keys_help "${help[@]}"
        fi
        frame_end

        get_key || continue
        if [[ $typing ]]; then
            case $KEY in
            enter) [[ $typed ]] && return; typing= ;;
            esc) typing= typed= slot=$old ;;
            eof) slot=$old; return ;;
            backspace) typed=${typed%?} ;;
            paste) typed+=$PASTE ;;
            ?) [[ $KEY == [[:cntrl:]] ]] || typed+=$KEY ;;
            esac
            [[ $typing ]] && { _bt_set_symbol "$typed" "$kind" || slot=$old; }
            continue
        fi
        i=$cur
        case $KEY in
        up | k) ((i -= per)) ;;
        down | j) ((i += per)) ;;
        left | h) ((i--)) ;;
        right | l) ((i++)) ;;
        c) typing=1 typed=; continue ;;
        paste) typing=1 typed=$PASTE; _bt_set_symbol "$typed" "$kind"; continue ;;
        enter) return ;;
        esc | q | eof) slot=$old; return ;;
        *) continue ;;
        esac
        ((i >= 0 && i < ${#list[@]})) && cur=$i
        slot=${list[cur]}
    done
}

# --- main -------------------------------------------------------------------

restore() {
    local i
    resized=0
    printf '\e[0m\e[?2004l\e[?7h\e[?25h\e[?1049l'
    stty "$tty_state" 2>/dev/null
    # herdr gives full-screen programs one more column and takes it back just
    # after they end. Let that happen first, or the shell draws at a width that
    # is already wrong.
    if ((COLUMNS != start_cols)); then
        for ((i = 0; i < 15 && !resized; i++)); do sleep 0.02; done
    fi
}

dir=$PWD
[[ $dir == "$HOME" || $dir == "$HOME"/* ]] && dir="~${dir#"$HOME"}"
raw=
[[ -r $_bt_conf ]] && IFS= read -r -d '' raw <"$_bt_conf"
_bt_parse "$raw"
serialize
saved=$REPLY
message= sel=0 top=0 resized=0 pending=
list_rows
printf -v rule '%500s' ''
rule=${rule// /─}

shopt -s checkwinsize extglob
(:)
tty_state=$(stty -g) start_cols=$COLUMNS
trap restore EXIT
trap 'exit 130' INT TERM HUP
trap 'resized=1' WINCH
stty -echo
# Alternate screen, no cursor, no automatic wrapping, marked pastes.
printf '\e[?1049h\e[?25l\e[?7l\e[?2004h'

while :; do
    draw_main
    get_key || continue
    message=
    case $KEY in
    up | k) ((sel > 0 && sel--)) ;;
    down | j) ((sel < ${#rows[@]} - 1 && sel++)) ;;
    left | h) move -1 ;;
    right | l) move 1 ;;
    ' ') toggle ;;
    t | b | enter)
        if [[ ${_bt_sym[${rows[sel]}]+x} ]]; then
            [[ $KEY == enter ]] && pick_symbol "${rows[sel]}" || message='Press p to change this symbol. The colors are those of vcs.'
        elif [[ ${rows[sel]} == changes ]]; then
            message='Space switches between counted, marked and hidden.'
        elif [[ ${_bt_marks[${rows[sel]}]+x} ]]; then
            message='Space shows or hides this message.'
        elif [[ $KEY != b ]]; then
            pick_color _bt_fg "${rows[sel]}"
        elif [[ ${rows[sel]} == @(symbol|accepted) ]]; then
            message='The prompt symbol has only a text color. Press p to change it.'
        else
            pick_color _bt_bg "${rows[sel]}"
        fi
        ;;
    p) [[ ${_bt_sym[${rows[sel]}]+x} ]] && pick_symbol "${rows[sel]}" || pick_symbol ;;
    s)
        case $_bt_style in
        arrow) _bt_style=round ;;
        round) _bt_style=flat ;;
        *) _bt_style=arrow ;;
        esac
        ;;
    r)
        c=${rows[sel]}
        _bt_defaults
        select_row "$c"
        message='Back to the defaults. Not saved yet.'
        ;;
    w) save ;;
    eof) exit 1 ;;
    q)
        is_modified || exit 0
        message='Save changes? y = save, n = discard, any other key = stay'
        while :; do draw_main; get_key && break; done
        message=
        case $KEY in
        y | Y) save && exit 0 ;;
        n | N) exit 0 ;;
        eof) exit 1 ;;
        esac
        ;;
    esac
done
