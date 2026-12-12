#!/usr/bin/env bash
# Toolchains: rustup, from its upstream installer, on both platforms.
#
# The installer puts ~/.cargo/bin on PATH itself: it appends `. "$HOME/.cargo/env"`
# to ~/.zshenv, ~/.profile and ~/.bashrc. None of those is linked from home/, so
# the edit stays local to the machine and never lands in the repo.
#
# Install only, never update: rustup updates itself (`rustup update`). The skip
# guard tests the absolute path, not `has`, because ./dot may run in a shell
# that has not sourced ~/.cargo/env yet.

setup_toolchains() {
  section "Installing toolchains"
  local failed=0

  if [ -x "$HOME/.cargo/bin/rustup" ]; then
    skip "rustup"
  else
    info "Installing rustup..."
    if ! run bash -c 'set -o pipefail; curl --proto =https --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y'; then
      err "rustup install failed"
      failed=$((failed + 1))
    fi
  fi

  if [ "$failed" -gt 0 ]; then
    warn "$failed toolchain step(s) failed — see the errors above"
    return 1
  fi
  ok_run "toolchains present" "would install the missing toolchains"
}
