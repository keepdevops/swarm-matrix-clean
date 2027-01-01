#!/usr/bin/env bash
# swarm-matrix-clean (matrix-safe) one-command installer.
# curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
#
# Packaging contract (keepdevops/swarm-matrix-clean Releases):
#   asset  swarm-matrix-clean-<version>.tar.gz   tag  v<version>
#   SHA256SUMS line: <sha256>  swarm-matrix-clean-<version>.tar.gz
set -euo pipefail

INSTALLER_VERSION="0.2.0"
PRODUCT_NAME="swarm-matrix-clean"
RELEASE_ASSET_PREFIX="swarm-matrix-clean"
CHECKSUMS_FILE="SHA256SUMS"
DEFAULT_REPO="keepdevops/swarm-matrix-clean"
REPO="${SWARM_MATRIX_CLEAN_REPO:-${DEFAULT_REPO}}"
INSTALL_ROOT="${SWARM_MATRIX_CLEAN_HOME:-${HOME}/.swarm-matrix-clean}"
BIN_DIR="${SWARM_MATRIX_CLEAN_BIN:-${HOME}/.local/bin}"
GITHUB_API="${GITHUB_API:-https://api.github.com}"
GITHUB_HOST="${GITHUB_HOST:-https://github.com}"
LLAMA_CPP_REPO="${LLAMA_CPP_REPO:-ggml-org/llama.cpp}"
# Small default instruct GGUF (~409 MiB). Override with MATRIX_SAFE_DEFAULT_GGUF_URL.
DEFAULT_GGUF_URL="${MATRIX_SAFE_DEFAULT_GGUF_URL:-https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_0.gguf}"
DEFAULT_GGUF_NAME="${MATRIX_SAFE_DEFAULT_GGUF_NAME:-$(basename "${DEFAULT_GGUF_URL%%\?*}")}"
PYTHON_MIN_MAJOR=3
PYTHON_MIN_MINOR=10
PYTHON_MAX_MINOR=12

ASSUME_YES=0
NO_MODELS=0
DO_UNINSTALL=0
SHOW_VERSION=0
REQUESTED_VERSION=""
PLATFORM=""
OS_NAME=""
ARCH_NAME=""
SMC_INSTALL_TMP=""
SUDO_OK_ASKED=0
SUDO_CMD=""
PYTHON_BIN=""

usage() {
  cat <<EOF
${PRODUCT_NAME} one-command installer ${INSTALLER_VERSION}

Usage: $(basename "$0") [options]

Options:
  --yes               Do not prompt before using sudo for missing packages
  --no-models         Skip downloading the default GGUF
  --version [X.Y.Z]   Print installer version, or install release X.Y.Z
  --uninstall         Remove launchers, install root, models, and llama-server
  -h, --help          Show this help

Environment:
  SWARM_MATRIX_CLEAN_REPO     GitHub owner/repo (default: ${DEFAULT_REPO})
  SWARM_MATRIX_CLEAN_HOME     Install root (default: ~/.swarm-matrix-clean)
  SWARM_MATRIX_CLEAN_BIN      Launcher directory (default: ~/.local/bin)
  MATRIX_SAFE_DEFAULT_GGUF_URL  Override default model URL
  LLAMA_CPP_REPO              llama.cpp releases repo (default: ggml-org/llama.cpp)
EOF
}

info() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

cleanup() {
  rm -rf "${SMC_INSTALL_TMP:-}"
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    --no-models) NO_MODELS=1; shift ;;
    --uninstall) DO_UNINSTALL=1; shift ;;
    --version|-V)
      if [[ $# -ge 2 && "$2" != -* ]]; then
        REQUESTED_VERSION="$2"; shift 2
      else
        SHOW_VERSION=1; shift
      fi
      ;;
    --version=*) REQUESTED_VERSION="${1#--version=}"; shift ;;
    *) die "unknown option: $1 (try --help)" ;;
  esac
done

if [[ "$SHOW_VERSION" -eq 1 ]]; then
  printf '%s-installer %s\n' "$PRODUCT_NAME" "$INSTALLER_VERSION"
  exit 0
fi

normalize_version() {
  printf '%s' "${1#v}"
}

