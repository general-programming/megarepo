import asyncio
import json
from pathlib import Path

from zuscale.cli.commands.base import BaseCommand
from zuscale.providers import ALL_CLOUDS
from zuscale.util import ZuscaleError


class DeployCommand(BaseCommand):
    MATCH_REGEX = "deploy"

    async def run(self, cmd: list[str]):
        # Get the path and attempt to load it.
        filepath = cmd[0]

        config = json.loads(await asyncio.to_thread(Path(filepath).read_text))

        # Get the providers and validate them.
        providers = config.get("providers", {})
        for provider_name in providers:
            if provider_name not in ALL_CLOUDS:
                raise ZuscaleError(f"{provider_name} is not a valid provider.")

        # Deploy a VM each per provider.
        for provider_name in providers:
            provider = ALL_CLOUDS[provider_name]()
            print(await provider.deploy_server(config))
            await provider.cleanup()
