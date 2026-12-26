#!/usr/bin/env python3
"""The catalogs held against the code that reads them, and each other.

None of what this looks for announces itself: a key that is not there draws
as its own name, a translation that lost its %1 drops a number from a
sentence, and words written straight into a page read perfectly well to
whoever wrote them.
"""
import json
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[4]
problems = []

qml = [*root.glob("*.qml"), *(root / "sections").glob("*.qml"), *(root / "ui").glob("*.qml")]
qml = sorted(f for f in qml if f.name not in ("Strings.qml", "Catalogs.qml"))
shell = [f for f in sorted((root / "lib").glob("*.sh")) if f.name != "i18n.sh"]


def lines(path):
    for n, line in enumerate(path.read_text().splitlines(), 1):
        if not line.lstrip().startswith(("//", "#")):
            yield f"{path.relative_to(root)}:{n}", line


def unique(pairs):
    seen = {}
    for key, value in pairs:
        if key in seen:
            problems.append(f"{key} is in a catalog twice")
        seen[key] = value
    return seen


def load(path):
    try:
        data = json.loads(path.read_text(), object_pairs_hook=unique)
    except json.JSONDecodeError as error:
        problems.append(f"{path.name}: not JSON ({error})")
        return {}
    # Sorted, so two people adding a string each do not both add it at the end.
    if list(data) != sorted(data):
        problems.append(f"{path.name}: the keys are not in order")
    return data


def holes(text):
    return sorted(set(re.findall(r"%\d", text)))


# Words assigned to a property the reader sees. Narrow on purpose: it is what a
# row looks like when it was written without the catalog.
COPY = re.compile(
    r"\b(label|title|description|note|text|buttonText|actionText|placeholder\w*|emptyNote|"
    r"cancelText|confirmText|headerNote|navResetLabel|rowActionLabel|tag|error)\s*:\s*"
    r"(?:[^\"/]*\?\s*)?\"([^\"]*)\"")
# Names, and the captions printed on keys: the same in every language.
NAMES = {"Omarchy", "OmaControl", "Hyprland", "Herdr", "Tmux", "Neovim", "Linear",
         "Lazydocker", "Catppuccin", "Tokyo Night", "Dracula", "Nord", "Gruvbox", "One Dark",
         "Solarized", "Kanagawa", "Rosé Pine", "Vesper", "Emacs", "Vi", "Arch", "LocalSend"}

# Words joined on with a +, which fixes their order for every language.
GLUED = re.compile(r"\+ \"( [a-z][^\"/<>]*)\"|\"([^\"/<>]*[a-z] )\" \+")
UNITS = {"px", "ms", "MHz", "GHz", "Hz", "dBm", "Omarchy", "Wi", "Fi"}

used = {}
for path in qml:
    for where, line in lines(path):
        for call, key in re.findall(r"Strings\.(tn?)\((?:\"([^\"]*)\")?", line):
            if key:
                used.setdefault(key, []).append((where, call))
            else:
                problems.append(f"{where}: a key worked out at runtime cannot be checked or searched for")
        for words in GLUED.findall(line):
            if set(re.findall(r"[A-Za-z]{2,}", "".join(words))) - UNITS:
                problems.append(f"{where}: \"{''.join(words)}\" is glued into a sentence, not a %1 in the catalog")
        for _, words in COPY.findall(line):
            if re.match(r"[A-Z][a-z]|[a-z]+ [a-z]+ ", words) and words.strip() not in NAMES:
                problems.append(f"{where}: \"{words}\" is written into the page, not the catalog")
for path in shell:
    for where, line in lines(path):
        for key in re.findall(r"(?:^|[\s(;])t ([a-z]\w*(?:\.\w+)+)", line):
            used.setdefault(key, []).append((where, "t"))

en = load(root / "i18n/en.json")
for key, calls in sorted(used.items()):
    for where, call in calls:
        if key not in en:
            problems.append(f"{where}: {key} is not in en.json")
        elif isinstance(en[key], dict) != (call == "tn"):
            problems.append(f"{where}: {key} {'counts, so read it with tn()' if call == 't' else 'has no plural forms for tn()'}")
for key in sorted(set(en) - set(used)):
    problems.append(f"en.json: nothing asks for {key}")

FORMS = {"zero", "one", "two", "few", "many", "other"}
catalogs = sorted((root / "i18n").glob("*.json"))
for path in catalogs:
    catalog = en if path.name == "en.json" else load(path)
    if not re.fullmatch(r"[a-z]{2,3}(-[A-Za-z]{2})?", path.stem):
        problems.append(f"{path.name}: not a language code the shell will ever ask for")
    for key, value in catalog.items():
        where = f"{path.name}: {key}"
        if key not in en:
            problems.append(f"{where} is not in en.json")
            continue
        counted = isinstance(en[key], dict)
        if counted != isinstance(value, dict):
            problems.append(f"{where} {'needs plural forms' if counted else 'has plural forms and English does not'}")
            continue
        forms = value if counted else {"other": value}
        if "other" not in forms or set(forms) - FORMS:
            problems.append(f"{where} needs an \"other\" form, and only forms from {', '.join(sorted(FORMS))}")
            continue
        wanted = holes(en[key]["other"] if counted else en[key])
        for form, text in forms.items():
            if not isinstance(text, str) or not text:
                problems.append(f"{where} is empty")
            # "One application…" says its number in words.
            elif holes(text) != wanted and not (form in ("zero", "one", "two") and set(holes(text)) < set(wanted)):
                problems.append(f"{where} has {holes(text) or 'no holes'}, English has {wanted or 'none'}")

if problems:
    print("\n".join(problems))
    print(f"{len(problems)} problems")
    sys.exit(1)
print(f"{len(en)} strings, every one used; catalogs: {', '.join(p.stem for p in catalogs)}")
