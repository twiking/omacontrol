"""One request to the desktop Secret Service. Passwords enter over stdin."""

import json
import resource
import signal
import sys


MAX_REQUEST = 32 * 1024
MAX_LABEL = 256
MAX_PASSWORD = 4096
MAX_PATH = 512
MAX_COLLECTIONS = 32
MAX_ENTRIES = 256
READ_SECONDS = 10
PROMPT_SECONDS = 90


class RequestError(Exception):
    """A fixed error code the UI can translate."""


def emit(**message):
    sys.stdout.buffer.write(
        (json.dumps(message, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
    )
    sys.stdout.buffer.flush()


def text_field(data, name, limit, *, allow_empty=False):
    value = data.get(name, "")
    if not isinstance(value, str) or len(value) > limit or "\0" in value:
        raise RequestError("invalid")
    if not allow_empty and not value:
        raise RequestError("invalid")
    # JSON escapes can encode unpaired surrogates which D-Bus cannot carry.
    value.encode()
    return value


def read_request():
    raw = sys.stdin.buffer.read(MAX_REQUEST + 1)
    if len(raw) > MAX_REQUEST:
        raise RequestError("invalid")
    request = json.loads(raw)
    if not isinstance(request, dict):
        raise RequestError("invalid")
    return request


def object_path(proxy):
    return proxy.get_object_path()


def label_of(proxy):
    return (proxy.get_label() or "")[:MAX_LABEL]


def item_revision(item):
    return f"{item.get_created()}:{item.get_modified()}"


def item_metadata(item):
    return {
        "path": object_path(item),
        "label": label_of(item),
        "locked": item.get_locked(),
        "modified": item.get_modified(),
        "revision": item_revision(item),
    }


def loaded_items(collection):
    if not collection.load_items_sync(None):
        raise RequestError("failed")
    return collection.get_items() or []


def alias_path(secret, service, alias):
    collection = secret.Collection.for_alias_sync(service, alias, secret.CollectionFlags(0), None)
    return object_path(collection) if collection is not None else ""


def list_keyring(secret, service, owner, collections, path, query):
    default = alias_path(secret, service, "default")
    session = alias_path(secret, service, "session")
    if len(collections) > MAX_COLLECTIONS:
        raise RequestError("tooManyCollections")

    paths = sorted(
        collections,
        key=lambda key: (key != default, key == session, label_of(collections[key]).casefold(), key),
    )
    if path not in collections:
        path = paths[0] if paths else ""
        query = ""
    entries = []
    collection = collections.get(path)
    if collection is not None and not collection.get_locked():
        term = query.casefold()
        entries = [
            item_metadata(item)
            for item in loaded_items(collection)
            if len(object_path(item)) <= MAX_PATH and term in label_of(item).casefold()
        ]
        entries.sort(key=lambda item: (item["label"].casefold(), item["path"]))

    return {
        "owner": owner,
        "collections": [
            {
                "path": key,
                "label": label_of(collections[key]),
                "locked": collections[key].get_locked(),
                "session": key == session,
            }
            for key in paths
        ],
        "collection": path,
        "query": query,
        "entries": entries[:MAX_ENTRIES],
        "truncated": len(entries) > MAX_ENTRIES,
    }


def may_prompt():
    # The settings overlay has exclusive keyboard focus. Give the desktop
    # room for a provider prompt while this particular call is outstanding.
    signal.alarm(PROMPT_SECONDS)
    emit(mayPrompt=True)


def change_lock(service, target, locked):
    if target.get_locked() == locked:
        return
    may_prompt()
    change = service.lock_sync if locked else service.unlock_sync
    _, changed = change([target], None)
    if not changed:
        raise RequestError("cancelled")


def execute(secret, request):
    action = request.get("action")
    if action not in ("list", "lock", "unlock", "add", "rename", "replace", "delete"):
        raise RequestError("invalid")

    path = text_field(request, "collection", MAX_PATH, allow_empty=action == "list")
    query = text_field(request, "query", MAX_LABEL, allow_empty=True) if action == "list" else ""
    item_path = ""
    if action in ("unlock", "rename", "replace", "delete"):
        item_path = text_field(request, "item", MAX_PATH, allow_empty=action == "unlock")
    label = text_field(request, "label", MAX_LABEL).strip() if action in ("add", "rename") else ""
    if action in ("add", "rename") and not label:
        raise RequestError("invalid")
    password = text_field(request, "password", MAX_PASSWORD) if action in ("add", "replace") else None

    service = secret.Service.get_sync(secret.ServiceFlags.LOAD_COLLECTIONS, None)
    owner = service.get_name_owner()
    if not owner:
        raise RequestError("unavailable")

    if action != "list":
        if request.get("owner") != owner:
            raise RequestError("changed")
        # An object path belongs to one provider instance. Don't let GDBus
        # route a write to a replacement service that reused the same path.
        service = secret.Service.open_sync(secret.Service, owner, secret.ServiceFlags.LOAD_COLLECTIONS, None)
    collections = {
        object_path(collection): collection
        for collection in service.get_collections() or []
        if len(object_path(collection)) <= MAX_PATH
    }
    if action == "list":
        return {"snapshot": list_keyring(secret, service, owner, collections, path, query)}

    collection = collections.get(path)
    if collection is None:
        raise RequestError("changed")
    if action == "lock" or (action == "unlock" and not item_path):
        if action == "lock" and path == alias_path(secret, service, "session"):
            raise RequestError("invalid")
        change_lock(service, collection, action == "lock")
        return {"ok": True}
    if collection.get_locked():
        raise RequestError("locked")

    if action == "add":
        value = secret.Value.new(password, -1, "text/plain")
        may_prompt()
        added = secret.Item.create_sync(collection, None, {}, label, value, secret.ItemCreateFlags(0), None)
        if added is None:
            raise RequestError("cancelled")
        return {"ok": True}

    item = next((entry for entry in loaded_items(collection) if object_path(entry) == item_path), None)
    if (
        item is None
        or item_revision(item) != request.get("revision")
        or label_of(item) != request.get("currentLabel")
    ):
        raise RequestError("changed")
    if action == "unlock":
        change_lock(service, item, False)
    elif item.get_locked():
        raise RequestError("locked")
    elif action == "rename":
        if not item.set_label_sync(label, None):
            raise RequestError("failed")
    elif action == "replace":
        if not item.set_secret_sync(secret.Value.new(password, -1, "text/plain"), None):
            raise RequestError("failed")
    else:
        may_prompt()
        if not item.delete_sync(None):
            raise RequestError("cancelled")
    return {"ok": True}


def service_error(secret, gio, error):
    if error.matches(secret.error_get_quark(), secret.Error.IS_LOCKED):
        return "locked"
    if error.matches(secret.error_get_quark(), secret.Error.NO_SUCH_OBJECT) or any(
        error.matches(gio.DBusError.quark(), code)
        for code in (gio.DBusError.UNKNOWN_OBJECT, gio.DBusError.NAME_HAS_NO_OWNER)
    ):
        return "changed"
    if error.matches(gio.DBusError.quark(), gio.DBusError.SERVICE_UNKNOWN) or error.matches(
        gio.io_error_quark(), gio.IOErrorEnum.NOT_CONNECTED
    ) or error.matches(gio.io_error_quark(), gio.IOErrorEnum.NOT_FOUND):
        return "unavailable"
    if error.matches(gio.io_error_quark(), gio.IOErrorEnum.CANCELLED):
        return "cancelled"
    return "failed"


def main():
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    signal.alarm(READ_SECONDS)
    try:
        import gi

        gi.require_version("Secret", "1")
        from gi.repository import Gio, GLib, Secret
    except (ImportError, ValueError):
        emit(error="unavailable")
        return

    try:
        emit(**execute(Secret, read_request()))
    except RequestError as error:
        emit(error=error.args[0])
    except (ValueError, RecursionError):
        emit(error="invalid")
    except GLib.Error as error:
        emit(error=service_error(Secret, Gio, error))


if __name__ == "__main__":
    main()
