#!/bin/sh
set -eu

theme=/usr/share/ucode/luci/template/themes/nimbus
footer="$theme/footer.ut"
original="$theme/footer-be7000-original.ut"
script=/www/luci-static/resources/be7000-nimbus-keyk.js
stamp='<!-- BE7000 Nimbus search shortcut -->'
action=${1:-install}

case "$action" in
    install)
        if grep -Fxq "$stamp" "$footer"; then
            test -s "$original" && test -s "$script"
            exit $?
        fi
        test -s "$footer"
        ;;
    restore)
        if ! grep -Fxq "$stamp" "$footer"; then exit 0; fi
        test -s "$original"
        ;;
    *) printf '%s\n' 'Usage: fix-nimbus-search-key.sh [install|restore]' >&2; exit 2 ;;
esac

umask 077
work=$(mktemp -d /tmp/be7000-nimbus-keyk.XXXXXX)
replacement=
cleanup() {
    if [ -n "$replacement" ]; then rm -f "$replacement"; fi
    rm -rf "$work"
}
trap cleanup EXIT
replacement=$(mktemp "$theme/.footer-keyk.XXXXXX")

if [ "$action" = install ]; then
    cat > "$work/shortcut.js" <<'JS'
'use strict';

window.addEventListener('keydown', (event) => {
    if (!(event.ctrlKey || event.metaKey) || event.altKey || event.shiftKey || event.isComposing)
        return;

    if (event.code !== 'KeyK' || event.key.toLowerCase() === 'k')
        return;

    const search = document.getElementById('nb-search-open');
    if (!search || search.disabled)
        return;

    event.preventDefault();
    event.stopImmediatePropagation();
    if (!event.repeat)
        search.click();
}, { capture: true });
JS
    cat > "$replacement" <<'UC'
<!-- BE7000 Nimbus search shortcut -->
<script defer src="{{ resource }}/be7000-nimbus-keyk.js?v=1"></script>
{% include('themes/nimbus/footer-be7000-original'); %}
UC
    ucode -T -c -o "$work/check.ucb" "$replacement"
    cp "$footer" "$original"
    cp "$work/shortcut.js" "$script"
    chmod 644 "$original" "$script"
else
    cat "$original" > "$replacement"
fi

chmod 644 "$replacement"
mv "$replacement" "$footer"
if [ "$action" = restore ]; then
    rm -f "$original" "$script"
fi
