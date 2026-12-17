[[ -f ~/.local/share/blesh/ble.sh ]] && source -- ~/.local/share/blesh/ble.sh --attach=none
source -- "${BASH_SOURCE[0]%/*}/../theme.bash"
[[ ${BLE_VERSION-} ]] && ble-attach
