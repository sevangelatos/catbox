#!/usr/bin/env bash
# Tests for catbox argument handling. Uses --dry-run, so no sandbox is started.
set -uo pipefail

CATBOX="$(cd "$(dirname "$0")/.." && pwd)/catbox"
PASS=0
FAIL=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Keep the tests independent of the host display environment.
unset WAYLAND_DISPLAY XDG_RUNTIME_DIR

# ok NAME CONDITION-COMMAND...
ok() {
    local name="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $name"; fi
}

# run ARGS... : sets OUT (stdout), ERR (stderr), RC
run() {
    OUT="$("$CATBOX" "$@" 2>"$TMP/err")"; RC=$?
    ERR="$(<"$TMP/err")"
}

has()  { [[ "$OUT" == *"$1"* ]]; }
hasnt(){ [[ "$OUT" != *"$1"* ]]; }
errhas(){ [[ "$ERR" == *"$1"* ]]; }
has_after_run() { [[ "${OUT#*--tmpfs /run}" == *"$1"* ]]; }

# --- basics ---
run --dry-run "$TMP"
ok "dry-run succeeds" test $RC -eq 0
ok "dry-run prints bwrap" has "bwrap "
ok "dry-run has no banner" hasnt "Launching"
ok "die-with-parent" has "--die-with-parent"
ok "cap-drop ALL kept" has "--cap-drop ALL"
ok "default command is bash" has "/bin/bash"
ok "workspace bound at same path" has "--bind $TMP $TMP"
ok "network shared by default" has "--share-net"

run --dry-run "$TMP" -- echo hi
ok "command passed through" has "echo hi"
ok "no default bash with command" hasnt "/bin/bash"

run --dry-run "$TMP" -- ls -- --foo
ok "args after -- kept" has "-- --foo"

run --help
ok "help exits 0" test $RC -eq 0
ok "help shows usage" has "Usage: catbox"
run "$TMP" --help
ok "help works after other args" has "Usage: catbox"

run --bogus
ok "unknown option fails" test $RC -ne 0
ok "unknown option message" errhas "Unknown option: --bogus"

run --dry-run "bad name!"
ok "invalid workspace name fails" test $RC -ne 0

run --dry-run --gpu "$TMP"
ok "gpu flag accepted" test $RC -eq 0

# --- kvm ---
KVMDEV="$TMP/kvmdev"
: > "$KVMDEV"
export CATBOX_KVM_DEV="$KVMDEV"
run --dry-run "$TMP" --kvm
ok "kvm flag accepted" test $RC -eq 0
ok "kvm device bound after --dev" has "--dev /dev --dev-bind $KVMDEV /dev/kvm"
ok "kvm warning" errhas "KVM or QEMU"
run --help
ok "help shows kvm" has "--kvm"

CATBOX_KVM_DEV="$TMP/nope"
run --dry-run "$TMP" --kvm
ok "kvm missing device fails" test $RC -ne 0
ok "kvm missing device message" errhas "does not exist"

if [[ $(id -u) -ne 0 ]]; then
    chmod 000 "$KVMDEV"
    CATBOX_KVM_DEV="$KVMDEV"
    run --dry-run "$TMP" --kvm
    ok "kvm inaccessible device fails" test $RC -ne 0
    ok "kvm permission message" errhas "no read/write permission"
fi
unset CATBOX_KVM_DEV

# --- usb ---
USBDIR="$TMP/usbdir"
mkdir "$USBDIR"
export CATBOX_USB_DIR="$USBDIR"
run --dry-run "$TMP"
ok "usb off by default" hasnt "/dev/bus/usb"
ok "no sysfs by default" hasnt "--ro-bind /sys /sys"
run --dry-run "$TMP" --usb
ok "usb flag accepted" test $RC -eq 0
ok "usb bus and sysfs bound after --dev" has "--dev /dev --dev-bind $USBDIR /dev/bus/usb --ro-bind /sys /sys"
ok "usb warning" errhas "every USB device"
run --dry-run "$TMP" --usb --gpu
ok "usb with gpu binds bus" has "--dev-bind $USBDIR /dev/bus/usb"
ok "usb with gpu binds sysfs" has "--ro-bind /sys /sys"
REST="${OUT#*--ro-bind /sys /sys}"
ok "usb with gpu binds sysfs once" test "${REST#*--ro-bind /sys /sys}" = "$REST"
run --help
ok "help shows usb" has "--usb"

CATBOX_USB_DIR="$TMP/nope"
run --dry-run "$TMP" --usb
ok "usb missing bus fails" test $RC -ne 0
ok "usb missing bus message" errhas "does not exist"
unset CATBOX_USB_DIR

run --dry-run newws_test-1
ok "named workspace mounted at same path" has "--bind $HOME/.sandboxes/newws_test-1 $HOME/.sandboxes/newws_test-1"
ok "dry-run does not create workspace" test ! -e "$HOME/.sandboxes/newws_test-1"

# --- extra paths ---
mkdir -p "$TMP/ws" "$TMP/ro" "$TMP/rw" "$TMP/rw/inner"
rm -rf "$TMP/rw/inner"
ln -s "$TMP/ro" "$TMP/rolink"

