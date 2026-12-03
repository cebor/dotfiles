#!/usr/bin/env bash
# Toolchains: rustup, pnpm and bun, from their upstream installers, on both
# platforms. The layout is the same everywhere — ~/.cargo, ~/.local/share/pnpm,
# ~/.bun — and home/.zshenv is what puts those on PATH.
#
# Left alone, each installer edits the shell config to add itself, and through
# a linked ~/.zshrc that edit lands in home/.zshrc. So every call switches that
# off, each in the only way its installer offers:
#
#   rustup  --no-modify-path
#   pnpm    PNPM_NO_MODIFY_PATH=1, with PNPM_HOME pinned to the shared path
#           (pnpm's own default on macOS would be ~/Library/pnpm)
#   bun     SHELL=/bin/sh — deliberate, not a typo. bun's installer has no
#           opt-out; it picks the rc file to edit by `basename "$SHELL"`, and
#           its `*)` branch is the only one that writes nothing.
#
# Install only, never update: the tools update themselves (`rustup update`,
# `bun upgrade`, `pnpm self-update`). The skip guards test the absolute paths,
# not `has`, because ./dot may run in a shell that never read home/.zshenv.

setup_toolchains() {
  section "Installing toolchains"
  local failed=0

  if [ -x "$HOME/.cargo/bin/rustup" ]; then
    skip "rustup"
  else
    info "Installing rustup..."
    if ! run bash -c 'set -o pipefail; curl --proto =https --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --no-modify-path'; then
      err "rustup install failed"
      failed=$((failed + 1))
    fi
  fi

  if [ -x "$HOME/.local/share/pnpm/bin/pnpm" ]; then
    skip "pnpm"
  else
    info "Installing pnpm..."
    if ! run bash -c 'set -o pipefail; curl -fsSL https://get.pnpm.io/install.sh | PNPM_HOME="$HOME/.local/share/pnpm" PNPM_NO_MODIFY_PATH=1 sh -'; then
      err "pnpm install failed"
      failed=$((failed + 1))
    fi
  fi

  if [ -x "$HOME/.bun/bin/bun" ]; then
    skip "bun"
  else
    info "Installing bun..."
    if ! run bash -c 'set -o pipefail; curl -fsSL https://bun.sh/install | SHELL=/bin/sh bash'; then
      err "bun install failed"
      failed=$((failed + 1))
    fi
  fi

  # the zsh completion home/.zshrc puts on $fpath. Rewritten on every run so it
  # follows `bun upgrade`; via a temp file so a failed run never leaves a
  # truncated _bun behind. `bun completions` prints to a non-tty stdout, and
  # picks the shell from $SHELL — the same call bun's own installer makes.
  if [ -x "$HOME/.bun/bin/bun" ] || [ -n "$DRY_RUN" ]; then
    if run bash -c 'SHELL=zsh "$HOME/.bun/bin/bun" completions > "$HOME/.bun/_bun.tmp" && mv "$HOME/.bun/_bun.tmp" "$HOME/.bun/_bun"'; then
      ok_run "bun completions written to ~/.bun/_bun" "would write bun completions to ~/.bun/_bun"
    else
      run rm -f "$HOME/.bun/_bun.tmp"
      warn "could not write bun completions"
    fi
  fi

  if [ "$failed" -gt 0 ]; then
    warn "$failed toolchain step(s) failed — see the errors above"
    return 1
  fi
  ok_run "toolchains present" "would install the missing toolchains"
}
