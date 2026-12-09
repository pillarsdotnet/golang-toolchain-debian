# golang-toolchain

Packages upstream's own Go toolchain as `golang-1.27`, so builds in this
estate can take a Go newer than Ubuntu carries from apt instead of fetching
one mid-build. The toolchain is still upstream's binary release, still
verified against `sum.golang.org`; only the moment of verification moves, from
every dependent build to once, here.

A Go binary embeds the standard library it was compiled against, and the
vulnerability scan that gates publication reads that version out of every
package. So the compiler is a security dependency with its own clock, and
Ubuntu's clock is the wrong one: a stable series takes a new Go minor at
release, while Go patches the standard library every few weeks.

## Why not an external repository

That was tried first, and failing is why this exists.
`ppa:longsleep/golang-backports` carries a newer Go than the archive for both
series built here, and on 2026-12-09 that was 1.27.4 against the archive's
1.27.1. Two days earlier it would have been enough. Then six advisories landed
against 1.27.4 — `CVE-2026-97044`, `-97047`, `-97048`, `-97049`, `-97050` and
`-97053`, all fixed in 1.27.5 — the PPA still carried 1.27.4 for every suite
it serves, and nothing reachable from apt could build a package the scan would
accept.

## What it costs

A Go security release now has to be packaged here and published before any
dependent package can be rebuilt against it. The arrangement this replaced
needed only a version bump in the dependent package, so this is a real step
backwards in lead time, accepted for the offline build and the single
declaration point.

`debian/watch` and the weekly build make the lag visible. Use
`uscan --report` to see whether a newer patch release exists; the scheduled
build fails once the packaged toolchain has advisories against it, which is
the signal to update rather than something to wait for a human to notice.

## Following a new Go minor

Rename the binary package in `debian/control` from `golang-1.27` to
`golang-1.28`, rename `debian/golang-1.27.lintian-overrides` to match, widen
the pattern in `debian/watch`, and update `debian/changelog`. Everything else
follows: `debian/rules` reads the series out of the package name and installs
to the matching `/usr/lib/go-<x.y>`, and `debian/orig-source.sh` reads the
full version out of the changelog.

Only those four. The overrides file is the one that will be forgotten, because
nothing fails loudly without it — `lintian` simply starts reporting a hundred
errors that were already there and already understood.

That rename is a decision, not an upgrade — the package name is a contract
with every package that build-depends on it, and both have to move together.

## Layout and coexistence

Installs the complete toolchain under `/usr/lib/go-1.27`, the same path and
layout the archive's own packages use, and claims nothing in `/usr/bin`. A
dependent build puts `/usr/lib/go-1.27/bin` on `PATH` exactly as it would for
Ubuntu's package, and the host's `golang-go` is left alone.

Because it ships what Ubuntu splits across `golang-1.27-go` and
`golang-1.27-src`, it declares `Conflicts`, `Replaces` and `Provides` on both.
The archive's `-doc` package shares no file with it and is not named.

## Building

`debian/orig-source.sh <version>` fetches and verifies the toolchain and
writes the orig tarball. It refuses to write one whose compiler does not run
or does not report the version asked for, which is the check that upstream's
tree arrived executable — the module cache stores every file mode `0444`, and
`chmod -R u+rwX` does not repair that.

`.forgejo/build-check` builds the package from the committed packaging in a
throwaway container for each series, runs `lintian`, scans the result and
publishes it. It builds from `git archive HEAD`, not the working tree, so a
change has to be committed before it is tested.
