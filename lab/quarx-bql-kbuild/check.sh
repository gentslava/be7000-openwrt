#!/usr/bin/env bash
# Focused ARM64 Kbuild for Quarx EDMA Byte Queue Limits.
set -euo pipefail
export LC_ALL=C

repo=$(realpath "${1:?Supply the existing Quarx git checkout}")
patch=$(realpath "${2:?Supply exact BQL patch}")
base=e4cc90e1253faecc5ff29d1187ae1808ea404f04
cpu=arm64
cross=${CROSS_COMPILE:-aarch64-linux-gnu-}
version=6.18.60
sha=3c2f44ef6acc021a7ad444d9a2e6ec1ef488ff09368793d0004a6080f69d621e
patch_sha=4391534a2cf2cd963afc72e923e31d4b758de993ff3c29aa10efea851c80f7fc
ppe=drivers/net/ethernet/qualcomm/ppe

if test "$(uname -s)" != Linux; then
    echo "A Linux Kbuild host is required" >&2
    exit 2
fi
printf "%s  %s\n" "$patch_sha" "$patch" | sha256sum --check --status
for executable in "$cross"gcc "$cross"ld make gzip xz tar patch perl flex bison bc readelf; do
    command -v "$executable" >/dev/null
done

work=$(mktemp -d /tmp/quarx-bql-kbuild.XXXXXXXX)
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
"$linux/scripts/config" --file "$linux/.config" --enable BQL --enable DYNAMIC_QUEUE_LIMITS
series_dir=$(dirname "$patch")
mkdir -p "$work/out"
{
    make "${make_args[@]}" olddefconfig
    grep -x CONFIG_BQL=y "$linux/.config"
    make "${make_args[@]}" -j"$(nproc)" prepare

    # Compile the exact patch both on the upstream base and with the two TX
    # fixes in the NAND test image. The generated kernel headers are shared.
    for phase in upstream combined; do
        if test "$phase" = combined; then
            patch -R -f --fuzz=0 -p1 -d "$linux" <"$patch"
            for extra in "$series_dir"/952[12]*.patch; do
                patch -f --fuzz=0 -p1 -d "$linux" <"$extra"
            done
        fi
        patch -f --fuzz=0 -p1 -d "$linux" <"$patch"
        make "${make_args[@]}" -j"$(nproc)" \
            "$ppe/edma.o" "$ppe/edma_cfg_tx.o" "$ppe/edma_port.o" "$ppe/edma_tx.o"
        for object in edma edma_cfg_tx edma_port edma_tx; do
            readelf -h "$linux/$ppe/$object.o" | grep AArch64
            cp "$linux/$ppe/$object.o" "$work/out/$phase-$object.o"
        done
        readelf -Ws "$linux/$ppe/edma_tx.o" | grep -E '[[:space:]]dql_completed$'
    done
} 2>&1 | tee "$work/out/kbuild.log"
