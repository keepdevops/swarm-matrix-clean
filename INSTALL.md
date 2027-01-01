# Install matrix-safe (swarm-matrix-clean)

Public installer and release downloads only. Application source stays private.

## One-line install

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
```

Ensure `~/.local/bin` is on your `PATH`.

## What the installer does

1. Resolves the latest (or pinned) release on `keepdevops/swarm-matrix-clean`
2. Downloads `swarm-matrix-clean-<version>.tar.gz` and `SHA256SUMS`
3. Verifies the archive checksum (`sha256sum`, or `shasum -a 256` on macOS)
4. Unpacks into `~/.swarm-matrix-clean/<version>/`
5. Creates `~/.swarm-matrix-clean/<version>/.venv` and runs `pip install -r requirements.txt`
6. Points `~/.swarm-matrix-clean/current` at that version
7. Symlinks launchers into `~/.local/bin`:
   - `matrix-safe` → `run_agent.py`
   - `matrix-safe-server` → `python -m server`
   - `matrix-safe-check` / `matrix-safe-launch` / `matrix-safe-shutdown` → `scripts/matrix-*.sh`

Override with:

- `SWARM_MATRIX_CLEAN_REPO` (default `keepdevops/swarm-matrix-clean`)
- `SWARM_MATRIX_CLEAN_HOME` (default `~/.swarm-matrix-clean`)
- `SWARM_MATRIX_CLEAN_BIN` (default `~/.local/bin`)

## Platform steps

### Linux (Ubuntu and similar)

CI exercises Ubuntu with Python 3.10, 3.11, and 3.12.

```bash
# Debian/Ubuntu: venv support for the installer
sudo apt-get update
sudo apt-get install -y python3-venv
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
export MATRIX_SAFE_MODELS_DIR=/path/to/models
```

Optional CUDA/ROCm engines (`vllm`, `exllamav2`) need matching GPU drivers and their pip packages installed into the release venv.

### macOS

CI exercises macOS with Python 3.10-3.12. MLX (`mlx-lm`) is the Apple Silicon engine path.

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
export MATRIX_SAFE_MODELS_DIR=/path/to/models
# optional:
# ~/.swarm-matrix-clean/current/.venv/bin/pip install mlx-lm
```

### Windows

Not supported by this installer. No Windows release asset or install path is published.

## Options

```bash
./install.sh --dry-run
./install.sh --version 0.1.0
./install.sh --skip-venv
./install.sh --uninstall
./install.sh --help
```

## After install

```bash
matrix-safe --list-backends
matrix-safe -a config/agents/developer.json --prompt "hello\n"
matrix-safe-check
matrix-safe-launch
matrix-safe-shutdown
```

For `llama_cpp_binary`, provide a `llama-server` binary via `MATRIX_SAFE_LLAMA_SERVER` or the agent config `llama_server_path`.

## Docker (from an unpacked release)

The release tarball includes `Dockerfile` when present. Build and run with models mounted read-only at `/models`:

```bash
docker build -t matrix-safe:local .
docker run --rm -p 8765:8765 -v /path/to/models:/models:ro matrix-safe:local
```

## Uninstall

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash -s -- --uninstall
```
