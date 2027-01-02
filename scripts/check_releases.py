"""Check public release downloads without executing downloaded binaries."""
import hashlib
import json
import os
import re
import subprocess
import urllib.request


def api(path):
    return json.loads(subprocess.check_output(
        ["gh", "api", "repos/" + os.environ["GITHUB_REPOSITORY"] + path]
    ))


def verify(release):
    tag = release["tag_name"]
    if not re.fullmatch(r"v\d+\.\d+(?:\.\d+)?", tag):
        raise ValueError("Unexpected release tag")
    name = f"Verge-{tag[1:]}-macOS-arm64.dmg"
    assets = release["assets"]
    if [item["name"] for item in assets] != [name]:
        raise ValueError(f"{tag}: expected exactly {name}")
    asset = assets[0]
    digest = hashlib.sha256()
    size = 0
    tail = b""
    with urllib.request.urlopen(asset["browser_download_url"], timeout=60) as response:
        while chunk := response.read(1024 * 1024):
            digest.update(chunk)
            size += len(chunk)
            tail = (tail + chunk)[-512:]
    if size != asset["size"] or tail[:4] != b"koly":
        raise ValueError(f"{tag}: invalid DMG trailer or size")
    if asset["digest"] != "sha256:" + digest.hexdigest():
        raise ValueError(f"{tag}: checksum mismatch")
    print(tag, name, size, digest.hexdigest(), flush=True)


if __name__ == "__main__":
    latest = api("/releases/latest")["tag_name"]
    print("Latest", latest, flush=True)
    checked = []
    page = 1
    while releases := api(f"/releases?per_page=100&page={page}"):
        for release in releases:
            if not release["draft"] and not release["prerelease"]:
                verify(release)
                checked.append(release["tag_name"])
        page += 1
    if not checked or latest != max(checked, key=lambda t: tuple(map(int, t[1:].split(".")))):
        raise ValueError("Latest does not match the newest stable tag")
