# libinputflinger.so scanner: focused-window owner tracking for focus_mon.
#
# The input dispatcher / FocusResolver instruction layout moves with the
# compiler, so a version table is not enough.  Match the AArch64 opcodes in
# the installed library instead and emit the kernel's focus_cfg.
#
# Two hook shapes are recognised:
#   * Android 11: onFocusChangedLocked(old, new); the new handle is the second
#     argument (x2 points at the sp<> temporary).
#   * Android 12+: FocusResolver::isTokenFocusable() has just matched the
#     requested token; the candidate WindowInfoHandle * is in the register
#     used by the inputConfig load.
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
function dec_str_x(w) {
    if (int(w / 4194304) != 996) return 0;      # 0xf9000000 >> 22
    g_rn = int(w / 32) % 32;
    g_rt = w % 32;
    g_imm = (int(w / 1024) % 4096) * 8;
    return g_imm == 0 && g_rn != 29 && g_rn != 31;
}
{ for (i = 1; i <= NF; i++) word[++n] = $i }
END {
    if (mode == "anchor") {
        for (i = 1; i <= n; i++) {
            if (!dec_str_x(word[i]))
                continue;
            bpc = (i - 1) * 4;
            breg = g_rt;
            found = 1;
        }
        if (found)
            printf "%d %d\n", bpc, breg;
        exit;
    }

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
                # Keep the last match: it is the token-hit resolution path.
                bpc = (j - 1) * 4;
                breg = hreg;
                bic = g_imm;
                bkind = kind;
                break;
            }
        }
    }
    if (bkind)
        printf "%d %d %d %d\n", bpc, breg, bic, bkind;
}
'

# Prints focus_cfg=mode,set_addr,set_reg,lost_addr,ic_off,ic_kind,pid_off,uid_off
# The kernel derives the fixed mode-2 gaps (new/display offsets, mask) and the
# mode-1 indirect form; keeping only variable fields saves cmdline space in the
# 512-byte v0 boot header.
libinputflinger_focus_cfg() {
    if [ $# -ne 1 ]; then
        return 1
    fi

    local file="$1"
    local onfocus_info token_info owner_info
    local onfocus_off token_off token_size owner_off owner_size
    local words cand pair
    local mode set_addr set_reg lost_addr ic_off ic_kind ic_mask display_id
    local pid_off uid_off

    [ -f "$file" ] || return 1
    libscan_check_tools || return 1
    command -v od >/dev/null 2>&1 || return 1
    libscan_text_info "$file" || return 1

    onfocus_info=$(libscan_symbol_info "$file" "onFocusChangedLocked")
    [ -z "$onfocus_info" ] && return 1
    set -- $onfocus_info
    onfocus_off=$(libscan_symbol_offset "$1") || return 1

    mode=0
    set_addr=0
    set_reg=0
    lost_addr=0
    ic_off=0
    ic_kind=0
    ic_mask=0
    display_id=0
    pid_off=0
    uid_off=0

    token_info=$(libscan_symbol_info "$file" "isTokenFocusable")
    if [ -n "$token_info" ]; then
        set -- $token_info
        token_off=$(libscan_symbol_offset "$1") || return 1
        token_size=$2

        words=$(libscan_words "$file" "$token_off" "$token_size")
        [ -z "$words" ] && return 1
        cand=$(printf '%s\n' "$words" | awk -v mode=token "$LIBINPUTFLINGER_AWK")
        [ -z "$cand" ] && return 1

        set -- $cand
        set_addr=$((token_off + $1))
        set_reg=$2
        ic_off=$3
        ic_kind=$4
        if [ "$ic_kind" -eq 1 ]; then
            ic_mask=16646
        fi

        # a14-a17 store the resolved handle to the out/result slot; that
        # store is a stronger anchor than the inputConfig check order.
        anchor=$(printf '%s\n' "$words" | awk -v mode=anchor "$LIBINPUTFLINGER_AWK")
        if [ -n "$anchor" ]; then
            set -- $anchor
            set_addr=$((token_off + $1))
            set_reg=$2
        fi

        mode=2
        lost_addr=$onfocus_off
    else
        # Android 11: onFocusChangedLocked(old, new), x2 -> new sp.
        mode=1
        set_addr=$onfocus_off
        lost_addr=$onfocus_off
        set_reg=2
    fi

    owner_info=$(libscan_symbol_info "$file" "focusedWindowIsOwnedByLocked")
    if [ -n "$owner_info" ]; then
        set -- $owner_info
        owner_off=$(libscan_symbol_offset "$1") || return 1
        owner_size=$2
        words=$(libscan_words "$file" "$owner_off" "$owner_size")
        if [ -n "$words" ]; then
            pair=$(printf '%s\n' "$words" | awk -v mode=owner "$LIBINPUTFLINGER_AWK")
            if [ -n "$pair" ]; then
                set -- $pair
                pid_off=$1
                uid_off=$2
            fi
        fi
    fi

    printf "focus_cfg=%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n" \
        "$mode" "$set_addr" "$set_reg" "$lost_addr" "$ic_off" "$ic_kind" \
        "$ic_mask" "$display_id" "$pid_off" "$uid_off"
    return 0
}

libinputflinger_focus_cmdline() {
    ui_print " " "Analyzing libinputflinger.so for focus_mon...";

    if [ -f /system/lib64/libinputflinger.so ]; then
        local cfg
        cfg=$(libinputflinger_focus_cfg /system/lib64/libinputflinger.so 2>/dev/null)
        if [ $? -eq 0 ] && [ -n "$cfg" ]; then
            ui_print " " "$cfg";
            patch_cmdline "focus_cfg" "$cfg";
            libscan_cmdline_warn_if_long;
            return 0;
        fi
        ui_print " " "Failed to match libinputflinger.so, disabling focus_mon";
    fi
    patch_cmdline "focus_cfg" "focus_cfg=0";
    libscan_cmdline_warn_if_long;
}
