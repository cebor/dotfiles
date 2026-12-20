#!/usr/bin/env bats
#
# setup/packages.sh and the two Linux steps it dispatches to — the list parser,
# the batch install, the apt source guard and the distro dispatch itself. The
# _apt_repo_* steps run `curl | sudo bash` and are out of reach here;
# _pkg_read_list is pure and is the only place Linux package names are decided,
# and _apt_source_enabled, which those steps are guarded by, only reads files.
#
# The design _pkg_read_list has to keep: it fills the global $PKG_LIST rather
# than echoing. In a `pkgs="$(_pkg_read_list apt.txt)"` the warn below would land
# in $pkgs as if it were a package name, and its $LOG_WARNINGS increment would
# die with the subshell — both of which are asserted here.
#
# Also _apt_bun_completions and _pkg_alias_bin, which only run a stub and write
# under $HOME.

load helper

setup() {
  setup_sandbox
  load_dotfiles
  # packages.sh first: it holds the _pkg_* helpers both Linux steps use
  # shellcheck source=../setup/packages.sh
  source "$DOTFILES_ROOT/setup/packages.sh"
  # shellcheck source=../setup/packages-apt.sh
  source "$DOTFILES_ROOT/setup/packages-apt.sh"
  # shellcheck source=../setup/packages-pacman.sh
  source "$DOTFILES_ROOT/setup/packages-pacman.sh"
  REPO_ROOT="$DOTFILES_ROOT"
  APT_SOURCES_DIR="$SANDBOX/sources.list.d"
  mkdir -p "$APT_SOURCES_DIR"
}

teardown() { teardown_sandbox; }

# Point _pkg_read_list apt.txt at a throwaway packages/apt.txt.
# (The parser is the same for every list; apt.txt stands in for all of them.)
apt_fixture() {
  DOTFILES_ROOT="$SANDBOX/fix"
  mkdir -p "$DOTFILES_ROOT/packages"
  printf '%s\n' "$1" > "$DOTFILES_ROOT/packages/apt.txt"
}

# The two predicates the tags dispatch on are plain functions, so a test just
# redefines them rather than faking /proc/version and /etc/os-release.
platform() {
  eval "is_wsl() { return $1; }"
  eval "is_ubuntu() { return $2; }"
}

FIXTURE='# a header comment

zsh
git         # inline comment
wslu        @wsl
xclip       @!wsl
helix       @ubuntu
   tmux
'

@test "_pkg_read_list drops comments, blank lines and padding" {
  apt_fixture 'zsh

# a comment
git   # trailing comment
   tmux   '
  platform 1 1
  _pkg_read_list apt.txt
  [ "${PKG_LIST[*]}" = "zsh git tmux" ]
}

@test "@wsl and @!wsl select on the machine" {
  apt_fixture "$FIXTURE"

  platform 0 1          # WSL, not plain Ubuntu
  _pkg_read_list apt.txt
  [ "${PKG_LIST[*]}" = "zsh git wslu tmux" ]

  platform 1 1          # neither
  _pkg_read_list apt.txt
  [ "${PKG_LIST[*]}" = "zsh git xclip tmux" ]
}

@test "@ubuntu selects on the distribution" {
  apt_fixture "$FIXTURE"

  platform 1 0          # Ubuntu, not WSL
  _pkg_read_list apt.txt
  [ "${PKG_LIST[*]}" = "zsh git xclip helix tmux" ]

  platform 0 0          # WSL and Ubuntu
  _pkg_read_list apt.txt
  [ "${PKG_LIST[*]}" = "zsh git wslu helix tmux" ]
}

