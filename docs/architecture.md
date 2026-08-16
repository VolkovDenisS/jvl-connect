# Jvl architecture

*[Русская версия](architecture.ru.md)*

## Scope

Jvl covers 3X-UI, the selected inbound profiles (Reality / XHTTP+TLS / Hysteria2 / all),
the camouflage site or reverse proxy, Caddy, installing on either your own domain or a
bare public VPS IP, the GeoIP flag on connection names, re-displaying an existing
install's panel/subscription info, removing managed components, and running diagnostic
VPS tests. A Telegram bot, a WebApp, a dedicated daemon, Cloudflare
Tunnel, and migrating from someone else's panel are all out of scope.

## Install methods

Three entry points converge on the same `jvl_install_execute` (lib/backend.sh) and print
the same plan through the shared `jvl_print_install_plan` (lib/install.sh) — behavior and
step order are identical, only how the parameters get collected differs:

- **Easy** (`jvl_install_wizard_easy`) — asks only for the domain. Everything else is
  fixed: profile `all`, a random site template, Reality shares TCP/443 (the domain as
  `serverNames`), the country is auto-detected via GeoIP without confirmation (shown in
  the plan before starting), panel login `admin`, password auto-generated. One
  confirmation after the plan — "Start installation?".
- **Manual** (`jvl_install_wizard_manual`) — the original step-by-step wizard: profile,
  domain/IP, camouflage, Reality port option, country with confirmation, panel
  credentials.
- **Non-interactive, `jvl install [flags]`** (`jvl_install_cli`, invoked from `jvl.sh` as
  the `install` subcommand) — the same decisions, but via `--flag=value` with no menu; by
  default mirrors the Easy presets. Without `--yes` the plan is only printed ("dry run"),
  the command touches nothing — in particular, `--force-reinstall` without `--yes` does
  NOT run `jvl_reinstall_cleanup`; that cleanup is tied to the moment of actual
  execution, not to flag validation. An existing Jvl installation blocks the run until
  `--force-reinstall` is explicitly passed. An invalid flag combination exits with code
  2, a missing DNS record/free port with code 1, success (including a dry run) with code
  0.

## Install scenarios

| Profile | Own address | Reality masking TLS host | Caddy/site |
| --- | --- | --- | --- |
| VLESS + Reality | domain or IP (only for the panel) | always needed | optional |
| VLESS + XHTTP + TLS | domain or IP | not needed | needed |
| Hysteria2 | domain or IP | not needed | needed |
| All profiles | domain or IP | needed for Reality | needed |

The 3X-UI panel is only reachable through a secured URL behind Caddy in every profile, so
a domain or IP is always requested. TCP/22 is always protected from being picked.

There are two TCP port options for Reality. On your own domain the wizard defaults to
sharing TCP/443 with Caddy itself (see "Reality on TCP/443" below) — then the masking
hostname is the install domain itself, and no separate TCP port is requested. The other
option is the original one: a separate TCP port (8443 by default) and a separate external
hostname that the connection masks as (Jvl neither downloads nor proxies its content) —
not the same thing as the VPS's own domain/IP. In IP mode a bare IP can in principle be
neither a Reality target nor a hostname shared with Caddy, so this mode always uses the
second option — its own external hostname and separate port — even if "own site" was
chosen for Caddy itself. For TLS profiles on your own domain, the DNS A/AAAA record must
point at the VPS before a certificate can be obtained.

### Reality on TCP/443

Reality's `dest`/`target` can point at loopback (`127.0.0.1:<port>`) instead of a public
address, with `serverNames` set to the install domain itself. Xray-core itself sorts out
incoming TLS traffic on 443: anyone without a valid Reality key (an ordinary browser, a
scanner with SNI = the domain but no valid handshake) is transparently handed off by Xray
to loopback-Caddy, which serves the real site/panel with its own genuine Let's Encrypt
certificate — indistinguishable from an ordinary site. An authenticated Reality client is
proxied as VPN traffic instead. This lets Reality and the real site/panel run on the SAME
public port 443 with no additional software at all (neither sslh nor Caddy layer4).

