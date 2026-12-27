# The images

## Both

- **The controls, Wi-Fi, Bluetooth and sound** work from the start. The sound goes to the headphones when they are plugged in, and
  each one keeps its volume.
- **The performance** can be chosen without a password: the profiles of the processor and the graphics, the fan and how far the
  battery is charged. In `retrobox`, in the menu that opens over the game; in `xfce`, in the panel.
- **[Moonlight](https://moonlight-stream.org)** plays the games of a PC through the network, and the video is decoded by the
  hardware.
- **[L4T Megascript](https://github.com/cobalt2727/L4T-Megascript)** installs other emulators and programs made for the Switch. It
  needs a keyboard, to write the password.
- **The languages** of Europe that are most used are ready. Debian's `dpkg-reconfigure locales` adds others.
- **Partitions:** the usual tools are installed (`parted`, `ntfs-3g`, `btrfs-progs`...).

They log in by themselves, and `sudo` asks for the password of the user. Restarting goes back to Hekate.

ssh is on in `retrobox` and off in `xfce`, where this turns it on:

```bash
sudo systemctl enable --now ssh
```

## `retrobox`

### The games

They go in the part of the SD card that a PC, Hekate and Android also see (FAT32):

| Folder | |
|---|---|
| `retrobox/roms/` | The games, in a folder for each system |
| `retrobox/bios/` | The files of the consoles that some emulators need |
| `retrobox/saves/` | The saved games |

In the console it is `/sdcard`. Installing another image does not erase them. FAT32 has no files of 4 GB or more: for the big
games, use a compressed format, such as `.chd` or `.rvz`.

RetroArch is installed with its most used cores. The other emulators are in the *Content downloader* of the menu.

### The buttons

| | |
|---|---|
| Home, held | The menu over the game: save, performance, volume... |
| Power | Sleep |
| Power, held a second | Restart or turn off |
| Capture | Take a screenshot |

The button that chooses is the one of the right, as in the games of Nintendo.

### Changing things

| File | |
|---|---|
| `/etc/default/nxd-governor` | The processor and the graphics always at the top speed of the profile, or not |
| `/etc/nxd/sdcard.conf` | Which partition is `/sdcard`, if it takes the wrong one |
| `/etc/retrobox/` | [Retrobox's](https://github.com/RetroboxProject/retrobox-core/blob/main/docs/configuration.md) |

An update keeps what you change in them.

## `xfce`

- **The panel** at the top has the button that turns the screen and the touch at once, the temperature and the fan, the
  performance, Wi-Fi and Bluetooth. The bar at the bottom is hidden until the pointer goes there.
- **Onboard**, the on-screen keyboard, is in the menu.
- A touch is a click. Without this, a finger that moves a little would be a drag. `/etc/default/nxd-touch-slop` says how much.

## Updating it

In `retrobox`, *Updates* in its menus updates everything: Debian, Retrobox and nx-debian's packages. Or, in a terminal:

```bash
retrobox-update
retrobox-update --allow-prereleases     # and, from now on, the versions in development
```

In `xfce`, apt updates Debian, and this nx-debian's packages, from the last release:

```bash
url=https://github.com/manu-romero-411/nx-debian/releases/latest/download
cd "$(mktemp -d)" && curl -fsSL "$url/SHA256SUMS" | grep -oE 'nxd-(common|xfce|qt6-compat)_.*\.deb' |
    while read -r deb; do curl -fsSLO "$url/$deb"; done && sudo apt install ./*.deb
```
