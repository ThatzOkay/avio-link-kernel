################################################################################
#
# aosp-patchram
#
################################################################################

AOSP_PATCHRAM_VERSION = 1.0
AOSP_PATCHRAM_SITE = $(BR2_EXTERNAL_AVIO_LINK_PATH)/package/aosp-patchram/src
AOSP_PATCHRAM_SITE_METHOD = local
AOSP_PATCHRAM_LICENSE = Apache-2.0

# The AOSP source relies on implicit unistd.h declarations (alarm, usleep, sleep).
define AOSP_PATCHRAM_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -std=gnu99 -include unistd.h $(TARGET_LDFLAGS) -o $(@D)/brcm_patchram_plus $(@D)/brcm_patchram_plus.c
endef

define AOSP_PATCHRAM_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/brcm_patchram_plus $(TARGET_DIR)/usr/sbin/brcm_patchram_plus
endef

$(eval $(generic-package))
