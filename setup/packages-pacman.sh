#!/usr/bin/env bash

# Linux package installation for Arch and its derivatives (CachyOS, EndeavourOS,
# Manjaro) — the counterpart to `brew bundle` and setup/packages-apt.sh.
#
# Much shorter than the apt step: the official repos carry everything this repo
# wants in a current version, so there are no third-party sources to add. A full
# system upgrade, then one pacman transaction installs packages/pacman.txt and a
# second one packages/pacman-desktop.txt, and only what they cannot provide comes
# after — antidote (AUR only, so a git clone) and the `hx` and `zed` names that
# Arch does not install helix and zed under.
#
# The AUR is deliberately not used: it needs a helper (paru, yay) that vanilla
# Arch does not ship, and nothing listed is worth one — see packages/pacman.txt
# for what that leaves out.
#
# Sourced from setup/packages.sh, whose _pkg_* helpers it uses. Every step is
# guarded, so re-running is cheap.

setup_packages_pacman() {
  local failed=0 unavailable=0

  # --- 1. the system upgrade --------------------------------------------------
  # Arch does not support partial upgrades: `pacman -S foo` against freshly
  # synced databases on a system that was not upgraded along with them is exactly
  # one. So the sync comes with a full upgrade — what `brew upgrade` does on
  # macOS — as a step of its own, and the installs below run only once it went
  # through. Kept out of the install call on purpose: a failed upgrade is then
  # reported as one, instead of failing every name in _pkg_install's
  # per-package fallback, which would retry the whole upgrade once per name.
  #
  # --noconfirm because apt-get gets -y: a prompt (a conflict, a replacement)
  # takes its default, which aborts the transaction rather than hanging the run.
  info "System upgrade"
  if run sudo pacman -Syu --noconfirm; then
    ok_run "system up to date" "would upgrade the system"

    # --- 2. the packages ------------------------------------------------------
    # Plain -S now: the system matches the databases it was just synced against.
    # --needed skips what is installed already; a conflict prompt (go-yq vs.
    # python's yq) declines, and that package is reported as unavailable.
    info "pacman packages from packages/pacman.txt"
    _pkg_read_list pacman.txt
    _pkg_install sudo pacman -S --needed --noconfirm || failed=$((failed + 1))
    unavailable=$PKG_UNAVAILABLE

    # The desktop apps in a transaction of their own, so that one of them being
    # unavailable never sends the command-line tools into the per-package
    # fallback. Not under WSL: Windows runs the desktop there.
    if is_wsl; then
      skip "desktop packages (WSL)"
    else
      info "desktop packages from packages/pacman-desktop.txt"
      _pkg_read_list pacman-desktop.txt
      _pkg_install sudo pacman -S --needed --noconfirm || failed=$((failed + 1))
      unavailable=$((unavailable + PKG_UNAVAILABLE))
    fi
  else
    err "pacman -Syu failed — installing nothing on a system out of sync with its databases"
    failed=$((failed + 1))
  fi

  # --- 3. what pacman cannot provide ------------------------------------------
  _pkg_antidote || failed=$((failed + 1))

  # helix — the package installs /usr/bin/helix, upstream's binary is `hx`, and
  # home/.exports, setup/git.sh and `dot doctor` all go by `hx`
  _pkg_alias_bin helix hx

  # zed — the package installs /usr/bin/zeditor, upstream's CLI is `zed` (as in
  # `zed .`). A no-op without zed installed, e.g. under WSL, where the Windows
  # app provides `zed`.
  _pkg_alias_bin zeditor zed

  if [ "$failed" -gt 0 ]; then
    warn "$failed package step(s) failed — see the errors above"
    return 1
  fi
  # a bare "up to date" would be a ✓ over packages that are not installed
  local note=""
  [ "$unavailable" -gt 0 ] && note=" ($unavailable unavailable — see the warnings above)"
  ok_run "Linux packages up to date$note" "would install the Linux packages"
}
