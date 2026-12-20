# libgui.so scanner: Surface::queueBuffer offset and WindowInfoHandle token
# offset for frame_mon.
#
# queueBuffer has two manglings across Android versions (with/without the
# SurfaceQueueBufferOutput out-param); whichever exists is used.  The offset is
# a file offset, as expected by uprobe_register().

LIBGUI_TOKEN_AWK='
function dec_ldr_x(w) {
    if (int(w / 4194304) != 997) return 0;      # 0xf9400000 >> 22
    g_rn = int(w / 32) % 32;
    g_rt = w % 32;
    g_imm = (int(w / 1024) % 4096) * 8;
    return g_rn == 0 && g_rt != 31;
}
{ for (i = 1; i <= NF; i++) word[++n] = $i }
END {
    for (i = 1; i <= n && i <= 12; i++) {
        if (dec_ldr_x(word[i]) && g_imm > 0) {
            printf "%d\n", g_imm;
            exit;
        }
    }
}
'

# Prints the WindowInfoHandle/InputWindowHandle token offset in decimal.
# getToken() is a tiny getter that loads mInfo.token from the handle; the first
# ldr x, [x0, #imm] in it gives the field offset.
libgui_token_offset() {
    if [ $# -ne 1 ]; then
        return 1
    fi

    local file="$1"
    local info offset size words token_off

    [ -f "$file" ] || return 1
    libscan_check_tools || return 1
    command -v od >/dev/null 2>&1 || return 1
    libscan_text_info "$file" || return 1

    info=$(libscan_symbol_info "$file" "getToken")
    [ -z "$info" ] && return 1
    set -- $info
    offset=$(libscan_symbol_offset "$1") || return 1
    size="$2"
    words=$(libscan_words "$file" "$offset" "$size")
    [ -z "$words" ] && return 1

    token_off=$(printf '%s\n' "$words" | awk "$LIBGUI_TOKEN_AWK")
    [ -n "$token_off" ] || return 1
    printf '%s\n' "$token_off"
}

LIBGUI_QUEUEBUF_SYMBOLS="
_ZN7android7Surface11queueBufferEP19ANativeWindowBufferi
_ZN7android7Surface11queueBufferEP19ANativeWindowBufferiPNS_24SurfaceQueueBufferOutputE
_ZN7android7Surface16hook_queueBufferEP13ANativeWindowP19ANativeWindowBufferi
"

libgui_find_queuebuf_symbol() {
    local file="$1"
    local mangled="$2"
    local info offset

    info=$(libscan_symbol_info "$file" "$mangled")
    [ -z "$info" ] && return 1
    set -- $info
    offset=$(libscan_symbol_offset "$1") || return 1
    LIBGUI_QUEUEBUF_OFFSET=$offset
    return 0
}

# Prints the queueBuffer file offset in decimal.
libgui_queuebuf_offset() {
    if [ $# -ne 1 ]; then
        return 1
    fi

    local file="$1"
    local mangled

    [ -f "$file" ] || return 1
    libscan_check_tools || return 1
    libscan_text_info "$file" || return 1

    for mangled in $LIBGUI_QUEUEBUF_SYMBOLS; do
        if libgui_find_queuebuf_symbol "$file" "$mangled"; then
            printf "%s\n" "$LIBGUI_QUEUEBUF_OFFSET"
            return 0
        fi
    done
    return 1
}
