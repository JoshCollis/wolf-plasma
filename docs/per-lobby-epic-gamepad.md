# Candidate architecture: Wolf controllers for host Epic

Wolf already creates the virtual controllers and hotplugs the exact
device nodes into each Wolf Desktop container with working permissions.
Host Epic/Proton connects to that Desktop's Wayland socket, but a Wayland
socket is not a gamepad bus. The Wine revision pinned by GE-Proton11-14 has
WineBus SDL and udev backends (`dlls/winebus.sys/{main,bus_sdl,bus_udev}.c`),
including evdev/hidraw enumeration and opens. Measure which backend the
actual Epic launch selects with a non-game controller probe.

## Reuse the lobby's existing assignment

Extend the existing host launch handoff conceptually as follows:

1. When Wolf attaches/removes a pad, use its authoritative lobby/device
   assignment (the same one used for Desktop hotplug). Bind the launch to
   `(lobby identity, container/session generation, controller slot)`. Validate
   the live container and session as the host Epic launcher already does for the
   child Wayland socket. Do not select by UID, vendor/product, display name,
   or the newest `/dev/input/eventN`.
2. First target the Xbox-style pad and its exact `eventN` node. Add `jsN` only
   if measured as needed, and keep companion nodes associated with the same
   generation to avoid duplicate devices. Resolve paths from trusted assignment
   data before opening; verify the open descriptor against the expected
   character device and live assignment. A reconnect is a new attachment:
   numeric node names and even device numbers can be reused.
3. For **unmodified** host Proton, the candidate is a launcher-owned,
   per-lobby device view for the Epic → Proton → WineServer process tree,
   exposing the authorized **Desktop device nodes** and only their needed
   discovery metadata. A host node with the same device number can have
   different permissions; verify that the launch context can open the
   authorized node, including any device policy applied to that process tree.
   The scoped launch must own its WineServer: use distinct prefixes for
   concurrent lobbies, or reject a second lobby using an already active
   prefix. A running WineServer outside the device view can retain old access.
   The integration needs an approved isolation facility that supports exact
   device assignment. Verify which
   `/dev/input`, sysfs, udev properties/monitor events or inotify events the
   stock runtime needs. Hotplug must update only this view, with a coherent
   add/remove path; if stock enumeration caches the view, make the first
   pilot an explicit restart-on-hotplug. A private mount view can solve
   enumeration/routing but alone does not establish a same-UID security
   boundary.
4. An alternative for a **cooperating consumer** is an unprivileged broker in
   the Desktop container using its existing gamepad permissions. A connected
   Unix endpoint can pass exact open descriptors (`SCM_RIGHTS`) or typed
   events. Endpoints must be tied to the trusted
   launch and generation. Do not accept client-supplied lobby IDs or device
   paths as authority. An inherited descriptor does not make stock WineBus
   enumerate a pad. Use this alternative for a native smoke client, or if a
   supported consumer explicitly accepts it. A brokered event stream can be
   closed immediately on revoke; unlinking a node or closing the sender's
   copy of a transferred FD does not revoke the receiver's open copy. Where
   stock access uses direct opens, stop the scoped process tree if necessary
   to guarantee teardown.

All host launch profiles run as UID 1000. A global udev ACL for UID 1000
would grant every profile access to every matching controller. Private home
directories, per-prefix paths, `SO_PEERCRED` checking only UID 1000, or
setting a device-path preference do not provide isolation either. A scoped
device view is a candidate for preventing accidental cross-lobby delivery;
strong isolation requires an independently enforced process/device boundary
that also prevents sibling same-UID processes from reopening nodes through
another process's filesystem or inspecting or duplicating its descriptors.
No such host boundary is established here. Preserve normal Epic launch,
Wayland, audio, browser/OAuth, and GPU behavior. No global access, new
privileged broker, or controller injection into the game runtime is part of
this candidate.

## Acceptance before any host Epic pilot

* With two simultaneous lobbies, use a harmless native evdev or stock Wine
  controller probe in each actual launch context. Each sees and responds only
  to its assigned pad; the other pad is absent and direct open by current or
  stale path fails. Rumble, if needed, goes only to the same pad. Test pad
  removal while buttons are held, lobby end, launch teardown, reassignment
  and event-node reuse. Gate any claims of hostile same-UID isolation on
  explicit cross-process/descriptor-access negative tests.
* Confirm stock GE-Proton11-14 discovers exactly one controller in the
  correct prefix/session, including hotplug or the documented restart
  behavior. Check menu navigation and axes in an ordinary controller test.
  Add `hidraw`, specialized force feedback, or other controller families
  only after a measured need and a separate review.
* A native controller probe and the KWin pointer fixture prove different
  interfaces. Neither proves live Epic/Fortnite behavior. Until the existing
  authorized launcher can deliver an isolated device view and stock
  enumeration is verified, gamepad forwarding remains an architecture
  candidate.

Keep any later gamepad handoff in the maintained host Epic launcher and Wolf
integration source. At boot and after image or lobby replacement, reconcile
against the current Wolf assignments; never persist stale paths or controller
FDs. Wolf Steam image updates should not replace the Wolf Plasma image or the
host launcher's configuration.
