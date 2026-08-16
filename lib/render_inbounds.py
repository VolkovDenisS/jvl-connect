#!/usr/bin/env python3
"""Render 3X-UI v3.6.0 inbound API payloads for Jvl."""

import argparse
import json
import os
import secrets


def base_payload(remark: str, port: int, protocol: str, settings: dict,
                 stream: dict, tag: str, listen: str = "") -> dict:
    return {
        "up": 0, "down": 0, "total": 0, "remark": remark,
        "enable": True, "expiryTime": 0, "trafficReset": "never",
        "lastTrafficResetTime": 0, "listen": listen, "port": port,
        "protocol": protocol,
        "settings": json.dumps(settings, separators=(",", ":")),
        "streamSettings": json.dumps(stream, separators=(",", ":")),
        "sniffing": json.dumps({
            "enabled": True, "destOverride": ["http", "tls", "quic"],
            "metadataOnly": False, "routeOnly": False,
            "ipsExcluded": [], "domainsExcluded": [],
        }, separators=(",", ":")),
        "tag": tag, "shareAddrStrategy": "node",
        "shareAddr": "", "subSortIndex": 1,
    }


def flag_prefix(country_code: str) -> str:
    code = (country_code or "").strip().upper()
    if len(code) != 2 or not code.isalpha():
        return ""
    return "".join(chr(127397 + ord(ch)) for ch in code) + " "


def tls_settings(args, *, hysteria: bool = False) -> dict:
    return {
        "serverName": args.domain,
        "minVersion": "1.3" if hysteria else "1.2",
        "maxVersion": "1.3",
        "cipherSuites": "", "rejectUnknownSni": False,
        "disableSystemRoot": False, "enableSessionResumption": False,
        "certificates": [{
            "certificateFile": args.cert, "keyFile": args.key,
            "ocspStapling": 0, "oneTimeLoading": False,
            "usage": "encipherment", "buildChain": False,
        }],
        "alpn": ["h3"] if hysteria else ["h2", "http/1.1"],
        "echServerKeys": "",
        "settings": {"fingerprint": "" if hysteria else "chrome", "echConfigList": "",
                     "pinnedPeerCertSha256": [], "verifyPeerCertByName": ""},
    }


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--profile", required=True)
    p.add_argument("--domain", default="")
    p.add_argument("--target", default="")
    p.add_argument("--reality-sni", default="")
    p.add_argument("--reality-dest", default="")
    p.add_argument("--reality-port", type=int, default=0)
    p.add_argument("--xhttp-port", type=int, default=8444)
    p.add_argument("--hysteria-port", type=int, default=8443)
    p.add_argument("--cert", default="")
    p.add_argument("--key", default="")
    p.add_argument("--private-key", default="")
    p.add_argument("--public-key", default="")
    p.add_argument("--country-code", default="")
    p.add_argument("--out-dir", required=True)
    args = p.parse_args()
    os.makedirs(args.out_dir, mode=0o700, exist_ok=True)
    payloads = []
    flag = flag_prefix(args.country_code)

    if args.profile in {"vless-reality", "all"}:
        short_id = secrets.token_hex(8)
        # --reality-sni/--reality-dest split the masking identity (SNI clients
        # present) from the fallback destination for unauthenticated
        # connections. They're normally the same external site, but when
        # Reality shares port 443 with Jvl's own Caddy, the SNI is the user's
        # own domain while dest points at Caddy's loopback listener instead.
        reality_sni = args.reality_sni or args.target
        reality_dest = args.reality_dest or f"{args.target}:443"
        settings = {"clients": [], "decryption": "none", "encryption": "none", "fallbacks": []}
        stream = {
            "network": "tcp", "security": "reality",
            "tcpSettings": {"acceptProxyProtocol": False, "header": {"type": "none"}},
            "realitySettings": {
                "show": False, "xver": 0, "target": reality_dest,
                "serverNames": [reality_sni], "privateKey": args.private_key,
                # An empty minClientVer makes Xray-core 26.7.11+ default to
                # requiring clients at least as new as the server itself,
                # rejecting most real-world clients. Pin a low floor instead.
                "minClientVer": "1.8.2", "maxClientVer": "", "maxTimediff": 0,
                "shortIds": [short_id], "mldsa65Seed": "",
                "settings": {"publicKey": args.public_key, "fingerprint": "qq",
                             "serverName": "", "spiderX": "/", "mldsa65Verify": ""},
            },
        }
        payloads.append(("01-reality", base_payload(flag + "Reality", args.reality_port, "vless",
                                                     settings, stream, tag="jvl-reality")))

    if args.profile in {"vless-xhttp-tls", "all"}:
        path = "/" + secrets.token_urlsafe(12)
        settings = {"clients": [], "decryption": "none", "encryption": "none", "fallbacks": []}
        stream = {
            "network": "xhttp", "security": "tls", "tlsSettings": tls_settings(args),
            "xhttpSettings": {"path": path, "host": args.domain, "mode": "auto",
                              "xPaddingBytes": "100-1000", "xPaddingObfsMode": False,
                              "scMaxEachPostBytes": "", "noSSEHeader": False,
                              "scMaxBufferedPosts": 30, "scStreamUpServerSecs": "20-80",
                              "serverMaxHeaderBytes": 0, "headers": {}},
        }
        payloads.append(("02-xhttp", base_payload(flag + "XHTTP", args.xhttp_port, "vless",
                                                   settings, stream, tag="jvl-xhttp")))

    if args.profile in {"hysteria2", "all"}:
        settings = {"version": 2, "clients": []}
        stream = {"network": "hysteria", "security": "tls",
                  "tlsSettings": tls_settings(args, hysteria=True),
                  "hysteriaSettings": {"version": 2, "auth": "", "udpIdleTimeout": 60,
                                        "masquerade": {"type": "proxy", "dir": "",
                                            "url": f"https://{args.domain}/", "rewriteHost": True,
                                            "insecure": False, "content": "", "headers": {},
                                            "statusCode": 0}}}
        payloads.append(("03-hysteria2", base_payload(flag + "Hysteria2", args.hysteria_port,
                                                       "hysteria", settings, stream, tag="jvl-hysteria2")))

    for name, payload in payloads:
        path = os.path.join(args.out_dir, name + ".payload.json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump(payload, f, separators=(",", ":"))
        os.chmod(path, 0o600)


if __name__ == "__main__":
    main()
