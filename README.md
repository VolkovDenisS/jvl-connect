# Jvl

*[Русская версия / Russian version](README.ru.md)*

Jvl is a self-contained utility for installing [3X-UI](https://github.com/MHSanaei/3x-ui) on your own VPS: an interactive wizard, a scriptable command-line mode, an Xray config generator, and Caddy integration. It installs and configures VLESS+Reality, XHTTP and Hysteria2 profiles, and runs VPS diagnostics.

**Contents:** [Purpose & disclaimer](#purpose--disclaimer) · [Quick start](#quick-start) · [Usage](#usage) · [What it sets up](#what-it-sets-up) · [Requirements](#requirements) · [Design principles](#design-principles) · [Layout](#layout) · [License](#license)

## Purpose & disclaimer

<details>
<summary>Read before installing — click to expand</summary>

Jvl installs an ordinary proxy/VPN server (VLESS, XHTTP, Hysteria2 over standard Xray-core) on your own VPS — technical infrastructure for secure remote access to your own resources (a server, NAS, work systems) and for reaching foreign services that restrict access by geography on their own end. Jvl is not intended, and is not supported, for accessing information resources that are restricted under the law of any specific country.

Jvl is an open-source installer that you run and fully control on your own server. The author does not host, operate, or administer any VPN infrastructure, has no access to traffic passing through a server you install it on, and does not provide a communications service. Responsibility for what resources are accessed through the installed server, and for what purpose, rests entirely with the user — including compliance with the laws of their own jurisdiction.

The software is provided "as is", without warranty of any kind, including any warranty of fitness for a particular purpose. By using Jvl, you confirm that you have read and agree to these terms.

The installer shows this same text and asks you to accept it before every install (`jvl install` requires `--accept-disclaimer` every time in scripted mode) — it is not remembered between runs.

</details>

## Quick start

On your VPS, as root:

```bash
apt update && apt install -y git curl
git clone https://github.com/VolkovDenisS/jvl-connect.git /opt/jvl-connect
bash /opt/jvl-connect/jvl.sh
```

Opens an interactive menu — install, remove, run VPS diagnostics, or switch language. For scripted/non-interactive installs, see [Usage](#usage) below.

## Usage

```bash
bash jvl.sh

# After the first run as root, the menu is also available as:
jvl

# Check — DNS, ports, OS, disk, nothing is changed:
jvl --preflight vpn.example.com
```

The first interactive run asks for English or Russian (English is the default); the choice is saved to `/etc/jvl/language` and can be changed later from the menu. `jvl --help` lists the non-interactive flags.

Re-running install on top of an existing Jvl installation offers to remove it and start over — this issues new keys and credentials, so any client already configured with the old subscription will need to be re-added.

### Scripted install

`jvl install` runs the same installer non-interactively, driven entirely by flags — no menu, no prompts:

```bash
# Preview the plan without changing anything (no --yes: dry run)
jvl install --domain=vpn.example.com

# Actually install
jvl install --domain=vpn.example.com --accept-disclaimer --yes

# Every option is overridable; see the full flag list
jvl install --help
```

By default it mirrors Easy mode (all profiles, random camouflage, Reality sharing TCP/443, auto-generated panel credentials) unless overridden with flags like `--profile=`, `--camouflage=`, `--reality-target=`, `--panel-user=`, etc. An existing Jvl installation is left untouched unless `--force-reinstall` is also passed. Every time you actually install (`--yes`), also add `--accept-disclaimer` — see [Purpose & disclaimer](#purpose--disclaimer) above.

## What it sets up

An interactive menu walks you through installing one or more VLESS/Hysteria2 profiles behind [Caddy](https://caddyserver.com/), re-displaying the panel URL and credentials for an existing install, fully removing them again, or running safe VPS diagnostics. Installing offers two paths: **Easy** just asks for your domain and applies sensible defaults for everything else (all profiles, random camouflage site, Reality sharing TCP/443, auto-generated panel credentials), while **Manual** walks through every choice yourself.

### Profiles

| Profile | Transport | Notes |
| --- | --- | --- |
| VLESS + Reality | TCP, no TLS cert of its own | shares TCP/443 with your own site, or masks as a separate external one |
| VLESS + XHTTP + TLS | TCP | terminates TLS itself, needs a domain or IP cert |
| Hysteria2 | QUIC/UDP | on UDP/8443 (UDP/443 is filtered more often) |
| All profiles | — | all three behind one shared client |

All installed protocols share a single 3X-UI client (`jvl-user`), so traffic limits, expiry and the subscription link stay unified no matter how many profiles you pick.

### Own domain or bare IP

With a domain, Caddy gets a normal Let's Encrypt certificate automatically. Without one, Jvl can provision the VPS's own public IP instead — Caddy requests a real, short-lived (~7 day) [IP address certificate](https://letsencrypt.org/2026/01/15/6day-and-ip-general-availability) and is configured with `default_sni` so that browsers and clients that omit SNI for a literal IP (the common case) still get served correctly.

### Camouflage

The domain/IP can serve either a random template from a small MIT-licensed allowlist (8 [Start Bootstrap](https://startbootstrap.com/) themes — shop, portfolio, résumé, business, landing — each pinned to a specific commit) or reverse-proxy to an external site you name.

### Reality on TCP/443

On a domain install, Reality can share TCP/443 with your own site instead of using a separate port — this is the recommended setup, since Reality and your site are indistinguishable from each other on the same port. Reality's `dest` points at Caddy on a local loopback port instead of a public one: anyone who connects without a valid Reality key (an ordinary browser, an automated scanner) is transparently handed to your real site with its own genuine Let's Encrypt certificate, while an authenticated Reality client is proxied as VPN traffic — both over the exact same public port, with no additional software. Alternatively, Reality can mask as a separate external site on its own port instead, the way earlier versions of Jvl always worked; that external target needs a real, singly-hosted HTTPS site (large CDN-fronted domains like `google.com` or `microsoft.com` are known to break Reality's handshake) — the wizard prints a hint and a known-good example. IP-only installs always use the separate-port form, since a bare IP can't be a Reality masking target.

### GeoIP flag

The wizard looks up the VPS's own country and asks you to confirm before tagging every connection name with the matching flag emoji; you can also skip it or enter a code by hand.

### Subscription branding

Clients that show a subscription title and header (happ, v2rayNG and similar) display it as "Jvl Connect", with the detected country underneath. Every connection's own name also carries the client it belongs to (e.g. `🇩🇪 Reality·jvl-user`), so if you add more clients from the panel later, each one's subscription shows its own name automatically — no extra setup.

### Route Russian sites directly

Optional, off by default: Happ and Incy can be told to send Russian sites (and Russian/private IP ranges) straight out, bypassing the VPN, while everything else stays proxied as normal — useful for sites that behave oddly over a foreign exit IP. Uses the standard, widely-used [Loyalsoldier v2ray-rules-dat](https://github.com/Loyalsoldier/v2ray-rules-dat) geoip/geosite categories (downloaded by the client app itself, not by Jvl or the VPS), not a custom or opaque list.

### Panel credentials

Generated automatically, or set your own username/password during setup.

## Requirements

- Ubuntu 24.04 or 26.04, or Debian 12, x86_64 or aarch64
- root
- `curl`, and one of `getent` / `dig` / `host` for DNS checks

## Design principles

- No `curl | bash` — every external artifact (the 3X-UI release, each site template) is downloaded/cloned and verified before use.
- 3X-UI's version, download URL and SHA-256 are pinned in `manifest/artifacts.env`; every site template is pinned to a specific git commit in `manifest/templates.env`.
- A snapshot of anything Jvl is about to touch is taken before changes, and rolled back automatically if an install step fails.
- Removal only ever touches paths Jvl itself created and marked as owned — never a pre-existing Caddy config or a foreign `/usr/local/bin/jvl`.
- The Caddyfile is validated before every reload.
- Secrets are generated with `umask 077` and never written to logs.

## Layout

```
jvl.sh                    entry point, main menu, command registration
lib/i18n.sh               language selection and persistence, purpose/liability disclaimer
lib/common.sh             input helpers, output/color helpers, progress bar
lib/preflight.sh          safe environment checks
lib/install.sh            install wizard
lib/backend.sh            privileged install/remove actions (3X-UI, Caddy, inbounds)
lib/remove.sh             removal menu and reinstall cleanup
lib/tests.sh              registry of diagnostic VPS scripts
lib/render_inbounds.py    builds the 3X-UI inbound API payloads
lib/render_settings.py    patches 3X-UI's native-subscription settings
manifest/artifacts.env    pinned 3X-UI version, URL, SHA-256
manifest/templates.env    pinned site-template repos and commits
docs/architecture.md      deeper technical notes (also in Russian: architecture.ru.md)
```

## License

[MIT](LICENSE) — use it, fork it, ship it. See [Purpose & disclaimer](#purpose--disclaimer) for the terms around what Jvl is (and isn't) meant for.
