#!/usr/bin/env bash
# Sets up my_bash_theme for the current user: puts its program bt in
# ~/.local/bin, and loads the theme from ~/.bashrc. It can be run again at any
# time.
#
# From a release bundle it copies the theme to ~/.local/share/my_bash_theme, so
# the bundle can be deleted afterwards. From a clone of the repository it builds
# bt and uses the theme where it is.

usage() {
    cat <<'END'
usage: ./install.sh [--no-blesh] [--dry-run]
       ./install.sh --uninstall [--dry-run]

  --no-blesh   do not download and install ble.sh when it is missing
  --uninstall  stop loading the theme and remove what this script installed;
               keeps your settings, ble.sh, and a clone of the repository
  --dry-run    show what would change, and change nothing
END
}

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; warnings=1; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 501)) ||
    die "needs bash 5.1 or later, this is $BASH_VERSION"

blesh=1 uninstall= dry= warnings=
for arg; do
    case $arg in
    --no-blesh) blesh= ;;
    --uninstall) uninstall=1 ;;
    --dry-run) dry=1 ;;
    -h | --help) usage; exit ;;
    *) usage >&2; exit 2 ;;
    esac
done

# Not resolving symlinks: when run through one, the theme is loaded through it.
root=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) && [[ -f $root/theme.bash ]] ||
    die 'run it from the release bundle or a clone of the repository'
