# Target system-library scanners.
#
# Sourced from anykernel.sh after ak3-core.sh has set AKHOME.  Each feature
# lives in its own module under tools/libscan/ and exposes one *_cmdline
# function that prints progress and patches the kernel command line.

. "$AKHOME/tools/libscan/common.sh"
. "$AKHOME/tools/libscan/cmdline.sh"
. "$AKHOME/tools/libscan/libgui.sh"
. "$AKHOME/tools/libscan/libinputflinger.sh"
. "$AKHOME/tools/libscan/frame_mon.sh"
