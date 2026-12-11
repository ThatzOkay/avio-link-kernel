################################################################################
#
# ledd
#
################################################################################

LEDD_VERSION = 1.0
LEDD_SITE = $(BR2_EXTERNAL_AVIO_LINK_PATH)/package/ledd/src
LEDD_SITE_METHOD = local
LEDD_LICENSE = GPL-2.0-only

# No libc: _start is in start.S and every syscall is raw, so none of Buildroot's libc-dependent
# flags (fortify, stack protector) apply.
define LEDD_BUILD_CMDS
	$(TARGET_CC) -Os -nostdlib -static -ffreestanding -fno-stack-protector \
		-Wl,-z,noexecstack -o $(@D)/ledd $(@D)/start.S $(@D)/ledd.c
endef

define LEDD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/ledd $(TARGET_DIR)/usr/sbin/ledd
endef

$(eval $(generic-package))
