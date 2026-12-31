from sign_bundle import APP_ID, NETWORK, GROUPS, resolve

root = "io.verge.kestrel"
vpn = root + ".packet-tunnel"
rights = {NETWORK: ["packet-tunnel-provider"], GROUPS: ["group." + root]}


def profile(pattern, allowed):
    return (pattern, {"Entitlements": {APP_ID: "TEST." + pattern, **allowed}})


def rejected(bid, requested, profiles):
    try:
        resolve(bid, requested, profiles)
    except ValueError:
        return
    raise AssertionError("invalid profile accepted")


def test_profiles():
    fixed = [profile("fixture.single", rights)]
    for app in (root, "dev.orva.nula"):
        rejected(app, {}, fixed)
    rejected(vpn, rights, [profile(root, rights)])
    rejected(root, rights, [profile(root, {})])
    rejected(root, rights, [profile(root, {NETWORK: ["other"], GROUPS: ["group." + root]})])
    rejected(root, rights, [profile("dev.orva.*", rights)])
    both = [profile(root, rights), profile(vpn, rights)]
    for app in (root, vpn):
        assert resolve(app, rights, both)[1][APP_ID] == "TEST." + app
    assert resolve(root, rights, [profile("*", rights)] + both)[0] == root
    assert resolve("dev.orva.nula", {}, [profile("dev.orva.*", {})])[1][APP_ID] == "TEST.dev.orva.nula"


if __name__ == "__main__":
    test_profiles()
    print("PASS: independent IDs, capabilities, explicit and scoped wildcard profiles")
