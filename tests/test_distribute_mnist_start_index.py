"""Tests for distribute_mnist --start-client-index handling (issue #479)."""

from __future__ import annotations

from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
import typer

from dincli.cli import system


class _FakeMNIST:
    def __init__(self, *args, **kwargs):
        pass

    def __len__(self):
        return 10

    def __getitem__(self, idx):
        return (None, idx)


@pytest.fixture
def mnist_env(monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    console = MagicMock()
    ctx = SimpleNamespace(
        obj=SimpleNamespace(
            get_en_w3_account_console=lambda model_id: ("sepolia_devnet", None, None, console)
        )
    )
    monkeypatch.setattr(system, "get_config", lambda key: False)
    monkeypatch.setattr(system, "datasets", SimpleNamespace(MNIST=_FakeMNIST))
    monkeypatch.setattr(
        system,
        "transforms",
        SimpleNamespace(Compose=lambda _: None, ToTensor=lambda: None, Normalize=lambda *a, **k: None),
    )
    monkeypatch.setattr(system.torch, "save", lambda *a, **k: None)
    monkeypatch.setattr(
        system,
        "Account",
        SimpleNamespace(from_key=lambda key: SimpleNamespace(address="0xaddr_" + key)),
    )
    return ctx, console, tmp_path


def _keys(*indices):
    return {"ETH_PRIVATE_KEY_%d" % i: "0x%02x" % i for i in indices}


def test_start_client_index_zero_uses_key_zero(mnist_env, monkeypatch):
    ctx, console, tmp_path = mnist_env
    monkeypatch.setattr(system, "get_env_key", lambda name, *a, **k: _keys(0, 1).get(name))
    system.distribute_mnist(
        ctx,
        num_clients=2,
        seed=42,
        clients=True,
        task_coordinator_address="0xCoord",
        model_id=None,
        start_client_index=0,
    )
    clients_dir = tmp_path / "tasks" / "sepolia_devnet" / "0xCoord" / "dataset" / "clients"
    assert sorted(p.name for p in clients_dir.iterdir()) == ["0xaddr_0x00", "0xaddr_0x01"]


def test_default_start_client_index_two_uses_key_two(mnist_env, monkeypatch):
    ctx, console, tmp_path = mnist_env
    monkeypatch.setattr(system, "get_env_key", lambda name, *a, **k: _keys(2, 3).get(name))
    system.distribute_mnist(
        ctx,
        num_clients=2,
        seed=42,
        clients=True,
        task_coordinator_address="0xCoord",
        model_id=None,
        start_client_index=2,
    )
    clients_dir = tmp_path / "tasks" / "sepolia_devnet" / "0xCoord" / "dataset" / "clients"
    assert sorted(p.name for p in clients_dir.iterdir()) == ["0xaddr_0x02", "0xaddr_0x03"]


def test_missing_key_names_the_env_variable(mnist_env, monkeypatch):
    ctx, console, tmp_path = mnist_env
    monkeypatch.setattr(system, "get_env_key", lambda name, *a, **k: _keys(0, 1).get(name))
    with pytest.raises(typer.Exit) as exc:
        system.distribute_mnist(
            ctx,
            num_clients=2,
            seed=42,
            clients=True,
            task_coordinator_address="0xCoord",
            model_id=None,
            start_client_index=9,
        )
    assert exc.value.exit_code == 1
    texts = " ".join(" ".join(str(a) for a in call.args) for call in console.print.call_args_list)
    assert "ETH_PRIVATE_KEY_9 is not set in .env" in texts


def test_negative_start_client_index_is_rejected(mnist_env, monkeypatch):
    ctx, console, tmp_path = mnist_env
    monkeypatch.setattr(system, "get_env_key", lambda name, *a, **k: None)
    with pytest.raises(typer.Exit) as exc:
        system.distribute_mnist(
            ctx,
            num_clients=1,
            seed=42,
            clients=True,
            task_coordinator_address="0xCoord",
            model_id=None,
            start_client_index=-1,
        )
    assert exc.value.exit_code == 1
