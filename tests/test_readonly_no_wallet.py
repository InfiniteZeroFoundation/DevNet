"""Read-only commands must never load the wallet or prompt for its password.

Before this fix every command called ``DinContext.get_en_w3_account_console()``,
whose banner prints ``self.account.address``. Reading that property decrypts
the keystore, so ``dincli system din-info`` or ``dincli task gi show-state``
stopped at ``Enter wallet password:``. With no wallet configured, or with
stdin closed (scripts, CI, dind health checks, an MCP server), they exited 1.

Read-only commands now call ``get_en_w3_console()`` (RPC only). Commands that
sign keep calling ``get_en_w3_account_console()``, which still resolves the
wallet. The wallet is "booby-trapped" here: both the signer's resolution and
``getpass`` raise, so any attempt to touch the keystore fails the test.
"""
import ast
from pathlib import Path

import pytest
from typer.testing import CliRunner

from dincli.cli import signer as signer_module
from dincli.cli.context import DinContext
from dincli.main import app as main_app
from dincli.sdk import config as sdk_config
from dincli.sdk import web3 as sdk_web3

DINCLI = Path(__file__).resolve().parent.parent / "dincli"
ACCOUNT_ADDRESS = "0x" + "11" * 20


class _FakeProvider:
    endpoint_uri = "https://rpc.example.com/v1/SECRET"


class _FakeEth:
    chain_id = 1337

    def get_balance(self, address):
        return 0


class _FakeW3:
    provider = _FakeProvider()
    eth = _FakeEth()

    @staticmethod
    def to_checksum_address(address):
        return address

    @staticmethod
    def from_wei(amount, unit):
        return amount


class _FakeAccount:
    address = ACCOUNT_ADDRESS


class WalletTouched(AssertionError):
    pass


@pytest.fixture
def no_wallet(monkeypatch):
    """No usable wallet, and any attempt to load or prompt for one raises."""

    def _resolve(self):
        raise WalletTouched("read-only command tried to load the wallet")

    def _getpass(*args, **kwargs):
        raise WalletTouched("read-only command prompted for a password")

    monkeypatch.setattr(signer_module.InteractiveKeystoreSigner, "_resolve", _resolve)
    monkeypatch.setattr(signer_module, "getpass", _getpass)
    monkeypatch.setattr(sdk_web3, "get_w3", lambda network: _FakeW3())
    monkeypatch.setattr(sdk_config, "CONFIG_FILE", Path("/nonexistent/dincli-config.json"))
    monkeypatch.delenv("DIN_WALLET_PASSWORD", raising=False)
    monkeypatch.delenv("DIN_WALLET_NAME", raising=False)


def _invoke(args):
    # input="" gives the command an empty stdin, as in a script or CI job.
    return CliRunner().invoke(main_app, args, input="")


def _assert_no_wallet_access(result):
    assert not isinstance(result.exception, WalletTouched), result.exception
    assert "Enter wallet password" not in result.output
    assert "Active Wallet" not in result.output
    assert "Error loading account" not in result.output


# ---------------------------------------------------------------------------
# End to end: the two commands from the bug report
# ---------------------------------------------------------------------------


def test_din_info_runs_without_a_wallet(no_wallet):
    result = _invoke(["system", "din-info"])
    _assert_no_wallet_access(result)
    assert result.exit_code == 0, result.output
    assert "Coordinator:" in result.output


def test_gi_show_state_runs_without_a_wallet(no_wallet, monkeypatch):
    monkeypatch.setattr(
        DinContext, "get_deployed_din_task_coordinator_contract",
        lambda self, *args, **kwargs: object(),
    )
    monkeypatch.setattr(
        DinContext, "get_current_gi_and_state",
        lambda self, *args, **kwargs: (3, 1),
    )
    result = _invoke(["task", "gi", "show-state", "0"])
    _assert_no_wallet_access(result)
    assert result.exit_code == 0, result.output
    assert "Showing global iteration state for global iteration 3" in result.output


def test_system_eth_balance_with_address_needs_no_wallet(no_wallet):
    result = _invoke(["system", "--eth-balance", "--address", ACCOUNT_ADDRESS, "get-cache-dir"])
    _assert_no_wallet_access(result)
    assert result.exit_code == 0, result.output
    assert "ETH Balance:" in result.output


