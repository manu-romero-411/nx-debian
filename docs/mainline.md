# The mainline variant

An image with a mainline kernel and the open graphics stack (nouveau and tegra
in Mesa, NVK for Vulkan), next to the L4T variants. It is developed in the
`mainline` branch; `main` stays on L4T. Why it is a separate variant, and when
it replaces them, is in [decisions.md](decisions.md).

The aim is modest: an image that works for the maintainer's own use (Retrobox
and the desktop on a Switch Lite), built from the work of others. nx-debian
does not maintain a kernel tree or a Mesa of its own: it pins those of L4S and
builds them as Debian packages.

```sh
./nxd variants --all                         # it is listed as experimental
./nxd kernel --output debs                   # kernel packages, uImage, nx-plat.dtimg
./nxd mesa --output debs                     # nxd-mesa (on Debian trixie arm64)
sudo ./nxd rootfs --variant mainline --debs debs
sudo ./nxd image --variant mainline          # the installer, as for L4T
```

The CI builds the kernel and Mesa on arm64 runners whenever their files change
on this branch (`.github/workflows/kernel.yml`, `mesa.yml`), and keeps the
results as artifacts: unzip both into one directory and pass it to `--debs`.
`--debs` skips headers and `linux-libc-dev`, and the variant refuses to build
without a `linux-image-*` and `nxd-mesa` (`NXD_REQUIRED_DEBS`). In a container
(`nxd container ...`) the directory must be inside the repository, the only
one the container sees; `downloads/` and `dist/` are ignored by git.

Flashing it replaces the installed Debian: Nyx has one L4T partition. Its boot
files go to `/switchroot/debian-mainline/` with their own Hekate entry, so
those of the L4T install stay on the card.

## How it differs from the L4T variants

| | L4T variants | mainline |
| :--- | :--- | :--- |
| Kernel | 4.9.140-l4t (`switch-bsp`) | Linux-NX 7.4 (l4t-community), `nxd kernel` |
| GPU, GL | NVIDIA 32.3.1, Xorg 1.20 pinned | Mesa (`nxd-mesa`): nouveau renders, tegra displays |
| Vulkan | NVIDIA 32.3.1 | NVK (`nxd-mesa`) |
| Video decoding | NVIDIA multimedia (`nvv4l2`) | to check |
| X server | Xorg 1.20 from L4T | Debian's, modesetting |
| Repositories | Debian + L4T (+ bookworm compat) | Debian with non-free-firmware |
| Clocks, fan | nvpmodel profiles | kernel (devfreq, thermal) |
| cgroup | v1 (`SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE`) | v2 |

`NXD_L4T=0` in the variant turns off the L4T key, source and pins, and the
compat suite; `NXD_COMPONENTS` gives the Debian components.

## The sources

Kernel and Mesa come from the same project, L4S (Linux 4 Switch,
l4t-community), which ships them together in its Fedora images and supports
the Lite.