run --dry-run "$TMP/ws" --ro "$TMP/ro" --rw "$TMP/rw"
ok "ro mount" has "--ro-bind $TMP/ro $TMP/ro"
ok "rw mount" has "--bind $TMP/rw $TMP/rw"

run --dry-run "$TMP/ws" --ro "$TMP/rolink"
ok "symlink resolved" has "--ro-bind $TMP/ro $TMP/ro"

run --dry-run "$TMP/ws" --ro "$TMP/nope"
ok "missing path fails" test $RC -ne 0
ok "missing path message" errhas "does not exist"

run --dry-run "$TMP/ws" --ro
ok "missing value fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro -- true
ok "-- is not a path" test $RC -ne 0

run --dry-run "$TMP/ws" --ro /
ok "root fails" test $RC -ne 0
run --dry-run "$TMP/ws" --rw "$HOME"
ok "HOME fails" test $RC -ne 0
run --dry-run "$TMP/ws" --rw "$(dirname "$HOME")"
ok "parent of HOME fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro /usr/share
ok "inside system path fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro /tmp
ok "/tmp fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro /var
ok "parent of /var/tmp fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro "$TMP/ws"
ok "workspace overlap fails" test $RC -ne 0
run --dry-run "$TMP/ws" --ro "$TMP/ro" --rw "$TMP/rolink"
ok "duplicate extra path fails" test $RC -ne 0

# --- wayland (exposed by default when WAYLAND_DISPLAY is set) ---
WLDIR="$TMP/wlxdg"
mkdir -p "$WLDIR" "$TMP/wlws"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$WLDIR/wayland-0"

export XDG_RUNTIME_DIR="$WLDIR" WAYLAND_DISPLAY=wayland-0
run --dry-run "$TMP/wlws"
ok "wayland socket bound by default" has "--ro-bind $WLDIR/wayland-0 $WLDIR/wayland-0"
ok "wayland socket bound after --tmpfs /run" has_after_run "--ro-bind $WLDIR/wayland-0 $WLDIR/wayland-0"

WAYLAND_DISPLAY="$WLDIR/wayland-0"
run --dry-run "$TMP/wlws"
ok "absolute WAYLAND_DISPLAY bound" has "--ro-bind $WLDIR/wayland-0 $WLDIR/wayland-0"

WAYLAND_DISPLAY=wayland-missing
run --dry-run "$TMP/wlws"
ok "missing wayland socket not bound" hasnt "wayland-missing"
ok "missing wayland socket warns" errhas "Wayland socket is not accessible"

unset WAYLAND_DISPLAY XDG_RUNTIME_DIR
export WAYLAND_DISPLAY=wayland-0
run --dry-run "$TMP/wlws"
ok "missing XDG_RUNTIME_DIR warns" errhas "Wayland socket is not accessible"
ok "missing XDG_RUNTIME_DIR not bound" hasnt "wayland-0"

unset WAYLAND_DISPLAY XDG_RUNTIME_DIR
run --dry-run "$TMP/wlws"
ok "no wayland bind without WAYLAND_DISPLAY" hasnt "wayland-0"

# --- x11 (opt-in via --x11) ---
# Keep the tests independent of the host display environment.
unset DISPLAY XAUTHORITY
X11DIR="$TMP/x11unix"; mkdir -p "$X11DIR"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$X11DIR/X9"
XAUTHFILE="$TMP/xauth"
: > "$XAUTHFILE"
FAKEHOME="$TMP/fakehome"; mkdir -p "$FAKEHOME"

run --dry-run "$TMP/ws" --x11
ok "x11 without DISPLAY fails" test $RC -ne 0
ok "x11 missing DISPLAY message" errhas "DISPLAY is not set"

export CATBOX_X11_SOCKET_DIR="$X11DIR"
export DISPLAY=:9
run --dry-run "$TMP/ws" --x11
ok "x11 socket bound at standard path" has "--ro-bind $X11DIR/X9 /tmp/.X11-unix/X9"
ok "x11 warning" errhas "no client isolation"
ok "x11 socket after --tmpfs /run" has_after_run "--ro-bind $X11DIR/X9 /tmp/.X11-unix/X9"

export DISPLAY=:9.1
run --dry-run "$TMP/ws" --x11
ok "x11 screen suffix ignored" has "/tmp/.X11-unix/X9"

export DISPLAY=localhost:9
run --dry-run "$TMP/ws" --x11
ok "x11 localhost treated as local" has "--ro-bind $X11DIR/X9 /tmp/.X11-unix/X9"

export DISPLAY=web:9
run --dry-run "$TMP/ws" --x11
ok "x11 remote display not bound" hasnt "--ro-bind $X11DIR/X9"
ok "x11 remote display warns" errhas "names a remote host"

export DISPLAY=:8
run --dry-run "$TMP/ws" --x11
ok "x11 missing socket fails" test $RC -ne 0
ok "x11 missing socket message" errhas "not found"

export DISPLAY=garbage
run --dry-run "$TMP/ws" --x11
ok "x11 unparsable display fails" test $RC -ne 0

