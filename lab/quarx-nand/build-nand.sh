#!/usr/bin/env bash
set -euo pipefail

source_commit=e4cc90e1253faecc5ff29d1187ae1808ea404f04
driver_commit=5a43e08c9bbbd9ad38671ed81152dc125403766d
mlo_fix_commit=15b63ba911168cc03f56ba313ef7689beb41ae53
base_revision=r38468+127-ecd9120f04
base_kernel=6.18.60~e09e0ab8f31e117b6989f858bf366c8e-r1
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tree=${1:?Specify a new OpenWrt build directory}
output=${2:?Specify an output directory}
jobs=${JOBS:-$(nproc)}
mkdir "$tree"
mkdir -p "$output"
output=$(cd "$output" && pwd)

git -C "$tree" init -q
git -C "$tree" fetch --depth=1 https://github.com/Quarx2k/OpenWRT-BE7000.git "$source_commit"
git -C "$tree" checkout --detach FETCH_HEAD
cd "$tree"
test "$(git rev-parse HEAD)" = "$source_commit"
mlo_helper=package/utils/luci-app-be7000-wifi/root/usr/libexec/be7000-wifi
git apply --check "$script_dir/patches/be7000-mlo-fixed-channel-scan.patch"
git apply "$script_dir/patches/be7000-mlo-fixed-channel-scan.patch"
printf '%s  %s\n' '4d16981abc3bfbec8cb6f331e16a9fd078465c9491651c3a79e348a3927ab81c' "$mlo_helper" | sha256sum --check
bash -n "$mlo_helper"
install -m 0644 "$script_dir/patches/9521-qcom-ppe-flow-stable-tx-queue.patch" \
    target/linux/qualcommbe/patches-6.18/9521-qcom-ppe-flow-stable-tx-queue.patch
install -m 0644 "$script_dir/patches/9522-net-ethernet-qualcomm-edma-wake-completed-tx-queue.patch" \
    target/linux/qualcommbe/patches-6.18/9522-net-ethernet-qualcomm-edma-wake-completed-tx-queue.patch
install -m 0644 "$script_dir/patches/9526-net-pcs-ipq9574-be7000-qsdk-uniphy-eee-lab.patch" \
    target/linux/qualcommbe/patches-6.18/
install -m 0644 "$script_dir/patches/9523-net-ethernet-qualcomm-edma-bql.patch" \
    target/linux/qualcommbe/patches-6.18/
install -m 0644 "$script_dir/patches/9527-net-pcs-qcom-ipq9574-preserve-qxgmii-speed.patch" \
    target/linux/qualcommbe/patches-6.18/
install -m 0644 "$script_dir/patches/997-ath12k-lab-report-link-peer-ack-ba-stats.patch" \
    package/kernel/mac80211/patches/ath12k/
cp "$script_dir/feeds.pinned" feeds.conf

# base-files uses the component after the last dash as an APK commit hash.
printf 'r38468+135-9cc157c343\n' > version

# Quarx publishes packages under the base release, with a matching kernel ABI.
package_feed=package/system/be7000-package-feed/files/92-be7000-packages
sed -i 's|/packages/\$DISTRIB_REVISION/|/packages/'"$base_revision"'/|' "$package_feed"
grep -qF "/packages/$base_revision/qualcommbe/ipq95xx/packages.adb" "$package_feed"

if [[ -n "${LLVM_BPF_ARCHIVE:-}" ]]; then
    tar --zstd -xf "$LLVM_BPF_ARCHIVE"
    test "$(cat llvm-bpf/.llvm-version)" = 22.1.3
    llvm-bpf/bin/clang --target=bpf -x c -c /dev/null -o /dev/null
fi

./scripts/feeds update -a
install -m 0644 "$script_dir/patches/902-pf-ring-bind-sockaddr-unsized.patch" \
    feeds/packages/libs/libpfring/patches/902-pf-ring-bind-sockaddr-unsized.patch
