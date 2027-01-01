"""`dincli system dataset distribute-mnist --start-client-index` handling.

The option defaults to 2, but the code used to treat an explicit 0 as "not
set" and replace it with 2. The Getting Started guides pass 0, so a newcomer
with one wallet got a crash about a missing key they never asked for.

The tests call the real command function with stand-ins for the chain, the
wallet and the service download, and stop it right after the key loop.
"""
from pathlib import Path
from types import SimpleNamespace

import pytest
import typer

from dincli.cli import system


class _StopAfterKeys(Exception):
    """Raised by the stand-in service lookup, which comes right after the key loop."""


class _Console:
    def __init__(self):
        self.messages = []

    def print(self, *args, **kwargs):
        self.messages.append(" ".join(str(a) for a in args))

    def text(self):
        return "\n".join(self.messages)


class _Runner:
    """Calls distribute_mnist and records which env keys it asked for."""

    def __init__(self, monkeypatch, tmp_path):
        self.console = _Console()
        self.asked = []
        self.env = {}
        self._ctx = SimpleNamespace(
            obj=SimpleNamespace(
                get_en_w3_console=lambda model_id: ("local", None, self.console),
                get_task_dir=lambda address: Path(tmp_path),
                get_model_base_dir=lambda model_id: Path(tmp_path),
            )
        )

        def stop(*args, **kwargs):
            raise _StopAfterKeys

        def fake_get_env_key(name, *args, **kwargs):
            self.asked.append(name)
            return self.env.get(name)

        monkeypatch.setattr(system, "get_config", lambda key: False)
        monkeypatch.setattr(system, "load_cid_services", stop)
        monkeypatch.setattr(system, "get_env_key", fake_get_env_key)
        monkeypatch.setattr(
            system,
            "Account",
            SimpleNamespace(from_key=lambda key: SimpleNamespace(address="addr_" + key)),
        )

    def set_keys(self, *indices):
        self.env = {f"ETH_PRIVATE_KEY_{i}": f"key{i}" for i in indices}

    def call(self, **options):
        args = dict(
            num_clients=2,
            seed=42,
            test_train=False,
            clients=True,
            task_coordinator_address="0xCoord",
            task=False,
            model_id=None,
            start_client_index=2,  # the option's own default
        )
        args.update(options)
        try:
            system.distribute_mnist(self._ctx, **args)
        except _StopAfterKeys:
            pass


@pytest.fixture
def runner(monkeypatch, tmp_path):
    return _Runner(monkeypatch, tmp_path)


def test_start_index_zero_uses_key_zero(runner):
    runner.set_keys(0, 1)
    runner.call(start_client_index=0)
    assert runner.asked == ["ETH_PRIVATE_KEY_0", "ETH_PRIVATE_KEY_1"]


def test_default_start_index_still_starts_at_key_two(runner):
    runner.set_keys(2, 3)
    runner.call()
    assert runner.asked == ["ETH_PRIVATE_KEY_2", "ETH_PRIVATE_KEY_3"]


def test_nonzero_start_index_is_respected(runner):
    runner.set_keys(5, 6)
    runner.call(start_client_index=5)
    assert runner.asked == ["ETH_PRIVATE_KEY_5", "ETH_PRIVATE_KEY_6"]


def test_missing_key_exits_and_names_the_variable(runner):
    runner.set_keys(0, 1)
    with pytest.raises(typer.Exit) as exc:
        runner.call(num_clients=3, start_client_index=0)
    assert exc.value.exit_code == 1
    assert "ETH_PRIVATE_KEY_2 is not set in .env" in runner.console.text()


def test_missing_key_message_never_shows_other_keys(runner):
    runner.set_keys(0)
    with pytest.raises(typer.Exit):
        runner.call(num_clients=2, start_client_index=0)
    assert "key0" not in runner.console.text()