@test "an unknown tag warns and drops the line" {
  apt_fixture 'zsh
mystery   @nope
git'
  platform 1 1

  # capturing the output takes a subshell, so this call's array and counter are
  # lost with it — the exact reason _pkg_read_list fills a global instead of
  # echoing, and why the assertions below need a second, direct call
  bats_run _pkg_read_list apt.txt
  [[ "$output" == *"unknown tag @nope on mystery"* ]]

  _pkg_read_list apt.txt

  # a typo'd tag is indistinguishable from a real one, and installing anyway
  # would be the wrong guess as often as not
  [ "${PKG_LIST[*]}" = "zsh git" ]

  # the two things the design exists for: the warning text is not mistaken for a
  # package name, and the counter increment survives
  [ "$LOG_WARNINGS" -eq 1 ]
  [[ "${PKG_LIST[*]}" != *"unknown tag"* ]]
  [[ "${PKG_LIST[*]}" != *"mystery"* ]]
}

@test "_pkg_read_list starts from empty on every call" {
  apt_fixture 'zsh'
  platform 1 1
  _pkg_read_list apt.txt
  _pkg_read_list apt.txt
  [ "${#PKG_LIST[@]}" -eq 1 ]
}

@test "the repo's own package lists parse cleanly on every platform" {
  DOTFILES_ROOT="$REPO_ROOT"
  local list wsl ubuntu
  for list in apt.txt pacman.txt pacman-desktop.txt; do
    for wsl in 0 1; do
      for ubuntu in 0 1; do
        platform "$wsl" "$ubuntu"
        reset_counters
        _pkg_read_list "$list"
        [ "$LOG_WARNINGS" -eq 0 ]
        [ "${#PKG_LIST[@]}" -gt 0 ]
        local pkg
        for pkg in "${PKG_LIST[@]}"; do
          [[ "$pkg" =~ ^[a-z0-9][a-z0-9+.-]*$ ]] || {
            echo "$list: not a plausible package name: $pkg"
            return 1
          }
        done
      done
    done
  done
}

@test "the tagged packages in the repo's lists land on the right machines" {
  DOTFILES_ROOT="$REPO_ROOT"

  local list
  for list in apt.txt pacman.txt; do
    platform 0 1          # WSL
    _pkg_read_list "$list"
    [[ " ${PKG_LIST[*]} " != *" xclip "* ]]

    platform 1 0          # not WSL
    _pkg_read_list "$list"
    [[ " ${PKG_LIST[*]} " == *" xclip "* ]]
  done

  # Arch's `yq` is the python jq wrapper that doctor warns about
  _pkg_read_list pacman.txt
  [[ " ${PKG_LIST[*]} " == *" go-yq "* ]]
  [[ " ${PKG_LIST[*]} " != *" yq "* ]]

  # untagged, so they land everywhere: vim and the add-apt-repository package the
  # git PPA needs, which is also in the set setup/prereqs.sh installs
  local machine
  for machine in "0 1" "1 0"; do
    # shellcheck disable=SC2086 # two arguments, deliberately split
    platform $machine
    _pkg_read_list apt.txt
    [[ " ${PKG_LIST[*]} " == *" vim "* ]]
    [[ " ${PKG_LIST[*]} " == *" software-properties-common "* ]]
  done
}

@test "an apt source a release upgrade disabled does not count" {
  printf '%s\n' 'Types: deb' 'URIs: https://deb.nodesource.com/node_26.x' \
    'Suites: nodistro' 'Components: main' 'Enabled: no' \
    > "$APT_SOURCES_DIR/nodesource.sources"
  if _apt_source_enabled 'deb\.nodesource\.com/node_26\.x'; then return 1; fi

  printf '%s\n' 'Types: deb' 'URIs: https://deb.nodesource.com/node_26.x' \
    'Suites: nodistro' 'Components: main' \
    > "$APT_SOURCES_DIR/nodesource.sources"
  printf '%s\n' '# deb https://deb.nodesource.com/node_24.x nodistro main # disabled on upgrade to resolute' \
    > "$APT_SOURCES_DIR/old.list"
  _apt_source_enabled 'deb\.nodesource\.com/node_26\.x'
  if _apt_source_enabled 'node_24\.x'; then return 1; fi
}

