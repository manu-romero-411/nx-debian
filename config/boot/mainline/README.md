# Boot files of the mainline variant

`nxd image` puts these files in `/switchroot/<name>/` for a variant built
without L4T (`NXD_L4T=0`). They are L4S's (Linux 4 Switch) mainline boot stack,
the one it publishes as `switchroot-fedoranouveau-boot.zip`. They are kept here
because the CI artifacts they come from expire.

| File       | What it is                                         | Source |
|------------|----------------------------------------------------|--------|
| `bl31.bin` | ARM Trusted Firmware (BL31)                        | [l4s-pipeline] `scripts/bootloader/assets/bl31.bin` at `d4b5857969f044f421d52cce3143aa31adbd7c0d` |
| `bl33.bin` | Switchroot U-Boot (BL33)                           | `switch-uboot` from L4S's COPR (job `uboot` of [l4s-pipeline]), taken from the boot zip of 2026-11-12 |
| `boot.txt` | U-Boot script, compiled into `boot.scr` by nxd     | [l4s-pipeline] `scripts/bootloader/assets/boot.txt` at `d4b5857969f044f421d52cce3143aa31adbd7c0d` |

SHA-256:

```
27685b5bfc5f465b561c3bef63a919eb3168823ea417f9ecdabe46174fc8e797  bl31.bin
087907c9c04aa6dffe6e2171b9e48b76b026baec623d7e9ba2eb9d7842bc795b  bl33.bin
2c26eff7ac8971a6b52692b3f74b6994e96f11c80e32e0eb8e9583ed45e8b186  boot.txt
```

`boot.txt` serves both kernels: the Hekate ini sets `mainline=1`, and the
script then uses the mainline device tree node names and kernel command line.
nxd only changes its default `id` and appends `NXD_KERNEL_CMDLINE_EXTRA` to the
mainline command line.

The initramfs is not kept here (it is 19 MiB): `nxd image` downloads the one of
[l4t-initramfs] and checks it against `NXD_MAINLINE_INITRAMFS_SHA256`
(`config/nxd.conf`).

Licenses: TF-A is BSD-3-Clause; U-Boot is GPL-2.0, its source is the
Switchroot U-Boot tree that L4S builds.

[l4s-pipeline]: https://gitlab.com/l4t-community/gnu-linux/l4s-pipeline
[l4t-initramfs]: https://gitlab.com/l4t-community/kernel/l4t-initramfs