export DISPLAY=:9
run --dry-run "$TMP/ws" --x11 --no-net
ok "x11 works with --no-net" has "--ro-bind $X11DIR/X9 /tmp/.X11-unix/X9"

run --dry-run "$TMP/ws"
ok "no x11 bind without --x11" hasnt "/tmp/.X11-unix"

run --help
ok "help shows x11" has "--x11"

# auth cookie handling, with a fake HOME so the real one is never touched
OLDHOME="$HOME"; export HOME="$FAKEHOME"
export DISPLAY=:9
run --dry-run "$TMP/ws" --x11
ok "no auth file bound when none exists" hasnt ".Xauthority"

: > "$HOME/.Xauthority"
run --dry-run "$TMP/ws" --x11
ok "x11 falls back to ~/.Xauthority" has "--ro-bind $FAKEHOME/.Xauthority $FAKEHOME/.Xauthority"

export XAUTHORITY="$XAUTHFILE"
run --dry-run "$TMP/ws" --x11
ok "x11 XAUTHORITY wins over ~/.Xauthority" has "--ro-bind $XAUTHFILE $XAUTHFILE"
ok "x11 XAUTHORITY replaces fallback" hasnt "$FAKEHOME/.Xauthority"

export XAUTHORITY="$TMP/missing-auth"
run --dry-run "$TMP/ws" --x11
ok "x11 missing XAUTHORITY falls back" has "--ro-bind $FAKEHOME/.Xauthority $FAKEHOME/.Xauthority"
unset XAUTHORITY
export HOME="$OLDHOME"
unset DISPLAY CATBOX_X11_SOCKET_DIR

# --- network ---
run --dry-run "$TMP/ws" --no-net
ok "no-net unshares net" has "--unshare-net"
ok "no-net drops share-net" hasnt "--share-net"
ok "no-net has no run dir" hasnt "/run/catbox"

run --dry-run "$TMP/ws" --forward 11434 -- echo hi
ok "forward implies unshare-net" has "--unshare-net"
ok "forward binds run dir" has "/run/catbox"
ok "forward uses init script" has "/bin/bash /run/catbox/init.sh echo hi"

run --dry-run "$TMP/ws" --forward 8080:9090 --forward 3000
ok "remap accepted" test $RC -eq 0

for bad in abc 0 65536 1:2:3 :80 80: -1; do
    run --dry-run "$TMP/ws" --forward "$bad"
    ok "invalid forward '$bad' fails" test $RC -ne 0
done
run --dry-run "$TMP/ws" --forward 8080:80
ok "privileged sandbox port fails" test $RC -ne 0
run --dry-run "$TMP/ws" --forward 80:8080
ok "privileged host port allowed" test $RC -eq 0
run --dry-run "$TMP/ws" --forward
ok "forward without value fails" test $RC -ne 0
run --dry-run "$TMP/ws" --forward 80:9090 --forward 81:9090
ok "duplicate sandbox port fails" test $RC -ne 0

# --- docker ---
XDG="$TMP/xdg"; mkdir -p "$XDG"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG/docker.sock"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TMP/rootful.sock"

export XDG_RUNTIME_DIR="$XDG" CATBOX_ROOTFUL_DOCKER_SOCK="$TMP/none.sock"
run --dry-run "$TMP/ws" --docker
ok "docker rootless accepted" test $RC -eq 0
ok "docker rootless socket bound" has "--bind $XDG/docker.sock /run/catbox/docker.sock"
ok "docker sets DOCKER_HOST" has "DOCKER_HOST unix:///run/catbox/docker.sock"
ok "docker rootless warning" errhas "rootless docker daemon"
ok "docker keeps network" has "--share-net"

rm "$XDG/docker.sock"
run --dry-run "$TMP/ws" --docker
ok "docker without socket fails" test $RC -ne 0
ok "docker missing socket message" errhas "no docker socket found"

export CATBOX_ROOTFUL_DOCKER_SOCK="$TMP/rootful.sock"
run --dry-run "$TMP/ws" --docker
ok "docker rootful fallback" has "--bind $TMP/rootful.sock /run/catbox/docker.sock"
ok "docker rootful warning" errhas "ROOTFUL"

run --dry-run "$TMP/ws" --docker --no-net
ok "docker + no-net fails" test $RC -ne 0
run --dry-run "$TMP/ws" --docker --forward 8080
ok "docker + forward fails" test $RC -ne 0
run --dry-run "$TMP/ws" --docker --ro "$TMP/ro"
ok "docker + ro fails" test $RC -ne 0
run --dry-run "$TMP/ws" --docker --rw "$TMP/rw"
ok "docker + rw allowed" test $RC -eq 0

run --dry-run named-docker-ws --docker
ok "named workspace at real path with docker" has "--bind $HOME/.sandboxes/named-docker-ws $HOME/.sandboxes/named-docker-ws"
unset XDG_RUNTIME_DIR CATBOX_ROOTFUL_DOCKER_SOCK

echo "passed: $PASS, failed: $FAIL"
[[ $FAIL -eq 0 ]]
