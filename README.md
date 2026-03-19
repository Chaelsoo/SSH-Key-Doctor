# SSH Key Doctor

A bash utility that validates SSH private keys and optionally fixes common issues that cause `Permission denied` or `invalid format` errors.

## What It Fixes

- **Unsafe permissions** — detects and fixes keys with group/other read access (sets to `600`)
- **CRLF line endings** — common when keys are copied from Windows or pasted through web interfaces
- **Trailing whitespace / blank padding** — invisible characters that break key parsing
- **Wrong ownership** — detects keys owned by a different user
- **Malformed PEM markers** — checks for valid `BEGIN/END PRIVATE KEY` headers
- **Parse validation** — runs `ssh-keygen` to verify the key is actually usable
- **Public key mismatch** — compares derived public key against existing `.pub` file

## Install

```bash
curl -O https://raw.githubusercontent.com/chaelsoo/ssh-key-doctor/main/ssh-key-doctor.sh
chmod +x ssh-key-doctor.sh
```

## Usage

```bash
# Validate a key (report only)
./ssh-key-doctor.sh ~/.ssh/id_rsa

# Validate and auto-fix issues (creates .bak backup)
./ssh-key-doctor.sh --fix ~/.ssh/id_rsa

# Check multiple keys with verbose output
./ssh-key-doctor.sh --fix --verbose ~/.ssh/id_rsa ~/.ssh/id_ed25519
```

## Example Output

```
=== Checking: id_rsa ===
[OK]   Detected private key file
[WARN] Permissions are too open (recommended: 600)
[OK]   Ownership matches current user
[WARN] CRLF line endings detected
[OK]   BEGIN/END key markers look valid
[ERR]  ssh-keygen parse failed: invalid format
[WARN] Issues were found
```

With `--fix`:

```
=== Checking: id_rsa ===
[OK]   Detected private key file
[WARN] Permissions are too open (recommended: 600)
[OK]   Set permissions to 600
[OK]   Ownership matches current user
[WARN] CRLF line endings detected
[OK]   Removed CRLF/trailing whitespace/blank padding
[OK]   BEGIN/END key markers look valid
[OK]   ssh-keygen can parse this key
[OK]   Key parses successfully after fixes
```

## Options

| Flag | Description |
|---|---|
| `--fix`, `-f` | Attempt automatic fixes in-place (creates `.bak` backup) |
| `--verbose`, `-v` | Show additional details |
| `--help`, `-h` | Show help |