detect_platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"
  case "$os" in
    linux) OS_NAME="linux" ;;
    darwin) OS_NAME="macos" ;;
    *) die "Unsupported OS: $(uname -s). Supported: Linux and macOS." ;;
  esac
  case "$arch" in
    x86_64|amd64) ARCH_NAME="x86_64" ;;
    aarch64|arm64) ARCH_NAME="arm64" ;;
    *) die "Unsupported architecture: ${arch}." ;;
  esac
  PLATFORM="${OS_NAME}-${ARCH_NAME}"
  case "$PLATFORM" in
    linux-x86_64|linux-arm64|macos-arm64) ;;
    macos-x86_64)
      die "macOS x86_64: ggml-org/llama.cpp does not publish a prebuilt llama-server for this platform. Use Apple Silicon, or install llama-server yourself and re-run."
      ;;
    *) die "Unsupported platform: ${PLATFORM}" ;;
  esac
  info "Detected platform: ${PLATFORM}"
}

ensure_sudo() {
  if [[ "$(id -u)" -eq 0 ]]; then
    SUDO_CMD=""
    return 0
  fi
  if ! command -v sudo >/dev/null 2>&1; then
    die "sudo is required to install missing packages (or re-run as root)."
  fi
  SUDO_CMD="sudo"
  if [[ "$SUDO_OK_ASKED" -eq 1 ]]; then
    return 0
  fi
  SUDO_OK_ASKED=1
  if [[ "$ASSUME_YES" -eq 1 ]]; then
    info "Using sudo for missing packages (--yes)."
    return 0
  fi
  if [[ ! -t 0 ]]; then
    die "Missing packages require sudo, but stdin is not a TTY. Re-run with --yes."
  fi
  printf 'This installer needs sudo to install missing packages (Python venv and related tools). Continue? [y/N] '
  local ans
  read -r ans
  case "$ans" in
    y|Y|yes|YES) ;;
    *) die "Aborted. Re-run with --yes to allow sudo without a prompt." ;;
  esac
}

run_root() {
  ensure_sudo
  if [[ -n "$SUDO_CMD" ]]; then
    # shellcheck disable=SC2086
    $SUDO_CMD "$@"
  else
    "$@"
  fi
}

python_version_ok() {
  local py="$1" ver major minor
  ver="$("$py" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || true)"
  [[ -n "$ver" ]] || return 1
  major="${ver%%.*}"
  minor="${ver#*.}"
  [[ "$major" -eq "$PYTHON_MIN_MAJOR" && "$minor" -ge "$PYTHON_MIN_MINOR" && "$minor" -le "$PYTHON_MAX_MINOR" ]]
}

python_has_venv() {
  local py="$1"
  "$py" -c 'import venv, ensurepip' >/dev/null 2>&1
}

find_python() {
  local candidate
  for candidate in python3.12 python3.11 python3.10 python3; do
    if command -v "$candidate" >/dev/null 2>&1 && python_version_ok "$candidate" && python_has_venv "$candidate"; then
      PYTHON_BIN="$(command -v "$candidate")"
      return 0
    fi
  done
  return 1
}

install_python_linux() {
  if command -v apt-get >/dev/null 2>&1; then
    run_root apt-get update -y
    # Prefer 3.12, then 3.11, then 3.10, then distro python3 + venv.
    if apt-cache show python3.12 >/dev/null 2>&1; then
      run_root apt-get install -y python3.12 python3.12-venv curl ca-certificates tar
    elif apt-cache show python3.11 >/dev/null 2>&1; then
      run_root apt-get install -y python3.11 python3.11-venv curl ca-certificates tar
    elif apt-cache show python3.10 >/dev/null 2>&1; then
      run_root apt-get install -y python3.10 python3.10-venv curl ca-certificates tar
    else
      run_root apt-get install -y python3 python3-venv curl ca-certificates tar
    fi
  elif command -v dnf >/dev/null 2>&1; then
    run_root dnf install -y python3.12 python3.12-pip curl tar ca-certificates \
      || run_root dnf install -y python3 python3-pip curl tar ca-certificates
  elif command -v yum >/dev/null 2>&1; then
    run_root yum install -y python3 python3-pip curl tar ca-certificates
  else
    die "No supported package manager found (apt-get/dnf/yum)."
  fi
}

install_python_macos() {
  if ! command -v brew >/dev/null 2>&1; then
    die "Homebrew is required on macOS to install Python. Install from https://brew.sh then re-run."
  fi
  brew install python@3.12 curl || brew install python3 curl
}

