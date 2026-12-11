include $(sort $(wildcard $(BR2_EXTERNAL_AVIO_LINK_PATH)/package/*/*.mk))

# Files the cp2a-re kernel series expects to exist before its patches apply (drivers, the SDMA
# firmware blob, the tty log console). Copied over the unpacked kernel sources, like the bundle's
# new-files/ directory; the Realtek WLAN driver and the EVK-derived dts are left out. Our board dts is copied in-tree
# too (its includes live in nxp/imx/), and patch 0101 adds it to that directory's Makefile.
# The patches are applied from board/cp2a/linux-patches by a hook, not through BR2_GLOBAL_PATCH_DIR:
# the linux-headers package reads that directory too and would try to patch a tree without the new files.
define AVIO_LINUX_NEW_FILES
	cp -a $(BR2_EXTERNAL_AVIO_LINK_PATH)/board/cp2a/linux-files/. $(@D)/
	cp $(BR2_EXTERNAL_AVIO_LINK_PATH)/board/cp2a/imx6ull-avio-link-u2aw.dts $(@D)/arch/arm/boot/dts/nxp/imx/
endef
LINUX_PRE_PATCH_HOOKS += AVIO_LINUX_NEW_FILES

define AVIO_LINUX_APPLY_PATCHES
	$(APPLY_PATCHES) $(@D) $(BR2_EXTERNAL_AVIO_LINK_PATH)/board/cp2a/linux-patches \*.patch
endef
LINUX_POST_PATCH_HOOKS += AVIO_LINUX_APPLY_PATCHES
