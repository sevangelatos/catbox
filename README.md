# catbox

A [bubblewrap](https://github.com/containers/bubblewrap) sandbox launcher for coding agents. Drops you into an isolated environment with a read-only system, a clean home directory, and a dedicated workspace.

## Prerequisites

- **bubblewrap** (`bwrap`) — `sudo apt install bubblewrap`

## Usage

```bash
catbox [WORKSPACE] [--gpu] [--kvm] [--usb] [--x11] [--ro PATH]... [--rw PATH]... [--no-net] [--forward PORT]... [--docker] [--dry-run] [-- COMMAND...]
```

| Mode | Example | Description |
|------|---------|-------------|
| Interactive | `catbox` | Launch interactive bash in the current directory |
| Named workspace | `catbox myproject` | Launch in `~/.sandboxes/myproject` |
| Existing directory | `catbox /path/to/dir` | Launch in any existing directory |
| Run a command | `catbox -- python script.py` | Run a command in the current directory |
| Run in named workspace | `catbox dev -- python script.py` | Run a command in `~/.sandboxes/dev` |
| GPU Support | `catbox --gpu` | Passthrough GPU devices (NVIDIA / DRM) |
| KVM | `catbox --kvm` | Pass `/dev/kvm` into the sandbox (see warning below) |
| USB | `catbox --usb` | Pass the host USB bus into the sandbox, e.g. for `adb` (see warning below) |
| X11 apps | `catbox --x11 -- xterm` | Expose the host X server so X11 apps can open windows (see warning below) |
| Extra paths | `catbox --ro ~/data --rw /srv/out` | Mount extra paths read-only / read-write at the same path |
| Isolated network | `catbox --no-net` | Sandbox only has its own empty loopback |
| Forward a host port | `catbox --forward 11434` | Reach only host `127.0.0.1:11434` (implies `--no-net`) |
| Docker | `catbox --docker -- docker ps` | Let the sandbox use the host docker daemon (see warning below) |
| Dry run | `catbox --dry-run` | Print the `bwrap` command without running it |

## Security Model

- **User namespace** — maps your UID/GID inside the sandbox
- **PID namespace** — isolated process tree
- **IPC namespace** — isolated inter-process communication
- **No capabilities** — all Linux capabilities dropped
- **Die with parent** — the sandbox is killed when catbox exits
- **Read-only system** — `/usr`, `/bin`, `/lib`, `/lib64`, `/etc`, `/sbin`, `/opt` are mounted read-only
- **Clean home** — `$HOME` is a tmpfs with only whitelisted paths bound in:
  - `.bashrc`, `.gitconfig`, `.profile` (files)
  - `.pi`, `.local`, `.npm`, `.opencode`, `.config/opencode`, `.cache/opencode` (directories)
- **Temporary directories** — `/tmp`, `/var/tmp`, `/run` are tmpfs
- **Network** — shared with the host by default; `--no-net` / `--forward` isolate it (see below)
- **Wayland** — the compositor socket is exposed read-only when `WAYLAND_DISPLAY` is set (see below)
- **X11** — opt-in via `--x11`: the X server socket and auth cookie are exposed read-only so X11 apps can open windows (see below)

## Workspaces

Without arguments, catbox uses the current directory. Pass a name to create or reuse a workspace under `~/.sandboxes/`. Pass an absolute or relative path to use an existing directory directly.

The workspace always appears at the same path inside and outside the sandbox.

Workspace names must be alphanumeric (dashes and underscores allowed).

## Extra paths

`--ro PATH` and `--rw PATH` (both repeatable) mount additional host paths at the same absolute path inside the sandbox. Symlinks are resolved first. catbox exits with an error if a path:

- does not exist
- is `/` or contains/equals `$HOME`
- overlaps a system path already mounted (`/usr`, `/etc`, `/opt`, `/bin`, `/lib`, `/lib64`, `/sbin`, `/snap`, `/proc`, `/dev`, `/sys`), or equals/contains `/tmp`, `/var/tmp` or `/run`
- overlaps the workspace or another extra path

## Network isolation

`--no-net` runs the sandbox in its own network namespace with only an empty loopback. The host's `localhost` is **not** reachable, so a local model server would be cut off too.

`--forward PORT` (repeatable, implies `--no-net`) exposes selected host loopback ports inside the sandbox:

- `--forward 11434` — host `127.0.0.1:11434` appears as `127.0.0.1:11434` in the sandbox
- `--forward 8080:9000` — host `127.0.0.1:8080` appears as sandbox `127.0.0.1:9000`

Details:

- Needs `socat` on the host (`sudo apt install socat`).
- Forwarding goes through unix sockets in a temporary directory under `$XDG_RUNTIME_DIR`, mounted at `/run/catbox`. Only the listed ports are reachable.
- The sandbox port must be >= 1024 (the sandbox has no capabilities to bind lower ports).
- Forwarders are removed when catbox exits, including when it is killed.
- Without internet access, `npm`, `pip`, `git` over https and similar tools do not work.
- Anything listening on a forwarded port gets full access from the sandbox.

## Docker

`--docker` binds the docker daemon socket into the sandbox at `/run/catbox/docker.sock` and sets `DOCKER_HOST` to it. The socket is chosen as follows:

1. the rootless socket `$XDG_RUNTIME_DIR/docker.sock`, if it exists
2. otherwise the rootful `/var/run/docker.sock`

> **Warning:** the daemon runs outside the sandbox. Access to the rootful socket is root-equivalent on the host (`docker run -v /:/host ...`), so the sandbox protections do not hold. A rootless daemon limits this to your user, but containers can still mount your real `$HOME`. catbox prints a warning to stderr in both cases. `--docker` is meant for agents you trust not to attack the sandbox.

Details:

- Your user needs access to the socket (the `docker` group for the rootful daemon).
- `~/.docker` is not mounted, so registry credentials and contexts stay out of the sandbox.
- `docker run -v` paths are resolved by the host daemon. The workspace is mounted at its real path, so `-v "$PWD:/w"` works.
- Incompatible with `--no-net`/`--forward` (containers have full network access) and with `--ro` (a container can mount the path read-write). catbox exits with an error.

## KVM

`--kvm` binds the host `/dev/kvm` into the sandbox at `/dev/kvm`, allowing hardware virtualization (e.g. `qemu-system-x86_64` with KVM acceleration). QEMU binaries live in the read-only `/usr` mount, so no extra path is needed.

> **Warning:** this lets the sandboxed process run guest code on the host CPU through the in-kernel hypervisor. A bug in KVM or QEMU (device emulation) can escape the sandbox and compromise the host kernel — the sandbox protections do not hold against such an escape. catbox prints a warning to stderr when `--kvm` is used. `--kvm` is meant for agents you trust not to exploit the kernel or QEMU.

Details:

- Requires host KVM support (virtualization enabled in CPU/BIOS and the `kvm` module loaded); catbox exits with an error if `/dev/kvm` is missing.
- Your user needs read/write access to `/dev/kvm`. Note that `--unshare-user` maps only your primary UID/GID inside the sandbox, so supplementary groups such as `kvm` are not carried through: a `/dev/kvm` restricted to `root:kvm` is not accessible inside the sandbox unless a udev rule makes it world-writable or the device allows your mapped GID.
- Consider CPU/memory limits: the sandbox sets none, so a single process can spawn many VMs and exhaust host resources.

## USB

`--usb` binds the host `/dev/bus/usb` into the sandbox, so tools such as `adb` and `lsusb` can reach USB devices. It also binds `/sys` read-only, which `adb` uses to read device serial numbers.

> **Warning:** this is not limited to one device. The sandbox can talk directly to every USB device your user can open, including devices plugged in later. An authorized `adb` connection also gives it a shell on the phone. catbox prints a warning to stderr when `--usb` is used.

Details:

- catbox exits with an error if `/dev/bus/usb` is missing.
- Your user needs read/write access to the device node. On systemd hosts, udev normally grants this to the logged-in user through an ACL. Access that depends on a supplementary group (e.g. `plugdev`) follows the same caveat as `--kvm`.
- `~/.android` is not mounted, so `adb` creates a new key in each sandbox and the phone asks for authorization again. Add `--rw ~/.android` to reuse the host key; the sandbox can then read that private key.
- All `adb` clients share one server on port 5037. With the network shared, a server started in a sandbox without `--usb` also serves the host, which then sees no USB devices. Run `adb kill-server` and start it again on the host or in a `--usb` sandbox.
- `--usb` is not needed if the `adb` server already runs on the host: the sandbox uses it over the shared network.

## Wayland

When `WAYLAND_DISPLAY` is set on the host, catbox binds only the Wayland compositor socket into the sandbox at the same path, so GUI apps and clipboard tools (`wl-copy`, `wl-paste`) work. Clipboard transfer uses fd passing over the compositor socket, so host and sandbox apps can exchange clipboard content.

Details:

- If `WAYLAND_DISPLAY` is an absolute path it is used as-is; otherwise it is resolved under `$XDG_RUNTIME_DIR`.
- Only the socket is bound (read-only). The rest of `$XDG_RUNTIME_DIR` — D-Bus session bus, PipeWire, systemd user manager, keyring — stays hidden.
- If `WAYLAND_DISPLAY` is set but the socket is missing or inaccessible, catbox prints a warning to stderr and continues without it.
- Exposing the socket gives the sandbox access to the host compositor (window creation, clipboard, input/pointer operations allowed by the compositor).

## X11

`--x11` exposes the host X server so X11 apps can open windows in the sandbox. Unlike Wayland, this is opt-in and catbox prints a warning to stderr.

Details:

- The display is taken from the host's `DISPLAY` (e.g. `:0`). catbox binds only the X server's unix socket (`/tmp/.X11-unix/X0`) into the sandbox at the same path, read-only. `DISPLAY` is inherited, so apps work as-is.
- The auth cookie is taken from `$XAUTHORITY` if it points to an existing file, otherwise from `~/.Xauthority`; it is bound read-only at the same path. Without a cookie, the X server must allow unauthenticated local connections.
- If `DISPLAY` names a remote host (TCP form like `web:0`), no socket is bound: the sandbox can only reach the server if the X server listens on TCP (`-listen tcp` / `xhost`) and the network is not isolated.
- Works with `--no-net` / `--forward` — unix sockets are unaffected by the network namespace (TCP-form displays are not).

> **Warning:** X11 has no client isolation. Any sandboxed app that can reach the server can read the screen and keystrokes of every X client on that display and inject input events into their windows. `--x11` is meant for agents you trust not to snoop on or interfere with your desktop session.

## Environment

Inside the sandbox:

- `HOME` — your real home path (backed by tmpfs + selective binds)
- `USER` / `LOGNAME` — your real username
- `PATH` — includes `~/.local/bin` and the detected `pi-node` bin directory
- Working directory — the workspace, at the same path as on the host

## Tests

```bash
tests/run.sh
```

The tests use `--dry-run`, so no sandbox is started.
