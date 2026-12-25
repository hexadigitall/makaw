#!/usr/bin/env bash
# A disposable PulseAudio daemon, not the login server or a physical audio device.
set -euo pipefail
umask 077
export LC_ALL=C
if [[ $# -ne 3 || ! -f "$1" || ! -x "$2/usr/bin/pulseaudio" || -e "$3" || -L "$3" || $EUID -eq 0 ]]; then
    echo 'Usage: bash Test-AudioLoss.sh BUILT_DEB PRIVATE_PULSE_TOOL_PREFIX FRESH_EVIDENCE_DIRECTORY (non-root)' >&2
    exit 2
fi
artifact=$(realpath -- "$1")
prefix=$(realpath -- "$2")
mkdir -- "$3"
evidence=$(realpath -- "$3")
script=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
run=$(mktemp -d -t makaw-audio-loss.XXXXXXXX)
profile="$run/profile"
lib=/usr/lib/makaw-linux-browser-qa
mkdir -- "$profile"
fixture_pid=
collect() {
    local code=$?
    trap - EXIT
    if [[ -n "$fixture_pid" ]]; then
        kill "$fixture_pid" 2>/dev/null || true
        wait "$fixture_pid" 2>/dev/null || true
    fi
    shopt -s nullglob
    for trace in "$profile"/app-*.jsonl; do cp -- "$trace" "$evidence/" || code=1; done
    printf '%s\n' "$code" > "$evidence/harness-exit.txt"
    printf 'Audio server loss: retained profile %s (exit %s)\n' "$profile" "$code"
    exit "$code"
}
trap collect EXIT
{
    . /etc/os-release
    printf '%s · %s\n' "$PRETTY_NAME" "$(uname -smr)"
    printf 'DISPLAY=%s WAYLAND_DISPLAY=%s XDG_SESSION_TYPE=%s GDK_BACKEND=%s UID=%s\n' \
        "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" "${XDG_SESSION_TYPE:-}" "${GDK_BACKEND:-}" "$EUID"
    dpkg-query -W makaw-linux-browser-qa gir1.2-gtk-4.0 gir1.2-webkit-6.0 libpulse0 gstreamer1.0-plugins-good
    gst-inspect-1.0 --version
    sha256sum -- "$artifact"
} > "$evidence/environment.txt"
[[ "$(dpkg-deb -f "$artifact" Package)" == makaw-linux-browser-qa ]]
[[ "$(dpkg-deb -f "$artifact" Version)" == "$(dpkg-query -W -f='${Version}' makaw-linux-browser-qa)" ]]
dpkg-deb -x "$artifact" "$run/payload"
check_sources() {
    local staged path
    for staged in "$run/payload$lib"/*.py "$run/payload$lib/media-fixtures"/* "$run/payload/usr/bin/makaw-linux-browser-qa"; do
        path=${staged#"$run/payload"}
        cmp -- "$staged" "$path"
        sha256sum -- "$path"
    done
}
check_sources > "$evidence/installed-before.txt"
/usr/bin/makaw-linux-browser-qa serve "$profile" > "$evidence/fixture.log" 2>&1 &
fixture_pid=$!
for _ in {1..40}; do
    [[ ! -f "$profile/fixture.json" ]] || break
    kill -0 "$fixture_pid" || break
    sleep 0.2
done
test -f "$profile/fixture.json"
app_status=0
GST_DEBUG=2 GST_DEBUG_NO_COLOR=1 timeout --kill-after=5s 45s dbus-run-session -- /usr/bin/python3 -B -I \
    "$script/probe-audio-loss.py" "$prefix" "$profile" "$evidence" > "$evidence/app.log" 2>&1 || app_status=$?
check_sources > "$evidence/installed-after.txt"
cmp -- "$evidence/installed-before.txt" "$evidence/installed-after.txt"
exit "$app_status"
