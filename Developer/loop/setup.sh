#!/usr/bin/env bash
# Prepare a clean Linux machine to build and test everything. Safe to run again.
# Uses only GitHub releases, npm and PyPI. Never reads wallets, keys or .env files.
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"; TOOLS="${LOOP_TOOLS:-$HOME/loop-tools}"; mkdir -p "$TOOLS"
FOUNDRY=v1.7.1   # same version as .github/workflows/ci.yml
SOLC=0.8.28      # same version as foundry/foundry.toml
if [ ! -x "$TOOLS/forge" ]; then
  curl -fsSL -o "$TOOLS/foundry.tgz" "https://github.com/foundry-rs/foundry/releases/download/$FOUNDRY/foundry_${FOUNDRY}_linux_amd64.tar.gz"
  tar xzf "$TOOLS/foundry.tgz" -C "$TOOLS"
fi
if [ ! -x "$TOOLS/solc" ]; then
  curl -fsSL -o "$TOOLS/solc" "https://github.com/ethereum/solidity/releases/download/v$SOLC/solc-static-linux"; chmod +x "$TOOLS/solc"
fi
cd "$ROOT"; git submodule update --init --recursive -q
(cd foundry && npm ci --silent)
(cd hardhat && npm ci --silent)
# Hardhat normally downloads its compiler from a site this machine can't reach. Give it the same official one.
python3 - "$TOOLS/solc" "$HOME/.cache/hardhat-nodejs/compilers-v2/linux-amd64" <<'PY'
import hashlib,json,os,shutil,sys
src,dst=sys.argv[1:]; v="0.8.28+commit.7893614a"; n="solc-linux-amd64-v"+v; os.makedirs(dst,exist_ok=True)
digest="0x"+hashlib.sha256(open(src,"rb").read()).hexdigest()
json.dump({"builds":[{"path":n,"version":"0.8.28","build":"commit.7893614a","longVersion":v,"keccak256":"","sha256":digest,"urls":[]}],"releases":{"0.8.28":n},"latestRelease":"0.8.28"},open(dst+"/list.json","w"))
shutil.copy(src,dst+"/"+n); os.chmod(dst+"/"+n,0o755)
PY
command -v uv >/dev/null || python3 -m pip install -q uv --break-system-packages
[ -d "$TOOLS/venv" ] || uv venv -q --python 3.12 "$TOOLS/venv"
export VIRTUAL_ENV="$TOOLS/venv"
uv pip install -q "torch==2.6.0"
uv pip install -q -c requirements/dincli-runtime.txt -c .github/constraints-ci.txt -e ".[test]" ruff
echo "ready: $("$TOOLS/forge" --version | head -1), solc $SOLC"