ensure_python() {
  if find_python; then
    info "Using Python: ${PYTHON_BIN} ($("$PYTHON_BIN" -V 2>&1))"
    return 0
  fi
  info "Installing Python 3.10-3.12 with venv support"
  case "$OS_NAME" in
    linux) install_python_linux ;;
    macos) install_python_macos ;;
  esac
  # Refresh PATH for brew
  if [[ "$OS_NAME" == "macos" ]]; then
    export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}"
  fi
  find_python || die "Python ${PYTHON_MIN_MAJOR}.${PYTHON_MIN_MINOR}-${PYTHON_MAX_MINOR} with venv is still unavailable after package install."
  info "Using Python: ${PYTHON_BIN} ($("$PYTHON_BIN" -V 2>&1))"
}

resolve_latest_product_version() {
  local api_url tag
  api_url="${GITHUB_API}/repos/${REPO}/releases/latest"
  tag="$(curl -fsSL "$api_url" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  [[ -n "$tag" ]] || die "Could not resolve latest release for ${REPO}."
  normalize_version "$tag"
}

download_url_candidates() {
  local version="$1" tag="$2" name="$3"
  printf '%s/%s/releases/download/%s/%s\n' "$GITHUB_HOST" "$REPO" "$tag" "$name"
  printf '%s/%s/releases/download/v%s/%s\n' "$GITHUB_HOST" "$REPO" "$version" "$name"
}

fetch_to() {
  local dest="$1"
  shift
  local url
  for url in "$@"; do
    if curl -fL --retry 3 --retry-delay 2 -o "$dest" "$url"; then
      return 0
    fi
  done
  return 1
}

verify_checksum() {
  local archive_path="$1" sums_path="$2" archive_name="$3"
  local expected actual
  expected="$(awk -v f="$archive_name" '$2 == f { print $1; exit }' "$sums_path")"
  [[ -n "$expected" ]] || die "No SHA256 entry for ${archive_name} in ${CHECKSUMS_FILE}."
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "$archive_path" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    actual="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
  else
    die "Need sha256sum or shasum to verify the download."
  fi
  [[ "$actual" == "$expected" ]] || die "Checksum mismatch for ${archive_name}."
}

unpack_archive() {
  local archive_path="$1" dest_dir="$2"
  local stage entries top
  stage="$(mktemp -d)"
  tar -xzf "$archive_path" -C "$stage"
  # shellcheck disable=SC2012
  entries="$(ls -A "$stage" | wc -l | tr -d ' ')"
  top=""
  if [[ "$entries" -eq 1 ]]; then
    top="$(ls -A "$stage")"
  fi
  mkdir -p "$dest_dir"
  if [[ "$entries" -eq 1 && -n "$top" && -d "${stage}/${top}" ]]; then
    # Prefer strip from archive again for clean permissions
    tar -xzf "$archive_path" -C "$dest_dir" --strip-components=1
  else
    tar -xzf "$archive_path" -C "$dest_dir"
  fi
  rm -rf "$stage"
}

install_product_package() {
  local version tag archive_name dest_dir
  if [[ -n "$REQUESTED_VERSION" ]]; then
    version="$(normalize_version "$REQUESTED_VERSION")"
  else
    info "Resolving latest ${REPO} release"
    version="$(resolve_latest_product_version)"
  fi
  tag="v${version}"
  archive_name="${RELEASE_ASSET_PREFIX}-${version}.tar.gz"
  dest_dir="${INSTALL_ROOT}/versions/${version}"

  if [[ -f "${dest_dir}/run_agent.py" && -x "${dest_dir}/.venv/bin/python" ]]; then
    info "Product package ${version} already present (idempotent)"
  else
    SMC_INSTALL_TMP="$(mktemp -d)"
    info "Downloading ${archive_name}"
    # shellcheck disable=SC2046
    fetch_to "${SMC_INSTALL_TMP}/${archive_name}" $(download_url_candidates "$version" "$tag" "$archive_name") \
      || die "Failed to download ${archive_name} from ${REPO} ${tag}."
    # shellcheck disable=SC2046
    fetch_to "${SMC_INSTALL_TMP}/${CHECKSUMS_FILE}" $(download_url_candidates "$version" "$tag" "$CHECKSUMS_FILE") \
      || die "Failed to download ${CHECKSUMS_FILE}."
    verify_checksum "${SMC_INSTALL_TMP}/${archive_name}" "${SMC_INSTALL_TMP}/${CHECKSUMS_FILE}" "$archive_name"
    info "Unpacking into ${dest_dir}"
    rm -rf "$dest_dir"
    unpack_archive "${SMC_INSTALL_TMP}/${archive_name}" "$dest_dir"
    rm -rf "$SMC_INSTALL_TMP"
    SMC_INSTALL_TMP=""
  fi

  if [[ ! -x "${dest_dir}/.venv/bin/python" ]]; then
    info "Creating venv with ${PYTHON_BIN}"
    "$PYTHON_BIN" -m venv "${dest_dir}/.venv"
    "${dest_dir}/.venv/bin/pip" install --upgrade pip
    "${dest_dir}/.venv/bin/pip" install -r "${dest_dir}/requirements.txt"
  else
    info "Venv already exists for ${version}"
  fi

  # Apple Silicon: mlx-lm for the mlx backend
  if [[ "$PLATFORM" == "macos-arm64" ]]; then
    if ! "${dest_dir}/.venv/bin/python" -c 'import mlx_lm' >/dev/null 2>&1; then
      info "Installing mlx-lm into the venv (Apple Silicon)"
      "${dest_dir}/.venv/bin/pip" install 'mlx-lm>=0.18'
    else
      info "mlx-lm already installed"
    fi
  fi

  mkdir -p "$INSTALL_ROOT"
  ln -sfn "$dest_dir" "${INSTALL_ROOT}/current"
  printf '%s\n' "$version" > "${INSTALL_ROOT}/installed_version"
}

