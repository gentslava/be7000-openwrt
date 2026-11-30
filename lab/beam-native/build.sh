#!/usr/bin/env bash
set -euo pipefail

beam_commit=d3ad9bcd162c7e0fb45a39c1e06fecb4094ba7e9
openwrt_commit=d958caff0c9ffa215dceb0718caad7d4955d8954
revision=r20260929-d958caf
lab_version=lab-d3ad9bc-bql-18db11e
feed_base=main-d958caf
target=qualcommbe/ipq95xx
image="openwrt-qualcommbe-ipq95xx-xiaomi_be7000"
repo=$(git rev-parse --show-toplevel)
openwrt="$repo/owrt"
artifact="$repo/beam-image"

git -C "$repo" merge-base --is-ancestor "$beam_commit" HEAD
git -C "$repo" diff --exit-code "$beam_commit" HEAD -- . \
    ':(exclude).github/workflows/build-beam-image-lab.yml' \
    ':(exclude)lab/beam-native/build.sh' \
    ':(exclude)lab/beam-native/edma-bql.patch'
build_commit=$(git -C "$repo" rev-parse HEAD)
grep -Fxq "OWRT_COMMIT=$openwrt_commit" "$repo/patches/port/BASE"

mkdir -p "$openwrt"
git init -q "$openwrt"
git -C "$openwrt" fetch --depth=1 https://github.com/openwrt/openwrt.git "$openwrt_commit"
git -C "$openwrt" checkout -q --detach FETCH_HEAD
test "$(git -C "$openwrt" rev-parse HEAD)" = "$openwrt_commit"
cd "$openwrt"
git -c user.name='BE7000 lab build' -c user.email='be7000-build@localhost' am "$repo"/patches/port/*.patch
printf '%s\n' "$revision" > version

cp "$repo"/patches/*.patch target/linux/qualcommbe/patches-6.18/
install -m 0644 "$repo/lab/beam-native/edma-bql.patch" \
    target/linux/qualcommbe/patches-6.18/9590-be7000-edma-bql-lab.patch
cp "$repo"/patches/mac80211-ath12k/*.patch package/kernel/mac80211/patches/ath12k/
cp "$repo"/patches/mac80211-subsys/*.patch package/kernel/mac80211/patches/subsys/
for patch_file in "$repo"/patches/tree/*.patch; do
    patch -p1 --batch --forward --no-backup-if-mismatch < "$patch_file"
done
if find . \( -path './.git' -o -path './build_dir' -o -path './staging_dir' -o -path './dl' \) -prune -o \
    \( -name '*.rej' -o -name '*.orig' \) -print -quit | grep -q .; then
    echo 'A source patch left a reject or backup file.' >&2
    exit 1
fi
mkdir -p files
cp -a "$repo"/overlay-files/. files/
install -m 0755 "$repo/scripts/repair-extroot.sh" files/usr/sbin/be7000-extroot-repair
cp -a "$repo"/{awg-feed,awg-proto-feed,beam-apps-feed} .
cp -a "$repo/luci-theme-nimbus" package/

while read -r name pin _; do
    case "$name" in ''|\#*) continue ;; esac
    sed -i -E "s|^(src-git(-full)? $name [^ ^;]+).*$|\1^$pin|" feeds.conf.default
    grep -Eq "^src-git(-full)? $name .+\^$pin$" feeds.conf.default
done < "$repo/feeds-pins.txt"
while read -r name url pin _; do
    case "$name" in ''|\#*) continue ;; esac
    printf 'src-git %s %s^%s\n' "$name" "$url" "$pin" >> feeds.conf.default
done < "$repo/feeds-extra.conf"

if grep -E '^src-git(-full)? ' feeds.conf.default | grep -vE '\^[0-9a-f]{40}$'; then
    echo 'An OpenWrt feed lacks an exact commit pin.' >&2
    exit 1
fi
grep -q '^src-link awg ' feeds.conf.default || printf 'src-link awg %s\n' "$PWD/awg-feed" >> feeds.conf.default
grep -q '^src-link awgproto ' feeds.conf.default || printf 'src-link awgproto %s\n' "$PWD/awg-proto-feed" >> feeds.conf.default
grep -q '^src-link beamextras ' feeds.conf.default || printf 'src-link beamextras %s\n' "$PWD/beam-apps-feed" >> feeds.conf.default

./scripts/feeds update -a
byedpi_version=$(sed 's/^v//' feeds/byedpi/.last_release_tag)
sed -i "s/PKG_VERSION:=@VERSION@/PKG_VERSION:=$byedpi_version/" feeds/byedpi/byedpi/Makefile
# shellcheck disable=SC2016
sed -i 's/^\$(eval \$(call BuildPackage,\$(PKG_NAME)))$/# call BuildPackage - OpenWrt buildroot signature/' feeds/netshift/luci-app-netshift/Makefile
rm -rf feeds/netshift.tmp
./scripts/feeds update -i netshift
for feed_dir in "$repo"/patches/feeds/*/; do
    test -d "$feed_dir" || continue
    feed=$(basename "$feed_dir")
    for patch_file in "$feed_dir"*.patch; do
        test -f "$patch_file" || continue
        patch -d "feeds/$feed" -p1 --batch --forward --no-backup-if-mismatch < "$patch_file"
    done
