# Shared ELF helpers for the target-library scanners.
#
# Sourced by tools/libscan.sh.  Keep this file free of feature policy: it only
# knows how to read readelf/od output.

libscan_check_tools() {
    if ! command -v readelf >/dev/null 2>&1 || \
       ! command -v awk >/dev/null 2>&1 || \
       ! command -v grep >/dev/null 2>&1; then
        return 1
    fi
}

# Fills LIBSCAN_TEXT_VADDR_DEC / LIBSCAN_TEXT_OFFSET_DEC from .text.
libscan_text_info() {
    local file="$1"
    local text

    text=$(readelf -S "$file" | grep "\.text")
    set -- $text
    LIBSCAN_TEXT_VADDR=$4
    LIBSCAN_TEXT_OFFSET=$5
    if [ -z "$LIBSCAN_TEXT_VADDR" ] || [ -z "$LIBSCAN_TEXT_OFFSET" ]; then
        return 1
    fi

    LIBSCAN_TEXT_VADDR_DEC=$(printf "%d" "0x$LIBSCAN_TEXT_VADDR")
    LIBSCAN_TEXT_OFFSET_DEC=$(printf "%d" "0x$LIBSCAN_TEXT_OFFSET")
    return 0
}

# Prints "<st_value> <st_size>" for the first defined FUNC whose name contains
# the given substring(s).  Matching by substring keeps this usable across
# mangled name/ABI changes.
libscan_symbol_info() {
    local file="$1"
    local pattern="$2"
    local pattern2="${3:-}"

    readelf -Ws "$file" 2>/dev/null | \
        awk -v p="$pattern" -v q="$pattern2" \
            '$4=="FUNC" && $7!="UND" && index($8,p) && (q=="" || index($8,q)) {print $2, $3; exit}'
}

# Prints the file offset of a symbol VA, using the cached .text mapping.
libscan_symbol_offset() {
    local va_hex="$1"
    local va_dec

    va_dec=$(printf "%d" "0x$va_hex")
    [ "$va_dec" -ge "$LIBSCAN_TEXT_VADDR_DEC" ] || return 1
    printf "%d\n" $((va_dec - LIBSCAN_TEXT_VADDR_DEC + LIBSCAN_TEXT_OFFSET_DEC))
}

# Dumps a code range as decimal 32-bit words, one per line.
libscan_words() {
    local file="$1"
    local off="$2"
    local size="$3"
    local words

    words=$(od -An -tu4 -v -j "$off" -N "$size" "$file" 2>/dev/null)
    if [ -z "$words" ]; then
        # Older busybox od lacks -j/-N.
        words=$(dd if="$file" bs=1 skip="$off" count="$size" 2>/dev/null | \
            od -An -tu4 -v 2>/dev/null)
    fi
    [ -n "$words" ] && printf '%s\n' "$words"
}

# v0 boot images have a 512-byte command line field; warn if patching pushed
# the file past it so a future long parameter is not silently cut by magiskboot.
libscan_cmdline_warn_if_long() {
    local cmdfile len

    if [ -f "$SPLITIMG/cmdline.txt" ]; then
        cmdfile=$SPLITIMG/cmdline.txt
    elif [ -f "$AKHOME/cmdtmp" ]; then
        cmdfile=$AKHOME/cmdtmp
    else
        return 0
    fi

    len=$(wc -c < "$cmdfile")
    if [ "$len" -gt 511 ]; then
        command -v ui_print >/dev/null 2>&1 && \
            ui_print " " "WARNING: cmdline is ${len} bytes; boot header field is 512";
    fi
}
