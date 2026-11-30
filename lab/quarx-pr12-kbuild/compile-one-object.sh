#!/usr/bin/env bash
# Focused Linux ARM64 Kbuild for the exact Quarx PR #12 PCS driver.
set -euo pipefail
export LC_ALL=C

repo=$(realpath "${1:?Supply the existing Quarx git checkout}")
patch=$(realpath "${2:?Supply exact pr12.patch}")
base=e4cc90e1253faecc5ff29d1187ae1808ea404f04
cpu=arm64
cross=${CROSS_COMPILE:-aarch64-linux-gnu-}
version=6.18.60
sha=3c2f44ef6acc021a7ad444d9a2e6ec1ef488ff09368793d0004a6080f69d621e
patch_sha=10714755ed35524c00aa131c85d644699f264b83ab3d46217561417be2088867
source_sha=b756a6e2555084c688bdb9fd6b74f8a0fad7758bafae098d77ec1af93ab4523a
source_file=drivers/net/pcs/pcs-qcom-ipq9574.c
object=${source_file%.c}.o

if test "$(uname -s)" != Linux; then
    echo "A Linux Kbuild host is required" >&2
    exit 2
fi
printf "%s  %s\n" "$patch_sha" "$patch" | sha256sum --check --status
for executable in "$cross"gcc "$cross"ld make gzip xz tar patch perl flex bison bc readelf; do
    command -v "$executable" >/dev/null
done

work=$(mktemp -d /tmp/quarx-pr12-kbuild.XXXXXXXX)
printf '%s\n' "$work"
archive=$work/linux.tar.xz
if [ "$#" -ge 3 ]; then
    archive=$(realpath "$3")
else
    curl -fSsL --retry 3 "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$version.tar.xz" -o "$archive"
fi
printf '%s  %s\n' "$sha" "$archive" | sha256sum --check --status
tar -xJf "$archive" -C "$work"
linux=$work/linux-$version
openwrt=$work/openwrt
mkdir "$openwrt"

git -C "$repo" archive "$base" scripts/patch-kernel.sh scripts/kconfig.pl \
    target/linux/generic target/linux/qualcommbe | tar -xf - -C "$openwrt"
generic=$openwrt/target/linux/generic
target=$openwrt/target/linux/qualcommbe
for overlay in "$generic/files" "$generic/files-6.18" "$target/files" "$target/files-6.18"; do
    if test -d "$overlay"; then
        cp -a "$overlay/." "$linux/"
    fi
done
for series in "$generic/backport-6.18" "$generic/pending-6.18" "$generic/hack-6.18" "$target/patches-6.18"; do
    sh "$openwrt/scripts/patch-kernel.sh" "$linux" "$series" '*.patch'
done >"$work/patches.log" 2>&1

perl "$openwrt/scripts/kconfig.pl" '+' '+' \
    "$generic/config-6.18" "$target/config-6.18" "$target/ipq95xx/config-default" >"$linux/.config"
"$linux/scripts/config" --file "$linux/.config" \
    --enable ARCH_QCOM --enable MODULES --enable OF --enable COMMON_CLK \
    --enable REGMAP --enable REGMAP_MMIO --module PHYLINK --module PCS_QCOM_IPQ9574 \
    --disable DEBUG_INFO --enable DEBUG_INFO_NONE --disable DEBUG_INFO_BTF \
    --disable MODVERSIONS --disable MODULE_SIG --set-str LOCALVERSION '' --disable LOCALVERSION_AUTO
make_args=(-C "$linux" ARCH="$cpu" CROSS_COMPILE="$cross")
{
    make "${make_args[@]}" olddefconfig
    grep -x CONFIG_PCS_QCOM_IPQ9574=m "$linux/.config"
    make "${make_args[@]}" -j"$(nproc)" prepare
    make "${make_args[@]}" V=1 "$object"
    readelf -h "$linux/$object" | grep AArch64
    cp "$linux/$object" "$work/baseline.o"

    patch -f --dry-run -p1 -d "$linux" <"$patch"
    patch -f -p1 -d "$linux" <"$patch"
    printf "%s  %s\n" "$source_sha" "$linux/$source_file" | sha256sum --check --status
    make "${make_args[@]}" V=1 "$object"
    readelf -h "$linux/$object" | grep AArch64
    cp "$linux/$object" "$work/pr12.o"
    if cmp -s "$work/baseline.o" "$work/pr12.o"; then
        echo "Unexpected identical baseline and PR objects"
        exit 1
    fi
    sha256sum "$work/baseline.o" "$work/pr12.o"
} 2>&1 | tee "$work/kbuild.log"
