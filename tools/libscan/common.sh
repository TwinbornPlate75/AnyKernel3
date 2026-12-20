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

# Prints the system lib64 directory inside an already-mounted root, if it looks
# like a real Android system image rather than a recovery ramdisk.  Both
# system-as-root (/system_root/system/lib64) and legacy layouts (/system/lib64)
# are accepted.
libscan_system_lib64_in() {
    local root="$1" lib

    for lib in "$root/system/lib64" "$root/lib64"; do
        if [ -f "$lib/libgui.so" ] || [ -f "$lib/libinputflinger.so" ]; then
            printf '%s\n' "$lib"
            return 0
        fi
    done
    return 1
}

libscan_system_mountpoint() {
    awk -v p="$1" '$2 == p { found = 1 } END { exit !found }' \
        /proc/mounts 2>/dev/null
}

libscan_system_block_devices() {
    local slot="${SLOT:-}" base dev prop_dev

    # OrangeFox exposes the resolved system device as a property.
    if command -v getprop >/dev/null 2>&1; then
        prop_dev=$(getprop ro.orangefox.system.block_device 2>/dev/null)
        [ -n "$prop_dev" ] && printf '%s\n' "$prop_dev"
    fi

    # Dynamic/logical partitions first; on retrofit devices by-name/system can
    # point at the raw super partition instead of the system filesystem.
    for base in /dev/block/mapper /dev/block/by-name \
                /dev/block/bootdevice/by-name; do
        if [ -n "$slot" ] && [ -e "$base/system$slot" ]; then
            printf '%s\n' "$base/system$slot"
        fi
        [ -e "$base/system" ] && printf '%s\n' "$base/system"
    done
    for dev in /dev/block/platform/*/by-name/system"$slot" \
               /dev/block/platform/*/by-name/system; do
        [ -e "$dev" ] && printf '%s\n' "$dev"
    done
}

# Locates the real system image and mounts it read-only if recovery left it
# unmounted.  Sets LIBSCAN_SYSTEM_LIB64 for the scanners and
# LIBSCAN_SYSTEM_MOUNTPOINT when we performed the mount; call
# libscan_release_system afterwards to undo it.
libscan_prepare_system() {
    local root mnt lib dev mnt_created

    LIBSCAN_SYSTEM_LIB64=
    LIBSCAN_SYSTEM_MOUNTPOINT=
    LIBSCAN_SYSTEM_CREATED_MNT=0

    # First prefer a system that is already mounted, including /system on a
    # normal boot.  Recovery's /system contains its own dependency libraries,
    # so skip it unless it is a real mount or has an Android build.prop.
    for root in /system_root /system /mnt/system /mnt/system_root; do
        [ -d "$root" ] || continue
        if [ "$root" = /system ] && \
           ! libscan_system_mountpoint /system && \
           [ ! -f /system/build.prop ]; then
            continue
        fi
        lib=$(libscan_system_lib64_in "$root") || continue
        LIBSCAN_SYSTEM_LIB64=$lib
        return 0
    done

    for mnt in /system_root /tmp/ak3_system /mnt/ak3_system; do
        mnt_created=0
        if [ -d "$mnt" ]; then
            if [ "$mnt" = /system_root ] && \
               [ -n "$(ls -A "$mnt" 2>/dev/null)" ]; then
                continue
            fi
            libscan_system_mountpoint "$mnt" && continue
        else
            mkdir -p "$mnt" 2>/dev/null || continue
            mnt_created=1
        fi

        for dev in $(libscan_system_block_devices); do
            mount -o ro "$dev" "$mnt" 2>/dev/null || continue
            lib=$(libscan_system_lib64_in "$mnt") || {
                umount "$mnt" 2>/dev/null
                continue
            }
            LIBSCAN_SYSTEM_LIB64=$lib
            LIBSCAN_SYSTEM_MOUNTPOINT=$mnt
            LIBSCAN_SYSTEM_CREATED_MNT=$mnt_created
            return 0
        done

        if [ "$mnt_created" = 1 ]; then
            rmdir "$mnt" 2>/dev/null
        fi
    done

    return 1
}

libscan_release_system() {
    if [ -n "$LIBSCAN_SYSTEM_MOUNTPOINT" ]; then
        umount "$LIBSCAN_SYSTEM_MOUNTPOINT" 2>/dev/null
        if [ "$LIBSCAN_SYSTEM_CREATED_MNT" = 1 ]; then
            rmdir "$LIBSCAN_SYSTEM_MOUNTPOINT" 2>/dev/null
        fi
    fi
    LIBSCAN_SYSTEM_LIB64=
    LIBSCAN_SYSTEM_MOUNTPOINT=
    LIBSCAN_SYSTEM_CREATED_MNT=0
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
