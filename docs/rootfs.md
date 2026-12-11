# nxd: viability spike and rootfs skeleton

`nxd` is the entry point of the apt-based build. It replaced the old
`build.sh`, which is kept in the git history (see
[legacy-inventory.md](legacy-inventory.md)).

## 1. The spike: does Debian + the L4T repository resolve?

```
./nxd spike --contents
```

No root needed. It uses a private apt state (nothing is installed, nothing on
the host is touched) and simulates `apt-get install` of a whole variant for
three scenarios:

| scenario            | meaning                                                      |
|---------------------|--------------------------------------------------------------|
| `debian`            | Debian trixie alone                                          |
| `l4t-<comp>-nopin`  | Debian + the L4T component, no pins                          |
| `l4t-<comp>-pin`    | the same, with `config/apt/l4t.pref` (Xorg 1.20 from L4T)    |

`<comp>` is each entry of `--components` (default `jammy noble`; the L4T repo
uses the Ubuntu release as component). The result is `spike-report.md`:

* packages that do not exist in Debian (candidates to drop or to package),
* unmet dependencies per scenario (a `jammy` component usually fails on
  `t64` library names, `noble` should not),
* the candidate source and priority of the key packages: with the pin, the
  `xserver-xorg-core` candidate must come from L4T (1.20.x), not Debian,
* with `--contents`, what the L4T packages ship (`nvpmodel`, polkit actions,
  `nvidia_drv.so`, ucm2, udev rules, ...), to know what no longer has to live
  in this repository.

Libraries that Debian dropped but L4T packages still need (today: `libpcre3`,
required by `nvidia-l4t-multimedia`) come from an otherwise disabled older
suite: `NXD_COMPAT_SUITE` / `NXD_COMPAT_PACKAGES` in `config/nxd.conf`. Only the
listed packages can be installed from it (pin 100, everything else -1). Set
`NXD_COMPAT_SUITE=""` to turn it off.

Pick the component that resolves with pins and set `NXD_L4T_COMPONENT` in
`config/nxd.conf` (or pass `--component` to `nxd rootfs`).

Please send back `spike-report.md`: it decides the contents of
`config/packages/*.list`.

## 2. The rootfs

```
sudo ./nxd rootfs --variant xfce            # or: retrobox
./nxd rootfs --variant retrobox --dry-run   # only print the mmdebstrap command
```

Output: `build_output/<variant>/rootfs.tar` and `manifest.txt` (package and
version of everything installed, from `dpkg-query`).

The build has two phases:

1. `mmdebstrap` bootstraps a Debian `minbase` with `apt` and certificates.
2. Customize hooks copy the L4T key (`/etc/apt/keyrings`), the pins and the
   source (`/etc/apt/sources.list.d/nxd-l4t.sources`) into the rootfs and run
   `apt-get install` of the variant package list **inside** it. The image
   keeps the same repositories and pins, so `apt` works after the first boot.

Then the scripts of `config/hooks/*.sh` run inside the rootfs (currently:
empty `machine-id`, `systemd-firstboot` masked).

Then `./nxd inspect --variant retrobox` (no root) prints a report, also saved as
`build_output/<variant>/report.txt`: size, heaviest packages, who pulled in what
(`--why PKG` for more), image hygiene (machine-id, build flags, apt sources),
boot files and kernel modules, enabled services and accounts.

Variants are a list of package lists (`config/variants/*.conf`,
`config/packages/*.list`). Add a package by editing a list, not a script.

## 3. On Fedora Asahi (native arm64)

Fedora has neither `apt` nor the Debian keyrings, so everything runs in a
Debian trixie container:

```
./nxd container spike --contents
sudo ./nxd container rootfs --variant xfce
```

Uses `podman` (or `docker`; override with `NXD_CONTAINER_ENGINE`). The
container is privileged because `mmdebstrap` needs mount and chroot, hence
`sudo` for `rootfs`; the spike does not need it. As the host is arm64 no
emulation is involved.

Notes:

* Asahi kernels use 16K pages. This is irrelevant for building (ext4 images
  keep 4K blocks), it would matter only when running arm64 binaries of the
  Tegra stack on the Mac.
* The Mac cannot boot-test the result (Tegra X1 + Hekate): it validates the
  package resolution, the rootfs contents and the XFCE layout (with
  Xvfb/Xephyr).

