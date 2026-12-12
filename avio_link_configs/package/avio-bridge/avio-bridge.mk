################################################################################
#
# avio-bridge
#
################################################################################

# Pinned to one avio-bridge release, so a rootfs release always contains the same bridge and a rebuild
# of a tag gives the same image. The bridge-bump workflow opens a PR that changes the version line below
# when a new bridge release appears (keep it a single `AVIO_BRIDGE_VERSION = x.y.z` line).
# AVIO_BRIDGE_VERSION=x.y.z on the make command line builds another release instead.
AVIO_BRIDGE_REPO = https://github.com/ThatzOkay/avio-bridge
AVIO_BRIDGE_VERSION = 0.6.0
AVIO_BRIDGE_SITE = $(AVIO_BRIDGE_REPO)/releases/download/v$(AVIO_BRIDGE_VERSION)
AVIO_BRIDGE_SOURCE = avio-bridge-armv7
# The asset name has no version in it, so give every release its own cache dir under dl/.
# Without this a binary of an older release would be reused (and fail the SHA256SUMS check).
AVIO_BRIDGE_DL_SUBDIR = avio-bridge-$(AVIO_BRIDGE_VERSION)
AVIO_BRIDGE_LICENSE = GPL-3.0-or-later

# No avio-bridge.hash on purpose: the pin moves with every bridge release. Instead the binary is
# checked against the SHA256SUMS published with the same release before it is used.
# The release asset is the binary itself, not an archive.
define AVIO_BRIDGE_EXTRACT_CMDS
	curl -fsSL $(AVIO_BRIDGE_SITE)/SHA256SUMS -o $(@D)/SHA256SUMS
	cd $(AVIO_BRIDGE_DL_DIR) && grep ' $(AVIO_BRIDGE_SOURCE)$$' $(@D)/SHA256SUMS | sha256sum -c -
	cp $(AVIO_BRIDGE_DL_DIR)/$(AVIO_BRIDGE_SOURCE) $(@D)/avio-bridge
endef

define AVIO_BRIDGE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/avio-bridge $(TARGET_DIR)/usr/sbin/avio-bridge
endef

$(eval $(generic-package))
