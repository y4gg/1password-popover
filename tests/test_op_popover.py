from __future__ import annotations

import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "bin" / "op-popover"


FAKE_SDK = r'''
import os
from enum import Enum
from types import SimpleNamespace as Value


class ItemFieldType(Enum):
    TOTP = "Totp"


class DesktopAuth:
    def __init__(self, account_name):
        self.account_name = account_name


class Vaults:
    async def list(self):
        if os.environ.get("FAKE_SDK_MODE") == "vault-permission-error":
            return [Value(id="vault-0", title="Restricted"), Value(id="vault-1", title="Personal")]
        return [Value(id="vault-1", title="Personal")]


class Items:
    async def list(self, vault_id):
        if vault_id == "vault-0":
            raise RuntimeError(
                "you do not have the right permissions to perform this action: performing an item operation"
            )
        assert vault_id == "vault-1"
        return [
            Value(
                id="item-1",
                title="Example",
                category=Value(value="Login"),
                websites=[Value(url="file:///not-safe"), Value(url="https://example.com/login")],
            ),
            Value(
                id="item-2",
                title="Not a login",
                category=Value(value="SecureNote"),
                websites=[],
            ),
        ]

    async def get(self, vault_id, item_id):
        assert (vault_id, item_id) == ("vault-1", "item-1")
        get_count_file = os.environ.get("FAKE_GET_COUNT_FILE")
        if get_count_file:
            with open(get_count_file, "a", encoding="utf-8") as stream:
                stream.write("fetched\n")
        otp = Value(error_message=None, code="123456")
        return Value(fields=[
            Value(id="username", title="username", value="person@example.com", field_type=Value(value="Text"), details=None),
            Value(id="password", title="password", value="super-secret-password", field_type=Value(value="Concealed"), details=None),
            Value(id="onetimepassword", title="one-time password", value="never-copy-seed", field_type=ItemFieldType.TOTP, details=Value(content=otp)),
            Value(id="api-token", title="API token", value="custom-secret-value", field_type=Value(value="Concealed"), details=None),
            Value(id="empty", title="Empty field", value="", field_type=Value(value="Text"), details=None),
        ])


class Secrets:
    async def resolve_all(self, references):
        raise BaseException("list must never bulk-resolve usernames")


class Client:
    @classmethod
    async def authenticate(cls, auth, integration_name, integration_version):
        assert auth.account_name == "Test Account"
        assert integration_name == "Omarchy 1Password Popover"
        assert integration_version == "0.9.3"
        auth_count_file = os.environ.get("FAKE_AUTH_COUNT_FILE")
        if auth_count_file:
            with open(auth_count_file, "a", encoding="utf-8") as stream:
                stream.write("authenticated\n")
        if os.environ.get("FAKE_SDK_MODE") == "auth-error":
            raise RuntimeError("private account somebody@example.com had an opaque failure")
        return Value(vaults=Vaults(), items=Items(), secrets=Secrets())
'''


def executable(path: Path, body: str) -> None:
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


