"""Exercise first install and redeploy without root, network or system changes."""
import base64
import json
from pathlib import Path
import subprocess
import tempfile


def test_private_profile():
    source = Path(__file__).resolve().parents[1] / "server/deploy.sh"
    script = source.read_text()
    start = script.index('if [ ! -f "$ENV_FILE" ]; then')
    end = script.index('echo "==> [4/5]')
    fixture = """set -eu
ETC_DIR=$PWD
ENV_FILE=$PWD/server.env
ROUTES_FILE=$PWD/routes.conf
BIN_PATH=fixture_keygen
fixture_keygen() {
    printf 'private_key=%064d\\npublic_key=%064d\\npsk=%064d\\n' 11 22 33
}
curl() { echo 192.0.2.1; }
"""
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        profile = root / "client-link.txt"
        for attempt in range(2):
            result = subprocess.run(
                ["bash", "-c", fixture + script[start:end]],
                cwd=root, text=True, capture_output=True, check=True,
            )
            output = result.stdout + result.stderr
            assert "verge://" not in output
            for key in (11, 22, 33):
                assert str(key).zfill(64) not in output
            for path in (root / "server.env", profile):
                assert path.stat().st_mode & 0o777 == 0o600
            if attempt == 0:
                uri = profile.read_text().strip()
                assert uri.startswith("verge://")
                data = json.loads(base64.urlsafe_b64decode(uri[8:] + "==="))
                assert data["server_ip"] == "192.0.2.1"
                assert data["cli_priv"] == str(11).zfill(64)
                assert data["psk"] == str(33).zfill(64)
                profile.write_text("existing profile")
            else:
                assert profile.read_text() == "existing profile"


if __name__ == "__main__":
    test_private_profile()
