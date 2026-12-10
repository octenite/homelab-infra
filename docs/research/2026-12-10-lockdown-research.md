# Research: the lockdown switch and the unknown-device alert (household plan, step H.4)

Date: 2026-12-10. Read only: no device was contacted. Sources are the OpenWrt and firewall4 source, the Telegram Bot API, Cloudflare's and ntfy's documentation, and this repository. Inferences are marked; everything under "To verify on the router" is to be seen on the M30 before H.4 is built. This record prepares H.4; it decides nothing. The mechanism is chosen in H.4 (`docs/phases/phase-r-household-plan.md`, "Lockdown", decision H8).

## Facts that change the brief

- **Memory and flash are no constraint.** The M30 shows 485 MB of memory, about 360 MB free, and a 25.6 MB flash overlay (`docs/INITIAL-ASSESSMENT.md`, hardware table). It runs OpenWrt 25.12, whose package manager is apk.
- **The lab owns a Telegram bot already**, made with BotFather in Phase 3. Its token is on pve1, in the private repository and on pbs1's unencrypted disk (X23). healthchecks.io's Telegram integration uses healthchecks' own bot and gives the lab no token.

## 1. Mechanism A: the router asks Telegram for commands

- **Nothing to install.** `uclient-fetch`, its TLS library and `ca-bundle` are in the default package set; `jsonfilter` comes with base-files. No curl, no jq.
- **The loop.** A procd service calls `getUpdates?timeout=50&offset=N&allowed_updates=["message"]`: one outbound HTTPS request that Telegram holds open up to 50 s. It works behind the provider's NAT, a command arrives in one or two seconds, about 1,700 small requests a day.
- **Offsets.** An update counts as read once getUpdates is called with a higher offset, and Telegram keeps updates for at most 24 hours. Order: apply the level, `uci commit`, then confirm with id + 1. A replayed command can only close again; the one hazard is a lock arriving again right after a reopen, so **the reopen drains the queue**.
- **What is accepted.** Only when all hold: `chat.type == "private"`, `chat.id == from.id == <the owner's id>`, no `sender_chat`, no `forward_origin`, and the text is exactly `/lock 2` or `/lock 3`. The level only rises; there is no unlock command. The bot answers with the new level and the firewall's counters, so the owner sees it took effect.
- **Can `from.id` be forged?** Inferred no: Telegram's servers set it from the sender's authenticated session and deliver it over TLS. The API page does not say so in those words. Anyone can write to the bot; it ignores them.
- **Telegram unreachable.** The level stays as it is; retry with backoff from 30 s to 5 min. A healthchecks.io check is pinged only after a successful call, so a dead receiver raises an alert.
- **Weaknesses.**
  - Whoever holds the owner's Telegram session can close (a denial of service, never an opening). Telegram's two-step password against a SIM swap.
  - Whoever holds the bot's token cannot pose as the owner but can swallow commands (confirm the offsets first, or set a webhook so getUpdates fails) and can send false answers.
  - Level 3 assumes pve1 may be compromised, and pve1 holds the existing token. So **a second bot whose token exists only on the router and in SOPS.**
  - The token is visible in `ps` to root and is in the router's backups. Listed in `/etc/sysupgrade.conf` so an upgrade keeps it. Router backups are secrets already: they hold the Wi-Fi keys.

## 2. Mechanism B: a signed TXT record in the owner's DNS zone

- Anyone with the Cloudflare account or any token that may edit the zone's DNS can set it, a future DNS-01 token on pve1 included. **A signature is required.**
- Propagation: 60 s at the lowest TTL, 300 s for "Auto". The router asks Cloudflare's authoritative server directly. Whether busybox `nslookup -type=TXT` suffices: to verify.
- Verification with `usign -V -m <message> -x <signature> -p <public key>`. usign is installed only as a conditional dependency: to verify on the router.
- A phone cannot sign comfortably, so `level=2;epoch=E` and `level=3;epoch=E` are signed at home in advance, kept in the password manager and pasted into Cloudflare's app. Because the record stays and DNS is public, the router accepts only an epoch at or above the value in Git, and every reopen raises that value. Anyone can read the state.

## 3. Others, briefly

- **ntfy.sh**, polled with `/<topic>/json?poll=1&since=<id>`. "The topic is essentially a password", so it needs the signature and epoch of B, and adds a third party; its cache time is to verify.
- **A signed file in a GitHub repository**, fetched from raw.githubusercontent.com (cached about five minutes, to verify). Setting it needs a GitHub login on the phone, against the condition of H4.

Neither is better than A. Both need the pre-signed messages of B, and the owner uses Telegram every day.