done
node "$repo/scripts/test-luci-apply-reconnect.js" \
    feeds/luci/modules/luci-base/htdocs/luci-static/resources/ui.js
node "$repo/scripts/test-luci-apply-reauth.js" \
    feeds/luci/modules/luci-base/ucode/controller/admin/uci.uc \
    feeds/luci/modules/luci-base/root/usr/share/luci/menu.d/luci-base.json
./scripts/feeds install -a

trap 'rm -f "$openwrt/private-key.pem"' EXIT
(umask 077; openssl ecparam -name prime256v1 -genkey -noout -out private-key.pem)
openssl ec -in private-key.pem -pubout -out public-key.pem

cp "$repo/config.buildinfo" .config
cat >> .config <<EOF
CONFIG_SIGNED_PACKAGES=y
CONFIG_SIGNATURE_CHECK=y
CONFIG_DEVEL=y
CONFIG_CCACHE=y
CONFIG_IMAGEOPT=y
CONFIG_VERSIONOPT=y
CONFIG_VERSION_DIST="Beam WRT"
CONFIG_VERSION_NUMBER="$lab_version"
CONFIG_VERSION_CODE="$revision"
CONFIG_VERSION_PRODUCT="Xiaomi BE7000"
# CONFIG_VERSION_FILENAMES is not set
# CONFIG_VERSION_CODE_FILENAMES is not set
EOF
make defconfig
sh "$repo/scripts/check-feed-packages.sh" config .config
sh "$repo/scripts/test-minidlna-config.sh" "$PWD"
# Keep module selections that determine the kernel configuration.
sed -i '/^CONFIG_PACKAGE_kmod-/!s/^\(CONFIG_PACKAGE_[^=]*\)=m$/# \1 is not set/' .config
make defconfig
grep -Fxq 'CONFIG_TARGET_qualcommbe_ipq95xx_DEVICE_xiaomi_be7000=y' .config
grep -Fxq 'CONFIG_CCACHE=y' .config

jobs=$(nproc)
make -j"$jobs" download
make -j"$jobs" tools/install toolchain/install || make -j1 V=s tools/install toolchain/install
make -j"$jobs" target/linux/compile || make -j1 V=s target/linux/compile
vermagic=$(cat build_dir/target-*/linux-*/linux-*/.vermagic)
[[ "$vermagic" =~ ^[0-9a-f]{32}$ ]]
sed -i \
    -e "s|feed/targets/$target/packages/packages.adb|feed/targets/$target/$vermagic/packages/packages.adb|" \
    -e "s|feed/aarch64_cortex-a73/|feed/$feed_base/aarch64_cortex-a73/|" \
    files/etc/apk/repositories.d/customfeeds.list