class OpPopoverTests(unittest.TestCase):
    def run_helper(
        self,
        *arguments: str,
        commands: dict[str, str] | None = None,
        sdk: bool = True,
        environment: dict[str, str] | None = None,
    ) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as directory:
            temporary = Path(directory)
            bin_dir = temporary / "bin"
            modules = temporary / "modules"
            config = temporary / "config"
            bin_dir.mkdir()
            modules.mkdir()
            for name, body in (commands or {}).items():
                executable(bin_dir / name, body)
            if sdk:
                (modules / "onepassword.py").write_text(textwrap.dedent(FAKE_SDK), encoding="utf-8")

            child_environment = os.environ.copy()
            child_environment["PATH"] = str(bin_dir) + os.pathsep + child_environment.get("PATH", "")
            child_environment["PYTHONPATH"] = str(modules)
            child_environment["XDG_CONFIG_HOME"] = str(config)
            child_environment["OP_ACCOUNT_NAME"] = "Test Account"
            child_environment.update(environment or {})
            if environment and "OP_ACCOUNT_NAME" in environment and environment["OP_ACCOUNT_NAME"] is None:
                child_environment.pop("OP_ACCOUNT_NAME", None)

            return subprocess.run(
                [sys.executable, str(HELPER), *arguments],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
                env=child_environment,
            )

    def test_list_uses_overviews_without_bulk_secret_resolution(self) -> None:
        response = self.run_helper("list")

        self.assertEqual(response.returncode, 0)
        payload = json.loads(response.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["accountName"], "Test Account")
        self.assertEqual(
            payload["items"],
            [
                {
                    "id": "item-1",
                    "title": "Example",
                    "username": "",
                    "vaultId": "vault-1",
                    "vault": "Personal",
                    "url": "https://example.com/login",
                    "domain": "example.com",
                }
            ],
        )
        self.assertNotIn("super-secret-password", response.stdout)
        self.assertNotIn("never-copy-seed", response.stdout)

    def test_list_skips_vaults_the_desktop_integration_cannot_read(self) -> None:
        response = self.run_helper("list", environment={"FAKE_SDK_MODE": "vault-permission-error"})

        self.assertEqual(response.returncode, 0)
        payload = json.loads(response.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual([item["vault"] for item in payload["items"]], ["Personal"])

    def test_list_accepts_account_name_from_gui_payload(self) -> None:
        response = self.run_helper(
            "list",
            "Test Account",
            environment={"OP_ACCOUNT_NAME": None},
        )

        self.assertEqual(response.returncode, 0)
        self.assertTrue(json.loads(response.stdout)["ok"])

    def test_manifest_uses_bar_panel_and_separate_settings_overlay(self) -> None:
        manifest = json.loads((ROOT / "manifest.json").read_text(encoding="utf-8"))

        self.assertEqual(manifest["version"], "0.9.3")
        self.assertIn("service", manifest["kinds"])
        self.assertEqual(manifest["entryPoints"]["service"], "Service.qml")
        self.assertEqual(manifest["entryPoints"]["barWidget"], "OnePasswordPanel.qml")
        self.assertEqual(manifest["entryPoints"]["overlay"], "OnePasswordSettings.qml")
        self.assertNotIn("schema", manifest["barWidget"])

        panel = (ROOT / "OnePasswordPanel.qml").read_text(encoding="utf-8")
        logo = (ROOT / "OnePasswordLogo.qml").read_text(encoding="utf-8")
        logo_asset = (ROOT / "assets" / "1password.svg").read_text(encoding="utf-8")
        service = (ROOT / "Service.qml").read_text(encoding="utf-8")
        bar_button = panel.split("BarIconButton {", 1)[1].split("KeyboardPanel {", 1)[0]
        panel_hero = panel.split("PanelHero {", 1)[1].split("trailingControl:", 1)[0]
        self.assertIn("OnePasswordLogo {", bar_button)
        self.assertIn("iconSize: Style.space(11)", bar_button)
        self.assertIn("OnePasswordLogo {", panel_hero)
        self.assertIn("iconSize: Style.font.display", panel_hero)
        self.assertEqual(panel.count("OnePasswordLogo {"), 2)
        self.assertIn('Qt.resolvedUrl("assets/1password.svg")', logo)
        self.assertIn("fillMode: Image.PreserveAspectFit", logo)
        self.assertIn("officialLogo.status === Image.Null || officialLogo.status === Image.Error", logo)
        self.assertIn('<svg viewBox="0 0 32 32"', logo_asset)
        self.assertIn('path fill="white"', logo_asset)
        self.assertIn('serviceFor("y4gg.1password-popover")', panel)
        self.assertIn("!popover.hasSnapshot", panel)
        self.assertIn("if (accountName) return accountName", panel)
        self.assertNotIn('return displayModel.count +', panel)
        self.assertIn("var selectedItem = {", panel)
        self.assertIn("popover.loadFields(selectedItem)", panel)
        self.assertIn("function onFieldsLoaded(rows)", panel)
        self.assertIn("ListModel { id: fieldModel }", panel)
        self.assertIn("id: loginPane", panel)
        self.assertIn("id: searchBox", panel)
        self.assertIn("id: detailsPane", panel)
        self.assertLess(panel.index("id: loginPane"), panel.index("id: searchBox"))
        self.assertLess(panel.index("id: searchBox"), panel.index("id: detailsPane"))
        self.assertIn("width: Math.round(parent.width * 0.43)", panel)
        self.assertIn("width: parent.width - loginPane.width", panel)
        self.assertIn("Select a login to view its fields", panel)
        self.assertIn("onClicked: root.selectLogin(loginRow.index)", panel)
        self.assertIn("onClicked: root.copyField(fieldRow.index)", panel)
        self.assertNotIn("onDoubleClicked:", panel)
        self.assertNotIn("Back to logins", panel)
        self.assertNotIn("property string viewMode", panel)
        opened_handler = panel.split("onOpenedChanged:", 1)[1].split("function openSettings", 1)[0]
        self.assertNotIn('viewMode = "logins"', opened_handler)
        self.assertNotIn('command: [root.helperPath, "serve"]', panel)
        self.assertIn('command: [root.helperPath, "serve"]', service)
        self.assertIn("property bool hasSnapshot: false", service)
        self.assertIn('property string accountName: ""', service)
        self.assertIn("accountName = response.accountName", service)
        self.assertIn("signal itemsUpdated(var rows)", service)
        self.assertIn("signal fieldsLoaded(var rows)", service)
        self.assertIn('activeFieldsRequestId = sendBridgeRequest("fields"', service)
        self.assertIn('response.id === activeFieldsRequestId', service)
        self.assertIn("rememberUsername(response.username)", service)
        self.assertIn("replacement.username = value", service)
        self.assertIn("username: text(value.username)", (ROOT / "PopoverModel.js").read_text(encoding="utf-8"))

    def test_service_explicitly_publishes_every_login_collection_update(self) -> None:
        service = (ROOT / "Service.qml").read_text(encoding="utf-8")
        panel = (ROOT / "OnePasswordPanel.qml").read_text(encoding="utf-8")

        replace_items = service.split("function replaceItems(rows)", 1)[1].split("function refresh()", 1)[0]
        self.assertIn("items = rows || []", replace_items)
        self.assertIn("itemsUpdated(items)", replace_items)
        self.assertEqual(service.count("items ="), 1)  # replaceItems is the only assignment.
        self.assertEqual(service.count("replaceItems([])"), 2)
        self.assertIn("replaceItems(response.items)", service)
        self.assertIn("replaceItems(updated)", service)

        self.assertIn("function onItemsUpdated(rows) { root.rebuildDisplay(rows) }", panel)
        self.assertNotIn("function onItemsChanged()", panel)
        self.assertIn("rebuildDisplay(items)", panel)

    def test_fields_uses_one_item_fetch_for_username_and_safe_descriptors(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            get_count = Path(directory) / "get-count"
            response = self.run_helper(
                "fields",
                "item-1",
                "vault-1",
                environment={"FAKE_GET_COUNT_FILE": str(get_count)},
            )
            self.assertEqual(get_count.read_text(encoding="utf-8").splitlines(), ["fetched"])

        self.assertEqual(response.returncode, 0)
        payload = json.loads(response.stdout)
        self.assertEqual(payload["username"], "person@example.com")
        self.assertEqual(
            payload["fields"],
            [
                {"id": "username", "label": "username", "kind": "username"},
                {"id": "password", "label": "password", "kind": "concealed"},
                {"id": "onetimepassword", "label": "one-time password", "kind": "otp"},
                {"id": "api-token", "label": "API token", "kind": "concealed"},
            ],
        )
        self.assertNotIn("super-secret-password", response.stdout)
        self.assertNotIn("123456", response.stdout)
        self.assertNotIn("never-copy-seed", response.stdout)
        self.assertNotIn("custom-secret-value", response.stdout)

    def test_popover_filters_overview_metadata_then_selected_username(self) -> None:
        model = (ROOT / "PopoverModel.js").read_text(encoding="utf-8")
        script = model.replace(".pragma library\n", "", 1) + r'''
const items = [{
  id: "item-1", title: "Example", username: "", vaultId: "vault-1",
  vault: "Personal", url: "https://example.com/login", domain: "example.com"
}]
const before = {
  title: filterItems(items, "Example", 100).length,
  vault: filterItems(items, "Personal", 100).length,
  domain: filterItems(items, "example.com", 100).length,
  username: filterItems(items, "person@example.com", 100).length
}
items[0].username = "person@example.com"
const after = filterItems(items, "person@example.com", 100).length
process.stdout.write(JSON.stringify({before, after}))
'''
        response = subprocess.run(
            ["node", "-e", script],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
        )

        self.assertEqual(response.returncode, 0, response.stderr)
        self.assertEqual(
            json.loads(response.stdout),
            {"before": {"title": 1, "vault": 1, "domain": 1, "username": 0}, "after": 1},
        )

    def test_custom_field_is_copied_by_identifier_without_reaching_stdout(self) -> None:
        response = self.run_helper(
            "copy-field",
            "api-token",
            "item-1",
            "vault-1",
            commands={"wl-copy": 'value=$(cat)\n[ "$value" = "custom-secret-value" ]\n'},
        )

        self.assertEqual(response.returncode, 0)
        self.assertTrue(json.loads(response.stdout)["ok"])
        self.assertNotIn("custom-secret-value", response.stdout)
        self.assertNotIn("custom-secret-value", response.stderr)

    def test_serve_reuses_one_sdk_authorization_for_multiple_bar_requests(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            temporary = Path(directory)
            modules = temporary / "modules"
            modules.mkdir()
            (modules / "onepassword.py").write_text(textwrap.dedent(FAKE_SDK), encoding="utf-8")
            auth_count = temporary / "auth-count"
            environment = os.environ.copy()
            environment["PYTHONPATH"] = str(modules)
            environment["XDG_CONFIG_HOME"] = str(temporary / "config")
            environment["OP_ACCOUNT_NAME"] = "Test Account"
            environment["FAKE_AUTH_COUNT_FILE"] = str(auth_count)

            response = subprocess.run(
                [sys.executable, str(HELPER), "serve"],
                input=(
                    '{"id":1,"command":"list"}\n'
                    '{"id":2,"command":"fields","itemId":"item-1","vaultId":"vault-1"}\n'
                ),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
                env=environment,
            )

            self.assertEqual(response.returncode, 0)
            payloads = [json.loads(line) for line in response.stdout.splitlines()]
            self.assertEqual([payload["id"] for payload in payloads], [1, 2])
            self.assertTrue(all(payload["ok"] for payload in payloads))
            self.assertEqual(payloads[0]["accountName"], "Test Account")
            self.assertEqual(payloads[0]["items"][0]["username"], "")
            self.assertEqual(payloads[1]["username"], "person@example.com")
            self.assertEqual(payloads[1]["fields"][0]["id"], "username")
            self.assertEqual(auth_count.read_text(encoding="utf-8").splitlines(), ["authenticated"])
            self.assertEqual(response.stderr, "")

    def test_password_is_sent_to_sensitive_one_paste_clipboard_not_stdout(self) -> None:
        response = self.run_helper(
            "copy",
            "password",
            "item-1",
            "vault-1",
            commands={
                "wl-copy": """once=0
sensitive=0
for argument in "$@"; do
  [ "$argument" = "--paste-once" ] && once=1
  [ "$argument" = "--sensitive" ] && sensitive=1
done
value=$(cat)
[ "$value" = "super-secret-password" ] || exit 8
[ "$once" -eq 1 ] && [ "$sensitive" -eq 1 ]
""",
            },
        )

        self.assertEqual(response.returncode, 0)
        self.assertTrue(json.loads(response.stdout)["ok"])
        self.assertNotIn("super-secret-password", response.stdout)
        self.assertNotIn("super-secret-password", response.stderr)

    def test_otp_uses_sdk_computed_code_not_the_stored_seed(self) -> None:
        response = self.run_helper(
            "copy",
            "otp",
            "item-1",
            "vault-1",
            commands={"wl-copy": "value=$(cat)\n[ \"$value\" = \"123456\" ]\n"},
        )

        self.assertEqual(response.returncode, 0)
        self.assertTrue(json.loads(response.stdout)["ok"])
        self.assertNotIn("123456", response.stdout)
        self.assertNotIn("never-copy-seed", response.stdout)

    def test_failed_authentication_returns_a_sanitized_error(self) -> None:
        response = self.run_helper("list", environment={"FAKE_SDK_MODE": "auth-error"})

        self.assertEqual(response.returncode, 1)
        payload = json.loads(response.stdout)
        self.assertFalse(payload["ok"])
        self.assertIn("Integrate with other apps", payload["error"])
        self.assertNotIn("somebody@example.com", response.stdout)
        self.assertNotIn("opaque failure", response.stdout)
        self.assertEqual(response.stderr, "")

    def test_missing_configuration_explains_how_to_configure(self) -> None:
        response = self.run_helper("list", environment={"OP_ACCOUNT_NAME": None})

        self.assertEqual(response.returncode, 1)
        payload = json.loads(response.stdout)
        self.assertIn("op-popover configure", payload["error"])
        self.assertTrue(payload["needsConfiguration"])

    def test_configure_writes_private_per_user_configuration(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            config_root = Path(directory)
            environment = os.environ.copy()
            environment["XDG_CONFIG_HOME"] = str(config_root)
            response = subprocess.run(
                [sys.executable, str(HELPER), "configure", "My Account"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
                env=environment,
            )

            destination = config_root / "omarchy" / "onepassword-popover.json"
            self.assertEqual(response.returncode, 0)
            self.assertEqual(json.loads(destination.read_text(encoding="utf-8")), {"accountName": "My Account"})
            self.assertEqual(stat.S_IMODE(destination.stat().st_mode), 0o600)

    def test_configuration_and_unconfigure_support_the_settings_gui(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            environment = os.environ.copy()
            environment["XDG_CONFIG_HOME"] = directory
            environment.pop("OP_ACCOUNT_NAME", None)

            missing = subprocess.run(
                [sys.executable, str(HELPER), "configuration"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment,
            )
            self.assertEqual(json.loads(missing.stdout)["configured"], False)

            subprocess.run(
                [sys.executable, str(HELPER), "configure", "My Account"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment, check=True,
            )
            configured = subprocess.run(
                [sys.executable, str(HELPER), "configuration"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment, check=True,
            )
            self.assertEqual(
                json.loads(configured.stdout),
                {"ok": True, "configured": True, "accountName": "My Account"},
            )

            removed = subprocess.run(
                [sys.executable, str(HELPER), "unconfigure"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=environment, check=True,
            )
            self.assertFalse(json.loads(removed.stdout)["configured"])
            self.assertFalse((Path(directory) / "omarchy" / "onepassword-popover.json").exists())

    def test_open_rejects_non_http_urls(self) -> None:
        response = self.run_helper("open", "file:///tmp/not-allowed", sdk=False)

        self.assertEqual(response.returncode, 1)
        self.assertFalse(json.loads(response.stdout)["ok"])


if __name__ == "__main__":
    unittest.main()
