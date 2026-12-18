# Kernel cmdline helpers kept outside tools/ak3-core.sh so that file stays
# untouched for upstream updates.

# remove_cmdline <cmdline entry name> [entry2 ...]
remove_cmdline() {
    local cmdfile cmdtmp names;

    if [ -f "$SPLITIMG/cmdline.txt" ]; then
        cmdfile=$SPLITIMG/cmdline.txt;
    else
        cmdfile=$AKHOME/cmdtmp;
        grep "^cmdline=" $SPLITIMG/header | cut -d= -f2- > $cmdfile;
    fi;
    names="$*";
    cmdtmp=$(awk -v names="$names" '
        BEGIN {
            n = split(names, a, " ");
            for (i = 1; i <= n; i++)
                drop[a[i]] = 1;
        }
        {
            out = "";
            for (i = 1; i <= NF; i++) {
                key = $i;
                sub(/=.*/, "", key);
                if (!(key in drop))
                    out = out (out == "" ? "" : " ") $i;
            }
            print out;
        }
    ' "$cmdfile");
    printf '%s\n' "$cmdtmp" > "$cmdfile";
    if [ -f "$AKHOME/cmdtmp" ]; then
        sed -i "s|^cmdline=.*|cmdline=$(cat $cmdfile)|" $SPLITIMG/header;
        rm -f $cmdfile;
    fi;
}
