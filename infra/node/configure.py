"""First boot only. Never print private material to cloud-init logs."""
import base64
import json
import os
import secrets
import subprocess
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey

root = Path("/etc/kestrel")
env = os.environ


def encode(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def write(name, content):
    with (root/name).open("x") as f:
        f.write(content)


keys = dict(line.split("=") for line in subprocess.check_output(
    ["/usr/local/bin/kestrel-proxy", "keygen"], text=True).splitlines())
write("proxy.env", f"KESTREL_PSK={keys['psk']}\nKESTREL_SRV_PRIV={keys['private_key']}\n"
                   "KESTREL_CLIENTS_FILE=/etc/kestrel/clients.conf\n")
write("clients.conf", "")
token = secrets.token_urlsafe(48)
write("agent.env", "AGENT_TOKEN="+token+"\n")
key = X25519PrivateKey.generate()
sid = secrets.token_hex(8)
sni = env["REALITY_SNI"]
reality = dict(target=sni+":443", serverNames=[sni], privateKey=encode(key.private_bytes_raw()),
               shortIds=[sid])
inbound = dict(listen="127.0.0.1", port=20443, protocol="vless",
               settings=dict(clients=[], decryption="none"),
               streamSettings=dict(network="tcp", security="reality", realitySettings=reality))
write("xray-base.json", json.dumps(dict(inbounds=[inbound], outbounds=[dict(protocol="freedom")])))
cfg = dict(node_id=env["NODE_ID"], region=env["REGION"], server_ip=env["SERVER_IP"],
           srv_pub=keys["public_key"], psk=keys["psk"], agent_token=token,
           agent_ca=(root/"agent.crt").read_text(), verge_sni=env["VERGE_SNI"], reality_sni=sni,
           reality_pub=encode(key.public_key().public_bytes_raw()), reality_sid=sid)
write("registration.json", json.dumps(cfg))