## 4. Tests

```
tests/test-lists.sh        # offline, no root
sudo tests/integration.sh  # fake signed L4T repo, runs the spike and a rootfs
sudo tests/image.sh        # nxd image on a hand-made rootfs
tests/releases.sh          # fetch-releases.sh against a fake GitHub API on localhost
.github/scripts/ci-scripts-test.sh  # the version and publishing scripts of the CI
```

`.github/workflows/ci.yml` runs all of them (and shellcheck and pylint) on every
push and pull request.

## The first user

`nxd rootfs --user NAME` creates the first account (uid/gid 1000) in the image.
The password is read, in this order, from `--password-hash HASH` (a crypt(3)
hash, for example `openssl passwd -6`), from `$NXD_PASSWORD`, or from a prompt;
`--no-password` leaves the account without one. Only the hash reaches the
image: it travels in a mode-600 file that `config/hooks/20-user.sh` consumes
and deletes. The user joins `sudo`, `audio`, `video`, `input`, `render`,
`plugdev`, `netdev`, `bluetooth` and `dialout`, whichever of them exist.

Without `--user` the image has no user and root is locked; the first-boot
setup is meant to create it.

## Leaving things out of a variant

A variant can set `NXD_PATH_EXCLUDES` (and `NXD_PATH_INCLUDES` for the
exceptions) in its `config/variants/*.conf`. They become dpkg `path-exclude` /
`path-include` lines, applied from the bootstrap on and kept in
`/etc/dpkg/dpkg.cfg.d/nxd-excludes`. Retrobox leaves out the kernel headers,
man pages, info pages and package docs (copyright files stay).

## Ownership of the output

When the build runs as root (`sudo`, or the container), the output directory is
handed back to the owner of its parent, so `nxd inspect` can write its report
without `sudo`.

## Masking units

`NXD_MASK_UNITS` in a variant conf lists units to mask in the image
(`config/hooks/30-services.sh`). Retrobox masks the apt-daily timers and
services; NetworkManager, bluez and the audio daemons are left alone because
Retrobox drives them.

## The SD card installer (`nxd image`)

```sh
sudo ./nxd container image --variant retrobox      # or: sudo ./nxd image ...
```

It takes `rootfs.tar` and writes `<output>/<variant>/installer.zip` plus
`SHA256SUMS`:

- the tree is unpacked as root and copied into an ext4 image labelled
  `NXDEB` (`--size`, default 5120M; on every boot `nxd-growfs.service`, from
  nxd-common, grows it with `resize2fs` to the partition hekate made, so the
  first boot fills it; it is made without `orphan_file`, which the
  e2fsprogs 1.45.6 of the switch-bsp initramfs does not know), checked with
  `e2fsck`, and split in `l4t.00`, `l4t.01`... of
  4092M, the most FAT32 can hold;
- the kernel (`uImage`), `initramfs`, `nx-plat.dtimg`, `bl31.bin`, `bl33.bin`
  and `boot.scr` come from the `switch-bsp` package inside the rootfs: no
  kernel is built here. `boot.scr` gets `NXD_KERNEL_CMDLINE_EXTRA`
  (default `net.ifnames=0`, which keeps `wlan0`, and
  `SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE=1`, without which systemd 257 waits 30 s
  at every boot on the cgroup v1 of the 4.9 kernel) after the cgroup flag;
- `config/boot/hekate.ini` becomes `bootloader/ini/debian.ini` (name, id and
  title from `NXD_BOOT_NAME`, `NXD_BOOT_ID`, `NXD_BOOT_TITLE`). It sets
  `r2p_action=bootloader` (a reboot goes back to hekate's menu, not straight
  into Debian) and `bootargs_extra=quiet loglevel=3 ...`, which switchroot's
  `boot.scr` adds to the kernel command line: no kernel or systemd messages on
  the screen while it boots, only errors (remove the key to see them);
- the boot logo and icon are `assets/bootlogo.bmp` and `assets/icon.bmp` when
  they exist, else the ones of `switch-bsp`;
- Hekate itself is not included: whoever installs this has it already (a hats
  pack updates it together with the rest). `--with-hekate` adds the latest
  release (cached in `downloads/`) and `--hekate ZIP` a release you have.

Unzip the installer at the root of the SD card, boot Hekate and flash the
`l4t.*` parts from its partition manager.

