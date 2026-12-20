# AGENTS.md

Personal dotfiles for macOS, WSL2/Ubuntu and Arch (CachyOS). One entrypoint, `dot`, configs
symlinked out of `home/` into `$HOME`. `./dot help` has the full usage; `README.md` is the
user-facing guide.

More specific guidance lives next to the code: `setup/CLAUDE.md` (apt sources, pacman, toolchains)
and `test/CLAUDE.md` (bats harness).

## Layout

| Path | Role |
| --- | --- |
| `dot` | The only entrypoint. Parses global flags, sources `lib/*.sh`, then the needed `setup/*.sh`, and calls its function. |
| `bootstrap.sh` | Runs on a bare machine via `curl … \| bash`: installs `git`, clones the repo, stops. |
| `lib/os.sh` | Platform detection and predicates (`is_macos`, `is_linux`, `is_wsl`, `is_ubuntu`, `is_arch`, `has`, `current_user`, …). Honors `$DOTFILES_OS`; the os-release predicates honor `$OS_RELEASE_FILE` (tests). |
| `lib/log.sh` | All output, `run`/`try`/`ok_run` for mutating commands, `confirm`/`ask` for prompts, the warning/error counters. |
| `lib/link.sh` | The symlink engine and the read-only manifest queries `link_stale` and `link_orphans`. |
| `setup/*.sh` | One file per step, one public function each (`setup_git`, `setup_locale`, …). |
| `packages/` | `Brewfile` (macOS), `apt.txt` (Ubuntu), `pacman.txt` and `pacman-desktop.txt` (Arch). |
| `home/` | Mirrors `$HOME` 1:1. |
| `test/` | bats suite behind `./dot test`, plus `ci-deps.sh` and the `Dockerfile` shared with `.gitlab-ci.yml`. |

## Commands

- `sync`, `packages`, `configure` are the three phases, each runnable on its own.
- `install` runs `setup/prereqs.sh` first, then all three phases.
- `update` fast-forwards the checkout to its upstream, then runs `sync`. Nothing else, since
  `packages` and `configure` need sudo and the network.
- `doctor` is a read-only health check. `test` runs the suite. `help` prints the usage.
- `--linux` forces the Linux path by exporting `$DOTFILES_OS`.

### `dot`

- `main` owns the run summary and the exit code of every mutating command. It exits non-zero when
  `$LOG_ERRORS > 0` or the command returned non-zero. Warnings are reported but are not fatal.
  `doctor`, `test` and `help` own their exit codes and return early.
- `$DOTFILES_ROOT` is derived by resolving `dot`'s own symlink chain (hand-rolled and bounded,
  because BSD `readlink` lacks `-f`). Reached via `~/.local/bin/dot`, a plain dirname would point
  at `~/.local/bin`, and every `source` would fail silently.
- The last line is `{ main "$@"; exit $?; }`, never a bare `main "$@"`. `update` rewrites `dot`
  while bash is still reading it. The group is parsed in full before it runs, and `exit` keeps
  bash from reading the file again.
- `update` only warns about uncommitted changes, because `merge --ff-only` refuses on its own when
  a change would be overwritten. Only `fetch` and `merge` go through `run`, while the read-only
  queries around them run for real. A dry run therefore compares against the last real fetch. The
  run finishes with the code that was sourced at its start, so a pulled change takes effect on the
  next invocation.

### `bootstrap.sh`

It runs before the repo exists, so it **cannot source `lib/*.sh`**. Its output helpers are
deliberate duplicates of `lib/log.sh`. It reads the script from stdin, so it must never prompt.

### `setup/prereqs.sh`

This step installs what `packages` needs: the Xcode CLI tools and Homebrew on macOS, and on Linux
`git curl ca-certificates gnupg software-properties-common` from the distro repo.

- It is the only step before `sync`. On macOS its failure is fatal (`die`), because every later
  phase would fail the same way. On Linux it only sets `rc=1`, because `sync` and `configure` can
  still run.
- It adds no apt sources. A source added without the `apt.txt` batch behind it leaves a machine
  with the source but none of its packages.

## Symlink model

