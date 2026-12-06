# The mainline variant

> **Status (2026-12-05).** Parked: L4T stays the maintainer's daily image, and
> this branch moves when there is time.
>
> - **Works** on a Switch Lite: boot, the panel turned, GL and Vulkan on
>   nouveau and NVK (labwc through zink), Wi-Fi, audio with the headphone jack
>   detected, the battery and the performance profiles (`nxd-perf`), suspend
>   to idle.
> - **Missing:** deep sleep (SC7), a Wi-Fi that survives a suspend without
>   being unloaded (brcmfmac), Bluetooth, the touch screen and the built-in
>   controls checked, hardware video decoding, the Home button LED.
> - **New:** `retrobox-mainline`, the Retrobox console on this stack (see
>   [Retrobox on mainline](#retrobox-on-mainline)), not yet tried on the
>   console.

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

## Retrobox on mainline

`retrobox-mainline` is the Retrobox image of `main` on this stack: the same
kernel, firmware, Mesa and `nxd-perf` as `mainline`, and Retrobox in labwc
(`retrobox-session-labwc`) instead of Openbox, started by LightDM with
retrobox-greeter as the login and lock screen. `mainline` stays as it is
(labwc on greetd, the base of a future desktop).

```sh
scripts/rebuild-retrobox-mainline.sh          # waits for the kernel workflow, then rootfs and image
```

It is `scripts/rebuild-mainline.sh --variant retrobox-mainline --prereleases`:
`debs/` needs an `nxd-mesa_*.deb`, and Retrobox's packages come from
pre-releases (`NXD_RELEASES=stable` for releases only) until
retrobox-session-labwc has a release with the machine's environment
(`/etc/retrobox/labwc`) and its display-manager start.

The variant is built from layers (`NXD_LAYERS="mainline retrobox
retrobox-mainline"`): the overlay, firmware and hooks of `mainline`, then
`nxd-retrobox` and the hooks of `retrobox`, then its own package and hook.
What differs from the L4T Retrobox image:

| | retrobox (L4T) | retrobox-mainline |
| :--- | :--- | :--- |
| Session | Openbox on Xorg (`retrobox-openbox`) | labwc on Wayland (`retrobox-labwc`) |
| Login, lock screen | LightDM, retrobox-greeter | the same; the greeter's own X server draws on tegra-drm (`/etc/X11/xorg.conf.d/20-nxd-greeter.conf`) |
| Sound server | PulseAudio | PipeWire (`pipewire-pulse`, `NXD_DROP_PACKAGES`) |
| CPU and GPU governors | `nxd-governor`: performance, max | the kernel's (`/etc/default/nxd-governor`: `no`), `nxd-perf` profiles |
| Moonlight, the Megascript | yes | no (L4T repositories) |

`nxd-retrobox-mainline` carries the rest:

- `/etc/retrobox/labwc/environment` and `autostart`: the DRM devices and the
  GPU of the session (as `nxd-labwc`), `WLR_SCENE_DEBUG_DAMAGE=rerender`
  (labwc repaints the whole output every frame: with partial repaints, a
  surface composed over an NVK client, a layer-shell overlay for one, showed
  scanning bands; the frames cross from nouveau to tegra-drm and the stack has
  no explicit sync), and the panel turned before Retrobox
  draws (`wlr-randr --output DSI-1 --transform 90`);
- `/etc/retrobox/retrobox.ini.d/60-nxd-mainline.ini`:
  `labwc_start = display-manager` and `labwc_on_quit = poweroff`;
- `/etc/lightdm/lightdm.conf.d/60-nxd-retrobox-greeter.conf`, and
  `session = retrobox-labwc` in `/etc/retrobox/greeter.ini` (its postinst, at
  the first install);
- `/etc/systemd/user/{pipewire,pipewire-pulse,wireplumber,filter-chain}.*.d/nxd-no-greeter.conf`:
  no audio server in the greeter's session (`ConditionUser=!lightdm`). The
  greeter's PipeWire held the sound card for the few seconds it takes
  LightDM's user manager to stop after the unlock; the session's wake-up of
  its outputs lost that race, and the console stayed silent until WirePlumber
  was restarted. The greeter plays no sounds of its own yet;
- `/etc/pipewire/pipewire.conf.d/50-nxd-quantum.conf`: a quantum of 1024
  samples. The Tegra sound card misses about half of the cycles of the
  default 256 (thousands of xruns in `pw-top`) and the games crackle;
  `rtkit` is installed too, so PipeWire gets realtime priority;
- the release list of the console, `retrobox-update`'s
  `/etc/retrobox/releases.d/retrobox.list`: `nxd-retrobox`'s names Openbox's
  session, so it is diverted (`dpkg-divert`) for one that names labwc's and
  retrobox-greeter (`/usr/share/nxd/retrobox/retrobox-mainline.list`, also
  the list the image is built from).

The hook `config/hooks/retrobox-mainline/10-retrobox-labwc.sh` reconfigures
retrobox-session-labwc once the user exists (it does nothing at its install,
before the user) and turns `nxd-governor` off.

To check on the console: the greeter's rotation (`Rotate "left"`, as L4T's
`xrandr --rotate left`; `right` if it comes out upside down) and that
modesetting picks the host1x card.

## How it differs from the L4T variants

| | L4T variants | mainline |
| :--- | :--- | :--- |
| Kernel | 4.9.140-l4t (`switch-bsp`) | Linux-NX 7.4 (l4t-community), `nxd kernel` |
| GPU, GL | NVIDIA 32.3.1, Xorg 1.20 pinned | Mesa (`nxd-mesa`): nouveau renders, tegra displays |
| Vulkan | NVIDIA 32.3.1 | NVK (`nxd-mesa`) |
| Video decoding | NVIDIA multimedia (`nvv4l2`) | to check |
| Session | Xorg 1.20 from L4T, XFCE or Openbox | labwc on Wayland, greetd |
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
  change and disconnect with its caller at debug level.
- `0002-vali-bm92t-irq-pullup.patch`: on the Lite, a pull-up for the PD
  chip's interrupt line (PK4), as x1SteamOS has.
- `0003-vali-5v3-enable-pin.patch`: on the Lite, PX3 (`Vdd5V3En`, "OTG
  VBUS Power" on Switchbrew) as an output, as Aula has. The bootloader
  leaves it tristated, so the 5V3 rail the PD chip sources OTG VBUS from
  (its `vbus-source` supply) never came up.
- `0004-vali-wifi-pins.patch`: on the Lite, the Wi-Fi pins (PH0 RF disable,
  PH1 `WL_REG_ON`, PH2 wake) configured as L4T has them. The bootloader
  leaves them tristated, so the BCM4356 stayed off and its PCIe link down.
  With them, `brcmfmac` loads Debian's `brcmfmac4356-pcie.bin`. It also
  needs the board's NVRAM (RF calibration): without one the firmware came up
  a few times and then died at its first command ("firmware is dead"). The
  NVRAM is Switchroot's, taken from `switch-bsp` (`config/firmware`) and
  installed as `brcmfmac4356-pcie.txt`, which brcmfmac falls back to on every
  model. L4T's `nvidia-l4t-firmware` is no help: its `nvram.txt` and
  `fw_bcmdhd.bin` are for the Jetson's BCM4354 over SDIO. The NVRAM has
  Broadcom's placeholder MAC address; `config/overlay/mainline` sets the
  console's own one, which boot.scr writes to `/chosen/nvidia,wifi-mac`, from
  a udev rule (`nxd-wifi-mac`).
- `0005-vali-touch-irq-pullup.patch`: on the Lite, a pull-up for the touch
  screen interrupt (PX1), as L4T has. Without it the level-low interrupt
  fired about 800 times a second, and its real-time handler thread stalled
  input: the mouse stuttered and the built-in controls kept reconnecting.
- `0006-tegra210b01-dfll-2091.patch`: on Mariko, the DFLL opened to 2091
  MHz (`nvidia,dfll-max-freq-khz`), past the 1963.5 MHz the speedo table
  gives most parts; their voltage tables go to 2397. `nxd-perf` caps it.
- `0007-vali-audio-pins.patch`: on the Lite, the RT5639 power enable (PZ4),
  AUD_MCLK and the I2S1 pins, set as L4T has them. The bootloader leaves them
  tristated, so the codec never powered up, read back ID 0 and kept the
  sound card from probing. The UCM profile for the card (driver
  `tegra-ape`) is in `config/overlay/mainline/usr/share/alsa/ucm2`: it routes
  ADMAIF1 to I2S1 and has Speaker, Headphones and Headset devices. The
  jack is detected with `0010` and `0011`.
- `0008-nouveau-tegra-l2-cache.patch`: nouveau maps all system memory
  volatile, so the GM20B's L2 cached nothing: with no VRAM, every shader
  access went to DRAM. The patch caches the buffers that are not coherent
  (Vulkan's cached memory type, GL's buffers) and keeps the L2 coherent from
  the CPU, as NVIDIA's nvgpu does: written back before a fence signals,
  invalidated before a job runs. Coherent buffers, the fences among them,
  stay volatile. Flycast with per-pixel sorting went from under 1 fps to the
  30 of Shenmue. `nouveau.tegra_l2=0` on the command line turns it off; a
  first try that flushed the L2 from the GPU's command stream hung it.
- `0009-tegra-dfll-keep-running-on-resume.patch`: on Tegra210 nothing
  takes the CPU off the DFLL before a suspend, yet the DFLL resume callback
  reinitialized it, disabling it first: the CPU running the resume lost its
  clock and the console hung, past every watchdog. A DFLL that still runs is
  now left alone; only a lost context (after SC7) is reinitialized.
- `0010-tegra-audio-graph-headset-jack.patch`: the Tegra audio graph card
  never handed its codec a jack, so jack detection was never set up. The
  card now gives the codec a headset jack, with the SoC GPIO of
  `nvidia,hp-det-gpios` (the L4T name) as the plug detect where there is
  one: "Headphone Jack" and "Headset Mic Jack" let the UCM profile switch
  between speaker and headphones, the codec tells a headset from
  headphones, and the headset button is play/pause.
- `0011-vali-headphone-detect.patch`: on the Lite the jack switch is on
  PV6, as in L4T, not on the codec; the bootloader left the pad pulled
  down. The pad is set as L4T has it and PV6 named as the jack detect.

### 2. Boot on the Lite (boots to XFCE)

The first boot on a Lite reached the XFCE desktop: kernel, initramfs, SD card
root, panel, touch screen and Xorg work. The panel is a portrait one mounted
sideways; the console follows the device tree (`rotation = <270>`), Xorg's
modesetting does not, so `config/overlay/mainline` rotates the `DSI-1` output.
USB did not work: the XUSB firmware above was missing, and then the PD
driver kept dropping the host role (the patch above). With both fixed, OTG
host still fails: the BQ24193 boost sources VBUS (REG08 in OTG mode, no
fault), but within a second the PD chip reports every register cleared and
a pull, then detects the device again, in a loop. The PD chip never
reported VBUS at vSafe5V: the 5V3 enable pin was tristated (`0003` above).
Keeping the XHCI out of runtime PM made no difference. With the pin
driven, OTG host works (a keyboard behind an adapter) and so does charging.
Against another dual-role port (a laptop), either side may end up as the
source, as on L4T: the driver has no sink preference (Try.SNK).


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

kmscube, glmark2-es2 and vkcube with `nxd-mesa`, then the labwc session on
Wayland, then Retrobox.

The variant ships a minimal session: greetd logs `switch` into labwc
(`/usr/local/bin/nxd-labwc`), with foot as the terminal. Tapping the desktop
opens the root menu: a terminal, nmtui for the network, logout, reboot and
power off. The panel is turned with `wlr-randr --transform 90`
(`/etc/xdg/labwc/autostart`); touch follows it.

labwc displays through tegra-drm (`WLR_DRM_DEVICES`) but renders on the
GM20B's render node (`WLR_RENDER_DRM_DEVICE`), and applications render there
too (`DRI_PRIME=platform-57000000_gpu`) with zink on
NVK. A driconf file picks zink for every nouveau device
(`/opt/nxd-mesa/share/drirc.d/50-nxd-nouveau-zink.conf`): `NOUVEAU_USE_ZINK`
would not do it, as Mesa's loader only reads it for NVIDIA GPUs on PCI, and
`MESA_LOADER_DRIVER_OVERRIDE` would reach labwc's own GBM device too. Through
the panel's device, labwc would composite with nouveau GL, whose old
submission ioctl waits on NVK fences from the CPU while holding the shared
buffer's reservation; every submit of an NVK client then blocks behind it
(Flycast with per-pixel sorting ran at under 1 fps). GL through Mesa's tegra wrapper draws GTK 4 and
Firefox with missing widgets, on nouveau and on zink alike, and the wrapper
on zink crashes Firefox (SIGBUS in `zink_set_sampler_views`). Vulkan clients
are fine either way. With the session's environment, glmark2 and the WebGL
aquarium run at 60 fps. `/etc/firefox-esr/nxd-gpu.js` turns on Firefox's
GPU path, which it otherwise keeps off on Tegra (Firefox is not in the
image).

On battery, heavy GPU load could cut the power at once (at around 40%, the
WebGL aquarium on zink, with nothing capping the GPU at 1267.2 MHz): see
the performance profiles below.

### Performance profiles and the battery guard

nvpmodel is gone with L4T; `nxd-perf` takes its place. A profile caps the
CPU, GPU and memory clocks, and below the caps the kernel scales them with
the load (schedutil for the CPU, nouveau's devfreq for the GM20B, the
bandwidth requests for the EMC), so an idle console stays slow whatever the
profile.

| Profile | CPU | GPU | Memory | |
| :--- | ---: | ---: | ---: | :--- |
| `powersave` | 1020 | 307.2 | 2133 | light use, under 10% battery |
| `handheld` | 1020 | 384 | 2133 | Horizon handheld |
| `docked` | 1020 | 768 | 2133 | Horizon docked |
| `stock` | 1581 | 768 | 2133 | NVIDIA's clocks, no overclock: the default |
| `gobrrr` | 1785 | 921.6 | 2133 | overclocked |
| `performance` | 1963.5 | 998.4 | 2133 | the top of stock silicon |
| `max` | 2091 | 1267.2 | 2133 | `performance` on battery |

The memory column is the top of every console on purpose: the EMC is scaled
by bandwidth requests (ACTMON, display, GPU), and the kernel refuses each
request over the cap (`Failed to set bandwidth: -34`), so a cap under the top
leaves the memory at 204 MHz whatever the load (N64 and PSP emulation crawl,
Mega Drive stutters). Idle, the memory is slow anyway.

Clocks in MHz; a value the console does not have becomes the step below it
(a 2017 Switch, Erista, stops at its CPU bin, 998.4 MHz on the GPU and 1600
on the memory). The memory runs at the rates of the timing tables the
bootloader passes: 2133 needs Hekate's overclocked ones. The display and the
GPU ask the memory controller for bandwidth, and the kernel takes no memory
cap under what they ask: the cap is then held at the lowest step it takes,
and set once the demand drops. The GPU steps are nouveau's, 76.8 MHz apart
(921.6, not sys-clk's rounded 921). The CPU reaches 2091 MHz on Mariko with
`0006`, which opens the DFLL past the 1963.5 MHz of the speedo table.

    nxd-perf list            # the profiles, on this console's steps
    nxd-perf set gobrrr      # kept across reboots
    nxd-perf status          # what is applied, the battery, the clocks now
    nxd-perf info            # the steps of each clock

`set` runs itself through pkexec: the user at the console needs no password
(the polkit policy `org.nxdebian.perf`), anyone else an administrator's. The
labwc menu has a Performance submenu. `list`, `status` and `info` take
`--json`, for other tools to build on.

`nxd-perf.service` applies the profile and guards the battery. The Switch's
over-current alarms are not wired (L4T keeps them off too), so a battery
that cannot hold the load just cuts the power. On battery, while the
voltage sags under 3400 mV or the battery gives over 3000 mA (2600 on the
Lite), the service lowers the GPU cap, then the CPU's, by one step every
half second (three when far over), down to 307.2 and 1020 MHz, and raises
them again after 10 calm seconds. The memory is never touched (each change
retrains it). Under 10% it applies `powersave`; under 3300 mV for 15
seconds, or at 2%, it powers off cleanly. Profiles with `battery =` (`max`)
use another one off the charger.

The values live in `/usr/local/share/nxd-perf/nxd-perf.conf`; sections of
`/etc/nxd-perf.conf` add profiles or change single values, per model too
(`[model:hoag]`: hoag the Lite, iowa the Mariko Switch, aula the OLED, icosa
the 2017 one). The service picks up a change within two seconds.

### 4. Hardware

| Part | Driver | Lite |
| :--- | :--- | :--- |
| Display panel (DSI) | tegra-drm, panel-nx-dsi | to check |
| Touch screen | stmfts | to check |
| Built-in controls | joycon-serdev | to check |
| Wi-Fi (BCM4356) | brcmfmac | works with `0004`: Debian firmware, Switchroot NVRAM |
| Bluetooth (BCM4356) | hci_bcm | to check |
| Audio (RT5639) | tegra210 AHUB, rt5640 | works with `0007`, `0010`, `0011` and the UCM profile, jack detected |
| Battery, charger | max17042, bq24190 | works: read by `nxd-perf` |
| Video decoding | NVDEC | to check |
| Fan, thermal | pwm-fan, soctherm | to check |
| Suspend | | suspend to idle works with `0009`; Wi-Fi unloaded around it; no deep sleep |
| Home button LED (Lite) | none | not wired up, see below |

What is lost for good: nvpmodel and its indicator (the kernel drives the
clocks) and the kernel patches of `patches/kernel/` (they are for 4.9). The
L4T multimedia packages go too: hardware video decoding (Moonlight) is to be
found again on the new kernel.

#### Suspend

`systemctl suspend` suspends to idle (`MemorySleepMode=s2idle` in
`/etc/systemd/sleep.conf.d/nxd-sleep.conf`): the devices suspend and the
CPUs idle, but the SoC stays powered, so it drains more than the Switch's
own sleep. The power button wakes it. Deep sleep (SC7) is not there: the
kernel would need the Tegra210 suspend support that never reached mainline
(clocks, pinmux, the EMC retrained on wake) and the firmware path hekate
sets up for L4T.

systemd 256 and later freeze `user.slice` before the sleep hooks run, and
the hook `nxd-audio` then waits for the user's sound server (PulseAudio or
PipeWire) to answer `pactl`: it never does, the suspend never starts and the
screen stays dark (the backlight hook has already turned it off).
`nxd-common`'s drop-in `systemd-suspend.service.d/nxd-nofreeze.conf` sets
`SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=false`, and the hook gives `pactl` three
seconds at most. The kernel freezes the user space anyway when the suspend
begins.

brcmfmac hangs in its suspend callback (`wiphy_suspend`), so
`/usr/lib/systemd/system-sleep/nxd-wifi` unloads it before a suspend and
loads it again after; NetworkManager reconnects.

To find a driver that hangs a suspend: `echo devices >
/sys/power/pm_test` makes `echo mem > /sys/power/state` suspend every
device and resume them 5 s later without sleeping; with `pm_async` at 0,
`pm_print_times` at 1, the console not suspended
(`/sys/module/printk/parameters/console_suspend` at N) and the text
console in front, the last `calling` line on the screen names the
driver.

#### The Home button LED

The Lite has a blue notification LED under the Home button. It is driven by
the PMC blink output on pin PY5 (`clk_32k_out_py5`, "Notification LED Clock"
in L4T's vali pinmux): with the pin muxed to `blink` and the `pmc_blink`
clock enabled, the LED lights up at full strength, as a plain 32 kHz clock
reaches it. L4T meant to drive it as a `pwm-leds` device (`blue`) through its
`tegra-pmc-led-soft-blink-pwm`, but left that disabled; mainline has no such
driver. The PMC registers involved (base `0x7000e400`):

| Register | Offset | What |
| :--- | :--- | :--- |
| `PMC_CNTRL` | `0x00` | bit 7, `BLINK_EN` |
| `PMC_DPD_PADS_ORIDE` | `0x1c` | bit 20, blink pad override |
| `PMC_BLINK_TIMER` | `0x40` | on time (bits 14:0) and off time (bits 31:16), in 32 kHz ticks; 0 is always on |

To light it from the device tree, mux PY5 to `blink` without tristate, and
give some node `clocks = <&tegra_pmc TEGRA_PMC_CLK_BLINK>` that its driver
enables. Blinking it needs a small driver (or a `leds` device) that writes
`PMC_BLINK_TIMER`.
