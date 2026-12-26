# Decisions

## Kernel: stay on the Switchroot 4.9 kernel, on Debian 13 (trixie)

Status: decided.

The image runs the 4.9.140-l4t kernel that `switch-bsp` (theofficialgman's L4T
repository) ships, together with its bootstack and modules. We do not backport
a newer kernel now, and we stay on trixie.

Why:

- The L4T userspace (`nvidia-l4t-*`, Xorg 1.20.13) and the Tegra X1 drivers
  are tied to that kernel; a newer one means maintaining that stack ourselves.
- Debian 13 works with it. systemd 257 still supports cgroup v1, which this
  kernel needs; the 30 s wait it causes at boot is avoided with
  `SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE=1` on the kernel command line.
- No alternative is ready: the L4S kernels (backports onto 4.9, packaged in
  the `linux4switch/l4s` COPR and developed in the l4t-community GitLab) are
  not packaged for Debian.

Reopen this decision when any of these happens:

1. We want a Debian with systemd 258 or later. It drops cgroup v1 and needs a
   kernel 5.4 or later, so the 4.9 kernel cannot boot it.
2. BlueZ 5.8x does not work with the 4.9 kernel (Bluetooth controllers,
   Joy-Cons, Pro Controller). The alternative is to port the Switchroot BlueZ
   patches to the version of Debian.
3. The L4S / l4t-community kernel becomes reusable as a Debian package (or
   its build can be reproduced in `nxd`).

Things to check on the hardware before relying on this: that the cmdline flag
really removes the wait, and the real cgroup mode
(`stat -fc %T /sys/fs/cgroup/`, `tmpfs` means v1).

## Mainline kernel and Mesa: an experimental variant, not a replacement

Status: proposed.

The two graphics stacks cannot be mixed. NVIDIA's driver (`nvidia-l4t-*`
32.3.1) needs nvgpu and nvmap from the 4.9 L4T kernel, and NVIDIA has no newer
kernel for T210 (JetPack 4 was the last release for it). Mesa needs nouveau and
tegra-drm from a mainline kernel; NVK also needs the VM_BIND uAPI of Linux 6.6
or later. Moving to Mesa therefore means moving to a mainline kernel and leaving
L4T.

The open stack is worked on in the `mainline` branch, in a separate variant,
`mainline` (`config/variants/mainline.conf`), marked experimental so that
`nxd build` and the CI keep building the L4T variants only. `main` goes on
with L4T and is what is published; the branch is rebased on it and merged
only when the mainline variant reaches the L4T ones. The plan, its phases and what
is lost on the way are in [mainline.md](mainline.md).

Why:

- It covers reasons 1 and 2 of the decision above (systemd 258, BlueZ) and
  adds what 4.9 cannot run: FEX-Emu (and so Proton) and Wayland.
- The variant reuses everything that does not depend on the kernel (lists,
  overlays, hooks, users, services): the work is the kernel, the boot path and
  the hardware, not a second build system.
- Nothing published changes until the variant boots and works.

Facts to keep in mind:

- The kernel and Mesa are not ours: nx-debian pins those of L4S (Linux-NX
  and its Mesa patch set), which support every model, the Lite included, and
  builds them as Debian packages. Keeping a kernel tree is more time than this
  project has.
- The maintainer's console is a Lite (Mariko), so the variant targets the
  Lite first. Mainline itself does not support Tegra210B01 yet (the patches
  are in review); Linux-NX carries them.

Make it the default when the mainline variant boots on the Lite and covers the
hardware table of mainline.md; drop it if the kernel tree it depends on
stops being maintained.

## The images' own changes live in this repository

Status: decided.

The changes the images need (configuration files, hooks, scripts, the pieces of
the desktop that were in the `switchroot-xfce` package) are kept in this
repository (`packages/`, `config/overlay/`, `config/hooks/`, `config/variants/`; see
[rootfs.md](rootfs.md#patches-live-in-this-repository)), not in a separate
repository. One place to change, one commit for a change and the test that
covers it, and the CI builds exactly what is committed.

The files among them are packaged (`nxd-common`, `nxd-<variant>`, built from
`packages/` by the same commit; [packages.md](packages.md)) rather than copied
into the image loose: dpkg then knows whose they are, keeps the ones changed
by hand, and `nxd-update` brings a fix to consoles already installed instead
of a new flash. They are published as GitHub releases, like the Retrobox
packages, not in an apt repository: no signing key to keep, and `nxd-update`
already reads releases for Retrobox.

Reopen it if something here is wanted outside the images, for example the
desktop pieces installed on an existing Switchroot system: then that part
becomes a package built from this repository.

## The image configures the Retrobox components, it is not one

Status: decided.

Each Retrobox project says what it is in its own manifest (`component.ini`,
retrobox-core's `components/README.md`): what it needs, what it provides, the
daemons it runs, its settings pages and its session steps; its package installs
it in `/usr/share/retrobox/components/<name>/` and adds its repository to
`retrobox-update` in `/usr/share/retrobox/releases.d/`. nx-debian is not a
component: what is the Switch's goes in `/etc/retrobox` (`retrobox.ini.d`,
`overlay.ini`, `session.d`, `releases.d`), where it replaces or adds to what the
components ship, and nothing of a component is copied here.

- The steps in `/etc/retrobox/session.d` stay the machine's: EmulationStation's
  defaults for the Switch (`50`), its Ports (`55`), the Capture button (`60`) and
  the power button (`61`). retrobox-console-settings runs them with the
  components' steps (retrobox-greeter's `70-retrobox-power-manager`), by name,
  in both sessions; one of the same name here replaces a component's, a link to
  `/dev/null` turns it off.
- `/etc/retrobox/releases.d/retrobox.list` (linked to
  `/usr/share/nxd/releases.d/retrobox.list`) replaces retrobox-console-settings'
  list, because the image chooses which packages it is built with (the Openbox
  session, not the labwc one). The lists the components' packages install add
  their repositories without it (a repository in both is read once).

Candidates to move into a component, when they are wanted outside the Switch:

1. The Capture button (`BTN_Z` of the Nintendo controllers) belongs to
   retrobox-overlay's input daemon, which already reads every controller and
   runs the hotkeys: a `[hotkeys]` entry instead of a process of its own.
2. The power button's tap and hold (suspend, or the overlay's power options)
   belongs to retrobox-greeter's power manager, which already holds logind's
   inhibitors; the Switch would keep only the key it sends (`KEY_SLEEP`) in a
   setting.

Until then they stay here, as the machine's steps.
