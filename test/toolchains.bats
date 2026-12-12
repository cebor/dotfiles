#!/usr/bin/env bats
#
# setup_toolchains: the rustup installer is a curl pipe, so `curl` is stubbed to serve
# a fake installer that records the environment and arguments it was started
# with. No network, and nothing outside the sandbox is touched.

load helper

setup() {
  setup_sandbox
  load_dotfiles
  # shellcheck source=../setup/toolchains.sh
  source "$DOTFILES_ROOT/setup/toolchains.sh"
}

teardown() { teardown_sandbox; }

# curl hands out a script that appends one line per installer run to
# $SANDBOX/installs; $SANDBOX is exported, so the piped shell sees it
fake_installer() {
  cat > "$SANDBOX/installer.sh" <<'EOF'
printf 'args=%s\n' "$*" >> "$SANDBOX/installs"
EOF
  stub_script curl "printf '%s\n' \"\$*\" >> '$SANDBOX/calls'; cat '$SANDBOX/installer.sh'"
}

@test "the rustup installer runs unattended" {
  fake_installer
  setup_toolchains >/dev/null

  local installs calls line
  installs=()
  while IFS= read -r line; do installs+=("$line"); done < "$SANDBOX/installs"
  [ "${#installs[@]}" -eq 1 ]
  [ "${installs[0]}" = 'args=-y' ]

  calls=()
  while IFS= read -r line; do calls+=("$line"); done < "$SANDBOX/calls"
  [ "${#calls[@]}" -eq 1 ]
  [[ "${calls[0]}" == *sh.rustup.rs* ]]

  [ "$LOG_ERRORS" -eq 0 ]
}

@test "a present rustup is skipped" {
  mkdir -p "$HOME/.cargo/bin"
  printf '#!/bin/sh\n' > "$HOME/.cargo/bin/rustup"
  chmod +x "$HOME/.cargo/bin/rustup"
  stub_bin curl

  setup_toolchains >/dev/null

  if stub_called curl; then return 1; fi
}

@test "a dry run installs and writes nothing" {
  local before
  DRY_RUN=1
  stub_bin curl
  before="$(snapshot_fs "$HOME")"

  setup_toolchains >/dev/null

  [ "$before" = "$(snapshot_fs "$HOME")" ]
  if stub_called curl; then return 1; fi
}

@test "a failed installer fails the step" {
  # pipefail is what turns curl's failure into the pipe's status; without it the
  # shell reading an empty script would succeed and the step would report ok
  stub_bin curl 1
  local rc=0
  setup_toolchains >/dev/null || rc=$?

  [ "$rc" -eq 1 ]
  [ "$LOG_ERRORS" -eq 1 ]
}
