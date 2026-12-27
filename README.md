# Debian 13 for the Nintendo Switch

[![Build images](https://github.com/manu-romero-411/nx-debian/actions/workflows/build.yml/badge.svg)](https://github.com/manu-romero-411/nx-debian/actions/workflows/build.yml)
[![CI](https://github.com/manu-romero-411/nx-debian/actions/workflows/ci.yml/badge.svg)](https://github.com/manu-romero-411/nx-debian/actions/workflows/ci.yml)

Debian on a Nintendo Switch, next to its own system, which is not touched. It is installed in the SD card and started from
[Hekate](https://github.com/CTCaer/hekate), with the kernel of [Switchroot](https://switchroot.org) and NVIDIA's drivers.

> [!NOTE]
> **This is the branch `mainline`**, an experiment: the same as [`main`](https://github.com/manu-romero-411/nx-debian), and two more
> images with a new kernel and free graphics drivers, for the Switch Lite. They are not published. [What works, and how to build
> them](docs/mainline.md).

There are two images:

| | What it is | User and password |
|---|---|---|
| **`retrobox`** | A console for old games, with [Retrobox](https://github.com/RetroboxProject/retrobox-core): it starts straight into the list of games, and everything is done with the controller | `retrobox` |
| **`xfce`** | A computer: the XFCE desktop, with Firefox | `switch` |

![The XFCE desktop](screenshots/xfce4.png)

[What each one has](docs/using.md).

## What you need

- A Switch that can start Hekate: a 2017 one that is not patched, or any other (V2, Lite, OLED) with a modchip. It has only been
  tried on a **Switch Lite**; tell us how it goes on the others.
- An SD card with 6 GB free at least. 16 GB or more is better.

## Install

> [!WARNING]
> Partitioning erases the SD card. Copy what you have in it to a computer first.

1. In Hekate, *Tools > Partition SD Card*: give *Linux (EXT4)* its space, then *Next Step* and *Start*.
2. Download the installer from the [releases](https://github.com/manu-romero-411/nx-debian/releases),
   `switch-debian-13-trixie-retrobox-installer.zip` or the one of `xfce`, and unzip it in the root of the SD card.
3. In Hekate, *Tools > Partition SD Card > Flash Linux*.
4. In Hekate, *More Configs > Debian 13 Trixie*.

The first start makes the system as big as its partition.

> [!IMPORTANT]
> Everybody knows those passwords, and `retrobox` can be reached through ssh. Change yours with `passwd` before using it in a network
> that is not yours.

## Update

In `retrobox`, from its menu (*Updates*), or in a terminal:

```bash
retrobox-update
```

In `xfce`, as any Debian: `sudo apt update && sudo apt full-upgrade`. There is no need to install a new image: all that nx-debian
adds is in packages too.

## If something fails

**The screen fills with `joycon_serdev: Received pkt has wrong magic`.** A Joy-Con, or its rail, is damaged. Take it off, or, to
leave it and not use the rails, write `jc_rail_disable=1` in `bootloader/ini/debian.ini`, in the SD card.

## Documentation

- [The images](docs/using.md): what they have, where the games go, the buttons, the settings
- [Building them](docs/building.md)
- [The packages](docs/packages.md): what nx-debian adds to Debian
- [How it works](docs/internals.md): the problems of the hardware, and how each one is solved
- [The images with a new kernel](docs/mainline.md)
- [Decisions](docs/decisions.md): why this kernel, and why it is organised like this

## Credits

- **[Switchroot](https://switchroot.org)**: the kernel, the boot files and the packages for the Switch, which
  [theofficialgman](https://github.com/theofficialgman) publishes
- **[CTCaer](https://github.com/CTCaer)**: Hekate
- **NVIDIA**: Linux for Tegra and its drivers
- **[Moonlight](https://github.com/moonlight-stream)**, whose packages are hosted by [Cloudsmith](https://cloudsmith.com)
- **[L4T Megascript](https://github.com/cobalt2727/L4T-Megascript)**: cobalt2727, theofficialgman and contributors (GPL-3.0)
- **[Debian](https://www.debian.org)**

## License

GPL-3.0, see [LICENSE](LICENSE).
