#!/usr/bin/env python3
"""Patch a complete 3X-UI settings response for native subscription TLS."""

import argparse
import json
import sys


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--domain", required=True)
    parser.add_argument("--path", required=True)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    parser.add_argument("--port", type=int, default=2096)
    parser.add_argument("--sub-title", default="")
    parser.add_argument("--sub-announce", default="")
    parser.add_argument("--routing-rules", default="",
                         help="Happ routing-rules JSON; empty disables routing on both.")
    parser.add_argument("--incy-routing-rules", default="",
                         help="Incy routing deeplink (incy://routing/onadd/<base64>), not raw JSON.")
    args = parser.parse_args()

    response = json.load(sys.stdin)
    if not response.get("success") or not isinstance(response.get("obj"), dict):
        raise ValueError("3X-UI did not return a complete settings object")
    settings = response["obj"]
    path = "/" + args.path.strip("/") + "/"
    routing_enabled = bool(args.routing_rules)
    settings.update({
        "subEnable": True,
        "subListen": "",
        "subPort": args.port,
        "subPath": path,
        "subDomain": args.domain,
        "subCertFile": args.cert,
        "subKeyFile": args.key,
        "subURI": f"https://{args.domain}:{args.port}{path}",
        # {{EMAIL}} makes each protocol link show its own client's name;
        # subShowIdentityOnAllLinks keeps it on every link, not just the first.
        # No spaces around the separator: 3X-UI strips them inconsistently
        # between protocols (kept on vless-reality, dropped on xhttp/hysteria2).
        "remarkTemplate": "{{INBOUND}}·{{EMAIL}}",
        "subShowIdentityOnAllLinks": True,
        "subTitle": args.sub_title,
        "subAnnounce": args.sub_announce,
        "subEnableRouting": routing_enabled,
        "subRoutingRules": args.routing_rules,
        "subIncyEnableRouting": routing_enabled,
        "subIncyRoutingRules": args.incy_routing_rules,
    })
    json.dump(settings, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main()
