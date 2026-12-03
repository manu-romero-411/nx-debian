# The mainline variant

An image with a mainline kernel and the open graphics stack (nouveau and tegra
in Mesa, NVK for Vulkan), next to the L4T variants. It is developed in the
`mainline` branch; `main` stays on L4T. Why it is a separate variant, and when
it replaces them, is in [decisions.md](decisions.md).

The aim is modest: an image that works for the maintainer's own use (Retrobox
and the desktop on a Switch Lite), built from the work of others. nx-debian
does not maintain a kernel tree of its own: it pins someone else's tree and
keeps a small patch set on top.

```sh
./nxd variants --all                         # it is listed as experimental
./nxd kernel                                 # the kernel, as .deb packages
./nxd mesa                                   # nxd-mesa (on Debian trixie arm64)
sudo ./nxd rootfs --variant mainline         # the rootfs builds
sudo ./nxd image --variant mainline          # refused: no boot path yet
```

The CI builds the kernel and Mesa on arm64 runners whenever their files change
on this branch (`.github/workflows/kernel.yml`, `mesa.yml`), and keeps the
packages as artifacts.

## How it differs from the L4T variants

| | L4T variants | mainline |
| :--- | :--- | :--- |
| Kernel | 4.9.140-l4t (`switch-bsp`) | mojyack's Tegra210 tree (linux-next), `nxd kernel` |
| GPU, GL | NVIDIA 32.3.1, Xorg 1.20 pinned | Mesa (`nxd-mesa`): nouveau renders, tegra displays |
| Vulkan | NVIDIA 32.3.1 | NVK (`nxd-mesa`) |
| Video decoding | NVIDIA multimedia (`nvv4l2`) | NVDEC as a stateless V4L2 decoder |
| X server | Xorg 1.20 from L4T | Debian's, modesetting |
| Repositories | Debian + L4T (+ bookworm compat) | Debian with non-free-firmware |
| Clocks, fan | nvpmodel profiles | kernel (devfreq, thermal) |
| cgroup | v1 (`SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE`) | v2 |

`NXD_L4T=0` in the variant turns off the L4T key, source and pins, and the
compat suite; `NXD_COMPONENTS` gives the Debian components.

## The sources