resolve_llama_release() {
  # Print three lines: tag, asset name, download URL for this PLATFORM.
  local json
  json="$(curl -fsSL "${GITHUB_API}/repos/${LLAMA_CPP_REPO}/releases?per_page=30")"
  PLATFORM="$PLATFORM" "$PYTHON_BIN" -c '
import json, os, sys
platform = os.environ["PLATFORM"]
suffix = {
  "linux-x86_64": "-bin-ubuntu-x64.tar.gz",
  "linux-arm64": "-bin-ubuntu-arm64.tar.gz",
  "macos-arm64": "-bin-macos-arm64.tar.gz",
}[platform]
releases = json.load(sys.stdin)
for rel in releases:
    tag = rel.get("tag_name") or ""
    for a in rel.get("assets") or []:
        name = a.get("name") or ""
        if (
            name.startswith("llama-")
            and name.endswith(suffix)
            and "cuda" not in name
            and "vulkan" not in name
            and "sycl" not in name
        ):
            print(tag)
            print(name)
            print(a.get("browser_download_url") or "")
            raise SystemExit(0)
raise SystemExit("no matching llama.cpp asset")
' <<<"$json" || die "Could not find a ggml-org/llama.cpp release asset for ${PLATFORM}."
}

install_llama_server() {
  local bin_dir server stage meta tag asset url found libdir
  bin_dir="${INSTALL_ROOT}/bin"
  server="${bin_dir}/llama-server"
  mkdir -p "$bin_dir"

  if [[ -x "$server" ]]; then
    info "llama-server already installed at ${server}"
    return 0
  fi

  info "Fetching llama-server prebuild from ${LLAMA_CPP_REPO}"
  meta="$(resolve_llama_release)"
  tag="$(printf '%s\n' "$meta" | sed -n '1p')"
  asset="$(printf '%s\n' "$meta" | sed -n '2p')"
  url="$(printf '%s\n' "$meta" | sed -n '3p')"
  [[ -n "$tag" && -n "$asset" && -n "$url" ]] || die "Failed to resolve llama.cpp asset metadata."

  stage="$(mktemp -d)"
  SMC_INSTALL_TMP="$stage"
  info "Downloading ${asset}"
  curl -fL --retry 3 --retry-delay 2 -o "${stage}/${asset}" "$url" || die "Failed to download ${asset}"
  tar -xzf "${stage}/${asset}" -C "$stage"
  found="$(find "$stage" -type f -name llama-server | head -n1 || true)"
  [[ -n "$found" ]] || die "llama-server binary not found inside ${asset}"
  cp "$found" "$server"
  chmod 755 "$server"
  # Copy sibling shared libraries next to the binary when present (Linux).
  libdir="$(dirname "$found")"
  find "$libdir" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' -o -name '*.dylib' \) -exec cp {} "$bin_dir/" \; 2>/dev/null || true
  rm -rf "$stage"
  SMC_INSTALL_TMP=""
  info "Installed llama-server (${tag}) -> ${server}"
}

