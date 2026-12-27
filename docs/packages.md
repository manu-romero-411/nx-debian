# nx-debian's packages

All that nx-debian adds to Debian is in packages, not copied into the images. This way a console that is already installed gets
[the changes](using.md#updating-it), and dpkg keeps the files that its user changed.

| Package | Installed in |
|---|---|
| [`nxd-common`](#nxd-common) | Every image |
| [`nxd-xfce`](#nxd-xfce) | `xfce` |
| [`nxd-retrobox`](#nxd-retrobox) | `retrobox` |
| `nxd-qt6-compat` | Both. It has no files: it gives Debian's Qt 6 libraries the names that Ubuntu uses, which is what Moonlight's package asks for |
| `nxd-retrobox-mainline` | `retrobox-mainline`: [what it changes](mainline.md#retrobox-on-mainline) |

[How it works](internals.md) explains why most of these things are needed.

## `nxd-common`

| | |
|---|---|
| `/etc/apt/` | Which packages of Switchroot are never installed |
| `/usr/lib/nxd/jack`, `headphones` | Notice the headphones, and send the sound there |
| `/usr/lib/nxd/ucm-volume` | Keeps the volume between starts |
| `/usr/lib/nxd/nvpmodel-helper` and its polkit rule | The performance, the fan and the charge of the battery, without a password for who is at the console |
| `/usr/lib/nxd/ensure-locales` | The languages |
| `/usr/lib/nxd/megascript` | Downloads the L4T Megascript and opens it |
| `nxd-growfs.service` | Makes the system as big as its partition |
| `nxd-touch-slop.service` | How much a finger can move and still be a click |
| `/etc/lightdm/lightdm.conf.d/10-nxd-seat.conf` | Lets LightDM start on the Switch |
| `/usr/lib/systemd/system-sleep/` | What has to be done before and after sleeping |

When it is installed it also sets the font of the consoles, and links the firmware of the Wi-Fi with the names that the driver
looks for.

## `nxd-xfce`

| | |
|---|---|
| `switch-rotate` | Turns the screen and the touch at once, and remembers it |
| `switch-sensors` | The temperature and the fan, for the panel |
| `/usr/share/nxd/nvpmodel-indicator` | The performance, in the panel |
| `/etc/xdg/nxd` | How the desktop is by default: theme, panels, programs. It goes before the one of XFCE and after the one of the user |

## `nxd-retrobox`

It goes over Retrobox, which its installer puts in the image (`install.sh --console`), and needs one of its sessions.

| | |
|---|---|
| `/etc/retrobox/` | Retrobox's settings for the Switch, the ones of its menu (`retrostation.cfg.d`: the buttons and the size of the letters), and its steps when the session starts (`session.d`) |
| `/etc/retrobox/releases.d/nx-debian.list` | Has Retrobox's installer update these packages too, from the releases of this repository |
| `nxd-sdcard.service` | Finds the partition of the SD card with the games and mounts it in `/sdcard` |
| `nxd-governor.service` | The processor and the graphics at the top speed of the profile |
| `/usr/share/nxd/retrobox/power-button`, `capture-button` | What those buttons do |
| `/usr/share/nxd/retrobox/emulationstation` | The controller, copied the first time only |
| `/usr/share/nxd/retrobox/ports` | Moonlight and the Megascript, in the *Ports* of the menu |
| `/usr/lib/sysctl.d/`, `/usr/lib/udev/rules.d/` | Reading the SD card faster |

## Changing them

`packages/<name>/root/` has the files as they go in `/`, and `packages/<name>/DEBIAN/` the rest of the package. A folder
`packages/nxd-<name>` is installed by itself in the image `<name>`.

- What is in `/etc` belongs to the user once it is changed: dpkg keeps it, and leaves the new one next to it.
- Nothing goes in `/etc/skel`: an update would not reach the users that already exist.
- A file of another package cannot be in one of these. That is why XFCE's settings have a folder of their own.

```bash
./nxd debs dist                       # all of them. It does not need root
./nxd debs --variant retrobox dist    # the ones of an image
```

Their version is the one of the last release and the date, `0.1.0.20261227093012`: newer than that release, and older than the
next one.
