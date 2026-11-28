#!/usr/bin/env bash
# Builds a tiny local apt repository with two versions of "labtool".
# Version 1.1 refuses to configure until /etc/labtool/ready exists, which gives
# the patch run a reproducible failed upgrade to recover from.
set -euo pipefail

repo=/srv/labrepo
work=$(mktemp -d)
mkdir -p "$repo"

build() {
    local ver=$1
    local dir="$work/labtool_$ver"

    mkdir -p "$dir/DEBIAN" "$dir/usr/bin"
    cat > "$dir/DEBIAN/control" <<EOF
Package: labtool
Version: $ver
Section: misc
Priority: optional
Architecture: all
Maintainer: Lab Admin <root@localhost>
Description: Demo package for rehearsing a failed upgrade
 Version 1.1 refuses to configure until /etc/labtool/ready exists.
EOF
    printf '#!/bin/sh\necho "labtool %s"\n' "$ver" > "$dir/usr/bin/labtool"
    chmod 755 "$dir/usr/bin/labtool"

    if [ "$ver" = 1.1 ]; then
        cat > "$dir/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ] && [ ! -f /etc/labtool/ready ]; then
    echo "labtool: pre-flight marker /etc/labtool/ready is missing, refusing to configure" >&2
    exit 1
fi
exit 0
EOF
        chmod 755 "$dir/DEBIAN/postinst"
    fi

    dpkg-deb --root-owner-group --build "$dir" "$repo/labtool_${ver}_all.deb" >/dev/null
}

build 1.0
build 1.1

cd "$repo"
for deb in *.deb; do
    dpkg-deb -f "$deb"
    echo "Filename: ./$deb"
    echo "Size: $(stat -c %s "$deb")"
    echo "SHA256: $(sha256sum "$deb" | cut -d' ' -f1)"
    echo
done > Packages
gzip -9kf Packages

echo "deb [trusted=yes] file:$repo ./" > /etc/apt/sources.list.d/labrepo.list
rm -rf "$work"
