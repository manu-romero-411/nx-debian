# Building the images

Everything goes through `./nxd`, and each of its commands takes `--help`. It works in any Linux with `podman` or `docker`, as it
runs in a container of Debian. In a processor that is not ARM it needs qemu, and is much slower.

```bash
./nxd variants                                            # the images there are
sudo ./nxd container build --variant retrobox --clean     # one of them
sudo ./nxd container build                                # all
```

They are left in `dist/`: the installer, the list of its packages, a report and `SHA256SUMS`. `sudo` is needed because the
container mounts file systems. In Debian it can be done without a container, with `sudo ./nxd build`.

## The steps

`nxd build` does these, which can also be run one by one:

| | |
|---|---|
| `nxd debs` | Builds [nx-debian's packages](packages.md) |
| `nxd rootfs` | Makes the system, with `mmdebstrap` and apt, puts Retrobox in it with [its installer](https://github.com/RetroboxProject/retrobox-core/blob/main/docs/install.md), and runs the hooks |
| `nxd inspect` | Says what is inside: what takes the most space, who asked for each package (`--why`), what starts |
| `nxd image` | Makes the installer: the system in parts that fit in FAT32, and the boot files of Switchroot |

Useful options:

| | |
|---|---|
| `--prereleases` | The versions in development of Retrobox |
| `--debs DIR` | Install also the packages of a folder, for example the ones that you changed |
| `--user NAME` | Another user. The password is asked, or taken from `$NXD_PASSWORD` or `--password-hash` |
| `--no-preload` | Without RetroArch or the themes: much quicker. They can be installed later in the console |
| `--with-hekate` | Hekate, too, in the installer |

The options for the system go after `--` in `nxd build`: `sudo ./nxd build --variant xfce -- --user neon`.

## Changing an image

What it has is in lists, not in scripts:

| | |
|---|---|
| `config/variants/<name>.conf` | An image: its lists, its user, its session, what is left out, what is turned off. A new file is a new image |
| `config/packages/*.list` | The packages that it installs |
| `packages/nxd-<name>/` | The files that it adds to the system, [as a package](packages.md) |
| `config/hooks/*.sh`, `config/hooks/<name>/*.sh` | What has to be done inside, once everything is installed |
| `config/overlay/common/` | The files that only an image has: `fstab`, `hostname`, `hosts` |
| `config/apt/repos/` | Other repositories, with their key and what is taken from them |
| `config/nxd.conf` | What is common: versions, addresses, the options of the kernel |

To know whether a list can be installed, without root and without installing anything:

```bash
./nxd container spike --contents
```

It tries it with and without the packages of Switchroot, and writes what fails in `spike-report.md`.

## Tests

```bash
tests/test-lists.sh          # the lists
tests/packages.sh            # the packages
sudo tests/integration.sh    # a whole system, with a fake repository
sudo tests/image.sh          # the installer
```

## In GitHub

| Workflow | When | |
|---|---|---|
| `ci.yml` | Each push | The tests |
| `packages.yml` | Each push to `main` | The packages, in the pre-release `continuous` |
| `build.yml` | A tag `vX.Y` or `vX.Y.Z` | The images and the packages, in the release of that tag. By hand, it only builds |

`vX.Y` and `vX.Y.0` are releases, and any other `vX.Y.Z` a pre-release. The consoles
update their packages from both. GitHub does not take files of 2 GiB or more, so the build warns if an installer gets there.
