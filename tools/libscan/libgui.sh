# libgui.so scanner: Surface::queueBuffer offset for frame_mon.
#
# queueBuffer has two manglings across Android versions (with/without the
# SurfaceQueueBufferOutput out-param); whichever exists is used.  The offset is
# a file offset, as expected by uprobe_register().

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
