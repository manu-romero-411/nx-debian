# How it works

The Switch is not a PC: it has a kernel of its own, old, and hardware that Debian does not expect. This is what had to be solved,
for whoever wants to change it.

## Starting

- **The boot files** (kernel, device tree, initramfs) are the ones of Switchroot's package `switch-bsp`. No kernel is built here.
- **The options of the kernel** are in `NXD_KERNEL_CMDLINE_EXTRA`, in `config/nxd.conf`. Without
  `SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE=1`, systemd waits 30 seconds in each start, because this kernel only has cgroups v1.
- **The system is found by its name** (`NXDEB`), not by the number of its partition, as each SD card has its own.
- **LightDM waits for ever** in a black screen because logind says that the Switch has no graphics.
  `logind-check-graphical=false` avoids it, and it only works in the section `[LightDM]`.

## Which package comes from where

Debian first. From Switchroot's repository, only what is its own (NVIDIA's drivers) and Xorg 1.20, the last one that those drivers
support: it is fixed with a pin of apt. What Debian 13 does not have any more (`NXD_COMPAT_PACKAGES`) comes from Debian 12.
Switchroot has a package marked as essential, `nintendo-switch-meta`, that would bring the whole set of its Ubuntu images in any update: it is
forbidden.

Moonlight comes from its own repository, made for Ubuntu 24.04. Its package asks for the libraries of Qt with other names, and
`nxd-qt6-compat` provides them.

## Sound

- **The headphones** are only noticed at the start, as the interruption of the chip (rt5640) comes once. `nxd-jack` reads its
  register five times a second and tells the driver.
- **The volume** went back to 100 % each time, because Switchroot's profile sets it. The package replaces that profile with a copy
  without those lines, and puts it back if it is removed (`dpkg-divert`).

## Sleeping

It works, but each part of the hardware needs something, in `/usr/lib/systemd/system-sleep/`:

| | Before sleeping | On waking up |
|---|---|---|
| The screen | Off at once: it would stay on for more than a second, and it looks as if the button did nothing | On, with the lock screen already there |
| The sound | Cut: the chip would play what it had left | Opened again, and tried for ten seconds, as the driver may take longer |
| The controls | The driver lets go of them | It takes them again. Without this they took up to 14 seconds |
| The compositor (picom) | Closed: the screen would be black afterwards | Opened again, in a service of its own, or systemd would close it |

The power button is read by a program of nx-debian during the session, to tell a tap from holding it. Without the session, logind
does it. The lock screen is the one of [retrobox-greeter](https://github.com/RetroboxProject/retrobox-greeter).

## The SD card

`nxd-sdcard` looks for a FAT32 partition in the same card that the system started from. If there are several, the one with the
folders of Hekate, else the biggest. If there is none, `/sdcard` is a folder of the system, and everything works all the same;
`journalctl -u nxd-sdcard` says it.

It is checked only if it was not closed well the last time, as checking a big card takes long, and it is closed after the session
when turning off.

## What is done when the image is built

- **RetroArch** is installed by Retrobox's own installer, as the user of the image. One of its cores, flycast, is compiled, as the
  one that is published does not work here. The tools for that are removed afterwards.
- **The themes, bezels and shaders** come from Retrobox's content downloader, so they are updated and removed from its menu.
- **The controller as a mouse** of Switchroot is only in `xfce`. In `retrobox` the overlay does it, in the games that need it.
