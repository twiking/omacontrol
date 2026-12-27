"""Exercise the CLI against a private GNOME Keyring using synthetic entries."""

from contextlib import contextmanager
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile
import time


HELPER = Path(__file__).resolve().parents[1] / "bin/omacontrol"
ORIGINAL = 'fixture-before-密码 !"'
REPLACEMENT = 'fixture-after-密码 !"'
KEYRING_LOGIN = b"omacontrol disposable login"


@contextmanager
def process(command, **options):
    child = subprocess.Popen(command, **options)
    try:
        yield child
    finally:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def run(action, *, expected=None, **request):
    command = ["/usr/bin/bash", str(HELPER), "keyring"]
    result = subprocess.run(
        command, input=json.dumps({"action": action, **request}),
        capture_output=True, text=True, check=True, timeout=15,
    )
    assert not result.stderr
    assert all(secret not in result.stdout for secret in (ORIGINAL, REPLACEMENT))
    frames = [json.loads(line) for line in result.stdout.splitlines()]
    assert all(frame == {"mayPrompt": True} for frame in frames[:-1])
    if expected is not None:
        assert frames[-1] == expected, (action, frames[-1])
    return frames[-1]


def check_entries(secret):
    service = secret.Service.get_sync(secret.ServiceFlags.LOAD_COLLECTIONS, None)
    login = next(ring for ring in service.get_collections() if ring.get_label() == "Login")
    session = secret.Collection.for_alias_sync(service, "session", secret.CollectionFlags(0), None)
    lab = {
        "owner": service.get_name_owner(),
        "collection": login.get_object_path(),
    }
    # GNOME Keyring assigns its generic schema on the first edit of an
    # entry without a schema. Give the fixture an app schema and check all of it.
    attributes = {
        "xdg:schema": "org.example.TestAccount",
        "application": "omacontrol-test",
        "account": "fixture",
    }
    original = secret.Item.create_sync(
        login, None, attributes, "<b>Fixture</b>", secret.Value.new(ORIGINAL, -1, "text/plain"),
        secret.ItemCreateFlags(0), None,
    )
    target = {
        "item": original.get_object_path(),
        "currentLabel": original.get_label(),
        "revision": f"{original.get_created()}:{original.get_modified()}",
    }

    listing = run("list", collection=lab["collection"], query="fIXture")["snapshot"]
    assert set(listing["entries"][0]) == {"path", "label", "locked", "modified", "revision"}
    assert [entry["label"] for entry in listing["entries"]] == ["<b>Fixture</b>"]
    assert not run("list", collection=lab["collection"], query="missing")["snapshot"]["entries"]

    run("add", **lab, label="<b>Fixture</b>", password=ORIGINAL, expected={"ok": True})
    entries = run("list", collection=lab["collection"])["snapshot"]["entries"]
    assert target["item"] in {entry["path"] for entry in entries}
    assert len(entries) == 2

    run("rename", **lab, **target, label="Renamed 密钥", expected={"ok": True})
    entries = run("list", collection=lab["collection"])["snapshot"]["entries"]
    renamed = next(entry for entry in entries if entry["path"] == target["item"])
    assert renamed["label"] == "Renamed 密钥"
    assert original.load_secret_sync(None) and original.get_secret().get_text() == ORIGINAL
    target.update(revision=renamed["revision"], currentLabel=renamed["label"])

    run("replace", **lab, **target, password=REPLACEMENT, expected={"ok": True})
    fresh = secret.Service.open_sync(secret.Service, None, secret.ServiceFlags.LOAD_COLLECTIONS, None)
    fresh_login = next(ring for ring in fresh.get_collections() if ring.get_object_path() == lab["collection"])
    assert fresh_login.load_items_sync(None)
    replaced = next(item for item in fresh_login.get_items() if item.get_object_path() == target["item"])
    assert replaced.load_secret_sync(None) and replaced.get_secret().get_text() == REPLACEMENT
    assert replaced.get_attributes() == attributes
    current = run("list", collection=lab["collection"], query="Renamed")["snapshot"]["entries"][0]
    target["revision"] = current["revision"]

    run("delete", **lab, **(target | {"revision": "0:0"}), expected={"error": "changed"})
    run("delete", **lab, **(target | {"currentLabel": "Old name"}), expected={"error": "changed"})
    run("delete", **(lab | {"owner": ":0.0"}), **target, expected={"error": "changed"})
    run("delete", **(lab | {"collection": session.get_object_path()}), **target, expected={"error": "changed"})
    run("replace", **lab, **target, password="\0", expected={"error": "invalid"})
    run("replace", **lab, **target, password="x" * 4097, expected={"error": "invalid"})
    run("delete", **lab, **target, expected={"ok": True})
    run("delete", **lab, **target, expected={"error": "changed"})

    run("lock", **lab, expected={"ok": True})
    locked = run("list", collection=lab["collection"])["snapshot"]
    assert next(ring for ring in locked["collections"] if ring["path"] == lab["collection"])["locked"]
    assert locked["entries"] == []
    run("add", **lab, label="Rejected", password=ORIGINAL, expected={"error": "locked"})


def main():
    import gi

    gi.require_version("Secret", "1")
    from gi.repository import Secret

    with tempfile.TemporaryDirectory(prefix="omacontrol-keyring-test-") as directory:
        # All daemon sockets, login keyrings, and D-Bus traffic in this test are
        # local to the temporary session, even when launched from the desktop.
        for variable in ("DBUS_SESSION_BUS_ADDRESS", "DISPLAY", "WAYLAND_DISPLAY", "GNOME_KEYRING_PID"):
            os.environ.pop(variable, None)
        for variable, name in (("XDG_CONFIG_HOME", "config"), ("XDG_DATA_HOME", "data"), ("XDG_RUNTIME_DIR", "run")):
            path = Path(directory, name)
            path.mkdir(mode=0o700)
            os.environ[variable] = str(path)
        os.environ["LC_ALL"] = "C.UTF-8"
        control = Path(directory, "run", "keyring")
        os.environ["GNOME_KEYRING_CONTROL"] = str(control)

        with process(["dbus-daemon", "--session", "--nofork", "--print-address=1"], stdout=subprocess.PIPE, text=True) as bus:
            assert select.select([bus.stdout], [], [], 5)[0], "Private bus did not start"
            address = bus.stdout.readline().strip()
            assert address.startswith("unix:"), "Private bus address is missing"
            os.environ["DBUS_SESSION_BUS_ADDRESS"] = address

            daemon = ["gnome-keyring-daemon", "--components=secrets", "--control-directory", str(control)]
            with process(daemon + ["--login", "--foreground"], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL) as keyring:
                keyring.stdin.write(KEYRING_LOGIN)
                keyring.stdin.close()
                deadline = time.monotonic() + 5
                while not (control / "control").exists():
                    assert keyring.poll() is None and time.monotonic() < deadline, "Disposable keyring did not start"
                    time.sleep(0.05)
                subprocess.run(daemon + ["--start"], stdout=subprocess.DEVNULL, check=True, timeout=5)
                subprocess.run(["gdbus", "wait", "--session", "--timeout", "5", "org.freedesktop.secrets"], check=True)
                check_entries(Secret)

    print("Keyring CLI passed against an isolated GNOME Keyring")


if __name__ == "__main__":
    main()
