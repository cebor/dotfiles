# Read by every zsh there is — interactive shells, scripts and `zsh -c` alike —
# and before .zshrc. So this file holds environment only: no output, no
# `source`, no completions (compinit does not exist yet), no forks.
#
# The entries below are the toolchains setup/toolchains.sh installs (rustup,
# bun, pnpm); their installers are kept from writing any of this themselves.
# Each is guarded on its directory, so a machine without the toolchain gets no
# dead PATH entry.

# Keep $PATH free of duplicates. .exports prepends ~/.local/bin and appends
# /snap/bin unconditionally, and `exec zsh` — which this repo tells you to run
# after every change — re-sources them into an environment that already has both.
typeset -U path PATH

# $path stays unquoted below: "$path" would join the whole array into a single
# element. ("${path[@]}" would work too.)
if [[ -d "$HOME/.cargo/bin" ]]; then
  path=("$HOME/.cargo/bin" $path)
fi

if [[ -d "$HOME/.bun/bin" ]]; then
  export BUN_INSTALL="$HOME/.bun"
  path=("$BUN_INSTALL/bin" $path)
fi

# the same path on macOS on purpose: setup/toolchains.sh installs pnpm here on
# both platforms
if [[ -d "$HOME/.local/share/pnpm" ]]; then
  export PNPM_HOME="$HOME/.local/share/pnpm"
  path=("$PNPM_HOME/bin" $path)
fi
