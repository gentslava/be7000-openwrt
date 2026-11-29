#!/usr/bin/env bash
set -euo pipefail

source_commit=e4cc90e1253faecc5ff29d1187ae1808ea404f04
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
install -m 0644 "$script_dir/patches/9521-qcom-ppe-flow-stable-tx-queue.patch" \
    target/linux/qualcommbe/patches-6.18/9521-qcom-ppe-flow-stable-tx-queue.patch
cp "$script_dir/feeds.pinned" feeds.conf
printf '%s\n' 'r38468+127-ecd9120f04-flow-affinity' > version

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
make defconfig
grep -qx 'CONFIG_TARGET_qualcommbe_ipq95xx_DEVICE_xiaomi_be7000-nand=y' .config
if [[ -n "${LLVM_BPF_ARCHIVE:-}" ]]; then
    grep -qx 'CONFIG_USE_LLVM_PREBUILT=y' .config
    ! grep -qx 'CONFIG_USE_LLVM_BUILD=y' .config
fi
make download -j"$jobs"
make -j"$jobs" V=s

images=bin/targets/qualcommbe/ipq95xx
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
cp "$script_dir/feeds.pinned" "$output/feeds.pinned"
printf '%s\n' "$source_commit" > "$output/source-commit.txt"
(
    cd "$output"
    sha256sum *.bin *.ubi > SHA256SUMS
)
