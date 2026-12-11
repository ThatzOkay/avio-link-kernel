################################################################################
#
# rescue-initramfs
#
################################################################################

# One static busybox with only the applets the rescue init and its shell need, built from the very
# source of Buildroot's busybox package (same version, same patches). The result is not installed
# into the target: it is listed in $(BINARIES_DIR)/rescue-initramfs.list, which the kernel
# (CONFIG_INITRAMFS_SOURCE) turns into its built-in initramfs.
RESCUE_INITRAMFS_VERSION = $(BUSYBOX_VERSION)
RESCUE_INITRAMFS_SOURCE = $(BUSYBOX_SOURCE)
RESCUE_INITRAMFS_SITE = $(BUSYBOX_SITE)
RESCUE_INITRAMFS_LICENSE = GPL-2.0
RESCUE_INITRAMFS_LICENSE_FILES = LICENSE
RESCUE_INITRAMFS_DL_SUBDIR = busybox
RESCUE_INITRAMFS_DIR_ = $(BR2_EXTERNAL_AVIO_LINK_PATH)/package/rescue-initramfs

define RESCUE_INITRAMFS_APPLY_BUSYBOX_PATCHES
	$(APPLY_PATCHES) $(@D) $(TOPDIR)/package/busybox \*.patch
endef
RESCUE_INITRAMFS_POST_PATCH_HOOKS += RESCUE_INITRAMFS_APPLY_BUSYBOX_PATCHES

# allnoconfig, then the fragment (each symbol dropped first: kconfig ignores a reassignment).
define RESCUE_INITRAMFS_CONFIGURE_CMDS
	rm -f $(@D)/.config
	yes "" | $(MAKE) -C $(@D) allnoconfig >/dev/null
	sed -E -n 's/^# (CONFIG_[A-Z0-9_]+) is not set$$/\1/p; s/^(CONFIG_[A-Z0-9_]+)=.*/\1/p' \
		$(RESCUE_INITRAMFS_DIR_)/busybox.fragment | while read sym; do \
		sed -i -E "/^(# )?$$sym(=| is not set)/d" $(@D)/.config; \
	done
	grep -E '^(CONFIG_|# CONFIG_)' $(RESCUE_INITRAMFS_DIR_)/busybox.fragment >> $(@D)/.config
	yes "" | $(MAKE) -C $(@D) oldconfig >/dev/null
	sed -i -e 's|^CONFIG_CROSS_COMPILER_PREFIX=.*|CONFIG_CROSS_COMPILER_PREFIX="$(TARGET_CROSS)"|' \
		-e 's|^CONFIG_EXTRA_CFLAGS=.*|CONFIG_EXTRA_CFLAGS="$(TARGET_CFLAGS)"|' $(@D)/.config
endef

define RESCUE_INITRAMFS_BUILD_CMDS
	$(MAKE) -C $(@D) ARCH=$(KERNEL_ARCH) CROSS_COMPILE="$(TARGET_CROSS)" \
		CC="$(TARGET_CC)" HOSTCC="$(HOSTCC)" busybox
	$(TARGET_STRIP) $(@D)/busybox
endef

# gen_init_cpio list: the kernel packs the files from here, so nothing has to be staged.
define RESCUE_INITRAMFS_INSTALL_TARGET_CMDS
	$(INSTALL) -d $(BINARIES_DIR)
	{ \
		echo "dir /bin 0755 0 0"; \
		echo "dir /sbin 0755 0 0"; \
		echo "dir /usr 0755 0 0"; \
		echo "dir /usr/bin 0755 0 0"; \
		echo "dir /usr/sbin 0755 0 0"; \
		echo "dir /dev 0755 0 0"; \
		echo "dir /proc 0755 0 0"; \
		echo "dir /sys 0755 0 0"; \
		echo "dir /etc 0755 0 0"; \
		echo "dir /tmp 1777 0 0"; \
		echo "dir /mnt 0755 0 0"; \
		echo "nod /dev/console 0600 0 0 c 5 1"; \
		echo "nod /dev/null 0666 0 0 c 1 3"; \
		echo "file /bin/busybox $(@D)/busybox 0755 0 0"; \
		echo "slink /bin/sh busybox 0755 0 0"; \
		echo "file /init $(RESCUE_INITRAMFS_DIR_)/initramfs/init 0755 0 0"; \
		echo "file /sbin/net-up $(RESCUE_INITRAMFS_DIR_)/initramfs/sbin/net-up 0755 0 0"; \
		echo "file /sbin/retry $(RESCUE_INITRAMFS_DIR_)/initramfs/sbin/retry 0755 0 0"; \
		echo "file /sbin/usb-recover $(RESCUE_INITRAMFS_DIR_)/initramfs/sbin/usb-recover 0755 0 0"; \
	} > $(BINARIES_DIR)/rescue-initramfs.list
endef

# The target needs nothing from this package; install runs for the list only.
$(eval $(generic-package))

# The kernel's built-in initramfs reads the list and the busybox, so they must exist first. Set here,
# after linux's own eval, LINUX_DEPENDENCIES would be too late: order the build stamp instead.
$(LINUX_TARGET_BUILD): | rescue-initramfs
