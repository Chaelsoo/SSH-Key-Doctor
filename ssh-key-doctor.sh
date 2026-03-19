#!/usr/bin/env bash

set -u

SCRIPT_NAME="$(basename "$0")"
FIX=0
VERBOSE=0

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [--fix] [--verbose] <private_key> [more_keys...]

Validate SSH private keys and optionally fix common issues:
  - Unsafe permissions
  - CRLF line endings
  - Trailing whitespace / blank padding
  - Parse failures (via ssh-keygen)

Options:
  --fix, -f      Attempt automatic fixes in-place (creates .bak backup)
  --verbose, -v  Show additional details
  --help, -h     Show this help

Examples:
  $SCRIPT_NAME id_rsa
  $SCRIPT_NAME --fix id_rsa ~/.ssh/id_ed25519
EOF
}

log() { printf '%s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*"; }
ok() { printf '[OK]   %s\n' "$*"; }
err() { printf '[ERR]  %s\n' "$*"; }

trim_and_normalize_file() {
  local key="$1"
  local tmp
  tmp="$(mktemp)" || return 1

  tr -d '\r' <"$key" |
    sed 's/[[:space:]]*$//' |
    awk '
      { lines[NR]=$0 }
      END {
        start=1
        while (start<=NR && lines[start]=="") start++
        end=NR
        while (end>=start && lines[end]=="") end--
        for (i=start; i<=end; i++) print lines[i]
      }
    ' >"$tmp" || {
      rm -f "$tmp"
      return 1
    }

  mv "$tmp" "$key"
}

check_permission_bits() {
  local key="$1"
  local perms
  perms="$(stat -c '%a' "$key" 2>/dev/null || true)"
  [[ -n "$perms" ]] || return 1

  # Group/other must be 0 for private keys.
  local go_bits=$((10#$perms % 100))
  if (( go_bits != 0 )); then
    return 2
  fi
  return 0
}

validate_key() {
  local key="$1"
  local had_issue=0
  local fixed_something=0
  local created_backup=0

  log "\n=== Checking: $key ==="

  if [[ ! -e "$key" ]]; then
    err "File not found"
    return 2
  fi
  if [[ ! -f "$key" ]]; then
    err "Not a regular file"
    return 2
  fi
  if [[ ! -r "$key" ]]; then
    err "File is not readable"
    return 2
  fi

  local file_type
  file_type="$(file -b "$key" 2>/dev/null || true)"
  if [[ "$file_type" != *"private key"* ]]; then
    warn "File type does not look like a private key: $file_type"
    had_issue=1
  else
    ok "Detected private key file"
  fi

  check_permission_bits "$key"
  case $? in
    0)
      ok "Permissions are restrictive enough"
      ;;
    2)
      warn "Permissions are too open (recommended: 600)"
      had_issue=1
      if (( FIX == 1 )); then
        chmod 600 "$key" && ok "Set permissions to 600" || err "Failed to chmod 600"
        fixed_something=1
      fi
      ;;
    *)
      warn "Could not determine permissions"
      had_issue=1
      ;;
  esac

  local owner
  owner="$(stat -c '%U' "$key" 2>/dev/null || true)"
  if [[ "$owner" != "$(id -un)" ]]; then
    warn "Owner is '$owner', current user is '$(id -un)'"
    had_issue=1
    if (( FIX == 1 )); then
      if chown "$(id -un):$(id -gn)" "$key" 2>/dev/null; then
        ok "Updated ownership to $(id -un):$(id -gn)"
        fixed_something=1
      else
        warn "Could not change owner (may require sudo)"
      fi
    fi
  else
    ok "Ownership matches current user"
  fi

  if grep -q $'\r' "$key"; then
    warn "CRLF line endings detected"
    had_issue=1
    if (( FIX == 1 )); then
      if (( created_backup == 0 )); then
        cp -p "$key" "$key.bak.$(date +%Y%m%d_%H%M%S)" && created_backup=1
      fi
      if trim_and_normalize_file "$key"; then
        ok "Removed CRLF/trailing whitespace/blank padding"
        fixed_something=1
      else
        err "Failed to normalize file"
      fi
    fi
  fi

  if grep -qE '[[:space:]]+$' "$key"; then
    warn "Trailing whitespace detected"
    had_issue=1
    if (( FIX == 1 )); then
      if (( created_backup == 0 )); then
        cp -p "$key" "$key.bak.$(date +%Y%m%d_%H%M%S)" && created_backup=1
      fi
      if trim_and_normalize_file "$key"; then
        ok "Stripped trailing whitespace and blank padding"
        fixed_something=1
      else
        err "Failed to strip trailing whitespace"
      fi
    fi
  fi

  if ! grep -q '^-----BEGIN .*PRIVATE KEY-----$' "$key" || ! grep -q '^-----END .*PRIVATE KEY-----$' "$key"; then
    warn "Missing or malformed BEGIN/END private key markers"
    had_issue=1
  else
    ok "BEGIN/END key markers look valid"
  fi

  local pub_out pub_err
  pub_out="$(mktemp)"
  pub_err="$(mktemp)"
  if ssh-keygen -y -f "$key" >"$pub_out" 2>"$pub_err"; then
    ok "ssh-keygen can parse this key"

    if ssh-keygen -lf "$key" >/dev/null 2>&1; then
      log "Fingerprint: $(ssh-keygen -lf "$key" | sed 's/^[[:space:]]*//')"
    fi

    if [[ -f "$key.pub" ]]; then
      if diff -q <(tr -d '\r' <"$pub_out" | sed 's/[[:space:]]*$//') <(tr -d '\r' <"$key.pub" | sed 's/[[:space:]]*$//') >/dev/null 2>&1; then
        ok "Matches existing public key: $key.pub"
      else
        warn "Derived public key does NOT match $key.pub"
        had_issue=1
      fi
    elif (( VERBOSE == 1 )); then
      log "No matching .pub file found at $key.pub"
    fi
  else
    err "ssh-keygen parse failed: $(tr -d '\n' <"$pub_err")"
    had_issue=1

    if (( FIX == 1 )) && (( fixed_something == 1 )); then
      if ssh-keygen -y -f "$key" >/dev/null 2>&1; then
        ok "Key parses successfully after fixes"
      else
        err "Key still fails after fixes (likely corrupted or wrong key format)"
      fi
    fi
  fi
  rm -f "$pub_out" "$pub_err"

  if (( had_issue == 0 )); then
    ok "No issues found"
    return 0
  fi

  if (( FIX == 1 )) && (( fixed_something == 1 )); then
    warn "Issues were found; attempted automatic fixes"
  else
    warn "Issues were found"
  fi
  return 1
}

main() {
  local keys=()

  while (( $# > 0 )); do
    case "$1" in
      --fix|-f)
        FIX=1
        ;;
      --verbose|-v)
        VERBOSE=1
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      --)
        shift
        while (( $# > 0 )); do
          keys+=("$1")
          shift
        done
        break
        ;;
      -*)
        err "Unknown option: $1"
        usage
        exit 2
        ;;
      *)
        keys+=("$1")
        ;;
    esac
    shift
  done

  if (( ${#keys[@]} == 0 )); then
    usage
    exit 2
  fi

  local rc=0
  for key in "${keys[@]}"; do
    if ! validate_key "$key"; then
      rc=1
    fi
  done

  exit "$rc"
}

main "$@"