**Kernel**: [Linux-NX](https://gitlab.com/l4t-community/kernel/linux-nx),
branch `nx/v7.4` (7.4-rc1), pinned in `config/kernel/source.conf` and
configured with its own `nintendo_switch_defconfig`. It has Erista and Mariko
(Aaron Kling's Tegra210B01 series: clocks, PMC, fuse, EMC with ACTMON), the
device trees of every model (`tegra210b01-vali.dts` is the Lite), the Joy-Con
rails (`joycon-serdev`), the panel (`panel-nx-dsi`), the Mariko Wi-Fi fixes and
the GM20B work in nouveau (devfreq, L2 and page table fixes, interconnects).
`config/kernel/switch.config` adds only what the images need on top (Bluetooth
pads); `nxd kernel` checks every line of it after the merge. Patches of our
own go in `config/kernel/patches/`:

- `0001-bm92txx-otg-host-role.patch`: the USB-C PD driver only sourced VBUS
  and took the host role on a plug alert, which the Lite's chip often does
  not raise for an OTG adapter, so the port bounced between host and none
  every two seconds and nothing behind the adapter enumerated. It keeps VBUS
  and the host role while an OTG device is reported, and logs each VBUS
  change and disconnect with its caller.
- `0002-vali-bm92t-irq-pullup.patch`: on the Lite, a pull-up for the PD
  chip's interrupt line (PK4), as x1SteamOS has.
- `0003-otg-path-logging.patch`: logs the PD chip and BQ24193 registers along
  the OTG path. To drop once USB works.
- `0004-vali-otg-vbus-from-5v3.patch`: Horizon powers OTG VBUS on the Lite
  from the 5V3 rail (GPIO X3, `Vdd5V3En`, "OTG VBUS Power" on Switchbrew),
  the PD driver's `vbus-source` supply, not from the BQ24193 boost. The Lite's
  PD node loses its `vbus-supply` (the boost), which the driver now treats
  as optional.

Besides the `.deb` packages, `nxd kernel` writes the two boot files of the
Switchroot boot stack: `uImage` (mkimage, load address 0x80200000) and
`nx-plat.dtimg`, an Android DT table image (`scripts/mkdtimg.py`, checked in
the CI against AOSP's `mkdtboimg.py`) with one device tree per model and the
ids `boot.scr` looks for: ODIN (the V1, and the Mariko V2 with revision 0xb01),
VALI (the Lite), FRIG (the OLED). The recipe is L4S's (`l4s-pipeline`,
`scripts/kernel/nouveau.sh`).

**Mesa**: Mesa 26.2.6 with the 47 patches of L4S's Mesa package
([fedora-copr/mesa](https://gitlab.com/l4t-community/gnu-linux/fedora-copr/mesa):
NAK and NVK on SM50/SM53, nouveau fences, the tegra wrapper, zink), both pinned
in `config/mesa/source.conf`, built in Debian trixie as `nxd-mesa`. It installs
in `/opt/nxd-mesa`, next to Debian's Mesa: ld.so finds it first
(`/etc/ld.so.conf.d/00-nxd-mesa.conf`) and NVK is registered as
`/usr/share/vulkan/icd.d/nxd_nouveau_icd.json`. Removing the package gives
Debian's Mesa back.

**Boot**: the same Switchroot boot stack as the L4T images. Hekate loads
`bl31.bin` and `bl33.bin` (u-boot), which runs `boot.scr` from
`/switchroot/<name>/`; the script loads `uImage`, `nx-plat.dtimg` and
`initramfs`. The Hekate entry has `mainline=1`. L4S publishes this stack for
mainline as `switchroot-fedoranouveau-boot.zip` (`l4s-pipeline`, job
`bootstack_full_fedoranouveau`); its `bl31.bin`, `bl33.bin` and `boot.txt` are
kept in `config/boot/mainline/` (its README says where each comes from). The
initramfs is [l4t-initramfs](https://gitlab.com/l4t-community/kernel/l4t-initramfs),
the same for both kernels: `nxd image` downloads it and checks it against
`NXD_MAINLINE_INITRAMFS_SHA256`. `uImage` and `nx-plat.dtimg` are made by
`nxd image` from the kernel package installed in the rootfs
(`/boot/vmlinuz-*`, `/usr/lib/linux-image-*/nvidia/*.dtb`), the same way
`nxd kernel` makes them.

**Firmware** not in linux-firmware: L4S's kernel package installs files in
`nvidia/tegra210/` and `nvidia/tegra210b01/` (NVDEC, VIC, the GPU of Mariko),
taken from NVIDIA's L4T R32.7.6, and there is the Bluetooth `BCM4356A3.hcd`.
Which ones the variant needs, and which package of ours carries them, is to
check against `tegra-linux-mainline` (L4S's Fedora kernel package).

The ones found so far are listed in `config/firmware/mainline.list`: `nxd
rootfs` downloads each package at its pinned hash and copies the file in. The
Mariko's XUSB firmware (`nvidia/tegra210b01/xusb.bin`, without which there is
no USB) is `tegra21x_xusb_firmware` of `nvidia-l4t-xusb-firmware` 32.7.6, the
only XUSB firmware of R32.7.6. The XHCI driver is a module
(`config/kernel/switch.config`): built in, it probes from the initramfs,
before the rootfs with the firmware is mounted.

Other trees looked at: [mojyack's](https://github.com/mojyack/linux) (Erista
only; the best measured stack on a V1,
[benchmark](https://github.com/mojyack/gentoo-note/blob/main/misc/nx/docs/benchmark-20261026.md))
and [x1SteamOS](https://github.com/Garyu-tt/x1SteamOS) (Linux-NX 6.18 on a
Lite, without Wi-Fi or 3D, before the 7.4 work).

## Phases

### 0. The rootfs (done)

`nxd rootfs --variant mainline` builds Debian with the XFCE desktop, without
L4T.

### 1. Kernel and Mesa packages (done)

`nxd kernel` and `nxd mesa`, with their CI. The kernel builds from Linux-NX
with the Lite's device tree; L4S's patches apply on Mesa 26.2.6, and the Mesa
build itself is checked by the CI only.

### 2. Boot on the Lite (boots to XFCE)

The first boot on a Lite reached the XFCE desktop: kernel, initramfs, SD card
root, panel, touch screen and Xorg work. The panel is a portrait one mounted
sideways; the console follows the device tree (`rotation = <270>`), Xorg's
modesetting does not, so `config/overlay/mainline` rotates the `DSI-1` output.
USB did not work: the XUSB firmware above was missing, and then the PD
driver kept dropping the host role (the patch above). With both fixed, OTG
host still fails: the BQ24193 boost sources VBUS (REG08 in OTG mode, no
fault), but within a second the PD chip reports every register cleared and
a pull, then detects the device again, in a loop. The boost should not be
on at all on the Lite: see `0004` above.


- The variant installs the kernel package and `nxd-mesa` (`--debs`); Debian's
  Mesa stays underneath, without its own NVK.
- `nxd image` writes the boot files described above and `mainline=1` in the
  Hekate ini. The rest of the path (FAT32 parts, the SWR-DEB label) is the L4T
  one. The entry has `fbconsole=0`, so the kernel log shows on the panel.
- No serial console on a Lite: the first boots are debugged over USB gadget
  networking (SSH), and pstore (ramoops, where Hekate looks for it) keeps the
  log of a crash.

Done when: the panel, the SD card as root, a keyboard over USB.

### 3. GL, Vulkan and the session

kmscube, glmark2-es2 and vkcube with `nxd-mesa`, then the XFCE session on
Xorg's modesetting driver, then Retrobox.

### 4. Hardware

| Part | Driver | Lite |
| :--- | :--- | :--- |
| Display panel (DSI) | tegra-drm, panel-nx-dsi | to check |
| Touch screen | stmfts | to check |
| Built-in controls | joycon-serdev | to check |
| Wi-Fi, Bluetooth (BCM4356) | brcmfmac, hci_bcm | to check (Mariko fixes in 7.4) |
| Audio (RT5639) | tegra210 AHUB, rt5640 | to check |
| Battery, charger | max17042, bq24190 | to check |
| Video decoding | NVDEC | to check |
| Fan, thermal | pwm-fan, soctherm | to check |
| Suspend | | to check |

What is lost for good: nvpmodel and its indicator (the kernel drives the
clocks) and the kernel patches of `patches/kernel/` (they are for 4.9). The
L4T multimedia packages go too: hardware video decoding (Moonlight) is to be
found again on the new kernel.
