#!/usr/bin/env bash
# Run as an ordinary user with an isolated graphical session and a Pulse-compatible server.
set -euo pipefail
umask 077
export LC_ALL=C
if [[ $# -ne 2 || ! -f "$1" || -e "$2" || -L "$2" || ! -d "$(dirname -- "$2")" || $EUID -eq 0 ]]; then
    echo 'Usage: bash Test-Media.sh BUILT_DEB FRESH_EVIDENCE_DIRECTORY (non-root)' >&2
    exit 2
fi
artifact=$(realpath -- "$1")
mkdir -- "$2"
evidence=$(realpath -- "$2")
script=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
run=$(mktemp -d -t makaw-linux-media-qa.XXXXXXXX)
root="$run/profile"
lib=/usr/lib/makaw-linux-browser-qa
media="$lib/media-fixtures"
mkdir -- "$root"
fixture_pid=
collect() {
    local status=$?
    trap - EXIT
    if [[ -n "$fixture_pid" ]]; then
        kill "$fixture_pid" 2>/dev/null || true
        wait "$fixture_pid" 2>/dev/null || true
    fi
    shopt -s nullglob
    for file in "$root"/app-*.jsonl; do
        cp -- "$file" "$evidence/" || status=1
    done
    printf '%s\n' "$status" > "$evidence/harness-exit.txt"
    printf 'Local QA profile retained at %s (exit %s)\n' "$run" "$status"
    exit "$status"
}
trap collect EXIT
{
    . /etc/os-release
    printf '%s · %s\n' "$PRETTY_NAME" "$(uname -smr)"
    printf 'DISPLAY=%s WAYLAND_DISPLAY=%s XDG_SESSION_TYPE=%s GDK_BACKEND=%s PULSE_SERVER=%s\n' \
        "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" "${XDG_SESSION_TYPE:-}" "${GDK_BACKEND:-}" "${PULSE_SERVER:-}"
    dpkg-query -W makaw-linux-browser-qa gir1.2-gtk-4.0 gir1.2-webkit-6.0 \
        gir1.2-gstreamer-1.0 gir1.2-gst-plugins-base-1.0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gst-inspect-1.0 --version
    sha256sum "$artifact"
} > "$evidence/environment.txt"
[[ "$(dpkg-deb -f "$artifact" Package)" == makaw-linux-browser-qa ]]
[[ "$(dpkg-deb -f "$artifact" Version)" == "$(dpkg-query -W -f='${Version}' makaw-linux-browser-qa)" ]]
dpkg-deb -x "$artifact" "$run/payload"
for f in "$run/payload$lib"/*.py "$run/payload$media"/* "$run/payload/usr/bin/makaw-linux-browser-qa"; do
    cmp -- "$f" "${f#"$run/payload"}"
done
printf 'Installed files match the artifact.\n' >> "$evidence/environment.txt"
for factory in playbin appsink pulsesink flacdec vp8dec matroskademux; do
    {
        printf '\n%s\n' "$factory"
        details=$(gst-inspect-1.0 "$factory")
        grep -E '^(  Filename|  Version|  Source module|  Origin URL) ' <<< "$details"
        dpkg-query -S "$(awk '/^  Filename / {print $2; exit}' <<< "$details")"
    } >> "$evidence/plugin-owners.txt"
done
(cd -- "$media" && sha256sum -c SHA256SUMS && sha256sum tone.flac marker.webm corrupt.webm) > "$evidence/source-before.txt"
/usr/bin/makaw-linux-browser-qa serve "$root" > "$evidence/fixture.log" 2>&1 &
fixture_pid=$!
for _ in {1..40}; do
    [[ ! -f "$root/fixture.json" ]] || break
    kill -0 "$fixture_pid" || break
    sleep 0.2
done
test -f "$root/fixture.json"
app_status=0
timeout --kill-after=5s 35s /usr/bin/makaw-linux-browser-qa open "$root" --probe media > "$evidence/app.log" 2>&1 || app_status=$?
(cd -- "$media" && sha256sum -c SHA256SUMS && sha256sum tone.flac marker.webm corrupt.webm) > "$evidence/source-after.txt"
cmp -- "$evidence/source-before.txt" "$evidence/source-after.txt"
for f in "$run/payload$media"/*; do cmp -- "$f" "${f#"$run/payload"}"; done
(( app_status == 0 )) || exit "$app_status"
/usr/bin/python3 -B "$script/verify-media.py" "$root" "$media" > "$evidence/proof-summary.json"
