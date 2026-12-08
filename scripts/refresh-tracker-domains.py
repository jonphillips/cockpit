#!/usr/bin/env python3
"""Refresh Cockpit's bundled EasyPrivacy domain-only tracker snapshot."""

from datetime import datetime, timezone
from ipaddress import ip_address
from pathlib import Path
import re
from urllib.request import urlopen


SOURCE_URL = "https://easylist-downloads.adblockplus.org/easyprivacy.txt"
OUTPUT = Path(__file__).resolve().parents[1] / "CockpitCore/Sources/CockpitCore/Resources/easyprivacy-tracker-domains.txt"
RULE = re.compile(
    r"^\|\|([a-z0-9.-]+)\^(?:\$([a-z-]+(?:,[a-z-]+)*))?$",
    re.IGNORECASE,
)
ALLOWED_OPTIONS = {"third-party", "image"}


def parse_rules(text: str) -> list[str]:
    domains = set()
    for line in text.splitlines():
        match = RULE.fullmatch(line.strip())
        if not match:
            continue
        options = set((match.group(2) or "").lower().split(",")) - {""}
        if not options.issubset(ALLOWED_OPTIONS):
            continue
        domain = match.group(1).lower().strip(".")
        try:
            ip_address(domain)
            continue
        except ValueError:
            pass
        labels = domain.split(".")
        if len(labels) < 2 or any(
            not label or len(label) > 63 or label.startswith("-") or label.endswith("-")
            for label in labels
        ):
            continue
        domains.add(domain)
    return sorted(domains)


def main() -> None:
    with urlopen(SOURCE_URL, timeout=30) as response:
        source = response.read().decode("utf-8", errors="replace")
    domains = parse_rules(source)
    if not domains:
        raise SystemExit("EasyPrivacy download produced no accepted domain rules")
    refreshed = datetime.now(timezone.utc).date().isoformat()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(
        f"# Source: {SOURCE_URL}\n# Refreshed: {refreshed}\n" + "\n".join(domains) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {len(domains)} domains to {OUTPUT}")


if __name__ == "__main__":
    main()
