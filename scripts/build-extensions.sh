#!/bin/bash
# Make sure the COPR has a package for the latest release of each GNOME Shell
# extension in extensions.txt, building it if needed.
#
# Run this inside the base image, which has gnome-extensions for packing:
#   podman run --rm -v "$PWD:/src:z" -e COPR_CONFIG \
#     quay.io/fedora/fedora-silverblue:45 /src/scripts/build-extensions.sh [-n] [-f pkg[,pkg...]]
#
# An extension's latest release is its highest vN tag, and N becomes the
# package version. The extension is built here from that tag, and its zip is
# the source of a noarch RPM that unpacks it into
# /usr/share/gnome-shell/extensions/<uuid>.
#
#   -n             dry run: build the zips and SRPMs, but don't submit
#   -f pkg[,...]   force-rebuild these extensions even if already in COPR,
#                  bumping the RPM release (1 -> 2 -> 3, ...)
#
# COPR_CONFIG, if set, is written to ~/.config/copr (the copr-cli API token).
# SRPM_LIST, if set, is a file that gets the COPR source builds the image
# should install, one per line, e.g. gnome-shell-extension-stablestruts-1-1.fc45.
set -euo pipefail

COPR_PROJECT="${COPR_PROJECT:-andrewdelosreyes/gnome-patched}"
LIST="$(cd "$(dirname "$0")/.." && pwd)/extensions.txt"
WORK="${WORK:-$(mktemp -d)}"

log() { echo "==> $*" >&2; }
die() { echo "ERROR: $*" >&2; exit 1; }

DRY_RUN=no
declare -A FORCE
while getopts "nf:" opt; do
  case "$opt" in
    n) DRY_RUN=yes ;;
    f) IFS=',' read -ra _pkgs <<<"$OPTARG"
       for _p in "${_pkgs[@]}"; do
         _p="${_p#"${_p%%[![:space:]]*}"}"
         _p="${_p%"${_p##*[![:space:]]}"}"
         [ -n "$_p" ] && FORCE["$_p"]=1
       done ;;
    *) die "usage: $0 [-n] [-f pkg[,pkg...]]" ;;
  esac
