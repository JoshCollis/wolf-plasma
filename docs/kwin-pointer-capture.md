# Nested pointer capture candidate (KWin 6.8.4)

The candidate is `build/kwin-v6.8.4-pointer-capture.patch`, for KDE KWin
`v6.8.4` (commit `0fc378024a1bc85c6105a347cba626e2e9051bb6`). It is separate
from the host and the Wolf Steam image. The maintained Wolf Plasma Dockerfile
rebuilds Fedora 45's pinned KWin source RPM and installs `kwin`, `kwin-common`
and `kwin-libs` together as `6.8.4-3.fc45.wolf1`. Its native image checks include
the synthetic test below.

The change lives in the image build, so it survives restarts, recreated
containers, host OS updates and Wolf Steam image updates once a tested
Wolf Plasma image is adopted. Refresh Wolf Plasma by rebuilding and adopting
that image, rather than upgrading KWin inside a running container. On a
KWin/Fedora rebase, update the source RPM and checksum, reapply the patch and
rerun image and native checks. An incompatible package transaction or a
different installed KWin release fails the build. CI refreshes both the KWin build
dependencies and runtime RPMs to avoid reusing a KWin binary linked against
an older Qt private ABI. The previous native-fixture observations below
refer to 6.8.3; they are not validation of the 6.8.4 rebase.

## What it does

The inner client (for example `winewayland.drv` on the host) connects to the
child KWin Wayland socket. KWin already decides when a
`zwp_pointer_constraints_v1` lock or confinement is **active**: it checks
pointer focus, active window, and the constraint region. The patch passes
changes in that effective state to the nested Wayland backend. Ordinary
hover and inactive/pending constraint requests do not start capture.

For an active constraint, the nested backend asks for a one-shot lock of the
outer pointer on the output window currently under the host pointer. The
backend requires both the parent's pointer-constraints and relative-pointer
globals. It uses the existing relative input device only after the parent
acknowledges `locked`. The parent holds the outer pointer still; the inner
constraint independently determines whether the inner desktop pointer stays
fixed (lock) or can move within its region (confinement). The outer lock
belongs to the KWin output toplevel, the surface used by the existing manual
path and by the inspected Wolf parent source for `FocusTarget::Window`.

Inner focus loss, removal of the final child constraint, and loss of outer
focus release automatic capture. A parent `unlocked` event ends its one-shot
request; it is not retried in a loop. A new qualifying focus or constraint
transition can request capture again. Right Control still toggles manual
capture over the focused output and suppresses automatic reacquisition until
the current inner constraint ends. A manual lock requested independently of
the child survives child focus changes; outer focus loss clears it. Automatic
capture leaves parent shortcuts available. Manual capture retains the original
optional parent shortcut inhibition.

Source observations: the inspected Wolf `gst-wayland-display` revision
`0121934ed54424aeaad19add818992058f993606` implements outer activation and
relative events in `wayland-display-core/src/wayland/handlers/pointer_constraints.rs`
and `wayland-display-core/src/comp/input.rs`. GE-Proton11-14 pins Wine
`a47c73f52fd7b2efafc1c560710f3a5099ae51e0` and carries additional Wine Wayland
patches. The source has code paths for native lock and confinement; this
does not identify the path taken by the running Fortnite client.

## Build and run the native fixture

Use the Fedora 45 toolchain container or equivalent installed development
dependencies. These commands create a local builder image and a build tree;
they require no runtime changes to the Wolf Plasma image. Start in the root
of this checkout:

```bash
docker build --target dependencies -f build/kwin-capture.Dockerfile \
  -t wolf-plasma-kwin-capture:deps .
git clone --depth 1 --branch v6.8.4 https://github.com/KDE/kwin.git ../kwin-src
mkdir -p ../kwin-build
docker run --rm --user "$(id -u):$(id -g)" --cap-drop=ALL \
  --entrypoint /usr/bin/bash \
  -v "$(realpath ../kwin-src):/work/source" \
  -v "$(realpath ../kwin-build):/work/build" \
  -v "$PWD:/work/project:ro" \
  wolf-plasma-kwin-capture:deps \
  /work/project/build/kwin-capture.sh /work/source /work/build
```

In the **same Fedora runtime/build environment**, with a usable render node
or an already readable/writable `/dev/udmabuf`, run:

```bash
CAPTURE_LOG_DIR=/path/to/writable/fixture-logs \
  bash /work/project/tests/kwin-capture-native.sh /work/build/bin/kwin_wayland
```

The optional second argument is a stock `kwin_wayland` to use as the virtual
parent. Passing stock as the first argument is a negative control: the desktop
and manual checks should pass, and the automatic relative-motion check should
fail. On a slow software VM, you can build the client outside the guest with
`bash tests/build-kwin-capture-client.sh /path/to/client` in the same Fedora
environment and pass it to the runner through `CAPTURE_TEST_CLIENT`.

The harness runs two disposable native compositors, each with a
private session bus, config and Wayland socket. Its C client uses real
`xdg-shell`, pointer-constraint and relative-pointer requests. It exercises
desktop motion, manual capture, a pending request, active lock and destruction,
persistent confinement across focus changes, outer focus loss and Right Control
escape. The nested compositor's protocol log verifies acknowledged outer locks
and destruction. No Plasma, game, Wine, physical input injection, or live
display is required. Exit code 77 is the device preflight; a present but
unusable renderer or missing runtime dependency fails at compositor startup.
The development build is a fixture binary with X11 disabled. The image build
uses the original Fedora spec and distro options. Run the development binary in
the clean builder environment; installed distro KWin plugins expect their own
private ABI and cannot be mixed with a differently configured KWin binary.
Before adopting the image,
run `bash tests/run.sh wolf-plasma:local` against a completed local
`docker build -t wolf-plasma:local .`.

The local candidate passed this fixture on December 8, 2026: stock Fedora
KWin 6.8.3 as virtual parent, patched v6.8.3 as nested child, and a native C
client. The isolated software-rendered VM supplied its own `/dev/udmabuf`
and ran the development binary without the distro's private KWin plugins.
The trace recorded five outer `locked` events and five lock destructions.
The stock nested control passed the desktop, manual toggle and pending-request
checks, then failed at relative relay for the active child lock.
The same fixture also passed against the rebuilt Fedora RPM binaries,
libraries, and matching plugins, with the same five-lock trace.
The local `wolf-plasma:capture-candidate` image passed `tests/image.sh`;
its KWin executable, library, plugins, and QML matched the tested RPM
files by SHA-256.

## Separate live gates

1. On a disposable Wolf lobby with the exact parent build, run the synthetic
   native client first. Confirm the parent advertises both globals, acknowledges
   the outer lock on the KWin output, returns relative deltas, and stops capture
   when the child releases, changes focus, or exits. Check regular Plasma motion,
   drags, pointer visibility, and Right Control before and after each run.
2. Separately observe the exact inner event on an ordinary, authorized
   GE-Proton11-14 test run. Record just the relevant Wayland lifecycle:
   `lock_pointer` → `locked`, or `confine_pointer` → `confined`, the target's
   focus, relative events, and release. A request without an activation is
   intentionally insufficient; a relative-pointer subscription by itself is
   also insufficient. A compositor-side trace can establish whether an inner
   constraint became active without changing the game process.
3. If observed in Fortnite, correlate inner activation, outer `locked` and
   camera motion; verify gameplay, menus, focus switches, Alt-Tab, Right Control
   and game exit. A synthetic pass establishes the compositor behavior only.
   If Fortnite never acquires an inner constraint, this trigger cannot be
   accepted as the Fortnite fix.
