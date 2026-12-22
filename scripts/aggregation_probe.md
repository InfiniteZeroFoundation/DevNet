# Reference aggregation experiment

Run from the same clean revision on native x86 Linux, ARM64 Linux and
Apple Silicon (native arm64 Python). Use CPython 3.12.13, Kubo 0.32.1 on
PATH and a new virtual environment. On Linux use the CPU wheel index for
torch. On macOS omit the index option. If the wheel is unavailable, record
the gap instead of substituting another release.

```sh
python3.12 -m venv /tmp/din-probe-env
. /tmp/din-probe-env/bin/activate
python -m pip install 'numpy==2.2.3' 'rich==13.9.4'
python -m pip install 'torch==2.6.0' --index-url https://download.pytorch.org/whl/cpu
export IPFS_PATH="$(mktemp -d)" OMP_NUM_THREADS=1
ipfs init --empty-repo
out="$(mktemp -d)"
git rev-parse HEAD > "$out/revision"
python -m pip freeze > "$out/packages"
for i in 1 2 3; do
  python scripts/aggregation_probe.py > "$out/$i.json" || exit 1
  jq -S '.records' "$out/$i.json" > "$out/$i.records"
  diff -u "$out/1.records" "$out/$i.records" || exit 1
done
echo "$out"
```

Compare the records files with diff across machines. Check runtime versions
and service, model and probe hashes first. Require identical genesis and
client bytes and CID order before interpreting a T1 difference. Compare all
three T1 files before comparing T2. Preserve divergent reports, including the
first mismatching SHA-256 and CID. A different genesis archive invalidates
the input comparison even if output bytes match. Use only locally generated
genesis files because the service loads a pickled model.

In dincli/cli/aggregator.py, aggregate_t1 collects local model CIDs in
batch order and aggregate_t2 collects finalized T1 CIDs. Each downloads
inputs, invokes the corresponding worker function and uploads the returned
path. This probe calls cache_model_0/services/aggregator.py directly with
three ordered batches of three synthetic float32 models, then the three
T1 outputs in order. Both get_aggregated_cid_t1 and get_aggregated_cid_t2
use _average_state_dicts, which adds tensors in order, divides by count,
loads the result into the genesis architecture and uses torch.save on the
state dict at averaged_model.pth. The probe hashes the actual file and uses
Kubo add -n -Q as in dincli/sdk/ipfs.py. No daemon or upload is needed.

This isolates CPU service and serialization behavior. Separately repeat
with the cohort worker, actual provider import settings and mixed hardware
during the dry run. Include a GPU run if used. Do not infer cross-platform
consensus from repeated local runs.