cat > files/etc/be7000-release <<EOF
VERSION=$lab_version
TAG=$lab_version
DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
BUILD=${GITHUB_RUN_ID:-local}
KERNEL=$vermagic
FEED=$feed_base
EOF
make -j"$jobs" world || make -j1 V=s world

rootfs=(build_dir/target-*/root-qualcommbe)
test -d "${rootfs[0]}"
if grep -rlE 'hfdbg|HFDBG|192\.168\.11\.' "${rootfs[0]}/etc"; then
    echo 'The rootfs contains personal or diagnostic files.' >&2
    exit 1
fi
test ! -e "${rootfs[0]}/etc/be7000-debug"
test ! -e "${rootfs[0]}/etc/be7000-test"
test -L "${rootfs[0]}/etc/rc.d/S99be7000-bootconfirm"
test -x "${rootfs[0]}/usr/sbin/be7000-extroot-repair"
cmp "$repo/scripts/repair-extroot.sh" "${rootfs[0]}/usr/sbin/be7000-extroot-repair"

nimbus="${rootfs[0]}/www/luci-static"
node - "$nimbus" <<'JS'
const fs = require("node:fs");
const path = process.argv[2];
const search = fs.readFileSync(path + "/resources/menu-nimbus.js", "utf8");
const css = fs.readFileSync(path + "/nimbus/cascade.css", "utf8").replace(/\s/g, "");
const spacing = css.match(/\.control-group:has\(>\.cbi-button:nth-child\(2\)\):not\(:has\(>:not\(\.cbi-button\)\)\)\{([^}]*)\}/);
if (!/['"]KeyK['"]/.test(search) || !spacing || !/gap:8px(?:;|$)/.test(spacing[1]) ||
    !/flex-wrap:wrap(?:;|$)/.test(spacing[1])) {
    throw new Error("The packaged Nimbus is missing a search or spacing fix");
}
JS

output="bin/targets/$target"
mkdir "$artifact"
for file in "$image-squashfs-factory.ubi" "$image-squashfs-sysupgrade.bin" "$image.manifest"; do
    test -s "$output/$file"
    cp "$output/$file" "$artifact/"
done
staging_dir/host/bin/fwtool -i "$artifact/sysupgrade-metadata.json" "$artifact/$image-squashfs-sysupgrade.bin"
jq -e --arg target "$target" --arg version "$lab_version" --arg revision "$revision" '
    ((.supported_devices // []) | index("xiaomi,be7000") != null)
    and .version.target == $target
    and .version.version == $version
    and .version.revision == $revision
' "$artifact/sysupgrade-metadata.json"
sh -n "$repo/scripts/install-from-openwrt.sh"
install -m 0755 "$repo/scripts/install-from-openwrt.sh" "$artifact/install-from-openwrt.sh"
install -m 0644 "$repo/docs/instruction/3-rollback-and-problems.txt" "$artifact/3-rollback-and-problems.txt"
cp .config "$artifact/config.buildinfo"
cp feeds.conf.default "$artifact/feeds.conf.pinned"
cp files/etc/be7000-release "$artifact/be7000-release"
cp "$repo/lab/beam-native/edma-bql.patch" "$artifact/"
printf '%s\n' "$beam_commit" > "$artifact/beam-commit.txt"
printf '%s\n' "$build_commit" > "$artifact/lab-commit.txt"
printf '%s\n' "$openwrt_commit" > "$artifact/openwrt-commit.txt"
printf '%s\n' "$vermagic" > "$artifact/kernel-vermagic.txt"
(cd "$artifact" && sha256sum -- * > SHA256SUMS && sha256sum -c SHA256SUMS)
