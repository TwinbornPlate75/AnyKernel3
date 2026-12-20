# libinputflinger.so scanner: focused-window owner tracking for frame_mon.
#
# Android 12+ focus changes go through FocusResolver.  We hook three exported
# function entries instead of scanning instruction operands:
#
#   FocusResolver::setFocusedWindow()   capture the window vector
#   FocusResolver::setInputWindows()    capture the window vector
#   FocusResolver::updateFocusedWindow() actual focused token (or NULL)
#
# The kernel walks the captured vector, matches the focused token and reads
# ownerPid/ownerUid from the WindowInfoHandle.  Only struct field offsets are
# needed here:
#   * inputConfig offset from isTokenFocusable()
#   * ownerPid/ownerUid from focusedWindowIsOwnedByLocked() (0 => kernel scan)
#
# Android 11 keeps the direct onFocusChangedLocked(old, new) hook.
#
# No extra executable is required: readelf + od + awk only.

LIBINPUTFLINGER_AWK='
function dec_ldr_x(w) {
    if (int(w / 4194304) != 997) return 0;      # 0xf9400000 >> 22
    g_rn = int(w / 32) % 32;
    g_rt = w % 32;
    g_imm = (int(w / 1024) % 4096) * 8;
    return g_rn != 31 && g_rt != 31;
}
function dec_ldr_w(w) {
    if (int(w / 4194304) != 741) return 0;      # 0xb9400000 >> 22
    g_rn = int(w / 32) % 32;
    g_rt = w % 32;
    g_imm = (int(w / 1024) % 4096) * 4;
    return g_rn != 31;
}
function dec_ldrb(w) {
    if (int(w / 4194304) != 229) return 0;      # 0x39400000 >> 22
    g_rn = int(w / 32) % 32;
    g_rt = w % 32;
    g_imm = int(w / 1024) % 4096;
    return g_rn != 31;
}
{ for (i = 1; i <= NF; i++) word[++n] = $i }
END {
    if (mode == "owner") {
        for (i = 1; i <= n; i++) {
            if (!dec_ldr_w(word[i]) || g_imm <= 64)
                continue;
            m++;
            idx[m] = i;
            rn[m] = g_rn;
            off[m] = g_imm;
        }
        for (a = 1; a <= m; a++) {
            for (b = a + 1; b <= m; b++) {
                if (idx[b] - idx[a] <= 8 && rn[b] == rn[a] &&
                    off[b] == off[a] + 4 && off[a] > 128 &&
                    off[a] < 1536) {
                    printf "%d %d\n", off[a], off[b];
                    exit;
                }
            }
        }
        exit;
    }

    # Find the window handle load in isTokenFocusable and the following
    # inputConfig/visibility field load.  Keep the last match: it is the
    # token-hit resolution path.
    for (i = 1; i <= n; i++) {
        if (!dec_ldr_x(word[i]) || g_imm != 0)
            continue;
        hreg = g_rt;
        for (j = i + 1; j <= i + 4 && j <= n; j++) {
            kind = 0;
            if (dec_ldr_w(word[j]) && g_rn == hreg &&
                g_imm >= 64 && g_imm <= 1024)
                kind = 1;
            else if (dec_ldrb(word[j]) && g_rn == hreg &&
                     g_imm >= 64 && g_imm <= 1024)
                kind = 2;
            if (kind) {
                ic_off = g_imm;
                ic_kind = kind;
                break;
            }
        }
    }
    if (ic_kind)
        printf "%d %d\n", ic_off, ic_kind;
}
'

# Prints mode,set_addr,win_addr,update_addr,token_off,ic_off,ic_kind,
# pid_off,uid_off for frame_mon_cfg=.
# token_off is passed by the caller (from libgui's getToken getter).
libinputflinger_focus_cfg() {
    if [ $# -ne 2 ]; then
        return 1
    fi

    local file="$1"
    local token_off="$2"
    local onfocus_info token_info owner_info
    local onfocus_off token_va token_size owner_off owner_size
    local req_info win_info upd_info
    local set_off win_off upd_off
    local words cand ic_off ic_kind pid_off uid_off

    [ -f "$file" ] || return 1
    libscan_check_tools || return 1
    command -v od >/dev/null 2>&1 || return 1
    libscan_text_info "$file" || return 1

    token_info=$(libscan_symbol_info "$file" "isTokenFocusable")
    if [ -n "$token_info" ]; then
        [ "$token_off" -gt 0 ] || return 1
        req_info=$(libscan_symbol_info "$file" "FocusResolver" \
                                          "setFocusedWindow")
        win_info=$(libscan_symbol_info "$file" "FocusResolver" \
                                          "setInputWindows")
        upd_info=$(libscan_symbol_info "$file" "FocusResolver" \
                                          "updateFocusedWindow")
        [ -n "$req_info" ] && [ -n "$win_info" ] && \
            [ -n "$upd_info" ] || return 1

        set -- $req_info
        set_off=$(libscan_symbol_offset "$1") || return 1
        set -- $win_info
        win_off=$(libscan_symbol_offset "$1") || return 1
        set -- $upd_info
        upd_off=$(libscan_symbol_offset "$1") || return 1

        set -- $token_info
        token_va=$(libscan_symbol_offset "$1") || return 1
        token_size=$2
        words=$(libscan_words "$file" "$token_va" "$token_size")
        [ -z "$words" ] && return 1
        cand=$(printf '%s\n' "$words" | awk "$LIBINPUTFLINGER_AWK")
        [ -z "$cand" ] && return 1
        set -- $cand
        ic_off=$1
        ic_kind=$2

        pid_off=0
        uid_off=0
        owner_info=$(libscan_symbol_info "$file" "focusedWindowIsOwnedByLocked")
        if [ -n "$owner_info" ]; then
            set -- $owner_info
            owner_off=$(libscan_symbol_offset "$1") || return 1
            owner_size=$2
            words=$(libscan_words "$file" "$owner_off" "$owner_size")
            if [ -n "$words" ]; then
                cand=$(printf '%s\n' "$words" | \
                       awk -v mode=owner "$LIBINPUTFLINGER_AWK")
                if [ -n "$cand" ]; then
                    set -- $cand
                    pid_off=$1
                    uid_off=$2
                fi
            fi
        fi

        printf "%d,%d,%d,%d,%d,%d,%d,%d,%d\n" \
            2 "$set_off" "$win_off" "$upd_off" "$token_off" \
            "$ic_off" "$ic_kind" "$pid_off" "$uid_off"
        return 0
    fi

    # Android 11: onFocusChangedLocked(old, new), x2 -> new sp.
    onfocus_info=$(libscan_symbol_info "$file" "onFocusChangedLocked")
    [ -n "$onfocus_info" ] || return 1
    set -- $onfocus_info
    onfocus_off=$(libscan_symbol_offset "$1") || return 1

    printf "%d,%d,%d,%d,%d,%d,%d,%d,%d\n" \
        1 "$onfocus_off" 0 0 0 0 0 0 0
    return 0
}
