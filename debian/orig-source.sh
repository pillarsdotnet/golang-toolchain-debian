#!/bin/bash
# Fetch upstream's Go toolchain and write it as the orig tarball, so
# dpkg-buildpackage builds offline:
#
#   golang-toolchain_<v>.orig.tar.gz   the whole toolchain tree
#
# UPSTREAM'S OWN BUILD, NOT A REBUILD FROM SOURCE. Rebuilding Go from source
# needs a Go to bootstrap with, which is the circularity this package exists
# to break; and the binary upstream ships is the one its own release testing
# covers. So this repackages, and the question becomes how to trust the bytes.
#
# THE BYTES ARE VERIFIED AGAINST sum.golang.org, Go's append-only transparency
# log, because the toolchain is published as a Go module -
# golang.org/toolchain - and not only as a tarball on a download page. That is
# a stronger check than a checksum fetched from the same host as the file it
# covers: the log is public, append-only, and witnessed, so a substituted
# toolchain cannot be served to one client alone without the substitution
# being permanently visible. "go mod download" refuses the module outright if
# its hash is not the one the log carries, which is why there is no explicit
# sha256sum step below - the verification is the download.
#
# GOTOOLCHAIN NAMES THE VERSION BEING FETCHED, and that is load-bearing rather
# than decorative. Asking for the module with "go mod download" alone leaves
# every file in the cache mode 0444, with no executable bit anywhere - the
# tree unpacks but /usr/lib/go-1.27/bin/go will not run, and "chmod -R u+rwX"
# does NOT repair it, because X only sets the bit on files that already have
# one somewhere. Measured 2026-12-09. Asking go to SWITCH to the toolchain
# instead makes it prepare the tree for execution, which extracts bin/ and
# pkg/tool/ as 0555. The switch is therefore how the package gets a working
# compiler, and the modes are then normalised by dh_fixperms at build time.
#
# ONE PLATFORM, linux-amd64, named here because the toolchain module is
# published per platform and there is no way to derive one from the other.
# debian/control says Architecture: amd64 to match. A second architecture
# means a second module and a second component tarball, not a rebuild.
set -euo pipefail

version="${1:?usage: $0 <upstream-version>}"
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../.."
platform="linux-amd64"
module="golang.org/toolchain"
modver="v0.0.1-go${version}.${platform}"
work="$(mktemp -d)"
# The module cache is written read-only, so it has to be made writable before
# it can be removed.
trap 'chmod -R u+w "$work" 2>/dev/null || true; rm -rf "$work"' EXIT

# THE BOOTSTRAP GO IS THE ARCHIVE'S, on PATH, and that is the point: see
# debian/control for why this one Build-Depends is unversioned. It is used to
# fetch and verify, never to compile.
command -v go >/dev/null || {
    echo "FATAL: no go on PATH. Install this package's build dependencies." >&2
    exit 1
}
echo "bootstrap: $(go version)" >&2

export GOPATH="$work/gopath" GOMODCACHE="$work/gopath/pkg/mod"
export GOFLAGS=-modcacherw
export GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH="$(dpkg-parsechangelog -l "$here/changelog" -STimestamp)"

# Reproducible archives, dated from debian/changelog rather than 1970.
pack() { # <directory under $work> <output>
    tar -C "$work" --sort=name --owner=0 --group=0 --numeric-owner \
        --mtime="@$SOURCE_DATE_EPOCH" -cf - "$1" | gzip -n > "$2"
    echo "wrote $(basename "$2")" >&2
}

mkdir -p "$here/upstream"

# The switch described in the header: this is what extracts the tree
# executable, and it fails if the log does not carry this exact toolchain.
echo "fetching and verifying ${module}@${modver} against ${GOSUMDB}" >&2
GOTOOLCHAIN="go${version}" go version >&2

dir="$(go mod download -json "${module}@${modver}" |
    sed -n 's/^\t"Dir": "\(.*\)",$/\1/p')"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
    echo "FATAL: ${module}@${modver} did not resolve to a directory." >&2
    exit 1
fi

# Recorded so that a later build can be told apart from this one by more than
# a version string, and so a changed upstream artefact is a visible diff.
go mod download -json "${module}@${modver}" |
    sed -n 's/^\t"\(Path\|Version\|Sum\)": "\(.*\)",$/\2/p' |
    paste -sd' ' - > "$here/upstream/go-sums"
echo "recorded $(cat "$here/upstream/go-sums")" >&2

# REFUSING a tree whose compiler does not run or does not say what was asked
# for is the whole check that the switch above did what the header claims. A
# 0444 tree reaches this line and stops here rather than shipping.
if [ ! -x "$dir/bin/go" ]; then
    echo "FATAL: $dir/bin/go is not executable, so the toolchain module was" >&2
    echo "downloaded rather than prepared. See the GOTOOLCHAIN note above." >&2
    exit 1
fi
got="$("$dir/bin/go" version | awk '{print $3}')"
if [ "$got" != "go${version}" ]; then
    echo "FATAL: the fetched toolchain reports ${got}, not go${version}." >&2
    exit 1
fi
echo "fetched toolchain reports ${got} and runs" >&2

cp -a "$dir" "$work/golang-toolchain-${version}"
chmod -R u+w "$work/golang-toolchain-${version}"
pack "golang-toolchain-${version}" \
    "$out/golang-toolchain_${version}.orig.tar.gz"