# ---------------------------------------------------------------------------
# Every read-only command: structural guard against regressions
# ---------------------------------------------------------------------------

# (file under dincli/cli, function name) for commands that only read chain
# state, local files or IPFS and never send a transaction.
READ_ONLY_COMMANDS = [
    ("dinrep.py", "total_models"),
    ("dinrep.py", "list_pending_requests"),
    ("dinrep.py", "explore_request"),
    ("dintoken.py", "read_din_per_eth_rate"),
    ("modelownerd/aggregation.py", "show_t1_batches"),
    ("modelownerd/aggregation.py", "show_t2_batches"),
    ("modelownerd/auditor_batches.py", "show"),
    ("modelownerd/gi.py", "show_registered_auditors"),
    ("modelownerd/gi.py", "show_registered_aggregators"),
    ("modelownerd/lms.py", "show_models"),
    ("modelownerd/lms_evaluation.py", "show"),
    ("modelownerd/model.py", "create_genesis_model"),
    ("modelownerd/model.py", "add_default_test_data"),
    ("modelownerd/model.py", "validate_update_manifest"),
    ("modelownerd/task.py", "create_task_dir"),
    ("modelownerd/task.py", "cache_default_artifacts"),
    ("system.py", "din_info"),
    ("system.py", "distribute_mnist"),
    ("system.py", "get_registry_fee"),
    ("task.py", "explore"),
    ("task.py", "show_state"),
    ("task.py", "sum_registered_models"),
    ("task.py", "sum_model_registration_requests"),
    ("task.py", "sum_manifest_update_requests"),
]


def _function(rel_path, name):
    tree = ast.parse((DINCLI / "cli" / rel_path).read_text(encoding="utf-8"))
    matches = [
        node for node in tree.body
        if isinstance(node, ast.FunctionDef) and node.name == name
    ]
    assert len(matches) == 1, f"{rel_path}:{name} not found exactly once"
    return matches[0]


def _attribute_names(func):
    return {node.attr for node in ast.walk(func) if isinstance(node, ast.Attribute)}


@pytest.mark.parametrize("rel_path,name", READ_ONLY_COMMANDS)
def test_read_only_command_never_resolves_the_wallet(rel_path, name):
    attrs = _attribute_names(_function(rel_path, name))
    assert "get_en_w3_console" in attrs
    for forbidden in ("get_en_w3_account_console", "account", "get_tx_params"):
        assert forbidden not in attrs, f"{rel_path}:{name} uses {forbidden}"


# ---------------------------------------------------------------------------
# Commands that sign still load the wallet
# ---------------------------------------------------------------------------


def test_signing_banner_still_resolves_the_wallet(monkeypatch):
    calls = []

    def _resolve(self):
        calls.append(self._wallet_name)
        return _FakeAccount()

    monkeypatch.setattr(signer_module.InteractiveKeystoreSigner, "_resolve", _resolve)
    monkeypatch.setattr(sdk_web3, "get_w3", lambda network: _FakeW3())
    monkeypatch.setattr(sdk_config, "CONFIG_FILE", Path("/nonexistent/dincli-config.json"))
    monkeypatch.delenv("DIN_WALLET_NAME", raising=False)

    ctx = DinContext()
    ctx.select_network("local")
    _, _, account, _ = ctx.get_en_w3_account_console()

    assert calls == ["default"]
    assert account.address == ACCOUNT_ADDRESS


def test_system_eth_balance_for_own_wallet_still_loads_it(no_wallet):
    # DinContext.account turns the signer's failure into "Error loading
    # account" + exit 1: the wallet was reached, as it must be here.
    result = _invoke(["system", "--eth-balance", "get-cache-dir"])
    assert result.exit_code == 1
    assert "Error loading account" in result.output
    assert "read-only command tried to load the wallet" in result.output


@pytest.mark.parametrize("rel_path,name", [
    ("task.py", "register_request"),
    ("dintoken.py", "buy_dintokens"),
    ("client.py", "submit_lms"),
    ("aggregator.py", "lock_seed"),
])
def test_signing_commands_keep_the_wallet_banner(rel_path, name):
    attrs = _attribute_names(_function(rel_path, name))
    assert "get_en_w3_account_console" in attrs
