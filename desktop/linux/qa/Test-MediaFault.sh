#!/usr/bin/env bash
# Run as an ordinary user in a disposable graphical session with working PulseAudio output.
set -euo pipefail
umask 077
export LC_ALL=C
if [[ $# -ne 3 || ! -f "$1" || ! "$2" =~ ^(denied-read|missing-vp8)$ || -e "$3" || -L "$3" || $EUID -eq 0 ]]; then
    echo 'Usage: bash Test-MediaFault.sh BUILT_DEB {denied-read|missing-vp8} FRESH_EVIDENCE_DIRECTORY (non-root)' >&2
    exit 2
fi
artifact=$(realpath -- "$1")
fault=$2
mkdir -- "$3"
evidence=$(realpath -- "$3")
script=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
run=$(mktemp -d -t makaw-linux-media-fault.XXXXXXXX)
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
    for file in "$root"/app-*.jsonl; do cp -- "$file" "$evidence/" || status=1; done
    printf '%s\n' "$status" > "$evidence/harness-exit.txt"
    printf '%s: local QA profile retained at %s (exit %s)\n' "$fault" "$run" "$status"
    exit "$status"
}
trap collect EXIT
{
    . /etc/os-release
    printf '%s · %s\n' "$PRETTY_NAME" "$(uname -smr)"
    printf 'DISPLAY=%s WAYLAND_DISPLAY=%s XDG_SESSION_TYPE=%s GDK_BACKEND=%s PULSE_SERVER=%s\n' \
        "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" "${XDG_SESSION_TYPE:-}" "${GDK_BACKEND:-}" "${PULSE_SERVER:-}"
    dpkg-query -W makaw-linux-browser-qa gir1.2-gtk-4.0 gir1.2-webkit-6.0 \
        gir1.2-gstreamer-1.0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    sha256sum "$artifact"
} > "$evidence/environment.txt"
[[ "$(dpkg-deb -f "$artifact" Package)" == makaw-linux-browser-qa ]]
[[ "$(dpkg-deb -f "$artifact" Version)" == "$(dpkg-query -W -f='${Version}' makaw-linux-browser-qa)" ]]
dpkg-deb -x "$artifact" "$run/payload"
check_sources() {
    local file name
    for file in "$run/payload$lib"/*.py "$run/payload/usr/bin/makaw-linux-browser-qa" "$run/payload$media"/*; do
        name=${file#"$run/payload"}
        if [[ "$fault" == denied-read && "$name" == "$media/marker.webm" ]]; then
            # This user must not read the byte-identical overlay; the namespace owner checks it.
            stat -c 'Denied fixture mode=%a uid=%u gid=%g path=%n' -- "$name"
        else
            cmp -- "$file" "$name"
            sha256sum -- "$name"
        fi
    done
}
check_sources > "$evidence/installed-before.txt"
unset GST_PLUGIN_PATH GST_PLUGIN_PATH_1_0 GST_PLUGIN_SYSTEM_PATH GST_PLUGIN_SYSTEM_PATH_1_0 \
    GST_PLUGIN_SCANNER GST_PLUGIN_SCANNER_1_0 GST_PLUGIN_LOADING_WHITELIST GST_REGISTRY_UPDATE GST_REGISTRY_FORK
export GST_REGISTRY="$run/registry.bin" GST_REGISTRY_1_0="$run/registry.bin"
if [[ "$fault" == missing-vp8 ]]; then
    vpx=$(dpkg-query -L gstreamer1.0-plugins-good | grep -E '/gstreamer-1\.0/libgstvpx\.so$')
    [[ -f "$vpx" ]]
    mkdir -- "$run/plugins"
    for plugin in "${vpx%/*}"/*.so; do
        [[ "$plugin" == "$vpx" ]] || ln -s -- "$plugin" "$run/plugins/"
    done
    export GST_PLUGIN_SYSTEM_PATH="$run/plugins" GST_PLUGIN_SYSTEM_PATH_1_0="$run/plugins"
    printf 'Excluded only %s from %s\n' "$vpx" "${vpx%/*}" > "$evidence/plugin-overlay.txt"
fi
/usr/bin/makaw-linux-browser-qa serve "$root" > "$evidence/fixture.log" 2>&1 &
fixture_pid=$!
for _ in {1..40}; do
    [[ ! -f "$root/fixture.json" ]] || break
    kill -0 "$fixture_pid" || break
    sleep 0.2
done
test -f "$root/fixture.json"
app_status=0
GST_DEBUG=2 GST_DEBUG_NO_COLOR=1 timeout --kill-after=5s 35s /usr/bin/python3 -B -I \
    "$script/probe-media-fault.py" "$fault" "$root" "$evidence" > "$evidence/app.log" 2>&1 || app_status=$?
check_sources > "$evidence/installed-after.txt"
cmp -- "$evidence/installed-before.txt" "$evidence/installed-after.txt"
exit "$app_status"
