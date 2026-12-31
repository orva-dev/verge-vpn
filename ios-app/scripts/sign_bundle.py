#!/usr/bin/python3
"""Re-sign bundles in a temporary IPA staging directory without changing their IDs."""
import datetime
import fnmatch
import hashlib
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile

APP_ID = "application-identifier"
TEAM = "com.apple.developer.team-identifier"
NETWORK = "com.apple.developer.networking.networkextension"
GROUPS = "com.apple.security.application-groups"


def run(*args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        raise ValueError("Не удалось выполнить " + pathlib.Path(args[0]).name +
                         ". Проверьте сертификат, профиль и права подписи.")
    return result.stdout


def covers(wanted, allowed):
    if isinstance(wanted, list):
        return isinstance(allowed, list) and all(
            any(covers(item, rule) for rule in allowed) for item in wanted)
    if isinstance(wanted, str):
        return isinstance(allowed, str) and fnmatch.fnmatchcase(wanted, allowed)
    if isinstance(wanted, dict):
        return isinstance(allowed, dict) and all(covers(v, allowed.get(k)) for k, v in wanted.items())
    return wanted == allowed


def resolve(bundle_id, requested, profiles):
    """Explicit IDs must match literally. Only a trailing wildcard is supported."""
    candidates = []
    errors = set()
    for path, profile in profiles:
        grants = profile["Entitlements"]
        prefix, _, pattern = grants.get(APP_ID, "").partition(".")
        wildcard = pattern.endswith("*") and pattern.count("*") == 1
        if not prefix or not (bundle_id == pattern or (wildcard and bundle_id.startswith(pattern[:-1]))):
            continue
        ent = {APP_ID: prefix + "." + bundle_id, TEAM: grants.get(TEAM, prefix)}
        if "get-task-allow" in grants:
            ent["get-task-allow"] = grants["get-task-allow"]
        missing = []
        for key, value in requested.items():
            if key in (APP_ID, TEAM, "get-task-allow"):
                continue
            if key == "keychain-access-groups" and value == [requested.get(APP_ID)]:
                value = [ent[APP_ID]]
            if key not in grants or not covers(value, grants[key]):
                missing.append(key)
            else:
                ent[key] = value
        if not missing:
            candidates.append((wildcard, path, ent))
        errors.update(missing)
    if not candidates:
        if errors:
            raise ValueError(f"Профиль для {bundle_id} не разрешает " + ", ".join(sorted(errors)))
        raise ValueError(f"Нет подходящего профиля для {bundle_id}. "
                         "Подмена Bundle ID может заменить другое приложение. Установка остановлена.")
    _, path, ent = min(candidates, key=lambda item: item[0])
    return path, ent


def main():
    app_arg, first_profile, identity, *extra = sys.argv[1:]
    app = pathlib.Path(app_arg)
    identities = run("/usr/bin/security", "find-identity", "-v", "-p", "codesigning").decode()
    matches = {line.split()[1].upper() for line in identities.splitlines()
               if '"' in line and identity in (line.split('"')[1], line.split()[1])}
    if len(matches) != 1:
        raise ValueError("Выберите один действующий сертификат подписи.")
    fingerprint = matches.pop()
    profiles = []
    for path in [first_profile] + extra:
        profile = plistlib.loads(run("/usr/bin/security", "cms", "-D", "-i", path))
        if profile["ExpirationDate"] <= datetime.datetime.utcnow():
            raise ValueError("Истёк срок одного из выбранных профилей.")
        if any(hashlib.sha1(cert).hexdigest().upper() == fingerprint
               for cert in profile.get("DeveloperCertificates", [])):
            profiles.append((path, profile))
    if not profiles:
        raise ValueError("Сертификат не указан ни в одном выбранном профиле.")
    root_id = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    contents = sorted(app.rglob("*"), key=lambda p: len(p.parts), reverse=True)
    plan = {}
    used = set()
    teams = set()
    for bundle in [app] + [p for p in contents if p.suffix in (".app", ".appex")]:
        if bundle.is_symlink() or not bundle.is_dir():
            raise ValueError("Некорректная структура IPA.")
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        bid = info["CFBundleIdentifier"]
        if not bid or "*" in bid or bid in used or (bundle != app and not bid.startswith(root_id + ".")):
            raise ValueError("Некорректный или повторяющийся Bundle ID.")
        used.add(bid)
        raw = run("/usr/bin/codesign", "-d", "--entitlements", ":-", str(bundle))
        requested = plistlib.loads(raw) if raw.strip() else {}
        if bid in ("io.verge.kestrel", "io.verge.kestrel.packet-tunnel"):
            if "packet-tunnel-provider" not in requested.get(NETWORK, []):
                raise ValueError("В IPA отсутствуют права VPN.")
        path, ent = resolve(bid, requested, profiles)
        teams.add(ent[TEAM])
        plan[bundle] = (path, ent)
    if len(teams) != 1:
        raise ValueError("Для всех компонентов нужна одна команда разработчика.")
    for part in contents + [app]:
        if part.is_symlink():
            continue
        if part in plan:
            path, ent = plan[part]
            shutil.copyfile(path, part / "embedded.mobileprovision")
            with tempfile.NamedTemporaryFile(suffix=".plist") as temp:
                plistlib.dump(ent, temp)
                temp.flush()
                run("/usr/bin/codesign", "--force", "--sign", fingerprint,
                    "--entitlements", temp.name, str(part))
        elif part.suffix in (".dylib", ".framework"):
            run("/usr/bin/codesign", "--force", "--sign", fingerprint, str(part))
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