@test "bun completions are written for zsh" {
  # echoes the shell it was asked for, which is what picks the script bun prints
  stub_script bun 'printf "SHELL=%s %s\n" "$SHELL" "$*"'

  _apt_bun_completions >/dev/null

  # the sandbox $HOME starts empty, so this also covers creating ~/.bun
  [ "$(cat "$HOME/.bun/_bun")" = "SHELL=zsh completions" ]
  [ ! -e "$HOME/.bun/_bun.tmp" ]
}

@test "a failed bun completions run leaves no file behind" {
  stub_bin bun 1

  _apt_bun_completions >/dev/null

  [ ! -e "$HOME/.bun/_bun" ]
  [ ! -e "$HOME/.bun/_bun.tmp" ]
  [ "$LOG_WARNINGS" -eq 1 ]
  [ "$LOG_ERRORS" -eq 0 ]
}

@test "a dry run writes no bun completions" {
  local before
  DRY_RUN=1
  stub_bin bun
  before="$(snapshot_fs "$HOME")"

  _apt_bun_completions >/dev/null

  [ "$before" = "$(snapshot_fs "$HOME")" ]
  if stub_called bun; then return 1; fi
}

@test "a PPA for another release does not count" {
  printf '%s\n' 'Types: deb' 'URIs: https://ppa.launchpadcontent.net/git-core/ppa/ubuntu/' \
    'Suites: noble' 'Components: main' > "$APT_SOURCES_DIR/git.sources"
  if _apt_source_enabled 'git-core/ppa' resolute; then return 1; fi

  printf '%s\n' 'Types: deb' 'URIs: https://ppa.launchpadcontent.net/git-core/ppa/ubuntu/' \
    'Suites: resolute' 'Components: main' > "$APT_SOURCES_DIR/git.sources"
  _apt_source_enabled 'git-core/ppa' resolute
}

# --- the batch install ------------------------------------------------------

