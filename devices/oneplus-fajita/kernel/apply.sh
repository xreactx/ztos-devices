#!/bin/sh
# Add this folder's patches to pmaports' sdm845 kernel package, so pmbootstrap
# builds it instead of fetching the binary one. usage: apply.sh <pmaports>
set -e
here=$(cd "$(dirname "$0")" && pwd)
pkg=$1/device/community/linux-postmarketos-qcom-sdm845
cd "$pkg"
for p in "$here"/*.patch; do
	n=$(basename "$p")
	grep -q "$n" APKBUILD && { echo "$n: already there"; continue; }
	cp "$p" .
	sed -i "s|^\tenable-dynamic-ftrace.patch\$|&\n\t$n|" APKBUILD
	# (in the place of its name in the list above: abuild goes by the order)
	sed -i "s|^[0-9a-f]*  enable-dynamic-ftrace.patch\$|&\n$(sha512sum "$n")|" APKBUILD
	rel=$(sed -n 's/^pkgrel=//p' APKBUILD)
	sed -i "s/^pkgrel=.*/pkgrel=$((rel + 1))/" APKBUILD
done
# the Bluetooth call audio driver is new: switch it on
c=config-postmarketos-qcom-sdm845.aarch64
if ! grep -q WCN3990_BT $c; then
	sed -i 's/^CONFIG_SND_SOC_WCD934X=m$/&\nCONFIG_SND_SOC_WCN3990_BT=m/' $c
fi
# Landlock: CONFIG_LSM lists it, but it was not built. pacman 7's download
# sandbox needs it, and without it every download (installs, updates) fails.
if grep -q '^# CONFIG_SECURITY_LANDLOCK is not set$' $c; then
	sed -i 's/^# CONFIG_SECURITY_LANDLOCK is not set$/CONFIG_SECURITY_LANDLOCK=y/' $c
fi
# The PMIC's RTC (rtc-pm8xxx) counts from an offset only the firmware knows:
# it reads 1970, and Linux cannot set it. Loaded as a module, it set the
# system clock back to 1970 after systemd had restored the saved time, so
# timers took their own stamps for "in the future" and ran again each boot.
if grep -q '^CONFIG_RTC_HCTOSYS=y$' $c; then
	sed -i '/^CONFIG_RTC_HCTOSYS_DEVICE=/d; s/^CONFIG_RTC_HCTOSYS=y$/# CONFIG_RTC_HCTOSYS is not set/' $c
fi
# binderfs: Waydroid makes its binder devices there (ztconflo's contract
# hides Waydroid without it). The binder driver itself is already built in.
if grep -q '^# CONFIG_ANDROID_BINDERFS is not set$' $c; then
	sed -i 's/^# CONFIG_ANDROID_BINDERFS is not set$/CONFIG_ANDROID_BINDERFS=y/' $c
fi
sed -i "s|^[0-9a-f]*  $c\$|$(sha512sum $c)|" APKBUILD