A practical wrinkle: the `bind 127.0.0.1` directive in the Caddyfile restricts not just
content serving to loopback, but also Caddy's automatic HTTP-01 challenge/redirect
listener — meaning ACME would be broken as written. So for this case Jvl sets up TWO
blocks: a separate, unrestricted `http://domain { redir https://domain{uri} permanent }`
for the public port 80 (carries ACME/redirect traffic), and the main HTTPS block with
`bind 127.0.0.1` on an internal loopback port with
`tls { issuer acme { disable_tlsalpn_challenge } }` (TLS-ALPN-01 is disabled since Caddy
no longer owns 443 and can't serve it).

### Domain vs bare IP

Caddy can obtain a genuine Let's Encrypt certificate not just for a domain but also for a
bare public IP — a relatively new CA capability (GA since January 2026, short-lived
`shortlived`-profile certificates, ~160 hours). There's a wrinkle: many TLS clients
(browsers included) don't send SNI when connecting to a literal IP address, and without
SNI Caddy can't pick a certificate to respond with. This is solved by the `default_sni
<IP>` directive in the Caddyfile's global options — without it the bare-IP certificate is
issued fine, but a handshake without SNI fails with `internal_error`. In IP mode Jvl
always adds both `tls { issuer acme { profile shortlived } }` and `default_sni`.

## Module map

```text
jvl.sh
  lib/i18n.sh            language selection and persistence, purpose/liability disclaimer
  lib/common.sh          input, output/color, progress bar, geoip/DNS helpers
  lib/preflight.sh       safe environment checks (used by both the wizard and `--preflight`)
  lib/install.sh         the Easy/Manual wizards, the `jvl install` (CLI) subcommand, the shared install plan
  lib/backend.sh         privileged actions: 3X-UI, Caddy, inbound profiles, rollback
  lib/remove.sh          removing managed resources, reinstall cleanup
  lib/tests.sh           registry of diagnostic scenarios
  lib/render_inbounds.py builds JSON inbound payloads for the 3X-UI API
  lib/render_settings.py patches 3X-UI's native-subscription settings

manifest/
  artifacts.env          pinned 3X-UI version, URL, SHA-256
  templates.env          repo+commit for each site template

state (on the VPS)
  /var/lib/jvl/credentials.json
  /var/lib/jvl/backups/Caddyfile.before-jvl
  /etc/jvl/language
```

## Install transaction

1. Preflight: root, OS, architecture, tools, free disk space, TCP/80, TCP/443, UDP/8443
   in use, DNS ownership of the domain (or IP confirmation), no existing 3X-UI, Caddy
   present/its version.
2. Check TCP/8444 and TCP/2096 in use, and UDP/8443 if Hysteria2 was chosen.
3. Download and verify the 3X-UI archive (SHA-256 and size from the manifest).
4. Install 3X-UI, set the panel login/password (generated or user-supplied), and wait for
   systemd health.
5. Install/reuse Caddy; back up any existing Caddyfile; deploy the camouflage site (if
   not external-proxy); generate and validate (`caddy validate`) the new Caddyfile; wait
   for a live response.
6. Configure 3X-UI's native HTTPS subscriptions (TCP/2096) on Caddy's certificate; install
   a systemd path unit that restarts 3X-UI when the certificate is renewed.
7. Create the inbound profiles through the 3X-UI API, attach a single `jvl-user` client to
   all of them; validate the resulting Xray config (`xray run -test`) and restart x-ui.
8. Atomically write `credentials.json`, show the plan/result with a progress bar per step
   (raw logs are hidden on success, shown on step failure).
9. On any step failure — a full rollback of everything Jvl created.

## Current implementation

- The supported 3X-UI version and its checksum are pinned in `manifest/artifacts.env`
  (currently v3.6.0).
- Ports: Reality — either TCP/443 shared with Caddy (domain, recommended) or a separate
  user-chosen TCP port (8443 by default); XHTTP — TCP/8444 with its own TLS; Hysteria2 —
  UDP/8443; panel — a random loopback port, reachable only through the Caddy path
  externally; 3X-UI subscriptions — TCP/2096. When sharing 443 with Reality, the
  site/panel's own Caddy block moves to a random loopback port (12000–59000); 3X-UI's
  native subscriptions on TCP/2096 keep listening publicly by themselves on the same
  Caddy certificate — their port doesn't depend on 443.
- Reality: `minClientVer` is explicitly pinned to `1.8.2` (Xray-core 26.7.11+ otherwise
  defaults it to the server's own version, rejecting most real clients — a known upstream
  bug, no fix from 3x-ui). Client TLS fingerprint is `qq` (chrome/firefox fail the
  handshake against some CDN-based masking targets).
- The camouflage site is chosen at random from the allowlist in `manifest/templates.env`
  — 8 Start Bootstrap themes (MIT), each pinned to a specific git commit; symlinks in a
  template are forbidden, size capped at 50 MiB.
- GeoIP: the VPS's own public IP is used to detect its country (ipwho.is → ipapi.co),
  confirmed by the user; on failure or decline, manual country-code entry. A flag emoji is
  added to every inbound's remark via `render_inbounds.py`; the inbound's own `tag` is
  independent of the remark.
- The panel's `remarkTemplate` is patched to `{{INBOUND}}·{{EMAIL}}` together with
  `subShowIdentityOnAllLinks: true` (`render_settings.py`) — every protocol link's name
  carries its own client (`{{EMAIL}}`), so installing another client through the 3X-UI
  panel itself makes its subscription automatically show its own name on all three links,
  with no Jvl involvement needed. Without `subShowIdentityOnAllLinks`, `{{EMAIL}}` only
  stays on the first link. The separator is `·` with no surrounding spaces: with `" | "`,
  3X-UI in practice trims the spaces around the token inconsistently between vless-reality
  and xhttp/hysteria2, so the look "drifted" between profiles.
- Subscription branding: 3X-UI sends the title to clients via the `Profile-Title` HTTP
  header (base64) — hardcoded to the constant `JVL_SUB_TITLE='Jvl Connect'`. Below it is
  `Announce` (also base64), built by `jvl_build_sub_announce()` (lib/backend.sh) from the
  flag and name of the detected country; empty if no country was detected/supplied.
  `JVL_CLIENT_EMAIL='jvl-user'` is the shared client email attached to every inbound via
  `jvl_post_shared_client`.
- RU-direct routing (optional, off by default): when enabled in the wizard/`jvl install
  --ru-direct`, `jvl_build_ru_direct_routing()` (lib/backend.sh) assembles a routing-rules
  JSON profile — Russian sites/IPs (`geosite:category-ru`, `geoip:ru`) go direct,
  everything else through the VPN. Uses the standard, widely-used geoip.dat/geosite.dat
  from [Loyalsoldier/v2ray-rules-dat](https://github.com/Loyalsoldier/v2ray-rules-dat)
  (`category-ru` genuinely exists in the upstream `v2fly/domain-list-community`) — the
  file is downloaded by the client itself (Happ/Incy) from the URL in the profile, never
  by Jvl or the VPS; deliberately not using anyone's separate curated geoip/geosite (such
  options existed) — that's an opaque binary outside our control.
  **Happ and Incy read this profile differently** (see the 3X-UI source,
  `internal/sub/controller.go`): Happ gets `subRoutingRules` as-is, raw JSON, in the
  `Routing` HTTP header. Incy is different: 3X-UI inserts `subIncyRoutingRules` verbatim
  as a line straight into the subscription body (before the overall base64), and Incy
  only recognizes it if it's already the deeplink `incy://routing/onadd/<base64 JSON>`,
  not raw JSON. So `jvl_build_incy_routing_deeplink()` (lib/backend.sh) wraps the same
  JSON in that deeplink separately for `subIncyRoutingRules`; `subRoutingRules` for Happ
  stays raw JSON — handing Incy the same raw value as Happ means it silently fails to
  recognize it.
- Reinstalling on top of an existing Jvl installation (detected via `credentials.json`)
  warns about new keys/credentials and runs `jvl_reinstall_cleanup` before the regular
  wizard.
- Color output is disabled under `NO_COLOR` or when stdout isn't a terminal; status is
  always duplicated by a glyph (✓ ✗ ! ℹ), not color alone.
- The purpose/liability disclaimer (lib/i18n.sh) is shown before EVERY install, with no
  memory of prior acceptance — interactively (`jvl_show_disclaimer`, called from
  `jvl_install_wizard`, not `main_menu`: tied specifically to attempting an install, not
  to opening the menu/tests/language) or via the explicit `--accept-disclaimer` flag in
  `jvl install`, required on every run with `--yes`. Declining
  (`jvl_show_disclaimer` returns 1) only cancels the current install attempt — the caller
  must explicitly check the status (`|| return 1`), otherwise `set -e` would kill the
  whole process. The CLI check sits after the dry-run return in `jvl_install_cli` —
  previewing the plan (`jvl install` without `--yes`) doesn't require acceptance, an
  actual install (`--yes`) requires it every time, fresh.

## Diagnostic scripts

The chosen network test is downloaded to a temporary file, checked for non-empty content
and valid bash syntax (`bash -n`), then run immediately with its arguments passed as an
array (no metacharacter interpretation). The menu doesn't print technical URLs, checksums,
or extra confirmations.
