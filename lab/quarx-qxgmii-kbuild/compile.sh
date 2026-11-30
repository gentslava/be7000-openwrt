#!/usr/bin/env bash
# Focused Linux ARM64 Kbuild for the Quarx QXGMII reopen fix.
set -euo pipefail
export LC_ALL=C

repo=$(realpath "${1:?Supply the existing Quarx git checkout}")
patch=$(realpath "${2:?Supply the LAN3 patch}")
base=e4cc90e1253faecc5ff29d1187ae1808ea404f04
cpu=arm64
cross=${CROSS_COMPILE:-aarch64-linux-gnu-}
version=6.18.60
sha=3c2f44ef6acc021a7ad444d9a2e6ec1ef488ff09368793d0004a6080f69d621e
patch_sha=0726eaba2107baa463a1c92c17f5aec59163b34f18b908a6353de455fcb748e1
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

lab_patch=$(realpath "${5:?Supply the combined stack patch}")
work=$(mktemp -d /tmp/quarx-pr12-kbuild.XXXXXXXX)
printf '%s\n' "$work"
archive=$work/linux.tar.xz
curl -fSsL --retry 3 "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$version.tar.xz" -o "$archive"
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


base_eee=$(realpath "${3:?Supply the installed EEE patch}")
seed=$(realpath "${4:?Supply the kernel configuration seed}")
printf "%s  %s\n" d16c41f3ae02a8c839e8c63c84dc36a8694d4b5d201a647db4086762e5b365ac "$base_eee" | sha256sum --check --status
cp "$seed" "$linux/.config"
"$linux/scripts/config" --file "$linux/.config" \
    --enable MODULES --enable MODULE_UNLOAD --module PCS_QCOM_IPQ9574 \
    --disable MODVERSIONS --disable MODULE_SIG --disable PREEMPT --disable PREEMPT_VOLUNTARY \
    --enable PREEMPT_NONE --disable PREEMPT_DYNAMIC --disable DEBUG_INFO_BTF \
    --set-str LOCALVERSION "" --disable LOCALVERSION_AUTO
make_args=(-C "$linux" ARCH="$cpu" CROSS_COMPILE="$cross")
{
    make "${make_args[@]}" olddefconfig
    grep -x CONFIG_PCS_QCOM_IPQ9574=m "$linux/.config"
    make "${make_args[@]}" -j"$(nproc)" modules_prepare
    cp "$linux/$source_file" "$work/baseline.c"
    patch -f -F0 --dry-run -p1 -d "$linux" <"$patch"
    patch -f -F0 -p1 -d "$linux" <"$patch"
    make "${make_args[@]}" "$object"
    readelf -h "$linux/$object" | grep AArch64
    cp "$linux/$object" "$work/pr-pcs.o"
    cp "$work/baseline.c" "$linux/$source_file"
    patch -f -F0 -p1 -d "$linux" <"$base_eee"
    patch -f -F0 -p1 -d "$linux" <"$lab_patch"
    make "${make_args[@]}" KBUILD_MODPOST_WARN=1 "${object%.o}.ko"
    cp "$linux/${object%.o}.ko" "$work/"
    modinfo -F vermagic "$work/pcs-qcom-ipq9574.ko"
    readelf -h "$work/pcs-qcom-ipq9574.ko" | grep AArch64
    readelf -SW "$work/pcs-qcom-ipq9574.ko" | grep .gnu.linkonce.this_module
} 2>&1 | tee "$work/kbuild.log"
