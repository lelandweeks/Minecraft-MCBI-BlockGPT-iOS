#!/usr/bin/env python3
"""Writes Resources/Licenses.json, the list behind Help > Licenses. setup.sh runs it in ../engine."""
import json
import os
import pathlib
import subprocess
import sys

app = pathlib.Path(__file__).resolve().parent


def go(*args):
    return subprocess.run(["go", *args], check=True, capture_output=True, text=True, cwd=app / "../engine").stdout


def kind(text):
    if "Permission is hereby granted, free of charge" in text:
        return "MIT License"
    if "Redistribution and use in source and binary forms" in text:
        return "BSD 3-Clause License"
    if "SIL OPEN FONT LICENSE" in text:
        return "SIL Open Font License 1.1"
    sys.exit("licenses.py: unknown license: " + text[:80])


goroot = pathlib.Path(go("env", "GOROOT").strip())
entries = {
    "Geist and Geist Mono": app / "Resources/Fonts/OFL.txt",
    "Go": next(p for p in (goroot / "LICENSE", goroot / "../LICENSE") if p.exists()),  # Homebrew moves it
    "NetherNetProxy": app / "../engine/LICENSE",
}
# What is linked into the framework: the engine and gomobile's glue, built for iOS.
deps = subprocess.run(
    ["go", "list", "-deps", "-f", "{{with .Module}}{{if not .Main}}{{.Path}}\t{{.Dir}}{{end}}{{end}}",
     "./lanhost", "golang.org/x/mobile/bind/seq"],
    check=True, capture_output=True, text=True, cwd=app / "../engine",
    env={**os.environ, "GOOS": "ios", "GOARCH": "arm64", "CGO_ENABLED": "1"}).stdout
for line in sorted(set(filter(None, deps.splitlines()))):
    path, folder = line.split("\t")
    entries[path] = next(pathlib.Path(folder).glob("LICENSE*"))

out = []
for name in sorted(entries, key=str.lower):
    text = entries[name].read_text().strip()
    out.append({"name": name, "license": kind(text), "text": text})
(app / "Resources/Licenses.json").write_text(json.dumps(out, indent="\t", ensure_ascii=False) + "\n")
print("licenses:", ", ".join(e["name"] for e in out))
