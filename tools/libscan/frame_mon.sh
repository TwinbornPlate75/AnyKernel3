# frame_mon scanner: combine the focus layout and Surface::queueBuffer offset
# into the single frame_mon_cfg= kernel command line parameter.

frame_mon_cmdline() {
    local focus_fields queuebuf_addr token_off cfg

    ui_print " " "Analyzing libgui.so for WindowInfoHandle token offset...";
    token_off=$(libgui_token_offset /system/lib64/libgui.so 2>/dev/null) || \
        token_off=0
    [ -n "$token_off" ] || token_off=0

    ui_print " " "Analyzing libinputflinger.so for frame_mon...";
    focus_fields=$(libinputflinger_focus_cfg /system/lib64/libinputflinger.so "$token_off" 2>/dev/null)
    if [ $? -ne 0 ] || [ -z "$focus_fields" ]; then
        ui_print " " "Failed to match libinputflinger.so, disabling frame_mon";
        patch_cmdline "frame_mon_cfg" "frame_mon_cfg=0";
        libscan_cmdline_warn_if_long;
        return 0;
    fi

    ui_print " " "Analyzing libgui.so for Surface::queueBuffer...";
    queuebuf_addr=$(libgui_queuebuf_offset /system/lib64/libgui.so 2>/dev/null)
    if [ $? -ne 0 ] || [ -z "$queuebuf_addr" ]; then
        queuebuf_addr=0;
        ui_print " " "Failed to analyze libgui.so, disabling frame-time monitoring";
    fi

    cfg="frame_mon_cfg=$focus_fields,$queuebuf_addr";
    ui_print " " "$cfg";
    patch_cmdline "frame_mon_cfg" "$cfg";
    libscan_cmdline_warn_if_long;
}