`/etc/fstab`, `/etc/hostname` and `/etc/hosts` come from
`config/overlay/common`: they are what makes one image that image, so they
stay out of the packages. Every other file nx-debian adds to the system is in
its packages, nxd-common and nxd-<variant> (see [packages.md](packages.md)).
The root filesystem is mounted by label, not by partition number.

## Autologin

When a user is created and the variant sets `NXD_AUTOLOGIN_SESSION`, the user
hook writes `/etc/lightdm/lightdm.conf.d/50-nxd-autologin.conf`: lightdm logs
that user straight into the session. `xfce` starts the XFCE session
(`xfce4-session`). The two Retrobox variants set it empty: the console starts
at retrobox-greeter (LightDM's greeter, no password), the same screen as its
lock screen, and the session is the one of `/etc/retrobox/greeter.ini`. The
hook warns when the session file is missing from `/usr/share/xsessions`.

With greetd instead (`mainline`), `NXD_AUTOLOGIN_SESSION` is the command that
starts the session: the hook writes `/etc/greetd/config.toml`, whose
`initial_session` starts it as that user at boot, and whose `default_session`
asks for a login (agreety) after a logout. `nxd-labwc` starts labwc.

The first user is also put in `adm` and `systemd-journal`, to read the logs
without sudo.

## Default user and hostname

A variant may fix its user with `NXD_DEFAULT_USER` and `NXD_DEFAULT_PASSWORD`
(an empty password means a passwordless account). With `NXD_PROMPT_USER=1`
(the desktop, `xfce`) a build at a terminal asks for the user name and the
password instead, and Enter keeps the defaults (`switch` / `switch`); one
without a terminal, like the CI, takes the defaults without asking. `retrobox` ships the user
`retrobox` with the password `retrobox`, so `nxd rootfs --variant retrobox`
asks nothing. `--user`/`--password-hash`/`--no-password` and `$NXD_PASSWORD`
override it, and `--no-user` builds without any account.

Because that password is public, `xfce` keeps `ssh.service` and `ssh.socket`
disabled (`NXD_DISABLE_UNITS`: the links are removed, the packages stay, so
`systemctl enable --now ssh` is all it takes). `retrobox` leaves ssh on, to work
on the console from a computer: change the password (`--user`,
`--password-hash`) before it joins a network you do not trust. Masked units
(`NXD_MASK_UNITS`) are different: they point to `/dev/null` and cannot be
started at all.

The hostname of every variant is `nintendo-switch`
(`config/overlay/common/etc/hostname` and `hosts`).

## Extra apt repositories

Besides Debian, the compat suite and the L4T repository, a variant can add apt
repositories of its own: `NXD_APT_REPOS` in its `config/variants/<name>.conf`
names files of `config/apt/repos/` (both images add `moonlight-l4t`, for
`moonlight-qt`). Each file sets:

| setting | what it is |
| :--- | :--- |
| `REPO_URL`, `REPO_SUITE`, `REPO_COMPONENTS` | the apt source |
| `REPO_KEY` | its key, a file of `config/keys`, kept in git like the L4T key |
| `REPO_KEY_FPR` | the key's fingerprint, checked before every build and spike |
| `REPO_KEY_URL` | where the key comes from: a build without the key stops with the `curl` command that fetches it |
| `REPO_LIST` | the package list of what it brings (`nxd spike` does not look for those in Debian) |
| `REPO_NEEDS` | packages of nx-debian (`packages/`) that what it brings needs: built for the variant and installed with it (`build-packages.sh --with`) |

The image keeps the source (`/etc/apt/sources.list.d/nxd-<name>.sources`), the
key (`/etc/apt/keyrings`) and the pins (`/etc/apt/preferences.d/20-nxd-<name>.pref`),
so `apt` updates what came from it. The pins give the repository priority 100:
it only provides what Debian and the L4T repository do not have. What it
brings (`REPO_LIST`) is installed with nx-debian's own packages, after the
rest, since it may need one of them.

Moonlight's repository is built for L4T Ubuntu, and its `setup.deb.sh` has
nothing for Debian, so the source is written by hand for Ubuntu 24.04
(`noble`), whose `moonlight-qt` depends on libraries Debian 13 has (the `t64`
names), except two Qt 6 libraries that Ubuntu names after its Qt 6.4
(`libqt6gui6t64`, `libqt6network6t64`): `nxd-qt6-compat` provides those
names on top of Debian's Qt 6.8 (`nxd spike` does not install nx-debian's
packages, so it reports them missing). The L4T Megascript (`megascript.list`, the
tools it checks for at every start) needs `software-properties-common`, which
Debian 13 dropped: it comes from the compat suite, with
`python3-software-properties` (`NXD_COMPAT_PACKAGES`).

