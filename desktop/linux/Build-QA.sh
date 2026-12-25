#!/usr/bin/env bash
set -euo pipefail
umask 077
export LC_ALL=C
src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
if [[ "$#" -ne 1 || ! -d "$1" ]]; then
    echo 'Usage: bash Build-QA.sh EXISTING_OUTPUT_DIRECTORY' >&2
    exit 2
fi
out=$(cd -- "$1" && pwd -P)
version=$(sed -n 's/^Version: //p' "$src/packaging/control")
package="$out/makaw-linux-browser-qa_${version}_all.deb"
if [[ -e "$package" || -L "$package" ]]; then
    echo "Will not replace an existing artifact: $package" >&2
    exit 2
fi
(cd -- "$src/qa/fixtures" && sha256sum -c SHA256SUMS)
stage=$(mktemp -d -t makaw-linux-browser-qa.XXXXXXXX)
cleanup() { rm -rf -- "$stage"; }
trap cleanup EXIT
chmod 0755 "$stage"
install -d -m 0755 "$stage/DEBIAN" "$stage/usr/bin" "$stage/usr/lib/makaw-linux-browser-qa"
install -m 0644 "$src/packaging/control" "$stage/DEBIAN/control"
install -m 0755 "$src/packaging/makaw-linux-browser-qa" "$stage/usr/bin/makaw-linux-browser-qa"
lib="$stage/usr/lib/makaw-linux-browser-qa"
install -m 0644 "$src"/app/{fixture,main,probe,shell,media_pane,media_probe,mpris,playback}.py "$lib"
install -d -m 0755 "$lib/media-fixtures"
install -m 0444 "$src"/qa/fixtures/{tone.flac,marker.webm,corrupt.webm,SHA256SUMS} "$lib/media-fixtures"
dpkg-deb --root-owner-group --build "$stage" "$package"
(cd -- "$out" && sha256sum "$(basename -- "$package")")
