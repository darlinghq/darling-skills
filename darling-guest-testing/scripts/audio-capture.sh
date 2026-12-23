#!/bin/bash
# audio-capture.sh <out.raw> <command...>: record what <command> plays.
#
# Starts a private PulseAudio server with one null sink and nothing else, records
# the sink's monitor as raw s16le mono 44100 Hz into <out.raw> while <command>
# runs, then stops the server. The shared (host) sound server is never contacted
# and none of its settings change.
#
# <command> gets a fresh, empty XDG_RUNTIME_DIR whose pulse/native is the private
# server's socket (and PULSE_SERVER pointing at it), so a guest program finds the
# private server, and no other socket (such as a PipeWire one) can be picked by
# mistake. The launcher passes both variables into the guest.
#
# PULSE_ROOT is the root of an extracted pulseaudio package (usr/bin/pulseaudio,
# usr/lib/pulseaudio/modules/...); the default is $HOME/pulse-root. Without it
# the system's pulseaudio is used, if there is one in PATH.
#
# <command> is run as given, e.g.
#   audio-capture.sh cap.raw timeout -s KILL 60 darling shell afplay /Volumes/SystemRoot$PWD/ramp.wav
set -u
OUT=${1:?usage: audio-capture.sh <out.raw> <command...>}
shift
[ $# -gt 0 ] || { echo "usage: audio-capture.sh <out.raw> <command...>" >&2; exit 2; }
ROOT=${PULSE_ROOT:-$HOME/pulse-root}
if [ -x "$ROOT/usr/bin/pulseaudio" ]; then
	PA_CMD=("$ROOT/usr/bin/pulseaudio" --dl-search-path="$ROOT/usr/lib/pulseaudio/modules")
	PA_LIBS="$ROOT/usr/lib/pulseaudio:$ROOT/usr/lib/pulseaudio/modules:$ROOT/usr/lib"
else
	PA_CMD=(pulseaudio)
	PA_LIBS=
fi
D=$(mktemp -d "${TMPDIR:-/tmp}/pulsecap.XXXXXX")
PA=
PAREC=

cleanup() {
	[ -n "$PAREC" ] && kill "$PAREC" 2>/dev/null
	[ -n "$PA" ] && kill "$PA" 2>/dev/null
	wait 2>/dev/null
	rm -rf "$D"
}
trap cleanup EXIT

mkdir -p "$D/runtime/pulse" "$D/state"
chmod 700 "$D/runtime"
printf '%s\n' "load-module module-native-protocol-unix socket=$D/native auth-anonymous=1" \
	"load-module module-null-sink sink_name=cap" "set-default-sink cap" > "$D/default.pa"
printf 'exit-idle-time = -1\n' > "$D/daemon.conf"
env -u DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR="$D/runtime" PULSE_STATE_PATH="$D/state" \
	LD_LIBRARY_PATH="$PA_LIBS${PA_LIBS:+:}${LD_LIBRARY_PATH:-}" \
	"${PA_CMD[@]}" -n --daemonize=no --use-pid-file=no -F "$D/default.pa" \
	--log-target=file:"$D/pulse.log" 2>/dev/null &
PA=$!
for i in $(seq 50); do [ -S "$D/native" ] && break; sleep 0.1; done
[ -S "$D/native" ] || { echo "private pulseaudio did not start:"; cat "$D/pulse.log"; exit 1; }
ln -sfn "$D/native" "$D/runtime/pulse/native"
# At its default latency (two seconds) parec delivers the monitor in large blocks, and the
# data of the last block is lost when it is killed: a short sound can be missing entirely.
parec --latency-msec=10 -s "unix:$D/native" -d cap.monitor --format=s16le --rate=44100 --channels=1 --raw > "$OUT" &
PAREC=$!
# the monitor needs a moment before it delivers data
sleep 1
XDG_RUNTIME_DIR="$D/runtime" PULSE_SERVER="unix:$D/native" "$@"
RC=$?
# let the sink render what the player handed over before it exited
sleep 1
echo "command rc=$RC, capture in $OUT"
exit $RC
