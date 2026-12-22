"""Offline comparison probe for the reference service. See aggregation_probe.md."""
import hashlib
import json
import platform
import shutil
import subprocess
import sys
from importlib.metadata import version
from pathlib import Path
from tempfile import TemporaryDirectory

import torch

SERVICES = Path(__file__).resolve().parents[1] / "cache_model_0/services"
sys.path.insert(0, str(SERVICES))
import aggregator  # noqa: E402 - import the reference service from its worker path


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def ipfs(*args):
    return subprocess.check_output(["ipfs", *args], text=True).strip()


def artifact(path):
    cid = ipfs("add", "-n", "-Q", str(path))
    if not cid.startswith("Qm"):
        raise ValueError("Expected Kubo default CIDv0")
    return {"sha256": digest(path), "cid": cid}


def experiment(root):
    torch.manual_seed(405)
    model = aggregator.ModelArchitecture()
    genesis = root / "models/genesis_model.pth"
    genesis.parent.mkdir()
    torch.save(model, genesis)
    records = {"genesis": artifact(genesis)}

    def aggregate(tier, batch, sources):
        folder = root / f"aggregator/probe/1/T{tier}/{batch}/models"
        folder.mkdir(parents=True)
        order = []
        for name, path in sources:
            cid = records[name]["cid"]
            order.append(cid)
            shutil.copyfile(path, folder / f"{cid}.pth")
        service = getattr(aggregator, f"get_aggregated_cid_t{tier}")
        output = Path(service(1, "probe", order, records["genesis"]["cid"], batch, str(root)))
        key = f"T{tier}-{batch}"
        records[key] = dict(artifact(output), inputs=order)
        return key, output

    batches = []
    for batch in range(3):
        sources = []
        for offset in range(3):
            index = 3 * batch + offset
            name = f"client-{index}"
            path = root / f"{name}.pth"
            weights = model.state_dict()
            for tensor in weights.values():
                values = torch.arange(tensor.numel(), dtype=torch.int64)
                values = ((values * (index + 1) + index) % 257 - 128).float()
                tensor.copy_(values.reshape_as(tensor) / (index + 3))
            torch.save(weights, path)
            records[name] = artifact(path)
            sources.append((name, path))
        batches.append(aggregate(1, batch, sources))
    aggregate(2, 0, batches)
    return records


if __name__ == "__main__":
    runtime = {
        "platform": platform.platform(), "machine": platform.machine(),
        "python": platform.python_version(), "torch": torch.__version__,
        "numpy": version("numpy"), "rich": version("rich"), "device": "cpu",
        "threads": torch.get_num_threads(), "kubo": ipfs("version", "--number"),
        "build": torch.__config__.show(),
        "service": digest(SERVICES / "aggregator.py"), "model": digest(SERVICES / "model.py"),
        "probe": digest(Path(__file__)),
    }
    with TemporaryDirectory() as directory:
        print(json.dumps({"runtime": runtime, "records": experiment(Path(directory))}, indent=2))
