#!/usr/bin/env bash

# Package installation, dispatched by platform:
#   macOS              -> packages/Brewfile via `brew bundle`
#   Arch or derivative -> setup/packages-pacman.sh (packages/pacman.txt and
#                         packages/pacman-desktop.txt)
#   any other Linux    -> setup/packages-apt.sh (apt sources, then packages/apt.txt)
#
# The private helpers below are shared by the two Linux steps. Those files are
# only ever sourced from here (and by test/packages.bats, which sources this one
# first), so they can rely on them.

setup_packages() {
  section "Installing packages"

  # collected explicitly: a bare sequence would return the last `… || warn`, which
  # is always 0, so a failed `brew bundle` would never reach the exit code.
  local rc=0

  if is_macos; then
    # `./dot packages` on its own never ran setup/prereqs.sh, so brew may be
    # installed without being on this process's PATH — same as in cmd_install
    brew_shellenv
    # On a fresh Mac under --dry-run, the prereqs step only said it *would*
    # install Homebrew, so its absence here is an artefact of the forecast. Same
    # guard as in setup/vim.sh and setup/shell.sh.
    if ! has brew; then
      if [ -z "$DRY_RUN" ]; then
        err "Homebrew missing — run dot install"
        return 1
      fi
      info "Homebrew not installed yet — dot install installs it before this step"
      ok "would install the Brewfile packages once Homebrew is there"
      return 0
    fi
    run brew update  || warn "brew update failed"
    run brew upgrade || warn "brew upgrade failed"
    # An entry that did not install is a real gap, not a cosmetic one: unlike
    # packages/apt.txt, the Brewfile lists nothing that is expected to be
    # unavailable. Same severity as the upstream installers on Linux.
    if run brew bundle --file="$DOTFILES_ROOT/packages/Brewfile"; then
      ok_run "Homebrew packages up to date" "would install the Brewfile packages"
    else
      err "brew bundle reported failures — see above"
      rc=1
    fi
    run brew cleanup || warn "brew cleanup failed"
  elif is_linux && is_arch; then
    # shellcheck source=setup/packages-pacman.sh
    source "$DOTFILES_ROOT/setup/packages-pacman.sh"
    setup_packages_pacman || rc=1
  elif is_linux; then
    # shellcheck source=setup/packages-apt.sh
    source "$DOTFILES_ROOT/setup/packages-apt.sh"
    setup_packages_apt || rc=1
  else
    warn "unknown platform — skipping packages"
  fi

  return "$rc"
}

# Read packages/$1 (apt.txt, pacman.txt, …) into the global $PKG_LIST — the names
# that apply to this machine — dropping the lines whose tag does not match it.
# Line format: `name [@tag] [# comment]`. The array is declared inside the
# function, not at file scope: like every setup/*.sh this one must do nothing at
# source time.
#
# Fills a global instead of echoing its result, on purpose: with
# `pkgs="$(_pkg_read_list apt.txt)"` the warn below would land in $pkgs as if it
# were a package name, and its $LOG_WARNINGS increment would die with the
# subshell. `while … done < file` runs in the current shell, so array and
# counter both live.
_pkg_read_list() {
  local list="$1" line name tag
  PKG_LIST=()
  while IFS= read -r line; do
    line="${line%%#*}"            # drop the comment, if any
    # unquoted read: collapses the padding, and leaves $name empty on a blank line
    read -r name tag _ <<<"$line"
    [ -n "$name" ] || continue
    case "$tag" in
      "")      ;;
      @wsl)    is_wsl    || continue ;;
      '@!wsl') is_wsl    && continue ;;
      @ubuntu) is_ubuntu || continue ;;
      # not a silent skip: a typo'd tag is indistinguishable from a real one, and
      # installing the package everywhere would be the wrong guess as often as not
      *) warn "$list: unknown tag $tag on $name — skipped"; continue ;;
    esac
    PKG_LIST+=("$name")
  done < "$DOTFILES_ROOT/packages/$list"
}

# Install $PKG_LIST with the command in "$@", the names appended: the whole list
# in one call, and when that fails, one call per package. Sets the global
# $PKG_UNAVAILABLE to the number of names that failed on their own — a global for
# the same reason as $PKG_LIST.
#
# apt and pacman are both all-or-nothing: one name they cannot resolve aborts
# the whole transaction and installs nothing. The fallback costs a few seconds
# but only loses the packages that really are unavailable. Those are warnings,
# not errors: apt.txt deliberately lists names that do not exist everywhere, so
# an error would make every run on such a machine exit non-zero for a situation
# the list itself expects.
#
# Returns 1 (with an err) when *none* of them got through — that is the package
# manager or sudo being unreachable, not a packaging gap, and the caller's
# closing ok would otherwise put a ✓ on a run that installed nothing.
_pkg_install() {
  local pkg total=0
  PKG_UNAVAILABLE=0
  if [ "${#PKG_LIST[@]}" -eq 0 ]; then
    warn "the package list names nothing for this machine"
    return 0
  fi
  run "$@" "${PKG_LIST[@]}" && return 0

  warn "the batch install failed — retrying package by package"
  for pkg in "${PKG_LIST[@]}"; do
    total=$((total + 1))
    run "$@" "$pkg" ||
      { warn "$pkg unavailable"; PKG_UNAVAILABLE=$((PKG_UNAVAILABLE + 1)); }
  done
  # `run` returns 0 under --dry-run, so a forecast never lands here
  if [ "$PKG_UNAVAILABLE" -eq "$total" ]; then
    err "nothing installed — the package manager or sudo is unreachable, not a packaging gap"
    return 1
  fi
  return 0
}

# antidote — the zsh plugin manager. Neither apt nor the Arch repos carry it
# (only the AUR does), so it is a clone on every Linux; home/.zshrc looks there.
_pkg_antidote() {
  if [ -d "$HOME/.antidote" ]; then
    skip "antidote"
    return 0
  fi
  info "Installing antidote..."
  run git clone --depth=1 https://github.com/mattmc3/antidote.git "$HOME/.antidote" &&
    return 0
  err "antidote clone failed — zsh plugins will not load"
  return 1
}

# Expose the command $1 under the name $2 via ~/.local/bin, which home/.exports
# puts on PATH: for a distro that ships a tool under a name other than upstream's
# (Ubuntu's `batcat`, Arch's `helix`), while the rest of this repo — home/.exports,
# setup/git.sh, `dot doctor` — calls it by the upstream one.
#
# The link itself counts as "already there" as well as $2 on PATH: this process
# may have been started from a shell that predates ~/.local/bin on PATH. And a
# real file at that path is somebody's own and is never linked over.
_pkg_alias_bin() {
  local from="$1" to="$2" dest="$HOME/.local/bin/$2"
  has "$from" || return 0
  if has "$to" || [ -e "$dest" ]; then
    return 0
  fi
  if run mkdir -p "$HOME/.local/bin" && run ln -sf "$(command -v "$from")" "$dest"; then
    ok_run "linked $from -> ~/.local/bin/$to" "would link $from -> ~/.local/bin/$to"
  else
    warn "could not link $from to ~/.local/bin/$to"
  fi
}
