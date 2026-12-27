import os
from abc import ABC, abstractmethod
from pathlib import Path
from string import Template
from shlex import quote
import httpx


class CloudProvider(ABC):
    @abstractmethod
    async def create_server(self, name, region, cloud_init): ...

    @abstractmethod
    async def delete_server(self, provider_server_id): ...

    @abstractmethod
    async def get_server(self, provider_server_id): ...


class ManualStaticProvider(CloudProvider):
    async def create_server(self, name, region, cloud_init):
        raise RuntimeError("Register a static node")

    async def delete_server(self, provider_server_id):
        raise RuntimeError("Manual servers cannot be deleted")

    async def get_server(self, provider_server_id):
        return {"id": provider_server_id, "managed": False}


class RestProvider(CloudProvider):
    async def request(self, method, path="", **kwargs):
        async with httpx.AsyncClient(timeout=30) as client:
            r = await client.request(method, self.base+"/servers"+path,
                                     headers={"Authorization": "Bearer "+os.environ["CLOUD_TOKEN"]},
                                     **kwargs)
            if method == "DELETE" and r.status_code == 404:
                return
            r.raise_for_status()
            if method != "DELETE":
                return r.json()["server"]

    async def delete_server(self, provider_server_id):
        await self.request("DELETE", "/"+str(int(provider_server_id)))

    async def get_server(self, provider_server_id):
        return await self.request("GET", "/"+str(int(provider_server_id)))


class HetznerCloudProvider(RestProvider):
    base = "https://api.hetzner.cloud/v1"

    async def create_server(self, name, region, cloud_init):
        payload = dict(name=name, location=os.environ["HC_LOCATION_"+region.upper()],
                       image="ubuntu-24.04", server_type=os.environ["HC_TYPE"], user_data=cloud_init)
        return str((await self.request("POST", json=payload))["id"])


class TimewebCloudProvider(RestProvider):
    base = "https://api.timeweb.cloud/api/v1"

    async def create_server(self, name, region, cloud_init):
        payload = dict(name=name, os_id=int(os.environ["TW_OS_ID"]),
                       preset_id=int(os.environ["TW_PRESET_"+region.upper()]), cloud_init=cloud_init,
                       is_root_password_required=True)
        return str((await self.request("POST", json=payload))["id"])


def provider(name):
    return {"manual": ManualStaticProvider, "hetzner": HetznerCloudProvider,
            "timeweb": TimewebCloudProvider}[name]()


def bootstrap(node_id, node):
    template = Path(__file__).parents[1] / "node/cloud-init.yaml.template"
    values = {k: os.environ[k] for k in ("CONTROL_IP", "SUB_DOMAIN", "BUNDLE_URL",
                                        "BUNDLE_SHA256", "VERGE_SNI", "REALITY_SNI", "XRAY_SHA256",
                                        "XRAY_VERSION")}
    values.update(NODE_ID=node_id, REGION=node["region"], REGISTER_TOKEN=node["ticket"])
    return Template(template.read_text()).substitute({k: quote(v) for k, v in values.items()})