## 4. The levels in fw4

- **nftables include files.** Git's `firewall.j2` gains `config include 'lockdown_l2'` and `'lockdown_l3'` with `type nftables`, `position chain-prepend`, `chain forward` (and `input` for level 3), and `enabled '0'`. fw4 knows `enabled`, `position` and `chain` on includes. A `chain-prepend` include sits **before** `ct state established accept`, so connections already open are cut as well; ordinary `config rule` sections sit after it and would need a flush of the connection table.
- **Closing:** `uci set firewall.lockdown_lN.enabled=1; uci commit firewall; /etc/init.d/firewall reload`. The reload is atomic. The level survives a restart because it lives in `/etc/config`.
- **Level 2:** drop forwarding from the IoT and guest networks to destinations outside the private ranges, and from the trusted network to the IoT network.
- **Level 3:** drop by pve1's address 10.0.10.10 and by the devices of VLANs 30, 31, 40 and 50, on the source side (the wan zone holds two networks). Not by the management zone, which the access points share. Also on input from those sources, or the router's name service stays a way out.
- **What level 3 cannot do:** the direct link between Node 1 and Node 2, and traffic between guests on pve1, never cross the router. pve1's own alerts and pings go silent at level 3.
- **Invariant:** no level touches E1 (the workstation's SSH to the router), or nothing can reopen it.
- **Reopening at home:** `just openwrt-apply` sees `enabled '1'` against Git's `'0'` and puts it back; `just openwrt-check` reporting a difference doubles as the sign that a level is on. Needed in the role, which today manages eight UCI files: deploying and comparing `/etc/lockdown/*.nft`, the receiver and its token; draining the queue on reopen; a check that the include files exist, because **fw4 skips an include whose file is missing, which fails open**.
- **Edge case:** a lock that arrives inside an unconfirmed apply's revert window (300 s) is undone by the revert.

## 5. The alert for an unknown device

- A script in `/etc/hotplug.d/dhcp/` makes dnsmasq's init script add `--dhcp-script`; dnsmasq is restarted once. The event carries ACTION, MACADDR, IPADDR and HOSTNAME, not the interface: the network is read from the address.
- Only `add` counts (a restart of dnsmasq replays leases as `update`). The address is compared with a list of known hardware addresses rendered from the private inventory; one alert per address per 24 hours (a file in `/tmp`); sent in the background so dnsmasq never waits.
- Noise: the guest network gives no alert, or a daily summary; the trusted and IoT networks alert at once. A locally administered (randomised) address is marked as such in the message. Phones keep one randomised address per network by default, which is registered like any other; family phones are set to a persistent address, not a rotating one.
- Blind spot: a device with a static address never asks DHCP. ARP events would see it and are noisy: deferred.

## Recommendation for H.4

**A**, with a bot of the router's own, only `/lock 2` and `/lock 3`, the levels as include files switched by UCI, an answer for each lock, and a dead-man check on the receiver. Reopen with `just openwrt-apply` and a drained queue. **B** is written down as the fallback if Telegram becomes unusable, not built beside A: two receivers are two ways in. Level 1, removing both containers in the Tailscale console, needs none of this and works today.

Risks: a leaked token can swallow commands silently (the answer and the dead-man check show it); a stolen Telegram session can close; a missing include file fails open; level 3 does not reach traffic that never passes the router.

## To verify on the router

1. `apk info` lists uclient-fetch, ca-bundle and jsonfilter; `command -v usign` (for B only).
2. TLS to api.telegram.org, and a 50 s request survives the provider's NAT.
3. `fw4 print` places the include before the connection-state rule.
4. Flow offloading is off (`firewall.j2` sets none).
5. The exact device names of the VLANs.
6. A level cuts an open IoT connection and leaves the trusted network's internet and E1 up.
7. The level survives a restart.
8. `just openwrt-apply` reopens, and the drained queue does not close again.
9. A message from another account is ignored.
10. With api.telegram.org blocked, the level stays and the dead-man alert fires.
11. A test device raises exactly one alert.
12. Telegram's behaviour when two clients call getUpdates at once (an HTTP 409 is reported).

## Sources

OpenWrt 25.12: `include/target.mk`, `package/base-files/Makefile`, `package/network/services/dnsmasq/files/dnsmasq.init` and `dhcp-script.sh`. firewall4: `root/usr/share/ucode/fw4.uc`, `root/usr/share/firewall4/templates/ruleset.uc`. Telegram Bot API, `getUpdates`. Cloudflare, DNS record TTL. ntfy, publish and subscribe API.
