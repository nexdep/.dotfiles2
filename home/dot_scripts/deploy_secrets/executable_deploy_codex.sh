#!/usr/bin/env bash
# Write ~/.codex-mit-<name>/config.toml for each MIT ChatGPT workspace, with the
# workspace id pulled from gopass. Each dir is a separate Codex home: use it with
#   CODEX_HOME=~/.codex-mit-<name> codex
#
# Required gopass entries:
#
#   codex/mit-research-workspace-id
#   codex/mit-enterprise-workspace-id
#
# Codex writes its own state into config.toml (e.g. [projects."…"] trust
# levels), so an existing file is not clobbered: only the three managed
# top-level keys are replaced, everything else is kept. Re-running the script
# gives the same file.
#
# Deployed to ~/.scripts/deploy_secrets/ but never run by bootstrap: run it
# manually on a fresh machine or when a workspace id changes. Needs an unlocked
# gopass store, so run ~/.scripts/gpg/import-gpg-key.sh first if the personal
# GPG key isn't in the keyring yet.
#
# Self-contained on purpose (no lib/common.sh) since it runs outside the repo.
set -euo pipefail

# name|gopass entry
WORKSPACES=(
  "research|codex/mit-research-workspace-id"
  "enterprise|codex/mit-enterprise-workspace-id"
)

UUID_RE='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

log() {
  printf '\033[1;34m[codex-config]\033[0m %s\n' "$*"
}

warn() {
  printf '\033[1;31m[codex-config]\033[0m %s\n' "$*" >&2
}

die() {
  warn "$*"
  exit 1
}

deploy_workspace() {
  local name="$1"
  local entry="$2"
  local codex_home="$HOME/.codex-mit-${name}"
  local config="$codex_home/config.toml"
  local tmp="$TMP_DIR/config-${name}.toml"
  local workspace_id

  log "fetching ${entry}"
  if ! workspace_id="$(gopass show --password --nosync "$entry")"; then
    warn "could not fetch gopass entry: ${entry}"
    return 1
  fi
  if [[ ! "$workspace_id" =~ $UUID_RE ]]; then
    warn "gopass entry is not a workspace UUID: ${entry}"
    return 1
  fi

  if ! install -d -m 700 "$codex_home"; then
    warn "could not create ${codex_home}"
    return 1
  fi

  {
    printf 'forced_login_method = "chatgpt"\n'
    printf 'forced_chatgpt_workspace_id = "%s"\n' "$workspace_id"
    printf 'cli_auth_credentials_store = "file"\n'
    # Keep the existing file minus the managed keys in its top-level section
    # (before the first [table] header); top-level keys must precede tables,
    # so writing ours first keeps the TOML valid.
    if [[ -f "$config" ]]; then
      awk '
        /^[[:space:]]*\[/ { in_table = 1 }
        !in_table && /^[[:space:]]*(forced_login_method|forced_chatgpt_workspace_id|cli_auth_credentials_store)[[:space:]]*=/ { next }
        { print }
      ' "$config"
    fi
  } >"$tmp" || {
    warn "could not build ${config}"
    return 1
  }

  if ! install -T -m 600 "$tmp" "$config"; then
    warn "could not install ${config}"
    return 1
  fi

  log "wrote ${config} (use: CODEX_HOME=~/.codex-mit-${name} codex)"
}

[[ "${EUID}" -ne 0 ]] || die "run this script as your normal user, without sudo"

for dependency in gopass awk; do
  command -v "$dependency" >/dev/null 2>&1 ||
    die "required command not found: ${dependency}"
done

umask 077
TMP_DIR="$(mktemp -d)" || die "could not create a temporary directory"
trap 'rm -rf -- "$TMP_DIR"' EXIT

successes=0
failures=0
for workspace in "${WORKSPACES[@]}"; do
  if deploy_workspace "${workspace%%|*}" "${workspace#*|}"; then
    ((successes += 1))
  else
    ((failures += 1))
  fi
done

log "completed: ${successes} written, ${failures} failed"
((failures == 0))
