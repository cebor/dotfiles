#!/usr/bin/env bats
#
# setup/packages-linux.sh — the apt.txt parser and the source guard. The
# _apt_repo_* steps run `curl | sudo bash` and are out of reach here;
# _apt_read_list is pure and is the only place Linux package names are decided,
# and _apt_source_enabled, which those steps are guarded by, only reads files.
#
# The design it has to keep: it fills the global $APT_PACKAGES rather than
# echoing. In a `pkgs="$(_apt_read_list)"` the warn below would land in $pkgs as
# if it were a package name, and its $LOG_WARNINGS increment would die with the
# subshell — both of which are asserted here.
#
# Also _apt_bun_completions, which only runs `bun` and writes under $HOME.

load helper

setup() {
  setup_sandbox
  load_dotfiles
  # shellcheck source=../setup/packages-linux.sh
  source "$DOTFILES_ROOT/setup/packages-linux.sh"
  REPO_ROOT="$DOTFILES_ROOT"
  APT_SOURCES_DIR="$SANDBOX/sources.list.d"
  mkdir -p "$APT_SOURCES_DIR"
}

teardown() { teardown_sandbox; }

# Point _apt_read_list at a throwaway packages/apt.txt.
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

@test "_apt_read_list drops comments, blank lines and padding" {
  apt_fixture 'zsh

# a comment
git   # trailing comment
   tmux   '
  platform 1 1
  _apt_read_list
  [ "${APT_PACKAGES[*]}" = "zsh git tmux" ]
}

@test "@wsl and @!wsl select on the machine" {
  apt_fixture "$FIXTURE"

  platform 0 1          # WSL, not plain Ubuntu
  _apt_read_list
  [ "${APT_PACKAGES[*]}" = "zsh git wslu tmux" ]

  platform 1 1          # neither
  _apt_read_list
  [ "${APT_PACKAGES[*]}" = "zsh git xclip tmux" ]
}

@test "@ubuntu selects on the distribution" {
  apt_fixture "$FIXTURE"

  platform 1 0          # Ubuntu, not WSL
  _apt_read_list
  [ "${APT_PACKAGES[*]}" = "zsh git xclip helix tmux" ]

  platform 0 0          # WSL and Ubuntu
  _apt_read_list
  [ "${APT_PACKAGES[*]}" = "zsh git wslu helix tmux" ]
}

@test "an unknown tag warns and drops the line" {
  apt_fixture 'zsh
mystery   @nope
git'
  platform 1 1

  # capturing the output takes a subshell, so this call's array and counter are
  # lost with it — the exact reason _apt_read_list fills a global instead of
  # echoing, and why the assertions below need a second, direct call
  bats_run _apt_read_list
  [[ "$output" == *"unknown tag @nope on mystery"* ]]

  _apt_read_list

  # a typo'd tag is indistinguishable from a real one, and installing anyway
  # would be the wrong guess as often as not
  [ "${APT_PACKAGES[*]}" = "zsh git" ]

  # the two things the design exists for: the warning text is not mistaken for a
  # package name, and the counter increment survives
  [ "$LOG_WARNINGS" -eq 1 ]
  [[ "${APT_PACKAGES[*]}" != *"unknown tag"* ]]
  [[ "${APT_PACKAGES[*]}" != *"mystery"* ]]
}

@test "_apt_read_list starts from empty on every call" {
  apt_fixture 'zsh'
  platform 1 1
  _apt_read_list
  _apt_read_list
  [ "${#APT_PACKAGES[@]}" -eq 1 ]
}

@test "the repo's own apt.txt parses cleanly on every platform" {
  DOTFILES_ROOT="$REPO_ROOT"
  local wsl ubuntu
  for wsl in 0 1; do
    for ubuntu in 0 1; do
      platform "$wsl" "$ubuntu"
      reset_counters
      _apt_read_list
      [ "$LOG_WARNINGS" -eq 0 ]
      [ "${#APT_PACKAGES[@]}" -gt 0 ]
      local pkg
      for pkg in "${APT_PACKAGES[@]}"; do
        [[ "$pkg" =~ ^[a-z0-9][a-z0-9+.-]*$ ]] || {
          echo "not a plausible package name: $pkg"
          return 1
        }
      done
    done
  done
}

@test "the tagged packages in the repo's apt.txt land on the right machines" {
  DOTFILES_ROOT="$REPO_ROOT"

  platform 0 1          # WSL
  _apt_read_list
  [[ " ${APT_PACKAGES[*]} " != *" xclip "* ]]

  platform 1 0          # not WSL
  _apt_read_list
  [[ " ${APT_PACKAGES[*]} " == *" xclip "* ]]

  # untagged, so they land everywhere: vim and the add-apt-repository package the
  # git PPA needs, which is also in the set setup/prereqs.sh installs
  local machine
  for machine in "0 1" "1 0"; do
    # shellcheck disable=SC2086 # two arguments, deliberately split
    platform $machine
    _apt_read_list
    [[ " ${APT_PACKAGES[*]} " == *" vim "* ]]
    [[ " ${APT_PACKAGES[*]} " == *" software-properties-common "* ]]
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
