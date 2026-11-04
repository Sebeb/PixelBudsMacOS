#!/usr/bin/env python3
"""Write the local-development or signed-seed trust policy before host signing."""
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys


def configure(app: Path, development_root: Path, release: bool) -> None:
    info_path = app / "Contents/Info.plist"
    with info_path.open("rb") as source:
        info = plistlib.load(source)
    keys = ("ManufacturerDevelopmentMode", "ManufacturerDevelopmentRoots",
            "ManufacturerPublisherTeams", "ManufacturerExtensionPublishers")
    for key in keys:
        info.pop(key, None)
    if not release:
        info["ManufacturerDevelopmentMode"] = True
        info["ManufacturerDevelopmentRoots"] = [str(development_root.resolve())]
    else:
        teams = {}
        publishers = {}
        for seed in sorted((app / "Contents/Resources/SeedExtensions").glob("*.app")):
            manifest = json.loads((seed / "Contents/Resources/extension-manifest.json").read_text())
            result = subprocess.run(["codesign", "-d", "--verbose=4", str(seed)],
                                    check=True, capture_output=True, text=True)
            match = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", result.stderr, re.MULTILINE)
            if match is None:
                raise ValueError(f"Seed has no Developer ID team: {seed.name}")
            publisher = manifest["publisherID"]
            if publisher in teams and teams[publisher] != match[1]:
                raise ValueError("Seed publisher has conflicting signing teams")
            teams[publisher] = match[1]
            publishers[manifest["id"]] = publisher
        # Additional publishers are a deliberate distributor configuration.
        if config_path := os.environ.get("PROVIDER_TRUST_CONFIG"):
            with Path(config_path).open("rb") as source:
                extra = plistlib.load(source)
            for key, target in (("ManufacturerPublisherTeams", teams),
                                ("ManufacturerExtensionPublishers", publishers)):
                for identifier, value in extra.get(key, {}).items():
                    if not isinstance(identifier, str) or not isinstance(value, str):
                        raise ValueError("Provider trust entries must be strings")
                    if key == "ManufacturerPublisherTeams" and re.fullmatch(r"[A-Z0-9]{10}", value) is None:
                        raise ValueError("Publisher team must be a ten-character signing team ID")
                    if identifier in target and target[identifier] != value:
                        raise ValueError("Trust configuration conflicts with a signed seed")
                    target[identifier] = value
        info["ManufacturerPublisherTeams"] = teams
        info["ManufacturerExtensionPublishers"] = publishers
    with info_path.open("wb") as target:
        plistlib.dump(info, target)


if __name__ == "__main__":
    configure(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3] == "release")