## Packages from GitHub releases

Some components are not in any apt repository. A variant names a list of them
(`NXD_RELEASE_LIST`), `<name>.list` in the `usr/share/nxd/releases.d` folder of
one of nx-debian's packages (`packages/nxd-retrobox/root/usr/share/nxd/releases.d/retrobox.list`),
one `owner/repo` per line (`#` comments allowed): the same list `nxd-update`
reads on the console to update them. `scripts/fetch-releases.sh` downloads
them before the build:

- the latest release that GitHub does not mark as a pre-release is used, and a
  repository that has none stops the build. `--prereleases` (`nxd rootfs`,
  `nxd build`, `nxd container build`, `NXD_PRERELEASES=1`, the `prereleases`
  input of the build workflow) takes the newest release of each repository,
  pre-release or not, never a draft: Retrobox keeps adding features, and its
  releases lag behind until it is finished. The fetch log says which ones are
  pre-releases, and the workflow marks the GitHub release it publishes as a
  pre-release when it was built that way;
- per repository it picks the `.deb` for `NXD_ARCH` (`arm64`), else the one
  for `all`; one tagged for this Debian (`NXD_RELEASE_TAG_RE`, by default
  `debian13` or `trixie`) wins over a generic one, other distributions' are
  ignored, `-dbgsym` packages are never taken;
- the release must have a `SHA256SUMS` asset, and every `.deb` is checked
  against it; a release without one, or a mismatch, stops the build;
- `$GITHUB_TOKEN`, if set, is sent to the API (it is forwarded into the
  container) to avoid the anonymous rate limit.

They are installed with `apt-get install --no-install-recommends` after the
main package list, so their dependencies come from Debian. `--releases-dir D`
uses the `.deb` files in `D` instead (offline builds, tests), and
`--no-releases` skips them.

`retrobox` installs `retrobox-core`, `retrobox-system-settings` and
`retrobox-session-openbox` (from retrobox-system-settings' releases: not its
labwc session), `retrobox-mangohud`, `retrostation` (EmulationStation; its package
provides and replaces `retrobox-emulationstation`) and
`retrobox-overlay`. lightdm logs the user into the `retrobox-openbox` session
(`/usr/share/xsessions/retrobox-openbox.desktop`, from
retrobox-session-openbox), which first runs the steps of
`/etc/retrobox/session.d` (nxd-retrobox's
`50-nxd-emulationstation`, below), then Openbox with the console's `rc.xml`
(the volume and power keys) and, once it is up, the picom compositor (`picom -b
--config /dev/null --backend glx --vsync`: vsync against tearing, and
compositing for the overlay's translucency over a game; no config file, so none
of the shadows and fades of `/etc/xdg/picom.conf`) and `retrobox &`. They are
files of packages, not of the user's home, so an update reaches every console.

The compositor does not survive a suspend: left running, the screen is black
(or misdrawn) on the resume, and only killing picom brought it back.
`nxd-retrobox`'s `/usr/lib/systemd/system-sleep/nxd-picom` closes it before a
suspend and reopens it after it — as the user that ran it, with the environment
and the invocation that ran it (the graphics environment of the session that was
open at the suspend) — but only when it was running at the suspend: a session
without a compositor, a desktop one for example, is left alone. It reopens it in
a transient service of its own, `nxd-picom-resume` (as the user, without `-b`, a
second after the resume): started by the hook itself, picom was in
`systemd-suspend.service`'s cgroup, which systemd empties when that service
ends, a moment after the resume, and the session was left without a compositor
(no vsync: tearing). Before the suspend it is killed outright (SIGKILL): it took
half a second to end after SIGTERM, all of it added to the time before the
system freezes. The console suspends with retrobox-greeter's lock screen up:
`retrobox-power-manager` (from the greeter package, started by the session's
step `70-retrobox-power-manager`) asks LightDM to lock before the suspend
(`lock_with = auto` in `/etc/retrobox/greeter.ini` picks it in a LightDM
session), the greeter comes up on its own VT and X server, and A at the resume
goes back to the session, where picom is running again.
The image's hook `config/hooks/retrobox/30-retrobox-polkit.sh` writes the
console's polkit rule for the user (`retrobox-polkit-rule`): power off, reboot,
and the time zone and keyboard layout that EmulationStation's console mode sets
through `retrobox-system-settings`. Their Recommends are not installed; add the ones you want
(for example the PySide6 settings window) to `config/packages/retrobox.list`.

