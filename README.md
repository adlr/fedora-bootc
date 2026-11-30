# fedora-bootc

A personal Fedora (GNOME / Silverblue) bootc image, currently Fedora 45, rebuilt daily by GitHub Actions
and pushed to `ghcr.io/<owner>/fedora-bootc`.

Includes: git, gcc/g++, make, cmake, autotools, gdb, Google Chrome, gtk-v4l,
gnome-tweaks, jetbrains-mono-fonts-all, gcolor3, emacs-nw, evtest, igt-gpu-tools (`intel_gpu_top`), dbus-daemon, vte291-devel, ripgrep, tig, tmux, mosh, glow, chezmoi, Dash to Panel (patched),
Xournal++, qpdf, tesseract-osd, drm-utils, lm_sensors, ddcutil, android-tools, copr-cli,
EasyEffects, dconf-editor, NetBird (from NetBird's repo; service enabled, run
`netbird up` to log in), gh, ocrmypdf, VLC,
Audacity, GIMP, Visual Studio Code (from Microsoft's repo), full ffmpeg codecs,
VLC's extra codec plugins and the full Intel VA-API driver for hardware video decoding
(from [RPM Fusion](https://rpmfusion.org/); check with `vainfo`), Claude Code (stable channel, from
Anthropic's dnf repo), [opencode](https://opencode.ai/) (latest CLI build, in `/usr/bin`), framework-system (`framework_tool`, from the
[Terra](https://terrapkg.com/) repo), [neiro](https://gitlab.com/wolf-yuan/neiro) (latest
release's RPM; to use it, run `neiro import <Windows partition or driver>`, then
`systemctl --user enable --now neiro.service`). `sshd` is enabled, and fingerprint authentication is on (enroll in Settings → Users).

Tags: `45`, `45-YYYYMMDD`, and `latest` (which follows the release set as `LATEST` in
`.github/workflows/build.yml`, currently 45). See [Fedora releases](#fedora-releases).

## Prerequisite: make the image pullable

After the first workflow run, open your GitHub profile → Packages → `fedora-bootc` →
Package settings and set visibility to **Public**, or log in on the target machine
(`sudo podman login ghcr.io`) so `bootc` can pull the image.

## Install from USB (recommended): Silverblue, then switch

This uses the stock interactive installer, so you pick the disk and create your user
as usual.

1. On another Fedora machine, install Fedora Media Writer (`sudo dnf install mediawriter`),
   have it download **Fedora Silverblue 45**, and write it to a USB stick.
2. Boot the target machine from the USB stick and install. Create your user (as an
   administrator) during first-boot setup.
3. Switch to this image and reboot:

   ```sh
   sudo bootc switch ghcr.io/<owner>/fedora-bootc:45
   sudo systemctl reboot
   ```

4. Confirm with `bootc status`, then copy your SSH key over from another machine:
   `ssh-copy-id <user>@<host>`.

The same `bootc switch` command works on any existing Fedora Atomic or bootc machine;
existing users and data are kept.

## Install from USB: custom ISO of this image

> **Warning:** this ISO installs **unattended** and erases the target's disk without
> prompting. Disconnect any drives you want to keep.

On another Fedora machine, create `config.toml` with your user:

```toml
[[customizations.user]]
name = "adlr"
password = "changeme"           # change after first login
key = "ssh-ed25519 AAAA... adlr"
groups = ["wheel"]
```

Build the ISO:

```sh
mkdir -p output
sudo podman pull ghcr.io/<owner>/fedora-bootc:45
sudo podman run --rm -it --privileged --pull=newer \
  --security-opt label=type:unconfined_t \
  -v ./config.toml:/config.toml:ro -v ./output:/output \
  -v /var/lib/containers/storage:/var/lib/containers/storage \
  quay.io/centos-bootc/bootc-image-builder:latest \
  --type anaconda-iso --rootfs btrfs \
  ghcr.io/<owner>/fedora-bootc:45
```

Write `output/bootiso/install.iso` to a USB stick with Fedora Media Writer
("Select .iso file"), or with `dd`:

```sh
sudo dd if=output/bootiso/install.iso of=/dev/sdX bs=4M status=progress oflag=direct conv=fsync
```

Use `--type qcow2` or `--type raw` instead of `anaconda-iso` for a VM disk image.

## Fedora releases

Each Fedora release gets its own tag, so machines stay on a release until you move them.
`.github/workflows/build.yml` lists the releases that are built daily (`VERSIONS`) and
the one `latest` follows (`LATEST`).

- **Track a release:** `sudo bootc switch ghcr.io/<owner>/fedora-bootc:45`. A machine on
  `:latest` that's already running the 45 image switches without downloading anything.
- **Test the next release:** add it to `VERSIONS`, e.g. `'["45", "46"]'`. Both are then
  built daily as `:45` and `:46`; machines on `:45` don't move. Switch a test machine with
  `sudo bootc switch ghcr.io/<owner>/fedora-bootc:46`.
- **Move everything over:** `bootc switch` each machine to `:46`, set `LATEST` to 46, and
  drop 45 from `VERSIONS` once nothing uses it.
- **Rawhide, or a one-off build:** Actions → Build Fedora bootc images → Run workflow,
  and enter `rawhide` (tagged `:rawhide` and `:rawhide-YYYYMMDD`) or a release number.
  Rawhide is never built automatically.

Each release needs its chroot (e.g. `fedora-46-x86_64`, or `fedora-rawhide-x86_64`)
enabled in the
[COPR's settings](https://copr.fedorainfracloud.org/coprs/andrewdelosreyes/gnome-patched/edit/),
or the patched-package and extension builds fail. Before a release branches from rawhide,
its tag on quay.io is rawhide itself (as of writing, `fedora-silverblue:46` is rawhide),
so the image is built against the COPR's rawhide chroot until branching. Third-party
repos (Chrome, VS Code, Terra, RPM Fusion, NetBird) may lag behind a new release or not
cover rawhide.

## Updates

Updates are manual. The image is rebuilt daily, but installed machines don't fetch or
apply it on their own (`bootc-fetch-apply-updates.timer` is disabled in the
Silverblue base). To update:

```sh
sudo bootc upgrade        # download the newest build of your tag; applied on next boot
sudo systemctl reboot
```

`bootc status` shows the booted image and any staged update. To go back to the
previous image, run `sudo bootc rollback` and reboot.

## Patched packages (COPR)

Packages with a patch in `patches/` are rebuilt with that patch in the
[andrewdelosreyes/gnome-patched](https://copr.fedorainfracloud.org/coprs/andrewdelosreyes/gnome-patched/)
COPR, and the image replaces the stock versions with them.

Before each image build, `scripts/build-patched.sh` runs inside the base image. For
each patched package it:

1. reads the version the base image ships, e.g. `vte291-0.84.1-1.fc45` (or, for a
   package the base image doesn't ship, the newest version in the Fedora repos);
2. skips it if the COPR already has `vte291-0.84.1-1.fc45.patched` (or a later
   `.patched.<N>` rebuild);
3. otherwise downloads that exact SRPM from Koji, adds `.patched` (or `.patched.<N>` on
   a forced rebuild) to the release and the patch to the spec, checks the patch applies,
   and submits it to COPR.

The workflow waits for the COPR builds and fails if any of them fail, so the image isn't
built.

**One run, one set of versions:** the workflow first resolves the base image tag to a
digest, and every job uses that exact image (it's recorded in the image's
`org.opencontainers.image.base.digest` label). The packaging jobs list the COPR builds
they made sure exist, and the image build installs exactly those with
`scripts/install-copr.sh`: installed packages are upgraded to them, and packages the
base image doesn't ship (dash-to-panel, the extensions) are installed. The build fails
if any installed package that one of those builds provides comes from anywhere else.
A local `podman build` without `--build-arg COPR_SRPMS=...` uses the newest COPR builds.

**Patch names:** `patches/<source package>-<upstream version>.patch`, e.g.
`patches/libinput-1.32.0.patch`. If there's no patch for the exact version, the newest
patch for an older version is tried. To patch another package, add a file here.
If the base image doesn't ship the package, its patched build is installed.

**The kernel** (`patches/kernel-<version>.patch`; there is none at the moment, so the
image uses Fedora's kernel) is handled a little differently:
kernel.spec doesn't apply extra `Patch` tags, so the patch replaces the spec's
(normally empty) `linux-kernel-test.patch`, and only the base kernel is built (no debug
variants, debuginfo, tools or UKI; `kernel-tools` and `python3-perf` stay stock). The
build still takes hours in COPR, and it reruns
every time Fedora updates the kernel. The image gets e.g. `7.3.3-300.fc45.patched`, and
its initramfs is regenerated during the image build. COPR kernels aren't signed with
Fedora's Secure Boot key, so the target machine needs Secure Boot disabled (or the kernel
signed with your own enrolled MOK key).

**Setup:** the workflow needs your COPR API token as the `COPR_CONFIG` repository secret
(Settings → Secrets and variables → Actions). Copy the config shown at
<https://copr.fedorainfracloud.org/api/> (the same content as `~/.config/copr`). COPR
tokens expire after 180 days, so renew the secret when they do.

**Rebuilding after changing a patch** (when Fedora's package version hasn't changed):
run the workflow manually (Actions → Build Fedora bootc images → Run workflow) and pass
a comma-separated list of package names in **rebuild** (e.g. `mutter` or
`mutter,vte291`). That forces a rebuild with an incremented suffix (`.patched.2`,
`.patched.3`, …) so COPR and the image pick up the new build cleanly without deleting
the old one.

**Testing locally** (dry run: builds the SRPMs and checks the patches apply, but doesn't
submit anything; add `-f mutter` to test an updated patch for an already-built version):

```sh
podman run --rm -v "$PWD:/src:z" quay.io/fedora/fedora-silverblue:45 \
  /src/scripts/build-patched.sh -n
```

To submit from your machine, add `-e COPR_CONFIG="$(cat ~/.config/copr)"` and drop `-n`.

## GNOME Shell extensions (COPR)

The extensions in `extensions.txt` are packaged in the same COPR and installed
system-wide, into `/usr/share/gnome-shell/extensions/<uuid>`. Enable them per user
with the Extensions app or `gnome-extensions enable <uuid>`.

Before each image build, `scripts/build-extensions.sh` runs inside the base image. For
each extension it finds the repository's highest `vN` tag and, unless the COPR already
has that version (e.g. `gnome-shell-extension-stablestruts-1`), clones the tag, runs
its build command, and submits a noarch SRPM whose source is the resulting zip. The
package version is `N`.

The LG UltraFine Brightness extension needs hidraw access to the display. The
Containerfile copies its udev rule from the installed extension to
`/usr/lib/udev/rules.d/`, so the extension works without asking for root.

To add an extension, add a line to `extensions.txt`: package name, license, repository,
the zip's path in the repository, and the build command. To rebuild an existing version
(e.g. after changing the spec the script generates), pass its package name in the manual
workflow's **rebuild** input (or `-f <pkg>` locally), which bumps its RPM release
(`1` → `2` → …).

Dry run (builds the zips and SRPMs without submitting):

```sh
podman run --rm -v "$PWD:/src:z" quay.io/fedora/fedora-silverblue:45 \
  /src/scripts/build-extensions.sh -n
```

## Desktop defaults (dconf)

Files in `files/dconf/` are installed to `/etc/dconf/db/local.d/` as system-wide
defaults; users' own settings still take precedence. To refresh the Ptyxis defaults
from your current setup:

```sh
dconf dump /org/gnome/Ptyxis/ \
  | sed -e 's|^\[/\]$|[org/gnome/Ptyxis]|;t' -e 's|^\[\(.*\)\]$|[org/gnome/Ptyxis/\1]|' \
  > files/dconf/50-ptyxis
```

The same works for other apps: dump their path and rewrite the section headers to
absolute paths (without the leading `/`) in a new `files/dconf/` keyfile.

## Notes

- Chrome lives in `/usr/lib/google`, with `/opt/google` symlinked to it at boot through
  tmpfiles.d, so it's part of the immutable image and updates with each build.
- Chrome's desktop file launches it with `ACCESSIBILITY_ENABLED=1`, so its AT-SPI
  accessibility tree is available (three-finger tab switching uses it). Starting
  `google-chrome` from a terminal doesn't set it.
- opencode is the standalone binary in `/usr/bin`, so `opencode upgrade` can't replace
  it (`/usr` is read-only); each image build picks up the latest release. Run
  `opencode auth login` per user to sign in.
