# setup/

Guidance for the phase scripts. See the root `AGENTS.md` for the architecture and the shell-script
conventions that apply everywhere.

## Linux dispatch (`packages.sh`, `prereqs.sh`)

Both pick the package manager by `is_arch`: pacman on Arch and its derivatives, apt everywhere
else. `setup/packages.sh` holds the private helpers both Linux steps share and is the only file
that sources them: `_pkg_read_list` (the list parser), `_pkg_install` (batch, then one call per
package), `_pkg_antidote` and `_pkg_alias_bin` (a distro-renamed binary under its upstream name in
`~/.local/bin`).

## pacman (`packages-pacman.sh`)

- Official repos only. No AUR: vanilla Arch ships no helper, and nothing listed needs one.
- `pacman -Syu --noconfirm` once, as a step of its own, then every install is
  `pacman -S --needed --noconfirm …`. Installing against synced databases without upgrading is a
  partial upgrade, which Arch does not support, so a failed upgrade installs nothing. Kept apart
  so the per-package fallback neither repeats the upgrade once per name nor reports a failed
  upgrade as every package unavailable.
- `setup/prereqs.sh` and `bootstrap.sh` use `-S --needed` without `-y`: against the databases of
  the last upgrade that is no partial upgrade, and the one system upgrade of a run belongs to
  `packages`. Databases too stale for the mirrors fail the download; both then point at
  `pacman -Syu`.
- `--noconfirm` answers a conflict prompt with its default, no; the package then shows up as
  unavailable rather than hanging the run.
- Desktop applications live in `packages/pacman-desktop.txt`, installed in a second transaction
  after `pacman.txt` so that an unavailable app never sends the command-line tools into the
  per-package fallback. Skipped as a whole under WSL.

## Third-party apt sources (`packages-apt.sh`)

`setup/packages-apt.sh` adds every third-party apt source up front, then **one** `apt-get install`
pulls the whole of `packages/apt.txt` — helix included, as `hx`, from Ubuntu 26.04 on. Only what
apt cannot carry at all comes after: helix on older releases (classic snap), antidote (git clone
`~/.antidote`) and starship (upstream installer), plus `~/.bun/_bun`, the zsh completion the bun
deb does not ship (`_apt_bun_completions`).

- Sources: **WakeMeOps** (`deb.wakemeops.com`, components `dev devops terminal`) for `kubectl`,
  `helm`, `yq`, `bat`, `bun`, `pnpm`, `github-cli` (`gh`) and `glab`; the **git PPA** (`ppa:git-core/ppa` — upstream's own stable build);
  **NodeSource** for `nodejs`, pinned to an explicit major (`local major` in `_apt_repo_node`) —
  `setup_current.x` would write whichever major is current that day, and the guard would keep
  every machine on it forever.
- A source whose package exists anyway only **warns** on failure and returns 0 — git and
  NodeSource, where the run still ends with a git/node, just the distro's older one. The helix
  step in section 4 `err`s and counts as a failed step, because once apt had no `hx` the snap is
  the only source there is. It also errs when snapd is installed but not running (no
  `/run/snapd.socket`) — the `snapd` package always ships `/usr/bin/snap`.
- Each `_apt_repo_*` is guarded by its sources file, never by `has <tool>`: WakeMeOps on the
  exact `Components:` line (so changing the component list reaches machines that already have
  the repo), NodeSource and git through `_apt_source_enabled`, which searches `sources.list.d/`
  — NodeSource for the URL of its major (so a bump reaches every machine), git for the PPA plus
  the current release codename from `os_codename`. A `has` guard would freeze them on whatever
  the machine got first, and a node from nvm would stop the repo from being added at all. Only
  WakeMeOps names a file, because the line it needs is *in* that file; the others search the
  directory, because apt takes both the old `.list` and the deb822 `.sources` format and
  upstream installers switch between them without notice — a filename guard stops matching the
  day that happens, silently re-running the installer on every `./dot packages`.
- A source only counts when it is **enabled**: a commented-out line or a deb822 `Enabled: no`
  does not — `do-release-upgrade` leaves third-party sources behind in exactly those two shapes,
  and a guard that took them for live would never re-add them.
- WakeMeOps sits at apt's default priority 500, unpinned. That is a deliberate choice, and
  `yq` is where it bites: the distro ships a *different* tool under that name (a python wrapper
  around jq, 3.x). Only the version comparison keeps mikefarah's 4.x in front, so `./dot doctor`
  checks which `yq` actually landed rather than assume.
- The prerequisites the sources need are installed by `setup/prereqs.sh`, one phase earlier;
  step 1 here only *checks* for them (`curl`, `gpg` and `add-apt-repository`) and
  `err`s pointing at `./dot install` — the same shape as the `has brew` check in
  `setup/packages.sh`, and the reason `./dot packages` is no longer self-sufficient on a bare
  machine. `git` is in that prereq list for a reason of its own: the antidote clone in step 4
  must not depend on the `apt.txt` batch having gone through. They all stay listed in `apt.txt`
  as well — installing them twice costs nothing, and that list has to remain the full picture.
  Between those and `bootstrap.sh`, which brings the `git` that clones the repo, the only thing
  a bare machine needs by hand is the `curl` that fetches the bootstrap; `README.md`'s
  Requirements section says exactly that and should keep saying it.

## Toolchains (`toolchains.sh`)

rustup, on every platform, from its upstream installer, which adds `. "$HOME/.cargo/env"` to the
local `~/.zshenv`, `~/.profile` and `~/.bashrc` itself. `cmd_packages` calls it after
`setup_packages`, so on Linux it runs behind the apt or pacman batch that brings `cc`.