## Building the installers (`nxd build`)

```
sudo ./nxd build                          # every variant, here
sudo ./nxd build --variant retrobox       # one of them
sudo ./nxd container build --clean        # the same, in a container
sudo ./nxd build --skip-rootfs            # only re-image the rootfs.tar that is there
sudo ./nxd build --variant xfce -- --user manu   # options after -- go to nxd rootfs
```

For each variant it runs `nxd rootfs`, `nxd inspect` (a failure there is only a
warning) and `nxd image`, then puts in `dist/` (`--dist`, `$NXD_DIST_DIR`):

- `switch-debian-13-trixie-<variant>-installer.zip`, or `-installer-hekate.zip` when
  Hekate is in it (the prefix is
  `$NXD_DIST_PREFIX`),
- `...-<variant>-packages.txt`, the package list of the image,
- `...-<variant>-report.txt`, the `nxd inspect` report,
- one `SHA256SUMS` of the lot.

`--clean` deletes each `rootfs.tar` once its installer is made, which matters on
a small disk; `--require-hekate` implies `--with-hekate` and fails instead of warning when
Hekate cannot be downloaded; `--size`, `--with-hekate`, `--hekate` and
`--no-hekate` are those of `nxd image`.
It warns when an installer reaches 2 GiB, which GitHub does not take as a
release asset.

## Continuous integration and releases

`.github/workflows/build.yml` is the same command on a native arm64 runner
(`ubuntu-24.04-arm`, so no qemu), one job per variant, in the same container
anyone can use. It starts:

- by hand, from Actions, *Build images*, *Run workflow*: `variant` is `all` or
  the name of one; it only builds;
- when a tag `vX.Y` or `vX.Y.Z` is pushed: it builds everything and publishes
  the release of that tag (only `vX.Y` and `vX.Y.0` are full releases, any
  other `vX.Y.Z` is a pre-release); any other `v*` tag fails.

