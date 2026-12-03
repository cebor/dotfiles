#!/usr/bin/env bats
#
# setup_toolchains: the installers are curl pipes, so `curl` is stubbed to serve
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
printf 'SHELL=%s NO_MODIFY=%s PNPM_HOME=%s args=%s\n' "$SHELL" "${PNPM_NO_MODIFY_PATH:-}" "${PNPM_HOME:-}" "$*" >> "$SANDBOX/installs"
EOF
  stub_script curl "printf '%s\n' \"\$*\" >> '$SANDBOX/calls'; cat '$SANDBOX/installer.sh'"
}

@test "the installers run with their shell-config edits switched off" {
  # each one would otherwise append to ~/.zshrc — which is home/.zshrc
  fake_installer
  setup_toolchains >/dev/null

  local installs calls line
  installs=()
  while IFS= read -r line; do installs+=("$line"); done < "$SANDBOX/installs"
  [ "${#installs[@]}" -eq 3 ]
  [[ "${installs[0]}" == *'args=-y --no-modify-path' ]]
  [[ "${installs[1]}" == *"NO_MODIFY=1 PNPM_HOME=$HOME/.local/share/pnpm "* ]]
  # bun has no opt-out; only its `*)` shell branch leaves the rc files alone
  [[ "${installs[2]}" == 'SHELL=/bin/sh '* ]]

  calls=()
  while IFS= read -r line; do calls+=("$line"); done < "$SANDBOX/calls"
  [ "${#calls[@]}" -eq 3 ]
  [[ "${calls[0]}" == *sh.rustup.rs* ]]
  [[ "${calls[1]}" == *get.pnpm.io* ]]
  [[ "${calls[2]}" == *bun.sh/install* ]]

  [ "$LOG_ERRORS" -eq 0 ]
}

@test "bun completions are written for zsh, and present toolchains are skipped" {
  mkdir -p "$HOME/.cargo/bin" "$HOME/.local/share/pnpm/bin" "$HOME/.bun/bin"
  printf '#!/bin/sh\n' > "$HOME/.cargo/bin/rustup"
  printf '#!/bin/sh\n' > "$HOME/.local/share/pnpm/bin/pnpm"
  # echoes the shell it was asked for, which is what picks the script bun prints
  printf '#!/bin/sh\nprintf "SHELL=%%s %%s\\n" "$SHELL" "$*"\n' > "$HOME/.bun/bin/bun"
  chmod +x "$HOME/.cargo/bin/rustup" "$HOME/.local/share/pnpm/bin/pnpm" "$HOME/.bun/bin/bun"
  stub_bin curl

  setup_toolchains >/dev/null

  if stub_called curl; then return 1; fi
  [ "$(cat "$HOME/.bun/_bun")" = "SHELL=zsh completions" ]
  [ ! -e "$HOME/.bun/_bun.tmp" ]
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
  [ "$LOG_ERRORS" -eq 3 ]
}
