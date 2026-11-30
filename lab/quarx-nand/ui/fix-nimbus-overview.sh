#!/bin/sh
set -eu

entry=/www/cgi-bin/luci
backup_dir=/etc/be7000-ui
backup="$backup_dir/luci.cgi.original"
stamp='// BE7000 Nimbus overview redirect'
import_line="import request from 'luci.http';"
action=${1:-install}

case "$action" in
    install)
        if grep -Fxq "$stamp" "$entry"; then exit 0; fi
        test "$(grep -Fxc "$import_line" "$entry")" = 1
        ;;
    restore)
        if ! grep -Fxq "$stamp" "$entry"; then exit 0; fi
        test -s "$backup"
        ;;
    *) printf '%s\n' 'Usage: fix-nimbus-overview.sh [install|restore]' >&2; exit 2 ;;
esac

umask 077
work=$(mktemp -d /tmp/be7000-nimbus-overview.XXXXXX)
replacement=
cleanup() {
    if [ -n "$replacement" ]; then rm -f "$replacement"; fi
    rm -rf "$work"
}
trap cleanup EXIT
replacement=$(mktemp /www/cgi-bin/.luci-nimbus.XXXXXX)

if [ "$action" = install ]; then
    cat > "$work/redirect.uc" <<'UC'

// BE7000 Nimbus overview redirect
import { cursor as config_cursor } from 'uci';

const method = getenv('REQUEST_METHOD');
const uri = getenv('REQUEST_URI');
if ((method == 'GET' || method == 'HEAD') &&
    (uri == '/cgi-bin/luci' || uri == '/cgi-bin/luci/') &&
    config_cursor().get('luci', 'main', 'mediaurlbase') == '/luci-static/nimbus') {
	stdout.write('Status: 302 Found\r\nLocation: /cgi-bin/luci/admin/status/overview\r\nCache-Control: no-store\r\n\r\n');
	exit(0);
}
UC
    awk -v anchor="$import_line" -v insert="$work/redirect.uc" '
        { print }
        $0 == anchor {
            while ((getline line < insert) > 0) print line
            close(insert)
        }
    ' "$entry" > "$replacement"
else
    cat "$backup" > "$replacement"
fi

ucode -c -o "$work/check.ucb" "$replacement"
if [ "$action" = install ]; then
    mkdir -p "$backup_dir"
    cp "$entry" "$backup"
    chmod 600 "$backup"
fi
chmod 755 "$replacement"
mv "$replacement" "$entry"
