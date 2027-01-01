# swarm-matrix-clean (matrix-safe)

Air-gapped, multi-engine inference scaffolding for local LLMs. One Python control plane drives six interchangeable backends; swapping engines is a config-only change.

**Source code is private.** This repository is the public install face: GitHub Releases, `install.sh`, and the [product site](https://keepdevops.github.io/swarm-matrix-clean/).

## Site

https://keepdevops.github.io/swarm-matrix-clean/

## Install (one command)

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
```

Non-interactive (allows sudo for missing packages without a prompt):

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash -s -- --yes
```

That single command detects your OS/arch, installs missing Python 3.10-3.12 + venv if needed, downloads the latest release package, installs a prebuilt `llama-server` from `ggml-org/llama.cpp`, creates `~/.swarm-matrix-clean/models` with a small default GGUF (unless `--no-models`), writes env so you do not export paths by hand, adds launchers under `~/.local/bin`, and runs a health check.

```bash
./install.sh --yes
./install.sh --yes --no-models
./install.sh --version 0.2.0
./install.sh --uninstall
```

See [INSTALL.md](INSTALL.md) for details.

## System requirements

Automated by the installer when missing (with one sudo confirmation, or `--yes`):

| Piece | Platforms |
|-------|-----------|
| Python 3.10-3.12 + venv | Linux (apt/dnf), macOS (Homebrew) |
| `llama-server` prebuild | Linux x86_64, Linux arm64, macOS arm64 |
| Default GGUF | Downloaded into `~/.swarm-matrix-clean/models` |
| `mlx-lm` | macOS arm64 only (venv extra) |

**Not automated:** macOS x86_64 llama-server (no ggml-org prebuild), Windows, CUDA/ROCm optional engines (`vllm`, `exllamav2`), and Node/npm for the optional Vite UI.

## Quick start (after install)

```bash
matrix-safe --list-backends
matrix-safe -a config/agents/default.json --prompt "hello\n"
matrix-safe-server   # http://127.0.0.1:8765/api/health
```

## Releases

https://github.com/keepdevops/swarm-matrix-clean/releases

## License

Apache License 2.0. See [LICENSE](LICENSE).
