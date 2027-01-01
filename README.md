# Bloodpool CLI (`bloodpool` / `bp`)

Official open-source CLI for **[Bloodpool](https://bloodpool.dev)** — the author-authenticated, capability-audited, VCS-agnostic package registry for the [Blood](https://github.com/anomalyco/blood) programming language.

Written 100% in pure Blood (`v0.0.30`), dogfooding official Blood `std/cli` & `semver` plus verified zero-capability packages from `https://bloodpool.dev` (`bluet.blood_manifest`, `bluet.shellquote`).

## Install

### Shell installer (macOS arm64, Linux x86_64 & arm64 — SHA-256 verified)

```sh
curl -fsSL https://bloodpool.dev/install.sh | sh
```

- Verifies exact-filename SHA-256 checksums against `SHA256SUMS.txt` before extraction.
- Installs `bloodpool` to `~/.local/bin` and creates a best-effort non-clobbering `bp -> bloodpool` short alias when `bp` is free on your `PATH` (pass `--no-bp-alias` to opt out).
- Pass `--verify-attestation` to also verify GitHub SLSA build provenance (`gh >= 2.102.0`).

### Homebrew (macOS & Linux)

```sh
brew install bloodpool-dev/tap/bloodpool
```

Includes `bloodpool`, `bp` short alias, and native Bash, Zsh, and Fish completions.

### Build from source (Blood `v0.0.30`)

```sh
git clone https://github.com/bloodpool-dev/cli.git
cd cli
blood build bloodpool.cli.main --release -o bloodpool
```

## Quick Start

```sh
# Search verified packages
bloodpool search --zero-cap

# Inspect capability profile, proof metrics & versions
bloodpool info bluet.fletcher4

# Add a dependency (zero auto-grant, 24h cooldown fail-closed, rollback-safe)
bloodpool add bluet.fletcher4

# Authenticate (server-driven login chooser, PKCE S256)
bloodpool auth login

# Enroll an Ed25519 SSHSIG key & publish a verified release
bloodpool auth key add ~/.ssh/id_ed25519.pub
bloodpool publish check .
bloodpool publish . --tag v0.1.0

# Manage linked VCS accounts & per-package CI OIDC trusted-publisher policies
bloodpool auth vcs list
bloodpool auth oidc list

# Generate native shell completions (bash, zsh, fish)
bloodpool completions zsh
bloodpool completions zsh --name bp
```

Every command supports `--json` for strict `schema_version=1` structured output (for scripts, CI, and AI coding agents) and `--registry <https-url>` for self-hosted or staging registries.

## Security Guarantees

- **Zero silent capability auto-grant**: installing a package that requests capabilities, FFI, or callbacks fails closed (exit `3`) with exact human-approval commands.
- **24-hour new-release cooldown (full dependency graph)**: protects against newly hijacked releases unless explicitly pinned with `<pkg>@<ver> --allow-recent`.
- **Signed publishing**: Ed25519 SSHSIG (`bloodpool.publish.v1` / `bloodpool.yank.v1`) or GitHub Actions OIDC per-package trusted-publisher policies.
- **Hardened transport**: strict HTTPS TLS 1.2+, public-IP DNS pinning, `0700`/`0600` flocked credentials.

## License

MIT