install_default_model() {
  local models_dir gguf
  models_dir="${INSTALL_ROOT}/models"
  mkdir -p "$models_dir"
  gguf="${models_dir}/${DEFAULT_GGUF_NAME}"

  if [[ "$NO_MODELS" -eq 1 ]]; then
    warn "Skipping default GGUF download (--no-models)"
    return 0
  fi
  if [[ -f "$gguf" && -s "$gguf" ]]; then
    info "Default model already present: ${gguf}"
    return 0
  fi
  info "Downloading default GGUF (${DEFAULT_GGUF_NAME})"
  curl -fL --retry 3 --retry-delay 2 -o "${gguf}.partial" "$DEFAULT_GGUF_URL" \
    || die "Failed to download default GGUF from ${DEFAULT_GGUF_URL}"
  mv "${gguf}.partial" "$gguf"
  info "Model ready: ${gguf}"
}

write_env_and_config() {
  local env_file current models_dir server default_agent
  env_file="${INSTALL_ROOT}/env"
  current="${INSTALL_ROOT}/current"
  models_dir="${INSTALL_ROOT}/models"
  server="${INSTALL_ROOT}/bin/llama-server"
  mkdir -p "$models_dir" "${INSTALL_ROOT}/bin"

  cat > "$env_file" <<EOF
# Generated by ${PRODUCT_NAME} installer ${INSTALLER_VERSION}. Sourced by launchers.
export MATRIX_SAFE_MODELS_DIR="${models_dir}"
export MATRIX_SAFE_LLAMA_SERVER="${server}"
export SWARM_MATRIX_CLEAN_HOME="${INSTALL_ROOT}"
export SWARM_MATRIX_CLEAN_CURRENT="${current}"
export LD_LIBRARY_PATH="${INSTALL_ROOT}/bin\${LD_LIBRARY_PATH:+:\${LD_LIBRARY_PATH}}"
EOF

  default_agent="${current}/config/agents/default.json"
  mkdir -p "${current}/config/agents"
  cat > "$default_agent" <<EOF
{
  "agent_id": "default_qwen05b",
  "name": "Default Qwen2.5 0.5B (llama_cpp_binary)",
  "backend_target": "llama_cpp_binary",
  "max_context_tokens": 2048,
  "temperature": 0.2,
  "max_tokens": 256,
  "model_path": "${DEFAULT_GGUF_NAME}",
  "port": 8090,
  "n_gpu_layers": 0,
  "startup_timeout_s": 60.0
}
EOF

  # Strip machine-specific absolute llama_server_path values so env default wins.
  if [[ -d "${current}/config/agents" ]]; then
    "${current}/.venv/bin/python" - <<'PY' "${current}/config/agents" "$server"
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
server = sys.argv[2]
for path in root.rglob("*.json"):
    try:
        data = json.loads(path.read_text())
    except Exception:
        continue
    lsp = data.get("llama_server_path")
    if isinstance(lsp, str) and (lsp.startswith("/Users/") or lsp.startswith("/home/")):
        data.pop("llama_server_path", None)
        path.write_text(json.dumps(data, indent=2) + "\n")
PY
  fi
  info "Wrote ${env_file} and default agent config"
}

write_python_launcher() {
  local name rel dest
  name="$1"
  rel="$2"
  dest="${BIN_DIR}/${name}"
  cat > "$dest" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_HOME:-${INSTALL_ROOT}}"
# shellcheck disable=SC1091
source "\${ROOT}/env"
CURRENT="\${SWARM_MATRIX_CLEAN_CURRENT:-\${ROOT}/current}"
PY="\${CURRENT}/.venv/bin/python"
export PYTHONPATH="\${CURRENT}\${PYTHONPATH:+:\${PYTHONPATH}}"
exec "\$PY" "\${CURRENT}/${rel}" "\$@"
EOF
  chmod 755 "$dest"
}

write_module_launcher() {
  local name module dest
  name="$1"
  module="$2"
  dest="${BIN_DIR}/${name}"
  cat > "$dest" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_HOME:-${INSTALL_ROOT}}"
# shellcheck disable=SC1091
source "\${ROOT}/env"
CURRENT="\${SWARM_MATRIX_CLEAN_CURRENT:-\${ROOT}/current}"
PY="\${CURRENT}/.venv/bin/python"
export PYTHONPATH="\${CURRENT}\${PYTHONPATH:+:\${PYTHONPATH}}"
cd "\$CURRENT"
exec "\$PY" -m ${module} "\$@"
EOF
  chmod 755 "$dest"
}

