# frame_mon scanner: combine the focus layout and Surface::queueBuffer offset
# into the single frame_mon_cfg= kernel command line parameter.

frame_mon_cmdline() {
    local focus_fields queuebuf_addr token_off cfg libdir

    if ! libscan_prepare_system; then
        ui_print " " "Failed to locate system libraries, disabling frame_mon";
        patch_cmdline "frame_mon_cfg" "frame_mon_cfg=0";
        libscan_cmdline_warn_if_long;
        return 0;
    fi
    libdir=$LIBSCAN_SYSTEM_LIB64;
    if [ -n "$LIBSCAN_SYSTEM_MOUNTPOINT" ]; then
        ui_print " " "Mounted system at $LIBSCAN_SYSTEM_MOUNTPOINT for analysis";
    fi

    ui_print " " "Analyzing libgui.so and libinputflinger.so for frame_mon...";

    token_off=$(libgui_token_offset "$libdir/libgui.so" 2>/dev/null) || \
        token_off=0
    [ -n "$token_off" ] || token_off=0

    focus_fields=$(libinputflinger_focus_cfg "$libdir/libinputflinger.so" "$token_off" 2>/dev/null)
    if [ $? -ne 0 ] || [ -z "$focus_fields" ]; then
        libscan_release_system;
        ui_print " " "Failed to analyze libinputflinger.so, disabling frame_mon";
        patch_cmdline "frame_mon_cfg" "frame_mon_cfg=0";
        libscan_cmdline_warn_if_long;
        return 0;
    fi

    queuebuf_addr=$(libgui_queuebuf_offset "$libdir/libgui.so" 2>/dev/null)
    if [ $? -ne 0 ] || [ -z "$queuebuf_addr" ]; then
        libscan_release_system;
        ui_print " " "Failed to analyze libgui.so, disabling frame_mon";
        patch_cmdline "frame_mon_cfg" "frame_mon_cfg=0";
        libscan_cmdline_warn_if_long;
        return 0;
    fi

    libscan_release_system;
    cfg="frame_mon_cfg=$focus_fields,$queuebuf_addr";
    ui_print " " "$cfg";
    patch_cmdline "frame_mon_cfg" "$cfg";
    libscan_cmdline_warn_if_long;
}