# A package manager that refuses any transaction naming `nope` — what apt and
# pacman both do with a name they cannot resolve.
stub_pm() {
  stub_script pm "printf '%s\n' \"\$*\" >> '$SANDBOX/calls'
for a; do [ \"\$a\" = nope ] && exit 1; done
exit 0"
}

@test "_pkg_install falls back to one call per package and loses only the bad name" {
  stub_pm
  PKG_LIST=(zsh nope git)

  _pkg_install pm install >/dev/null

  [ "$PKG_UNAVAILABLE" -eq 1 ]
  [ "$LOG_ERRORS" -eq 0 ]
  # the failed batch, then each name on its own
  [ "$(cat "$SANDBOX/calls")" = "install zsh nope git
install zsh
install nope
install git" ]
}

@test "_pkg_install is one call when the batch goes through" {
  stub_pm
  PKG_LIST=(zsh git)

  _pkg_install pm install >/dev/null

  [ "$PKG_UNAVAILABLE" -eq 0 ]
  [ "$LOG_WARNINGS" -eq 0 ]
  [ "$(cat "$SANDBOX/calls")" = "install zsh git" ]
}

@test "_pkg_install fails when not a single package got through" {
  # every name failing is the package manager or sudo, not a packaging gap — the
  # closing ok of the step must not stand over it
  stub_bin pm 1
  PKG_LIST=(zsh git)
  local rc=0

  _pkg_install pm install >/dev/null || rc=$?

  [ "$rc" -eq 1 ]
  [ "$LOG_ERRORS" -eq 1 ]
  [ "$PKG_UNAVAILABLE" -eq 2 ]
}

# --- the distro dispatch ----------------------------------------------------

# setup_packages under --dry-run on the given os-release; every package manager
# is a stub that exits 99, so reaching one fails the assertions below.
dispatch_dry_run() {
  os_release_fixture "$@"
  OS=linux
  DRY_RUN=1
  local cmd
  for cmd in sudo apt-get pacman snap; do stub_bin "$cmd" 99; done
  bats_run setup_packages
}

@test "Arch and its derivatives install with pacman, never apt" {
  local home_before
  home_before="$(snapshot_fs "$HOME")"

  # the upgrade first, then the installs on their own
  dispatch_dry_run cachyos arch
  [[ "$output" == *"sudo pacman -Syu --noconfirm"*"sudo pacman -S --needed --noconfirm"*" go-yq "* ]]
  [[ "$output" != *"apt-get"* ]]

  dispatch_dry_run arch ""
  [[ "$output" == *"sudo pacman -Syu --noconfirm"*"sudo pacman -S --needed --noconfirm"* ]]

  [ "$home_before" = "$(snapshot_fs "$HOME")" ]
  if [ -f "$SANDBOX/calls" ]; then cat "$SANDBOX/calls"; return 1; fi
}

@test "on Arch, a failed system upgrade installs nothing" {
  # installing against databases the system was not upgraded to is the partial
  # upgrade Arch does not support
  os_release_fixture cachyos arch
  OS=linux
  stub_script sudo "printf '%s\n' \"\$*\" >> '$SANDBOX/calls'
case \" \$* \" in *' -Syu '*) exit 1 ;; esac
exit 0"
  mkdir -p "$HOME/.antidote"
  local rc=0

  setup_packages_pacman >/dev/null || rc=$?

  [ "$rc" -eq 1 ]
  [ "$LOG_ERRORS" -eq 1 ]
  grep -q -- 'pacman -Syu' "$SANDBOX/calls"
  if grep -q -- 'pacman -S ' "$SANDBOX/calls"; then cat "$SANDBOX/calls"; return 1; fi
}

@test "the Arch desktop list is installed outside WSL only" {
  DOTFILES_ROOT="$SANDBOX/fix"
  mkdir -p "$DOTFILES_ROOT/packages"
  echo clitool > "$DOTFILES_ROOT/packages/pacman.txt"
  echo guiapp > "$DOTFILES_ROOT/packages/pacman-desktop.txt"
  DRY_RUN=1
  local cmd
  for cmd in sudo pacman; do stub_bin "$cmd" 99; done

  platform 1 1
  bats_run setup_packages_pacman
  [[ "$output" == *"--noconfirm clitool"* ]]
  [[ "$output" == *"--noconfirm guiapp"* ]]

  # Windows runs the desktop under WSL
  platform 0 1
  bats_run setup_packages_pacman
  [[ "$output" == *"--noconfirm clitool"* ]]
  [[ "$output" != *"guiapp"* ]]

  if [ -f "$SANDBOX/calls" ]; then cat "$SANDBOX/calls"; return 1; fi
}

@test "Ubuntu installs with apt, never pacman" {
  dispatch_dry_run ubuntu debian
  [[ "$output" == *"sudo apt-get install -y"*" software-properties-common "* ]]
  [[ "$output" != *"pacman"* ]]
  if [ -f "$SANDBOX/calls" ]; then cat "$SANDBOX/calls"; return 1; fi
}

# --- ~/.local/bin aliases ---------------------------------------------------

# Generic names rather than helix/hx: a real hx on the machine running the suite
# would make the function skip, and the test would pass for the wrong reason.

@test "_pkg_alias_bin links a distro-renamed binary under its upstream name" {
  stub_bin distrotool

  _pkg_alias_bin distrotool upstreamtool-xyz >/dev/null

  [ "$(readlink "$HOME/.local/bin/upstreamtool-xyz")" = "$SANDBOX/bin/distrotool" ]
  [ "$LOG_WARNINGS" -eq 0 ]
}

@test "_pkg_alias_bin never links over a real file" {
  stub_bin distrotool
  mkfile "$HOME/.local/bin/upstreamtool-xyz" "mine"

  _pkg_alias_bin distrotool upstreamtool-xyz >/dev/null

  [ ! -L "$HOME/.local/bin/upstreamtool-xyz" ]
  [ "$(cat "$HOME/.local/bin/upstreamtool-xyz")" = "mine" ]
}

@test "a dry run links no alias" {
  local before
  DRY_RUN=1
  stub_bin distrotool
  before="$(snapshot_fs "$HOME")"

  _pkg_alias_bin distrotool upstreamtool-xyz >/dev/null

  [ "$before" = "$(snapshot_fs "$HOME")" ]
}