- **Files are symlinked, directories are mirrored as real directories**, so `~/.config` and
  `~/.ssh` stay writable for other tools. Only real files are linked: `link_files` skips symlinks
  and the `.gitignore` patterns (`.DS_Store`, `*.swp`).
- The repo is the source of truth. Editing an already-linked file needs no sync. `./dot sync` is
  only for added, renamed or deleted files, and after the repo has moved (links are absolute).
- A real file in the way is moved to `~/.dotfiles-backup/<timestamp>/` first, with a warning if
  its content differs. If the backup fails, the file stays untouched. `ln -f` must never delete
  the only copy.
- **`_link_state` branch order is load-bearing.** `self` (`$dest -ef $src`, i.e. a directory above
  `$dest` links into `home/`) is tested after `-L`, because a correct link is `-ef` too. It is
  tested before `-e`, which would treat it as a conflict and back up the repo's own file.
- **Manifest** (`~/.local/state/dotfiles/manifest`): the only record of links whose source was
  renamed or deleted.
  - `link_stale` reads it. `link_status` and `doctor` report what it finds.
  - `link_tree` and `link_unlink` carry entries they failed to remove into the new manifest, never
    drop them.
  - `link_orphans`: an entry whose source is gone and whose link points outside `$LINK_SRC`. That
    happens after a repo move, and also for a link somebody made by hand. The two cases are
    indistinguishable, so orphans are only reported and carried forward, never removed.
- **`~/.local/bin/dot`** points at `$DOTFILES_ROOT/dot` and is the one link that does not mirror
  `home/`.
  - It is handled by name (`link_bin`, `link_bin_status`, `_link_bin_state`) and kept **out of the
    manifest**, where `link_orphans` would flag it on every sync.
  - A real file at that path is somebody's own binary. It is never backed up or linked over.
  - `doctor` reports when `command -v dot` resolves elsewhere (graphviz ships a `dot`).
- `link_tree` chmods `~/.ssh` to 700.

## Packages

- **macOS**: `packages/Brewfile` (`brew`, `cask`, `mas`). bun comes from the `oven-sh/bun` tap,
  whose formula ships the zsh completion. pnpm comes from homebrew-core.
