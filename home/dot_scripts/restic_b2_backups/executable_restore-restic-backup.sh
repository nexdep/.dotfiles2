#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# restore-restic-backup.sh
#
# Purpose:
#   Restores a folder backed up by setup-restic-systemd-backup.sh, typically
#   after redeploying a system.
#
#   This script:
#     1. Checks that restic is installed.
#     2. Checks that these files already exist:
#
#          /etc/restic/password
#          /etc/restic/restic.env
#
#     3. Loads /etc/restic/restic.env.
#     4. Uses BACKUP_OPERATION_NAME to select the repository and snapshots.
#     5. Asks for confirmation.
#     6. Restores the chosen snapshot and verifies the restored files.
#
###############################################################################

die() {
  echo "ERROR: $*" >&2
  exit 1
}

usage() {
  cat <<EOF
Usage: ${0##*/} NAME [--snapshot ID] [--target DIR | --original]
Default: restore latest into a new timestamped directory under /restore.
  --target DIR  Use an empty or new directory.
  --original    Restore in place, allowing overwrites after typed confirmation.
EOF
}

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  usage
  exit 0
fi
if (( $# == 0 )); then
  usage >&2
  exit 2
fi
BACKUP_OPERATION_NAME="$1"
SNAPSHOT_ID="latest"
RESTORE_TARGET=""
original=false
shift

while (( $# )); do
  if [[ "$1" == --original ]]; then
    original=true
    shift
    continue
  fi
  [[ -n "${2:-}" && "$2" != --* && "$2" != *[[:cntrl:]]* ]] ||
    die "Expected a value for $1"
  case "$1" in
    --snapshot) SNAPSHOT_ID="$2" ;;
    --target)
      [[ -z "$RESTORE_TARGET" ]] || die "Specify --target only once."
      RESTORE_TARGET="$2"
      ;;
    *) die "Unknown option: $1" ;;
  esac
  shift 2
done
[[ "$SNAPSHOT_ID" == latest || "$SNAPSHOT_ID" =~ ^[[:xdigit:]]+$ ]] ||
  die "Expected latest or a hexadecimal snapshot ID."

###############################################################################
# Internal paths
###############################################################################

RESTIC_DIR="/etc/restic"
RESTIC_PASSWORD_FILE="${RESTIC_DIR}/password"
RESTIC_ENV_FILE="${RESTIC_DIR}/restic.env"

###############################################################################
# Helper functions
###############################################################################

yes_or_no() {
  local prompt="$1"
  local answer

  read -r -p "${prompt} [y/N]: " answer

  case "${answer}" in
    y|Y|yes|YES|Yes)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

check_required_file() {
  local file_path="$1"

  [[ -f "${file_path}" ]] || die "Required file missing: ${file_path}"
}

load_restic_env() {
  # Loads /etc/restic/restic.env into the current shell and exports the values
  # so restic can use them.
  #
  # The generated restic.env file is intentionally shell-compatible:
  #
  #   KEY=value
  #
  # Do not put `export KEY=value` in /etc/restic/restic.env.

  set -a
  # shellcheck disable=SC1090
  . "${RESTIC_ENV_FILE}"
  set +a
}

validate_required_env_value() {
  local variable_name="$1"
  local variable_value="$2"

  [[ -n "${variable_value}" ]] || die "${variable_name} is missing in ${RESTIC_ENV_FILE}"
  [[ "${variable_value}" != *CHANGE_ME* ]] || die "${variable_name} still contains a CHANGE_ME placeholder in ${RESTIC_ENV_FILE}"
}

validate_restic_password_file() {
  local password

  [[ -f "${RESTIC_PASSWORD_FILE}" ]] || die "RESTIC_PASSWORD_FILE points to a missing file: ${RESTIC_PASSWORD_FILE}"
  [[ -r "${RESTIC_PASSWORD_FILE}" ]] || die "RESTIC_PASSWORD_FILE is not readable: ${RESTIC_PASSWORD_FILE}"

  password=""
  IFS= read -r password < "${RESTIC_PASSWORD_FILE}" || true

  [[ -n "${password}" ]] || die "Restic password file is empty: ${RESTIC_PASSWORD_FILE}"
  [[ "${password}" != "CHANGE_ME_TO_A_LONG_RANDOM_RESTIC_REPOSITORY_PASSWORD" ]] \
    || die "Restic password file still contains the generated placeholder: ${RESTIC_PASSWORD_FILE}"
}

validate_restic_env() {
  # These are required for the Backblaze B2 S3-compatible restic setup.

  validate_required_env_value "AWS_ACCESS_KEY_ID" "${AWS_ACCESS_KEY_ID:-}"
  validate_required_env_value "AWS_SECRET_ACCESS_KEY" "${AWS_SECRET_ACCESS_KEY:-}"
  validate_required_env_value "RESTIC_REPOSITORY_BASE" "${RESTIC_REPOSITORY_BASE:-}"
  [[ -n "${RESTIC_PASSWORD_FILE:-}" ]] || die "RESTIC_PASSWORD_FILE is missing in ${RESTIC_ENV_FILE}"

  validate_restic_password_file
}

configure_restic_repository() {
  RESTIC_REPOSITORY="${RESTIC_REPOSITORY_BASE%/}/${BACKUP_OPERATION_NAME}"
  export RESTIC_REPOSITORY
}

###############################################################################
# Pre-flight checks
###############################################################################

[[ "${EUID}" -eq 0 ]] || die "Run this script as root, for example: sudo $0"

command -v restic >/dev/null 2>&1 || die "restic is not installed or not in PATH."

[[ "${BACKUP_OPERATION_NAME}" =~ ^[A-Za-z0-9_@.][A-Za-z0-9_.@-]*$ && "$BACKUP_OPERATION_NAME" != . && "$BACKUP_OPERATION_NAME" != .. ]] || die "BACKUP_OPERATION_NAME contains invalid characters."

if [[ "$original" == true ]]; then
  [[ -z "$RESTORE_TARGET" ]] || die "Choose either --original or --target."
  RESTORE_TARGET="/"
elif [[ -n "$RESTORE_TARGET" ]]; then
  RESTORE_TARGET="$(realpath -m -- "$RESTORE_TARGET")" || die "Invalid target."
  [[ "$RESTORE_TARGET" != / ]] || die "Use --original to restore to /."
fi

check_required_file "${RESTIC_PASSWORD_FILE}"
check_required_file "${RESTIC_ENV_FILE}"

load_restic_env
validate_restic_env
configure_restic_repository

###############################################################################
# Show the snapshots this tag has in the repository
###############################################################################

echo "Snapshots tagged '${BACKUP_OPERATION_NAME}' in ${RESTIC_REPOSITORY}:"
echo

restic snapshots --tag "${BACKUP_OPERATION_NAME}" || die "Could not list snapshots. Check the credentials, repository, and password in ${RESTIC_ENV_FILE}."

if ! restic snapshots --tag "${BACKUP_OPERATION_NAME}" --json | grep -q '"id"'; then
  die "No snapshots carry the tag '${BACKUP_OPERATION_NAME}'. Check BACKUP_OPERATION_NAME, or whether backups ever ran against this repository."
fi

###############################################################################
# Confirm and restore
###############################################################################

echo
echo "About to restore:"
echo "  Snapshot: ${SNAPSHOT_ID} (tag: ${BACKUP_OPERATION_NAME})"
echo "  Target:   ${RESTORE_TARGET:-new timestamped directory under /restore}"
echo

restore_options=()
if [[ "$original" == true ]]; then
  echo "Restoring to original paths can overwrite existing files."
  if ! IFS= read -r -p "Type RESTORE to continue: " answer || [[ "$answer" != RESTORE ]]; then
    echo "Restore cancelled."
    exit 0
  fi
else
  if ! yes_or_no "Proceed with restore?"; then
    echo "Restore cancelled. Nothing was changed."
    exit 0
  fi

  umask 077
  if [[ -z "$RESTORE_TARGET" ]]; then
    mkdir -p /restore
    RESTORE_TARGET="$(mktemp -d "/restore/$BACKUP_OPERATION_NAME-$(date +%Y%m%d-%H%M%S)-XXXXXX")"
  else
    mkdir -p -- "$RESTORE_TARGET"
    entry="$(find "$RESTORE_TARGET" -mindepth 1 -print -quit)"
    [[ -z "$entry" ]] || die "Restore target must be empty: $RESTORE_TARGET"
  fi
  restore_options=(--overwrite never)
fi

echo
echo "Restoring (files are verified against the repository afterwards)..."
restic restore "${SNAPSHOT_ID}" --tag "${BACKUP_OPERATION_NAME}" --target "${RESTORE_TARGET}" "${restore_options[@]}" --verify

echo
echo "Restore complete in $RESTORE_TARGET"
echo
echo "Next steps:"
echo "  - Check the restored folder."
echo "  - Re-run setup-restic-systemd-backup.sh to resume scheduled backups."