**Kernel**: [mojyack/linux](https://github.com/mojyack/linux), branch
`t210-develop`, pinned in `config/kernel/source.conf`. It is linux-next with
about 220 Tegra210 and Switch patches, nearly all written to go upstream
(bindings, MAINTAINERS entries): the panel, the Joy-Con rails (serdev), NVDEC,
the USB-C controller, and some 40 nouveau fixes for GM20B (compression, L2,
big pages, VM_BIND, devfreq, suspend). Its author measured it against L4T on an
Erista: equal or faster everywhere, GL 4.3, GLES 3.2, Vulkan 1.3
([benchmark](https://github.com/mojyack/gentoo-note/blob/main/misc/nx/docs/benchmark-20261026.md)).
**It supports Erista (V1) only.**

`nxd kernel` merges `config/kernel/switch.config` over arm64's defconfig and
stops if an option of the fragment does not take. Patches of our own go in
`config/kernel/patches/`.

**Mesa**: [mojyack/mesa](https://gitlab.freedesktop.org/mojyack/mesa), branch
`t210-develop` (`config/mesa/source.conf`), built in Debian trixie as
`nxd-mesa`. It installs in `/opt/nxd-mesa`, next to Debian's Mesa: ld.so finds
it first (`/etc/ld.so.conf.d/00-nxd-mesa.conf`) and NVK is registered as
`/usr/share/vulkan/icd.d/nxd_nouveau_icd.json`. Removing the package gives
Debian's Mesa back.

**Boot**: mojyack's [u-boot](https://github.com/mojyack/u-boot) and
[ATF](https://github.com/mojyack/gentoo-note/tree/main/misc/nx/patches/switch-atf)
read `/boot/extlinux/extlinux.conf` from the root partition (marked legacy
bootable): `Image`, the DTB and the command line, no initramfs.

**Firmware** not in linux-firmware: `nvidia/tegra210/nvdec.bin`
(`nvhost_nvdec020_ns.fw`) and `nvidia/tegra210/vic04_ucode.bin`, taken from
L4T R32.7.6; the Bluetooth `BCM4356A3.hcd` and the board's
`brcmfmac4356-pcie.nintendo,switch.txt`. Which package of ours carries them
(or downloads them on the first boot) is still to decide.

## The Switch Lite (Mariko)

The Lite, the V2 and the OLED have the Tegra210B01, which neither mainline nor
mojyack's tree supports. What exists, as of December 2026:

- Aaron Kling's series "arm64: tegra: Add Tegra210B01 support" on the LKML
  (clock and reset, DFLL, PMC, fuse and speedo, soctherm, XUSB), in review since
  2025. Parts are landing: fuse/speedo in the SoC pull of 7.4, PMC accepted.
- [Linux-NX](https://gitlab.com/l4t-community/kernel/linux-nx) (l4t-community,
  6.18), which has Mariko and the Switch's device trees, Lite (`vali`) included.
- [x1SteamOS](https://github.com/Garyu-tt/x1SteamOS) patches Linux-NX for a
  Lite: it boots from Hekate with USB networking and SSH, but Wi-Fi fails (the
  PCIe link does not come up) and 3D fails (Mesa crashes in `glClear`); it is
  not a daily driver.
- [tegra-dts-t21x-nx](https://github.com/SylveonDeko/tegra-dts-t21x-nx): the
  device trees of every model for mainline.

The plan for the Lite is to put the Mariko layer of Linux-NX (clocks, PMC,
fuse, the `tegra210b01*` device trees) as patches in `config/kernel/patches/`
over mojyack's tree, which has the GPU and the drivers, and to build
`tegra210b01-vali.dtb` alongside. The device tree has to be adapted to the
bindings of mojyack's tree (panel, Joy-Con rail, GPU interconnects): the
Erista one is not a Mariko one.

## Phases

### 0. The rootfs (done)

`nxd rootfs --variant mainline` builds Debian with Debian's kernel, Mesa and
the XFCE desktop, without L4T. `nxd image` refuses it.

### 1. Kernel and Mesa packages (done, not yet booted)

`nxd kernel` and `nxd mesa`, with their CI. The kernel's configuration is
checked and its Switch drivers, tegra-drm and nouveau compile; the full build
and Mesa are checked by the CI only.

### 2. The Mariko layer

The patches of the section above, then `tegra210b01-vali.dtb` in
`NXD_KERNEL_DTBS`. Done when the kernel builds with them.

### 3. Boot on the Lite

- The variant installs the kernel package and `nxd-mesa` instead of Debian's
  kernel and Mesa (`kernel-debian.list`, `mesa.list`).
- `nxd image` gets a second boot path for variants without L4T: mojyack's
  u-boot and ATF, an `extlinux.conf`, the root partition marked bootable.
- No serial console on a Lite: the first boots are debugged over USB gadget
  networking (SSH), and pstore (ramoops) keeps the log of a crash.

Done when: the panel, the SD card as root, a login over USB.

### 4. Hardware

| Part | Driver | Erista (mojyack) | Lite |
| :--- | :--- | :--- | :--- |
| Display panel (DSI) | tegra-drm, panel-nintendo-switch | works | to check |
| Touch screen | stmfts | works | to check |
| Controls (Joy-Con rails, Lite's built-in pad) | joycon (serdev) | works | to check |
| Wi-Fi, Bluetooth (BCM4356) | brcmfmac, hci_bcm | works | PCIe link down in x1SteamOS |
| Audio (RT5639) | tegra210 AHUB, rt5640 | works | to check |
| Battery, charger | max17042, bq24190 | works | to check |
| USB-C, dock (DP alt mode) | bm92txx | works | no dock on a Lite |
| Video decoding | NVDEC (V4L2 stateless) | works | to check |
| Fan, thermal | pwm-fan, soctherm, tmp451 | works | to check |
| Suspend | | works | to check |

What is lost for good: nvpmodel and its indicator (the kernel drives the
clocks) and the kernel patches of `patches/kernel/` (they are for 4.9). The
L4T multimedia packages go too; Moonlight and players decode through NVDEC
with an ffmpeg that has the V4L2 request API (mojyack carries the patches).

### 5. GL, Vulkan and the session

kmscube, glmark2-es2 and vkcube with `nxd-mesa`, then the XFCE session on
Xorg's modesetting driver, then Retrobox.