./scripts/feeds install -a
bash package/utils/luci-app-be7000-wifi/prepare-luci.sh .
cp config.be7000-nand .config
printf '\nCONFIG_CCACHE=y\n' >> .config
if [[ -n "${BE7000_CCACHE_DIR:-}" ]]; then
    printf 'CONFIG_CCACHE_DIR="%s"\n' "$BE7000_CCACHE_DIR" >> .config
fi
make defconfig
grep -qx 'CONFIG_TARGET_qualcommbe_ipq95xx_DEVICE_xiaomi_be7000-nand=y' .config
if [[ -n "${LLVM_BPF_ARCHIVE:-}" ]]; then
    grep -qx 'CONFIG_USE_LLVM_PREBUILT=y' .config
    ! grep -qx 'CONFIG_USE_LLVM_BUILD=y' .config
fi
make download -j"$jobs"
make -j"$jobs" V=s

installed_helper=$(find build_dir -path '*/root-qualcommbe/usr/libexec/be7000-wifi' -type f -print -quit)
test -n "$installed_helper"
cmp "$mlo_helper" "$installed_helper"
installed_ath12k=$(find build_dir -path '*/root-qualcommbe/lib/modules/*/ath12k.ko' -type f -print -quit)
test -n "$installed_ath12k"
grep -aqF 'tx_ack_ba' "$installed_ath12k"
sha256sum "$script_dir/patches/997-ath12k-lab-report-link-peer-ack-ba-stats.patch" | awk '{print $1}' > "$output/mlo-ack-ba-patch.sha256"

images=bin/targets/qualcommbe/ipq95xx
test -s "$images/packages/kernel-$base_kernel.apk"
sysupgrade=$(find "$images" -maxdepth 1 -name '*-xiaomi_be7000-nand-squashfs-sysupgrade.bin')
factory=$(find "$images" -maxdepth 1 -name '*-xiaomi_be7000-nand-squashfs-factory.ubi')
test -s "$sysupgrade"
test -s "$factory"
fwtool=$(find staging_dir -path '*/bin/fwtool' -type f | head -n 1)
test -x "$fwtool"
"$fwtool" -q -i "$output/sysupgrade-metadata.json" "$sysupgrade"
jq -e '.supported_devices | index("xiaomi,be7000-nand")' "$output/sysupgrade-metadata.json"
install -m 0644 "$sysupgrade" "$output/"
install -m 0644 "$factory" "$output/"
find "$images" -maxdepth 1 -name '*-xiaomi_be7000-nand-*.manifest' -exec cp '{}' "$output/" ';'
cp .config "$output/config.buildinfo"
cp version "$output/version"
printf '%s\n' "$mlo_fix_commit" > "$output/mlo-fix-commit.txt"
sha256sum "$installed_helper" | awk '{print $1}' > "$output/mlo-helper.sha256"
cp "$script_dir/feeds.pinned" "$output/feeds.pinned"
printf '%s\n' "$source_commit" > "$output/source-commit.txt"
printf '%s\n' "$driver_commit" > "$output/driver-commit.txt"
printf '%s\n' "$base_kernel" > "$output/kernel-abi.txt"
sha256sum "$script_dir/patches/9523-net-ethernet-qualcomm-edma-bql.patch" | awk '{print $1}' > "$output/bql-patch.sha256"
sha256sum "$script_dir/patches/9526-net-pcs-ipq9574-be7000-qsdk-uniphy-eee-lab.patch" | awk '{print $1}' > "$output/eee-lab-patch.sha256"
sha256sum "$script_dir/patches/9527-net-pcs-qcom-ipq9574-preserve-qxgmii-speed.patch" | cut -d " " -f 1 > "$output/qxgmii-reopen-patch.sha256"
(
    cd "$output"
    sha256sum *.bin *.ubi > SHA256SUMS
)