done
shift $((OPTIND - 1))
[ $# = 0 ] || die "unexpected arguments: $*"

declare -A KNOWN
while read -r _p; do
  KNOWN["$_p"]=1
done < <(awk 'NF && $1 !~ /^#/ { print $1 }' "$LIST")
for pkg in "${!FORCE[@]}"; do
  [ -n "${KNOWN[$pkg]:-}" ] ||
    die "unknown package in -f: $pkg (known: $(printf '%s\n' "${!KNOWN[@]}" | sort | paste -sd ',' | sed 's/,/, /g'))"
done

# Rawhide reports the number it will become (rpm -E %fedora), but its COPR
# chroot is fedora-rawhide-<arch>
if [ "$(. /etc/os-release && echo "${REDHAT_SUPPORT_PRODUCT_VERSION:-}")" = rawhide ]; then
  FEDORA=rawhide
else
  FEDORA="$(rpm -E %fedora)"
fi
CHROOT="fedora-$FEDORA-$(uname -m)"
COPR_URL="https://download.copr.fedorainfracloud.org/results/$COPR_PROJECT/$CHROOT/"

# Highest vN tag in repository $1, e.g. v45
latest_tag() {
  git ls-remote --tags --refs "$1" 'v*' |
    sed -n 's|.*refs/tags/\(v[0-9]\+\)$|\1|p' | sort -V | tail -n1
}

# The COPR's newest source build of package $1 at version $2, if any
copr_nvr() {
  dnf -q repoquery --refresh --repofrompath="gnome-patched,$COPR_URL" \
    --repo=gnome-patched --arch=src --qf '%{version} %{name}-%{version}-%{release}\n' "$1" |
    awk -v v="$2" '$1 == v { print $2 }' | sort -V | tail -n1
}

log "Installing build tools"
dnf install -y -q --setopt=install_weak_deps=False \
  copr-cli git make zip unzip gettext rpm-build python3 >/dev/null 2>&1 ||
  die "failed to install build tools"

# In bootc images /root points into /var and may not exist in a container
if [ ! -d ~ ]; then
  export HOME="$WORK/home"
  mkdir -p "$HOME"
fi

if [ -n "${COPR_CONFIG:-}" ]; then
  mkdir -p ~/.config
  printf '%s\n' "$COPR_CONFIG" > ~/.config/copr
fi

SRPMS=()
TARGETS=()
# Read on fd 3 so the commands in the loop can't consume the list
while read -r -u 3 pkg license url zip cmd; do
  [ -n "$pkg" ] && [ "${pkg:0:1}" != "#" ] || continue
  [ -n "$cmd" ] || die "incomplete line for $pkg in $LIST"

  tag="$(latest_tag "$url")"
  [ -n "$tag" ] || die "no vN tags in $url"
  version="${tag#v}"

  nvr="$(copr_nvr "$pkg" "$version")" || true
  if [ -n "$nvr" ] && [ -z "${FORCE[$pkg]:-}" ]; then
    log "$nvr already in COPR"
    TARGETS+=("$nvr")
    continue
  fi

  rel=1
  if [ -n "$nvr" ]; then
    cur_rel="${nvr##*-}"
    cur_rel="${cur_rel%%.*}"
    [[ "$cur_rel" =~ ^[0-9]+$ ]] || die "unexpected release in $nvr"
    rel=$(( 10#$cur_rel + 1 ))
  fi
  log "Building $pkg-$version-$rel from $url $tag"

  dir="$WORK/$pkg"
  rm -rf "$dir"
  mkdir -p "$dir/rpm" "$dir/out"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$url" "$dir/src"
  (cd "$dir/src" && eval "$cmd") >"$dir/build.log" 2>&1 ||
    { tail -n 30 "$dir/build.log" >&2; die "'$cmd' failed for $pkg"; }
  [ -f "$dir/src/$zip" ] || die "$cmd did not produce $zip for $pkg"
  cp "$dir/src/$zip" "$dir/rpm/"

  # Name, description and uuid from the extension's own metadata
  python3 -I - "$dir/rpm/${zip##*/}" "$dir/rpm/$pkg.spec" \
    "$pkg" "$version" "$rel" "$license" "${url%.git}" <<'EOF'
import json, sys, time, zipfile
zpath, spec, pkg, version, rel, license, url = sys.argv[1:]
with zipfile.ZipFile(zpath) as z:
    meta = json.loads(z.read('metadata.json'))
esc = lambda s: s.replace('%', '%%')
source = zpath.rsplit('/', 1)[-1]
date = time.strftime('%a %b %d %Y', time.gmtime())
packager = 'Andrew de los Reyes <adlr@rosaiclabs.com>'
with open(spec, 'w') as f:
    f.write(f'''\
%global uuid {meta['uuid']}

Name:           {pkg}
Version:        {version}
Release:        {rel}%{{?dist}}
Summary:        GNOME Shell extension: {esc(meta['name'])}
License:        {license}
URL:            {url}
Source0:        {source}
BuildArch:      noarch
BuildRequires:  unzip
Requires:       gnome-shell

%description
{esc(meta.get('description', meta['name']))}

Built from {url} at tag v{version}.

%prep

%build

%install
dest=%{{buildroot}}%{{_datadir}}/gnome-shell/extensions/%{{uuid}}
mkdir -p "$dest"
unzip -q %{{SOURCE0}} -d "$dest"
chmod -R u=rwX,go=rX "$dest"

%files
%{{_datadir}}/gnome-shell/extensions/%{{uuid}}

%changelog
* {date} {packager} - {version}-{rel}
- Built from tag v{version}
''')
EOF

  rpmbuild -bs --define "_sourcedir $dir/rpm" --define "_srcrpmdir $dir/out" \
    "$dir/rpm/$pkg.spec" >/dev/null
  srpm=("$dir/out/$pkg-$version"-*.src.rpm)
  [ -f "${srpm[0]}" ] || die "expected an SRPM for $pkg-$version, got: $(ls "$dir/out")"
  SRPMS+=("${srpm[0]}")
  nvr="${srpm[0]##*/}"
  TARGETS+=("${nvr%.src.rpm}")
done 3<"$LIST"

if [ -n "${SRPM_LIST:-}" ]; then
  printf '%s\n' "${TARGETS[@]}" >"$SRPM_LIST"
fi

if [ "${#SRPMS[@]}" = 0 ]; then
  log "All extensions are up to date"
  exit 0
fi

if [ "$DRY_RUN" = yes ]; then
  log "Dry run, not submitting:"
  printf '  %s\n' "${SRPMS[@]}" >&2
  exit 0
fi

[ -f ~/.config/copr ] || die "no COPR API token: set COPR_CONFIG or create ~/.config/copr"

# Waits for all builds; exits non-zero if any fail
log "Submitting to COPR $COPR_PROJECT ($CHROOT)"
copr-cli build -r "$CHROOT" "$COPR_PROJECT" "${SRPMS[@]}"