The installers are kept as workflow artifacts for 14 days whether or not a
release is made. A release is made only if every variant built, by
`.github/scripts/publish-release.sh` (a copy of the Retrobox repositories'):
one `SHA256SUMS` for all the files, the pushed tag, and the notes GitHub
generates from the commits since the previous release. Nothing else is needed: the
workflow's own `GITHUB_TOKEN` creates the release and lifts the rate limit of
the GitHub API calls (the Hekate download and the Retrobox packages).

Adding a variant is adding `config/variants/NAME.conf`: both the matrix of the
workflow and `nxd build` pick it up.

## Patches live in this repository

What the images need beyond what the packages bring is kept here, never in
another repository, and is applied by the build:

- `packages/nxd-common/` and `packages/nxd-<variant>/`: every file nx-debian
  adds to the system (services, the lightdm and Retrobox configuration, the
  Openbox session, `nxd-update`...), as packages the image installs and
  `nxd-update` keeps up to date ([packages.md](packages.md));
- `config/overlay/common/`: the few files that make one image that image
  (`/etc/hostname`, `/etc/hosts`, `/etc/fstab`), copied in as they are, and
  `config/overlay/<layer>/` for the variants that still keep files there
  (the mainline ones);
- `config/hooks/*.sh`: scripts run inside the image for every variant, in name
  order; `config/hooks/<layer>/*.sh` run after those, for the variant's
  layers only. A variant's layers are its own name, or the list of its
  `NXD_LAYERS` (`retrobox-mainline`: `mainline retrobox`): the names under
  which its overlay, firmware list (`config/firmware/<layer>.list`), hooks and
  package (`packages/nxd-<layer>`) are looked for;
- `config/packages/*.list`, `config/variants/*.conf`: what is installed, what
  is left out (`NXD_PATH_EXCLUDES`), which units are masked or disabled.

A hook that needs something decided at build time gets it as a file in
`/tmp` that the hook deletes (`nxd-user`, `nxd-mask`, `nxd-preload`, `nxd-emulators`...).

## lightdm and the Switch's seat

lightdm 1.32 (Debian 13) starts X only on a seat that logind marks graphical,
and `seat0` is not on the Switch: the service stays active with no X server
and the screen is black (`loginctl show-seat seat0 -p CanGraphical` says
`no`; `systemctl status lightdm` shows no process but lightdm itself).
`/etc/lightdm/lightdm.conf.d/10-nxd-seat.conf` (nxd-common) sets
`logind-check-graphical=false`, in the `[LightDM]` section: in `[Seat:*]` the
option is ignored. If the screen is still black after that, the logs are
`/var/log/lightdm/lightdm.log` and `x-0.log`.

## The Retrobox image: ROMs on the SD card, preloaded content, a gamepad that is a gamepad

- **ROMs, BIOS and saves on the SD card.** `nxd-sdcard.service`
  (nxd-retrobox: `/usr/lib/systemd/system/nxd-sdcard.service`, enabled when
  the package is installed, and `/usr/sbin/nxd-sdcard`)
  mounts the FAT32 partition of the card in `/sdcard`, writable for the user of
  the image, before the session starts, and creates `/sdcard/retrobox/{roms,bios,saves}`.
  `retrobox.ini.d/50-nxd.ini` points `roms_dir`, `saves_dir` and `bios_dir`
  there, so the files are the ones hekate, Android and the PC see too.
  - **Which partition.** Not a name or a number (they change from one card to the
    next): a `vfat` partition of the disk the system booted from (`exfat` if
    there is none; the L4T kernel has both). With several,
    the one with hekate's folders (`bootloader`, `switch`, `atmosphere`) wins, else
    the biggest. `/etc/nxd/sdcard.conf` can name it instead
    (`SDCARD_DEVICE=LABEL=...`, `UUID=...`, `PARTUUID=...` or `/dev/...`).
    `tests/sdcard.sh` checks the choice with the output of `lsblk` of several layouts.
  - **If there is none** (or it does not mount), `/sdcard` stays a folder of the
    root filesystem and the files go there: Retrobox keeps working, but the files
    are not on the card. The journal says so (`journalctl -u nxd-sdcard`).
  - **Other mounts of the partition.** The options of a FAT mount are the
    partition's, the ones of its first mount, and the mainline image's
    initramfs mounts it first (`/.boot`, and `/boot/switchroot`, the folder of
    the kernel's files) with root's. So `nxd-sdcard` unmounts those, mounts the
    card in `/sdcard` with the user's options, and mounts `/.boot` and
    `/boot/switchroot` again as binds of it: one mount, one set of options.
    The partition is not checked while it is mounted, either. If it cannot be
    mounted for the user, it is mounted as it was and the journal says so.
  - **Mount options:** `uid`/`gid` of the user, `umask=0022`, `flush` (writes go
    out early: the card is taken out and the console turned off without
    asking), `noatime`, `nosuid`, `nodev`, `quiet`, `utf8` (not `iocharset=utf8`: the L4T
    kernel has no `nls_utf8`). `fsck.vfat -a` (`dosfstools`) runs first, only
    when the FAT's dirty bit says the last shutdown did not unmount it, and for
    two minutes at most (a whole check of a big card takes much longer, and the
    session waits for the mount; the unit gives up after four minutes in any
    case).
  - **Shutdown:** the unit is ordered before `systemd-user-sessions.service`,
    so it is unmounted after every session has ended. Whatever still holds the
    card is asked to end (`fuser`); if it is still busy, it is made read-only,
    which clears the dirty bit as well.
  - **FAT32 limits:** no file of 4 GiB or more (some GameCube, Wii and PS2 images:
    use a compressed format, `.rvz`, `.chd`...), no symbolic links, no Unix permissions,
    names that differ only in case are the same. Retrobox's configuration, state, themes,
    bezels, shaders and emulators stay in the home of the user (ext4), where
    Retrobox puts them by default, so only what is big and the user brings is on the card.
  - Flashing a new image replaces the root partition and keeps the card's FAT32
    partition: the ROMs, BIOS and saves survive, the rest (home) does not.
- **Content in the image.** Retrobox downloads its default theme
  (es-theme-iconic), the RetroBat bezels and its shaders the first time it
  starts. The hook runs Retrobox's downloader
  (`python3 -m retrobox.startup.downloads`, not `retrobox --download`, which
  the 0.6 release does not have) for the names in `NXD_PRELOAD` as the user,
  while the image is built, and records the packages as offered, so
  the first start has nothing left to fetch. They are the latest commit of
  their GitHub repositories at build time. `nxd rootfs --no-preload` (or
  `nxd build -- --no-preload`) skips it, for a quick build or without network:
  Retrobox then downloads them at its first start, as it always did. The
  bezels count in the size of the image and of the installer: look at the size
  `nxd build` prints (a release asset cannot reach 2 GiB).
- **RetroArch in the image.** `NXD_EMULATORS="retroarch"` makes
  `config/hooks/retrobox/20-retrobox-emulators.sh` run Retrobox's own installer
  (`/opt/retrobox/tools/emulators/retroarch.sh -i`) as the user of the image,
  into `~/.local/share/retrobox/emulators`. On aarch64 that is the libretro buildbot's
  `retroarch` binary, its assets (about 240 MiB compressed: assets, cheats,
  database, slang shaders, overlays...) and the base cores
  (`retrobox.cores.BASE_CORES`, 25 cores, 39 MiB compressed); flycast is built
  from source, because the buildbot's build does not work on the desktop
  OpenGL RetroArch. Every other core is downloaded on demand, from RetroArch's
  menu or EmulationStation's Content Downloader, into the same place.
  - The installer would use `sudo apt-get`, which the image does not need, so
    what it asks for is installed beforehand: the libraries of the binary are in
    `config/packages/retrobox.list`, and the hook installs the build tools
    (`build-essential git cmake unzip curl 7zip`) for the build and purges
    them, with everything they brought, once the emulators are installed.
    The OpenGL headers flycast includes (`GL/gl.h`) are unpacked from the
    `libgl-dev` and related packages into a temporary folder and found through
    `CPATH`, not installed: `libgl-dev` needs `libx11-dev`, and the L4T
    repository has its own `libx11-dev`, tied to its own `libx11-6`, which apt
    cannot solve next to Debian's.
  - It needs a retrobox-core that has the binary install for aarch64 (the
    commit after `v0.7.1`, which is a pre-release: build with `--prereleases`
    until a release has it). With an older one the hook warns that RetroArch
    is not in the image and goes on, instead of compiling it for the CPU that
    builds the image (`-march=native`) and crashing on the Switch; Retrobox
    offers to install it at the first start.
  - It needs network and makes the build slower (the flycast compile).
    `nxd rootfs --no-preload` (and `nxd build -- --no-preload`) skips it with
    the rest of the preload; RetroArch is then installed from Retrobox's setup
    screen at the first start.
  - Expect the installer to grow by roughly 0.3 GiB compressed; `nxd build`
    prints the size and warns from 2000 MiB.
- **A console, with the Nintendo layout.** The drop-in
  `etc/retrobox/retrobox.ini.d/50-nxd.ini` sets `[core] console_mode = true`:
  EmulationStation cannot be quit (QUIT opens the restart / suspend / shut down
  menu, with no "quit EmulationStation"), nor closed with Alt+F4. The default
  `~/.config/retrobox/frontend/.emulationstation/es_settings.cfg`, which the
  session copies from `/usr/share/nxd/retrobox/emulationstation` when the user
  has none
  sets `InvertButtons`, EmulationStation's "Switch confirm & cancel buttons":
  the east button confirms and the south one goes back, as on Nintendo pads,
  in EmulationStation, RetroArch's menus and the setup screen alike. Both are
  defaults: the first is a system layer that a user's `retrobox.ini` overrides,
  the second is part of the image, and EmulationStation rewrites it when the
  user changes it, so their choice stays.
- **Text size.** The same `es_settings.cfg` sets EmulationStation's
  `FontScale` (the theme's text) and `MenuFontScale` (its menus) to 1.25:
  the screen of the Switch is small, mostly the Lite's. They are the "theme font
  scale" and "menu font scale" of its interface settings, and EmulationStation
  rewrites them if the user changes them. The overlay takes the sizes of its
  text from the menu theme EmulationStation exports, so it follows.
- **Default pad, keyboard, volume and power buttons.**
  - `es_input.cfg` in the same folder has the Switch Lite pad
    (`Nintendo Switch Lite Gamepad`, Home as `hotkey`) and a keyboard. The
    keyboard entry matters: the volume and power buttons reach X as keys, and
    EmulationStation opens its keyboard setup when it sees keys of a keyboard
    that has no configuration.
  - The session's Openbox `rc.xml` takes those keys before EmulationStation
    does: volume up / down / mute run retrobox-session-openbox's
    `retrobox-volume`, which hands them to `retrobox-overlay --volume` (the
    same steps, and the volume toast the image turns on in
    `/etc/retrobox/overlay.ini`), or else does them itself (steps of 5 %,
    `wpctl` or `pactl`), and the power key is only grabbed.
  - The power button: in the session, the step `61-nxd-power-button` runs
    `/usr/share/nxd/retrobox/power-button` under a `handle-power-key`
    and `handle-suspend-key` inhibitor (the Switch's button,
    `max77620_onoff`, sends `KEY_SLEEP`, logind's suspend key): a tap suspends (standby), holding it 0.65 s opens the
    overlay's power options (`retrobox-overlay --power`: sleep, restart, turn
    off) without waiting for the release; the press that wakes the console up
    is ignored. With `retrobox-power-manager` running (retrobox-greeter, started
    by its step `70-retrobox-power-manager`) a tap only suspends: logind tells
    it, it asks LightDM to lock (the greeter on its own VT), the lock screen owns
    the screen from then on (it turns it off itself, by `bl_power`), and the
    suspend follows when it is up. Without it,
    on a tap the backlight goes off at once (`bl_power`, which
    nxd-common's udev rule `70-nxd-backlight.rules` lets the video group
    write; X's DPMS does nothing on the Switch). Without the session (or the inhibitor), logind does it
    (`etc/systemd/logind.conf.d/10-nxd-power.conf`, with
    `PowerKeyIgnoreInhibited=no` and `SuspendKeyIgnoreInhibited=no` so that
    the inhibitor counts): a tap
    suspends, five seconds power off. A suspend waits a quarter of a second
    at most for the programs that asked to be told first
    (`InhibitDelayMaxSec=250ms`, same file): NetworkManager made every
    suspend wait 1.2 s to disconnect the Wi-Fi. Where retrobox-greeter is
    installed its `50-retrobox-power-manager.conf` (6 s) wins over that: the
    suspend waits for the greeter to be up, a couple of seconds. Standby works on the Switch's 4.9
    L4T kernel; the built-in controllers' driver (`joycon_serdev`) lets go
    of them before a suspend and takes them again after it
    (`/usr/lib/systemd/system-sleep/nxd-joycon`, nxd-common): suspended with
    it, they sometimes did not answer at the resume for 14 s and more ("Did
    not receive init response"), bound again they shake hands in 0.1 s;
    the sound stops as soon as a suspend starts
    (`/usr/lib/systemd/system-sleep/nxd-audio`, nxd-common, suspends every
    output of every user's PulseAudio, which drops the sound card's buffer:
    frozen, PulseAudio no longer feeds the card, but the card played the
    second or two of sound it had until its driver was suspended; after the
    resume it wakes them, and for ten seconds suspends and wakes again any that
    stayed suspended, because the card's driver may not be back when PulseAudio
    first reopens it, and the sound then did not come back: `journalctl -t
    nxd-audio` says when one never came back); the backlight goes off as soon as a suspend starts and comes back at the
    resume (`/usr/lib/systemd/system-sleep/nxd-backlight`, nxd-common:
    suspending the devices takes about 1.4 s and the display is among the
    last ones, so the screen stayed lit that long after the tap), unless
    retrobox-greeter's lock screen is up: then it is what that second and a
    half shows.
  - The compositor is closed across the suspend and reopened at the resume
    (`/usr/lib/systemd/system-sleep/nxd-picom`, above): left running, the
    screen is black on the resume.
  - Joy-Cons have no default mapping yet.
- **No gamepad-as-mouse.** The mouse mode of the pad is the
  `switch-joystick-mouse` package and the `xserver-xorg-input-joystick` driver: they
  are in the `joystick` package list, which only the desktop uses. In the
  Retrobox image the pad is only a gamepad (the overlay does the key mapping),
  and the Xorg configuration that attaches the joystick driver is not
  installed even if some package brings it (`NXD_PATH_EXCLUDES`).
