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
	sed -i "\$ s|^\"\$|$(sha512sum "$n")\n\"|" APKBUILD
	rel=$(sed -n 's/^pkgrel=//p' APKBUILD)
	sed -i "s/^pkgrel=.*/pkgrel=$((rel + 1))/" APKBUILD
done