write_script_launcher() {
  local name rel dest
  name="$1"
  rel="$2"
  dest="${BIN_DIR}/${name}"
  cat > "$dest" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_HOME:-${INSTALL_ROOT}}"
# shellcheck disable=SC1091
source "\${ROOT}/env"
CURRENT="\${SWARM_MATRIX_CLEAN_CURRENT:-\${ROOT}/current}"
export PYTHON="\${CURRENT}/.venv/bin/python"
export PYTHONPATH="\${CURRENT}\${PYTHONPATH:+:\${PYTHONPATH}}"
cd "\$CURRENT"
exec "\${CURRENT}/${rel}" "\$@"
EOF
  chmod 755 "$dest"
}

install_launchers() {
  mkdir -p "$BIN_DIR"
  write_python_launcher "matrix-safe" "run_agent.py"
  write_module_launcher "matrix-safe-server" "server"
  write_script_launcher "matrix-safe-check" "scripts/matrix-1-check.sh"
  write_script_launcher "matrix-safe-launch" "scripts/matrix-2-launch.sh"
  write_script_launcher "matrix-safe-shutdown" "scripts/matrix-3-shutdown.sh"
  info "Launchers in ${BIN_DIR}: matrix-safe, matrix-safe-server, matrix-safe-check, matrix-safe-launch, matrix-safe-shutdown"
}

health_check() {
  local current port pid logfile
  current="${INSTALL_ROOT}/current"
  # shellcheck disable=SC1091
  source "${INSTALL_ROOT}/env"
  export PATH="${BIN_DIR}:${PATH}"

  info "Health check: matrix-safe --list-backends"
  matrix-safe --list-backends >/dev/null

  port="8765"
  logfile="${INSTALL_ROOT}/health-server.log"
  info "Health check: starting matrix-safe-server on 127.0.0.1:${port}"
  # Stop any leftover from a previous attempt on this port.
  if command -v lsof >/dev/null 2>&1; then
    local old
    old="$(lsof -tiTCP:"$port" -sTCP:LISTEN 2>/dev/null || true)"
    if [[ -n "$old" ]]; then
      # shellcheck disable=SC2086
      kill $old 2>/dev/null || true
    fi
  fi
  (
    cd "$current"
    # shellcheck disable=SC1091
    source "${INSTALL_ROOT}/env"
    export PYTHONPATH="$current"
    exec "$current/.venv/bin/python" -m server
  ) >"$logfile" 2>&1 &
  pid=$!
  local ok=0
  local _i
  for _i in $(seq 1 40); do
    if curl -sf "http://127.0.0.1:${port}/api/health" >/dev/null 2>&1; then
      ok=1
      break
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
      break
    fi
    sleep 0.25
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  if [[ "$ok" -ne 1 ]]; then
    warn "Server log: ${logfile}"
    die "Health check failed: server did not become ready on port ${port}"
  fi
  info "Health check passed"
}

print_next_steps() {
  cat <<EOF

Installed ${PRODUCT_NAME}.

Next steps:
  1. Ensure ${BIN_DIR} is on your PATH (open a new shell if needed)
  2. Run:  matrix-safe --list-backends
  3. Run:  matrix-safe -a config/agents/default.json --prompt "hello\\n"
  4. API:  matrix-safe-server    # http://127.0.0.1:8765/api/health

Environment is loaded automatically by the launchers from:
  ${INSTALL_ROOT}/env
  MATRIX_SAFE_MODELS_DIR=${INSTALL_ROOT}/models
  MATRIX_SAFE_LLAMA_SERVER=${INSTALL_ROOT}/bin/llama-server

EOF
}

uninstall() {
  info "Uninstalling ${PRODUCT_NAME}"
  rm -f \
    "${BIN_DIR}/matrix-safe" \
    "${BIN_DIR}/matrix-safe-server" \
    "${BIN_DIR}/matrix-safe-check" \
    "${BIN_DIR}/matrix-safe-launch" \
    "${BIN_DIR}/matrix-safe-shutdown"
  rm -rf "${INSTALL_ROOT}"
  info "Removed launchers and ${INSTALL_ROOT}"
}

main() {
  need_cmd uname
  need_cmd curl
  need_cmd tar
  need_cmd mktemp
  need_cmd find

  if [[ "$DO_UNINSTALL" -eq 1 ]]; then
    uninstall
    exit 0
  fi

  detect_platform
  ensure_python
  install_product_package
  install_llama_server
  install_default_model
  write_env_and_config
  install_launchers
  health_check
  print_next_steps
}

main "$@"
