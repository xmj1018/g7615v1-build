ZX279132_USB_PACKAGES := \
	block-mount usbutils \
	kmod-usb3 kmod-usb-dwc3 kmod-usb-dwc2 kmod-usb-ledtrig-usbport \
	kmod-usb-storage kmod-usb-storage-uas \
	kmod-fs-ext4 kmod-fs-vfat kmod-fs-exfat ntfs-3g

define Device/zte_f7610u
  $(call Device/FitImage)
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := F7610U / F4610U
  SOC := zx279132
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  KERNEL_IN_UBI := 1
  IMAGES := sysupgrade.bin factory-ubi.bin
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  IMAGE/factory-ubi.bin := append-ubi
  DEVICE_PACKAGES += kmod-gpio-button-hotplug $(ZX279132_USB_PACKAGES) \
	kmod-nft-bridge kmod-nf-conntrack-bridge iperf3 \
	kmod-zx279132-xpon airoha-ponctl airoha-pond luci-app-pon \
	htop
endef
TARGET_DEVICES += zte_f7610u

define Device/zte_f7610m0
  $(call Device/FitImage)
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := F7610M0
  SOC := zx279132
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  KERNEL_IN_UBI := 1
  IMAGES := sysupgrade.bin factory-ubi.bin
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  IMAGE/factory-ubi.bin := append-ubi
  DEVICE_PACKAGES += kmod-gpio-button-hotplug $(ZX279132_USB_PACKAGES) \
	kmod-nft-bridge kmod-nf-conntrack-bridge iperf3 \
	kmod-zx279132-xpon airoha-ponctl airoha-pond luci-app-pon \
	htop
endef
TARGET_DEVICES += zte_f7610m0


# ---- G7615V1 / ZX279132, golden DTB, non-dead U-Boot 12M+UBI ----
define Device/zte_g7615
  $(call Device/FitImage)
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := ZXHN G7615
  DEVICE_DTS := zx279132-g7615
  SOC := zx279132
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  # 不死 U-Boot 铁律：kernel FIT 硬上限 12MiB，超限编译期直接拦截，防刷入无限重启。
  # V3 golden FIT 实测 7235404 bytes (57%)，留足余量。
  KERNEL_SIZE := 12288k
  # 只出 sysupgrade.bin（tar: CONTROL+kernel FIT+root），与 V3 一键刷 SYS 一致。
  # 不设 KERNEL_IN_UBI（那是 append-ubi/factory-ubi.bin 用的，本设备不用）。
  IMAGES := sysupgrade.bin
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  DEVICE_PACKAGES += kmod-gpio-button-hotplug \
	kmod-zx279132-xpon airoha-ponctl airoha-pond luci-app-pon
endef
TARGET_DEVICES += zte_g7615