- **Linux** is dispatched by distribution family in `setup/packages.sh` and `setup/prereqs.sh`:
  `is_arch` (`arch` in os-release's `ID` or `ID_LIKE`) goes to pacman, everything else to apt.
  `setup/packages.sh` also holds the `_pkg_*` helpers both Linux steps share.
- **Ubuntu**: `setup/packages-apt.sh` adds all third-party apt sources, then installs all of
  `packages/apt.txt` with **one** `apt-get install`. Only what apt cannot carry comes after:
  - helix before Ubuntu 26.04 (classic snap)
  - antidote (clone to `~/.antidote`)
  - starship (upstream installer)
  - `~/.bun/_bun`, the zsh completion that the bun deb lacks

  The sources and their guards and failure policy are documented in `setup/CLAUDE.md`.
- **Arch**: `setup/packages-pacman.sh` installs all of `packages/pacman.txt` in **one** pacman
  transaction from the official repos (a derivative's own, like CachyOS's, included), then the
  desktop applications in `packages/pacman-desktop.txt` in a second one, which is skipped under
  WSL. No AUR, no third-party sources. After them only antidote (clone) and the
  `~/.local/bin/hx` link, because Arch installs helix as `helix`.
- **`packages/apt.txt`**, **`packages/pacman.txt`** and **`packages/pacman-desktop.txt`** are the
  only places Linux package names live.
  - Line format: `name [@tag] [# comment]`. Tags are `@wsl`, `@!wsl` and `@ubuntu`; e.g. `xclip`
    and `wl-clipboard` are `@!wsl`.
  - An unknown tag warns and drops the line rather than guessing.
  - `_pkg_read_list <list>` fills the global `$PKG_LIST` instead of echoing. Inside `$(…)`, a
    `warn` would land in the package list and its counter increment would die with the subshell.
  - `_pkg_install <cmd…>` installs the list in one call and falls back to one call per package,
    because apt and pacman both abort the whole transaction over one unknown name.
- **Toolchains**: `setup/toolchains.sh` installs rustup from upstream on every platform. The
  installer itself adds `. "$HOME/.cargo/env"` to `~/.zshenv`, `~/.profile` and `~/.bashrc`.
  - The repo therefore carries **no** `home/.zshenv`: installers edit that file, and those edits
    must stay local.
  - It installs only. rustup updates itself.
  - Never add `cargo`, `rustc` or `rust` to `apt.txt`, `pacman.txt` or the Brewfile; they would
    shadow rustup's. `build-essential` (`apt.txt`) and `base-devel` (`pacman.txt`) are there for
    rustup.
- **Global bins**: neither `~/.bun/bin` nor pnpm's global bin is on PATH, and nothing is installed
  globally with either. Never run `pnpm setup`, which writes into the linked `~/.zshrc`.

## Shell script conventions

- `#!/usr/bin/env bash`, and **bash 3.2 compatible**, because macOS ships 3.2. That rules out
  `mapfile`, associative arrays and `${var,,}`.
- Scripts use `$DOTFILES_ROOT`. They never `cd` and never self-locate.
- Everything under `lib/` and `setup/` is sourced, never executed, and does nothing at source time.
- Each `setup/*.sh` defines **exactly one public function**. Private helpers carry a `_` prefix.
- **No `set -e`.** Steps may soft-fail with a warning and the run continues, so **every mutating
  command is checked**:
  - Recoverable failures use `try foo` or `run foo || warn …`. Everything else uses `err` or
    `return 1`.
  - Never print `ok` for something that may not have happened.
  - A step with many small mutations snapshots `$LOG_WARNINGS` and prints its closing `ok` only if
    the count is unchanged (see `setup/git.sh`). A step with distinguishable failures keeps a
    `failed` counter (see `setup/packages-apt.sh`).
  - Commands that aggregate steps collect statuses in a local `rc` (`setup_git || rc=1`) and
    `return "$rc"`. A bare sequence returns only its last status, and
    `if is_macos; …; fi` returns 0 on Linux.
- **Output**:
  - All output goes through `lib/log.sh`, never a bare `echo`.
  - The run report goes to **stdout**, `warn` and `err` included, so that `./dot install | tee log`
    keeps it in order.
  - **stderr** carries only the interactive prompts. `ask`'s stdout is its answer, and a prompt
    must stay visible when stdout is piped.
- **Dry run** (`-n`):
  - Mutating commands go through `run`, which echoes the command, does nothing and returns 0 under
    `$DRY_RUN`.
  - Never redirect the `run` call itself (`run foo >/dev/null`), which would swallow the echo. Put
    redirects inside `run bash -c '…'`.
  - A dry run **writes nothing at all**, not even under `$TMPDIR` (see the `/dev/null` manifest in
    `link_tree`).
  - Messages after a `run` carry the tense: `ok_run "yq installed" "would install yq"`, or a local
    `did="would remove"` in loops (see `_prune`, `link_unlink`). A bare `ok` after `run` may only
    state what was already true before the run.
- **Prompts** go through `confirm` and `ask`, which handle `$ASSUME_YES`, `$DRY_RUN` and a missing
  terminal centrally. Callers never re-check those to decide whether to prompt.
  - `confirm` answers no when it cannot ask. `ask` returns empty, and callers handle that.
  - Destructive prompts are additionally gated on `[ -z "$ASSUME_YES" ]`, and only on that,
    because `--yes` would otherwise answer yes to e.g. "restore this backup over `$HOME`?" (see
    `link_unlink`).
  - A step must not fail the run over a question it was not allowed to ask: `./dot install -y` on
    a fresh machine must not exit 1 because the git identity is unset. Re-derive whether asking
    was possible (`$interactive` in `setup/git.sh`), warn either way, and `return 1` only in the
    interactive case. `doctor` keeps the gap visible.
- Use `has`, `is_macos`/`is_linux`/`is_wsl`/`is_ubuntu`/`is_arch` and `current_user` instead of ad-hoc
  `command -v`, `uname`, `/proc/version` or `/etc/os-release` checks, or `$USER`. `$USER` is unset
  under `su`, `sudo -i`, cron and containers.
- Argument parsing uses `case`. Every command rejects options it does not understand.

## Shell startup files

`home/.zshrc` sources `home/.exports`, `home/.aliases` and `home/.functions` on every interactive
shell start.

- They must **not** source `lib/*.sh` (column-0 `source`/`.`; `svenv`'s in-function `source` is
  fine) and must not fork. Use `[[ "$OSTYPE" == … ]]`, `command -v`, `$TTY` instead of `$(tty)`,
  and `"$(</proc/version)"` instead of a `grep` pipeline.
- `.zshrc` evaluates Homebrew's shellenv before sourcing anything else. It uses
  `$HOMEBREW_PREFIX`, never `brew --prefix`, which would fork.
- Completions go on `$fpath` before `antidote load`, whose compinit picks them up. `~/.bun` is on
  fpath for `_bun`; never source `_bun`.
- OS-specific zsh plugins use antidote's `conditional:<func>` in `home/.zsh_plugins.txt`, with the
  function defined in `.zshrc` before `antidote load` (`conditional:has_brew`). A bare
  `antidote bundle …` in `.zshrc` loads nothing; it prints the load script.
- `PI_CONFIG_FILES` (the omp overlays from `home/.config/omp/`) is set only when both overlay files
  exist, because omp aborts on a missing overlay. `ompl` and `ompc` set it unguarded.

## Dotfile rules

- OS differences stay **inline** in the config files, never in per-OS overlay directories.
- **Git** is configured imperatively by `setup/git.sh`; there is no static `.gitconfig`.
  - `user.name` and `user.email` are prompted only when unset.
  - `core.editor` is `hx` only when helix is installed and `vim` otherwise. The step may run before
    `packages`, and a missing editor breaks every `git commit`.
  - The global ignore file is `home/.config/git/ignore`, git's default location.
    `core.excludesfile` is deliberately **unset**, because a value would replace that file rather
    than add to it.
- **`home/.config/git/ignore`** contains two **literal carriage returns** after `Icon` (macOS
  folder-icon files are named `Icon\r`). `.editorconfig` and `.gitattributes` carve out an
  exception for it. Never "clean up" that line, and check with `od -c` after editing.
- **Locale**: `home/.exports` is the single source of truth for `LANG` (`en_US.UTF-8`).
  - `setup/locale.sh` parses the value out of that file (`_locale_wanted`), never from the
    environment. Anything else that needs the locale goes through `_locale_wanted`.
  - On Linux it enables the line in `/etc/locale.gen` and runs `locale-gen "$lang"`. The argument
    is load-bearing: a bare `locale-gen` deletes and rebuilds every locale.
  - It never calls `update-locale`: `/etc/default/locale` is system-wide, while `.exports` owns
    this user's `LANG`. macOS skips the step.
  - `C.UTF-8` is no alternative: BSD libc does not have it.
  - `locale -a` spellings differ (`en_US.utf8` vs `en_US.UTF-8`). Compare only through
    `_locale_normalize`.
- **Editors**: helix (`hx`) is primary. vim is the fallback, with vim-plug, Solarized and
  persistent undo. EditorConfig: 2-space indent, LF.

## Tests

`./dot test` runs `bash -n`, then `shellcheck -x`, then bats over `test/*.bats`, and stops at the
first failing stage. Single file: `bats test/link.bats`. CI-shaped run:
`docker build -f test/Dockerfile -t dot-test . && docker run --rm dot-test`, with
`--build-arg IMAGE=archlinux:latest` for the Arch job.

The suite pins the rules that nothing else enforces. **This list is authoritative**:

- `_link_state` branch order (`self` between `-L` and `-e`)
- a dry run writes nothing at all, in `sync`, `install`, `update`, `link_unlink`, and toolchains
- `run`'s argument re-quoting under `--dry-run`
- `_pkg_read_list` fills a global rather than echoing; `_pkg_install` loses only the names that
  fail on their own, and fails when none got through
- Arch and its derivatives install with pacman, everything else with apt; `is_arch` goes by
  `ID`/`ID_LIKE`, not by a match anywhere in os-release
- on Arch, a failed system upgrade installs nothing, and the desktop list is never installed
  under WSL
- `_pkg_alias_bin` never links over a real file
- the manifest carries forward a link that could not be removed, in `link_tree` and `link_unlink`
- the stdout/stderr split of the report and the prompts
- `~/.local/bin/dot` never enters the manifest
- `dot` works when invoked through that link, or through a chain of links
- `dot` ends in a group that exits
- the two literal carriage returns in `home/.config/git/ignore`
- the startup files source nothing from the repo
- `home/.zshrc` sets up Homebrew's PATH before sourcing anything, defines `has_brew` before
  `antidote load`, and puts `~/.bun` on fpath before `antidote load`
- each `setup/*.sh` defines exactly one public function, nothing under `lib/` or `setup/` runs at
  source time, no script turns on `set -e`
- `dot` and `bootstrap.sh` are the only executables outside `home/.local/bin/`
- `bootstrap.sh` sources nothing from the repo
- every file under `home/` is a real file

**A change to one of these is a change to its test. A new invariant comes with a test.** A rule
that no test asserts is just prose.

## Custom functions

The functions in `home/.functions` (`svenv`, `scpp`, `tunnel`, `pwgen`, `server`, `f`, `bump`,
`dcl`, `ompl`, `ompc`) are load-bearing. Never remove them or change their behavior.

## Common tasks

| Task | Steps |
| --- | --- |
| Add a package | `packages/Brewfile`, `packages/apt.txt` and `packages/pacman.txt` (tag Linux-subset lines; desktop apps on Arch in `packages/pacman-desktop.txt`) → `./dot packages`. New apt source: add an `_apt_repo_*` in `setup/packages-apt.sh` first. |
| Add an alias / zsh plugin | `home/.aliases` / `home/.zsh_plugins.txt` → `exec zsh` |
| Add a config file | place it under `home/` at its `$HOME` path → `./dot sync` |
| Change a macOS setting | `setup/macos-defaults.sh` → `./dot configure macos` |
| Change the locale | `LANG` in `home/.exports` → `./dot configure locale` |
| Update the repo | `./dot update`; `./dot install` for packages and configuration |
| Check the setup | `./dot doctor`, or `./dot sync --status` for links only |

## Platform gotchas

- **`bat`**: WakeMeOps provides it under its real name. Only when that repo is unreachable does
  the distro package win, with the binary `batcat`. For that case `setup/packages-apt.sh` keeps
  the `~/.local/bin/bat` symlink as a fallback (`_pkg_alias_bin`).
- **`hx` on Arch**: the `helix` package installs `/usr/bin/helix` only. `setup/packages-pacman.sh`
  links `~/.local/bin/hx`; `setup/git.sh` falls back to `helix` for `core.editor` when that link is
  not on the running process's PATH yet. Likewise `zed` installs `/usr/bin/zeditor` only, linked
  as `~/.local/bin/zed`.
- **`yq`**: WakeMeOps is unpinned at priority 500. The distro's unrelated python `yq` 3.x loses
  only on version, so `doctor` checks which `yq` actually landed. On Arch `yq` *is* the python
  wrapper and mikefarah's is `go-yq`; the two conflict.
- **Arch**: `./dot packages` runs `pacman -Syu` as a step of its own, then installs with
  `pacman -S --needed`. Arch does not support partial upgrades, so it upgrades the whole system,
  like `brew upgrade` on macOS, and installs nothing when the upgrade fails. `prereqs` and
  `bootstrap.sh` install with `-S --needed` and upgrade nothing. `wrk` is AUR-only and
  not installed. CachyOS defaults to fish; `./dot configure shell` switches the login shell to zsh,
  and `./dot sync` backs up the `~/.zshrc` that `cachyos-zsh-config` put there.
- **SSH**: `home/.ssh/config` uses `IgnoreUnknown UseKeychain` so the macOS-only option does not
  break Linux OpenSSH.
- **Git credentials**: keychain on macOS; libsecret or a 1 h cache on Linux. Arch's git ships the
  libsecret helper (in `git --exec-path`), Ubuntu's does not, so Ubuntu lands on the cache.
- **WSL**:
  - `winopen` (`home/.local/bin`) opens files and URLs in Windows. It is `$BROWSER`, and the `open`
    shim deliberately overrides xdg-utils' `/usr/bin/open`.
  - The clipboard shims use `win32yank.exe`, falling back to `clip.exe` with UTF-16 conversion.
  - The helix snap needs `systemd=true` in `/etc/wsl.conf`.
