#!/usr/bin/env bash
# Run as an ordinary user in an isolated Linux graphical session.
set -euo pipefail
umask 077
export LC_ALL=C
if [[ $# -ne 2 || ! -f "$1" || -e "$2" || ! -d "$(dirname -- "$2")" || $EUID -eq 0 ]]; then
    echo 'Usage: bash Test-Browser.sh BUILT_DEB FRESH_EVIDENCE_DIRECTORY (non-root)' >&2
    exit 2
fi
artifact=$(realpath -- "$1")
mkdir -- "$2"
evidence=$(realpath -- "$2")
script=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
run=$(mktemp -d -t makaw-linux-browser-qa.XXXXXXXX)
root="$run/profile"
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
    for file in "$root"/app-*.jsonl "$root"/fixture.json "$root"/downloads/verified-fixture.bin; do
        [[ ! -f "$file" ]] || cp -- "$file" "$evidence/"
    done
    printf '%s\n' "$status" > "$evidence/harness-exit.txt"
    printf 'Local QA profile retained at %s (exit %s)\n' "$run" "$status"
    exit "$status"
}
trap collect EXIT
{
    . /etc/os-release
    printf '%s · %s\n' "$PRETTY_NAME" "$(uname -smr)"
    printf 'DISPLAY=%s WAYLAND_DISPLAY=%s XDG_SESSION_TYPE=%s GDK_BACKEND=%s\n' \
        "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" "${XDG_SESSION_TYPE:-}" "${GDK_BACKEND:-}"
    dpkg-query -W makaw-linux-browser-qa gir1.2-gtk-4.0 gir1.2-webkit-6.0
    sha256sum "$artifact"
} > "$evidence/environment.txt"
dpkg-deb -x "$artifact" "$run/payload"
for f in "$run/payload"/usr/lib/makaw-linux-browser-qa/*.py "$run/payload"/usr/bin/makaw-linux-browser-qa; do
    cmp -- "$f" "${f#"$run/payload"}"
done
printf 'Installed files match the artifact.\n' >> "$evidence/environment.txt"
processes() { ps -o pid=,stat=,comm= -u "$(id -u)" | awk '$3 ~ /^WebKit/ && $2 !~ /^Z/'; }
processes > "$evidence/processes-before.txt"
if [[ -s "$evidence/processes-before.txt" ]]; then
    echo 'Use an isolated user session without other live WebKit processes.' >&2
    exit 2
fi
/usr/bin/makaw-linux-browser-qa serve "$root" > "$evidence/fixture.log" 2>&1 &
fixture_pid=$!
for _ in {1..40}; do
    [[ ! -f "$root/fixture.json" ]] || break
    kill -0 "$fixture_pid" || break
    sleep 0.2
done
test -f "$root/fixture.json"
for phase in seed reopen; do
    timeout --kill-after=5s 55s /usr/bin/makaw-linux-browser-qa open "$root" --probe "$phase" > "$evidence/$phase.log" 2>&1
    for _ in {1..30}; do
        processes > "$evidence/processes-after-$phase.txt"
        [[ -s "$evidence/processes-after-$phase.txt" ]] || break
        sleep 0.2
    done
    test ! -s "$evidence/processes-after-$phase.txt"
done
/usr/bin/python3 -B "$script/verify-proof.py" "$root" > "$evidence/proof-summary.json"