[[ $HOME == /* && -d $HOME ]] || die 'HOME is not set to a directory'

rc=$HOME/.bashrc
ble=$HOME/.local/share/blesh/ble.sh
bin=$HOME/.local/bin/bt
share=$HOME/.local/share/my_bash_theme
# Only release bundles, and so also what is installed from one, have this file.
bundle=
[[ -f $root/VERSION ]] && bundle=$(<"$root/VERSION")
begin='# >>> my_bash_theme >>>' end='# <<< my_bash_theme <<<'

# Is the file $1 a build of our bt? Other programs have that name too.
is_our_bt() { grep -qF 'signal the shell PID when the minute changes' -- "$1" 2>/dev/null; }

# --- ~/.bashrc ----------------------------------------------------------------

# Our block is always taken out whole, with the empty line before it.
# lines -> kept
without_block() {
    local l inside=
    kept=()
    for l in "${lines[@]}"; do
        if [[ $l == "$begin" ]]; then
            [[ $inside ]] && die "$rc: \"$begin\" appears twice in a row; fix it by hand"
            inside=1
            ((${#kept[@]})) && [[ ! ${kept[-1]} ]] && unset 'kept[-1]'
        elif [[ $l == "$end" ]]; then
            [[ $inside ]] || die "$rc: \"$end\" without its first line; fix it by hand"
            inside=
        elif [[ ! $inside ]]; then
            kept+=("$l")
        fi
    done
    [[ ! $inside ]] || die "$rc: \"$begin\" without its last line; fix it by hand"
}

loads_ble='^[^#]*(source|\.)[[:space:]].*ble\.sh'
attaches='^[^#]*ble-attach'

# Does one of these lines load this copy of the theme?
is_loaded() {
    local l p re='(source|\.)[[:space:]]+(--[[:space:]]+)?(.*/theme\.bash)'
    for l; do
        [[ $l != *([[:space:]])'#'* && $l =~ $re ]] || continue
        p=${BASH_REMATCH[3]}
        p=${p//[\"\'\\]/}
        p=${p/#'~'/"$HOME"} p=${p/#'$HOME'/"$HOME"} p=${p/#'${HOME}'/"$HOME"}
        [[ $p -ef $root/theme.bash ]] && return 0
    done
    return 1
}

has_line() {
    local l re=$1
    shift
    for l; do [[ $l =~ $re ]] && return 0; done
    return 1
}

set_path='[[ :$PATH: == *:"$HOME"/.local/bin:* ]] || PATH=$HOME/.local/bin:$PATH'

# kept -> new, with a fresh block
with_block() {
    local path i at=-1
    local -a block=("$begin")
    [[ $need_path ]] && block+=("$set_path")
    if is_loaded "${kept[@]}"; then
        new=("${kept[@]}" '' "${block[@]}" "$end")
        return
    fi
    if [[ $root == "$HOME"/* ]]; then
        printf -v path '"$HOME"/%q' "${root#"$HOME"/}/theme.bash"
    else
        printf -v path '%q' "$root/theme.bash"
    fi
    local theme="[[ -r $path ]] && source -- $path"
    if has_line "$loads_ble" "${kept[@]}"; then
        block+=("$theme" "$end")
        # The theme has to load before ble.sh attaches. An indented ble-attach
        # is inside an "if" or similar: go above that, and above its comment.
        for i in "${!kept[@]}"; do [[ ${kept[i]} =~ $attaches ]] && { at=$i; break; }; done
        while ((at > 0)) && [[ ${kept[at]} == [[:space:]]* || ! ${kept[at]} ]]; do ((at--)); done
        while ((at > 0)) && [[ ${kept[at - 1]} == '#'* ]]; do ((at--)); done
    else
        block+=('[[ $- == *i* && -r ~/.local/share/blesh/ble.sh ]] && source -- ~/.local/share/blesh/ble.sh --attach=none'
            "$theme" '[[ ${BLE_VERSION-} ]] && ble-attach' "$end")
    fi
    if ((at >= 0)); then
        new=("${kept[@]:0:at}" '' "${block[@]}" "${kept[@]:at}")
    else
        new=("${kept[@]}" '' "${block[@]}")
    fi
}

# Replaces the file with the lines in new, keeping a copy of the old one.
write_rc() {
    local file tmp backup
    file=$(readlink -f -- "$rc") && [[ $file ]] || die "cannot resolve $rc"
    if [[ $dry ]]; then
        say "Would change $rc:"
        diff -u --label "$rc" --label "$rc" -- <([[ -e $file ]] && cat -- "$file") <(printf '%s\n' "${new[@]}")
        return 0
    fi
    tmp=$(mktemp "$file.XXXXXX") || die "cannot write next to $file"
    trap 'rm -f -- "$tmp"' EXIT
    # First a copy, for its permissions.
    [[ ! -e $file ]] || cp -p -- "$file" "$tmp" || die "cannot copy $rc"
    : >"$tmp"
    ((${#new[@]})) && printf '%s\n' "${new[@]}" >"$tmp"
    bash -n "$tmp" || die "the new $rc would have a syntax error; nothing was changed"
    if [[ -e $file ]]; then
        printf -v backup '%s.before-my_bash_theme.%(%Y%m%d-%H%M%S)T' "$rc" -1
        while [[ -e $backup ]]; do backup+=+; done
        cp -p -- "$file" "$backup" || die "cannot back up $rc"
        say "Backup: $backup"
    else
        chmod 644 -- "$tmp"
    fi
    mv -f -- "$tmp" "$file" || die "cannot replace $file"
    trap - EXIT
}

shopt -s extglob
lines=()
if [[ -e $rc ]]; then
    [[ -f $rc && -r $rc ]] || die "cannot read $rc"
    mapfile -t lines <"$rc"
fi
without_block

if [[ $uninstall ]]; then
    if [[ -f $bin ]] && is_our_bt "$bin"; then
        if [[ $dry ]]; then
            say "Would remove $bin"
        else
            rm -f -- "$bin" && say "Removed $bin" || warn "cannot remove $bin"
        fi
    fi
    if [[ -f $share/VERSION ]]; then
        if [[ $dry ]]; then
            say "Would remove $share"
        else
            rm -rf -- "$share" && say "Removed $share" || warn "cannot remove $share"
        fi
    fi
    if ((${#kept[@]} == ${#lines[@]})); then
        say "$rc has no my_bash_theme block; left as it is."
        is_loaded "${lines[@]}" && warn "$rc loads the theme with a line of its own; remove that by hand"
        exit 0
    fi
    new=("${kept[@]}")
    write_rc
    [[ $dry ]] || say 'Removed. Open shells keep the theme until they are restarted.'
    exit 0
fi

# Never replace somebody else's program.
if [[ -e $bin || -L $bin ]] && ! is_our_bt "$bin"; then
    die "$bin already exists and is another program; move it away first"
fi
if [[ $bundle && ( -e $share || -L $share ) && ! -f $share/VERSION ]]; then
    die "$share already exists and was not installed by this script; move it away first"
fi

# --- bt -----------------------------------------------------------------------

# Finds or builds the program -> built
get_bt() {
    if [[ $bundle ]]; then
        built=$root/bin/bt-$(uname -m)
        # Called like this, bt only prints its usage and returns 2 or 3.
        "$built" tick 2>/dev/null
        (($? == 2 || $? == 3)) && return
        die "this bundle has no program for $(uname -sm). Install from a clone instead, which builds it:
https://github.com/swarupsengupta2007/my_bash_theme"
    fi
    command -v make >/dev/null || die 'make is missing (and a C compiler is needed)'
    command -v "${CC:-cc}" >/dev/null || die "the C compiler ${CC:-cc} is missing"
    make -s -C "$root" || die 'the build failed'
    built=$root/bin/bt
}

if [[ $dry ]]; then
    say "Would install $bin"
else
    get_bt
    if ! cmp -s -- "$built" "$bin"; then
        # Renamed into place, since the old one may be running.
        mkdir -p -- "${bin%/*}" && tmp=$(mktemp "$bin.XXXXXX") || die "cannot write to ${bin%/*}"
        cp -- "$built" "$tmp" && chmod 755 -- "$tmp" && mv -f -- "$tmp" "$bin" || {
            rm -f -- "$tmp"
            die "cannot write $bin"
        }
        say "Installed $bin"
    fi
    "$bin" tick 2>/dev/null
    (($? == 3)) && warn 'this system cannot run the live clock, so the time only changes at the next prompt'
fi

# --- the scripts --------------------------------------------------------------

if [[ $bundle && ! $root -ef $share ]]; then
    if [[ $dry ]]; then
        say "Would install the theme $bundle in $share"
    else
        mkdir -p -- "${share%/*}" && tmp=$(mktemp -d "$share.XXXXXX") || die "cannot write to ${share%/*}"
        cp -r -- "$root/." "$tmp" && chmod 755 -- "$tmp" && rm -rf -- "$share" && mv -- "$tmp" "$share" || {
            rm -rf -- "$tmp"
            die "cannot write $share"
        }
        say "Installed the theme $bundle in $share"
    fi
    root=$share
fi

# --- ble.sh -------------------------------------------------------------------

# Not having it is no reason to stop: the theme works without.
get_blesh() {
    local url=https://github.com/akinomyoga/ble.sh/releases/download/nightly/ble-nightly.tar.xz dl c
    if [[ $dry ]]; then
        say "Would install ble.sh from $url"
        return
    fi
    for c in curl tar xz; do
        command -v "$c" >/dev/null || { warn "downloading ble.sh needs $c"; return 1; }
    done
    dl=$(mktemp -d) || return
    say "Downloading ble.sh from $url"
    if curl -fsSL --retry 2 -o "$dl/ble.tar.xz" "$url" && tar -xJf "$dl/ble.tar.xz" -C "$dl" &&
        bash "$dl/ble-nightly/ble.sh" --install "${ble%/blesh/*}" >"$dl/log" 2>&1 && [[ -r $ble ]]; then
        say "Installed ble.sh in ${ble%/*}"
    else
        [[ -s $dl/log ]] && cat -- "$dl/log" >&2
        warn 'installing ble.sh failed'
    fi
    rm -rf -- "$dl"
}

# A ~/.bashrc that loads ble.sh already has its own copy somewhere.
[[ $blesh && ! -e $ble ]] && ! has_line "$loads_ble" "${kept[@]}" && get_blesh

# --- load it ------------------------------------------------------------------

# ~/.local/bin may be on PATH only because of an earlier block, so keep its line.
need_path= has_path=
for l in "${lines[@]}"; do [[ $l == "$set_path" ]] && has_path=1; done
[[ $has_path || :$PATH: != *:"${bin%/*}":* ]] && need_path=1

if [[ ! $need_path || $has_path ]] &&
    { is_loaded "${kept[@]}" || { is_loaded "${lines[@]}" && has_line "$loads_ble" "${lines[@]}"; }; }; then
    say "$rc already loads the theme; left as it is."
    has_line "$loads_ble" "${lines[@]}" ||
        warn "$rc does not load ble.sh. To have that set up too, remove the line that loads the theme and run this again."
else
    with_block
    write_rc
    [[ $dry ]] || say "Updated $rc"
    [[ $need_path && ! $has_path ]] && say "${bin%/*} is not on PATH; the new block in $rc adds it"
fi

# --- what else it needs -------------------------------------------------------

if ! command -v fzf >/dev/null; then
    warn 'fzf is missing; Ctrl-R needs version 0.54 or later'
else
    v=$(fzf --version) v=${v%% *}
    [[ $v =~ ^([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] == 0 && BASH_REMATCH[2] < 54)) &&
        warn "fzf $v is too old; Ctrl-R needs version 0.54 or later"
fi
if [[ ! -e $ble && ! ( $blesh && $dry ) ]] && ! has_line "$loads_ble" "${kept[@]}"; then
    warn 'ble.sh is not installed, so there are no suggestions, live clock or collapsing prompt. To add it, run this again without --no-blesh, with a network connection'
fi
for f in .bash_profile .bash_login .profile; do
    [[ -r $HOME/$f ]] || continue
    login=$f
    break
done
if [[ ! ${login-} ]]; then
    warn 'there is no ~/.bash_profile, so login shells (ssh, for one) may not read ~/.bashrc'
elif ! grep -q bashrc "$HOME/$login"; then
    warn "~/$login does not mention ~/.bashrc, so login shells (ssh, for one) may not read it"
fi
has_line '^[^#]*(oh-my-bash\.sh|starship init|oh-my-posh init)' "${kept[@]}" &&
    warn "$rc also loads another prompt theme, which may override this one"

if ! is_loaded "${kept[@]}" && has_line '^[^#]*(source|\.)[[:space:]].*my_bash_theme/theme\.bash' "${kept[@]}"; then
    warn "$rc also loads another copy of this theme; remove that line"
fi

[[ $dry ]] && exit 0
[[ $warnings ]] && say 'Done, see the warnings above.' || say 'Done.'
say 'Start a new shell or run "exec bash". bt-config changes colors and layout.'
