# The step after Phase R: applications first, or the platform first

Status: **approved on 2026-12-10.** The owner chose the recommended default of every decision below. The decisions are recorded in ADR 0008, and `docs/ARCHITECTURE.md` changes in the same pull request (step C.0).
- **N2:** the owner confirmed that both slots are full.
- **N5:** the owner offered Node 2's 2 TB SSD, then decided it stays in the workstation until bulk storage is needed (backlog B65; see N5 below).

Proposed on 2026-12-10.

Why now: on 2026-10-09 the owner said they prefer applications first and the platform as they learn, and asked that no plan change until the next step is planned (`phase-r-household-plan.md`, "Hosted services"). The household plan says the planning of the step after Phase R does not wait for Phase R's gate. Since 2026-11-14 the staging VM holds 4 GiB of Node 1, which the approved budget had given to the cluster's worker (backlog B60). The approved shape no longer fits as it stands, so the choice is needed before any building.

## The memory Node 1 has left

VMs are counted at their size, not at what they touch today: with ballooning off a VM can fill its whole size. The two containers are counted twice, because the plans disagree: by the measured working set that section 4 uses, and by their limits (768 MiB each, the limit `remote1` needed after 256 MiB was killed by its first package install; `home1` runs the same role).

| Line | GiB, by working sets | GiB, by limits | Source |
|---|---|---|---|
| Memory Linux sees | 15.55 | 15.55 | measured, 15919 MiB |
| pve1 without guests | -1.85 | -1.85 | measured 1.62 on 2026-12-10, 1.85 on 2026-10-07; the higher is kept |
| `stg1`, 4.0 and its QEMU overhead | -4.20 | -4.20 | ADR 0007; its process held 1.6 GiB on 2026-12-10 and can grow to its size |
| `remote1` (it runs only while the laptop is away) | -0.29 | -0.75 | section 4's budget (measured 253 MiB) / its limit |
| `home1` of the household plan | -0.25 | -0.75 | the plan's ceiling / the limit of the same role |
| The standing headroom gate | -1.50 | -1.50 | section 16 |
| **Left for new guests, their QEMU overhead included** | **7.46** | **6.50** | |

More memory is not possible. Both of the board's two slots hold 8 GB, and Gigabyte's specification for the GA-H61M-S1 gives "2 x 1.5V DDR3 DIMM sockets supporting up to 16 GB of system memory" for revisions 2.0 and 2.2, read on 2026-12-10 (the board's own revision is not recorded). The firmware's own table claims 32 GB, which the board's maker does not list. Disk: the thin pool has 190.7 GiB, 3 % used; the SSD has room for systems and databases, not for a photo library or media. Measured on 2026-12-10: the board has USB 2.0 controllers only, and its SATA controller reports six ports with one in use (the SSD, at 3 Gbit/s); how many of them have a connector on the board is to check.

## Three shapes

| | A. The approved platform | B. A small cluster now | C. An applications VM now |
|---|---|---|---|
| What | Two Talos VMs (control plane and worker) and the full platform of section 5, applications in Phase 14 | One Talos VM: control plane and workloads together, with a lean platform (Cilium, Argo CD, cert-manager, Traefik, storage, the PostgreSQL operator). Monitoring, OpenBao, identity and logs come later, as memory shows it allows | One Debian VM in the servers network, Docker Compose, configured by Ansible like `stg1`, image versions pinned and moved by Renovate pull requests |
| Needs | 12.4 GiB (12.0 and 0.4 overhead in the plan; 11.4 with the control plane trimmed to 2.5 and the worker at 8.5) | 6.7 GiB (a 6.5 GiB VM) | 4.2 GiB (a 4 GiB VM) to start; 6.2 with Immich |
| Fits beside `stg1` (by working sets / by limits) | **No.** Short by about 4 GiB either way. Fits only if `stg1` leaves Node 1: 0.26 GiB to spare by working sets, 0.70 short by limits | Only just: 0.76 GiB left by working sets, **0.20 short by limits** | Yes: 3.26 / 2.30 GiB left |
| Memory for applications | about 1.9 GiB once the whole platform runs (8.5 GiB worker, platform 5.24 GiB, 10 % burst reserve) | about 2.7 GiB with the lean platform; about 1.5 once monitoring is added; less with OpenBao and identity | about 2.6 GiB inside the VM after the first three applications; the VM grows into the 3.26 GiB left |
| First application usable | after Phases 5 to 13: months | after the cluster, Argo CD, ingress and TLS: weeks | after the VM, the proxy and TLS: days |
| What you learn | the whole platform, in the designed order | Kubernetes, GitOps with Argo CD, Talos, Cilium: the core of the platform | Linux, Ansible, Compose, TLS, backups, reverse proxies. Not Kubernetes |
| What it costs | nothing you can use for a long time | every Talos or Kubernetes upgrade is a full outage; a busy application can starve the cluster's API, the reason section 4 rejected one node. Everything later added has to fit in 0.76 GiB of host or come out of the applications' share | a second way of deploying beside the later cluster. Ansible pushes; nothing pulls from Git as Argo CD would. Moving an application into Kubernetes later is a migration |
| Deviation from the approved design | none, but needs B60 settled by moving `stg1` | section 4's topology decision reversed; phase order changed | applications before the platform; CLAUDE.md section 8 (Talos for Kubernetes) unaffected because no Kubernetes runs |

Figures for B: node OS 560 MiB and control-plane components 1050 MiB from section 4; the lean platform 1620 MiB from section 5's table (Cilium 380, CoreDNS 60, metrics-server and approver 60, Argo CD 740, CSI 90, cert-manager 110, Traefik 100, PostgreSQL operator 80); kube-prometheus-stack and exporters 1205 MiB. Figures for C are estimates where no project publishes one, marked below.

## What the applications you named need

From each project's own documentation where it states a figure; "measured" is a community measurement; "est." has no source. Research of 2026-12-10.

| Application | Memory | Disk | Note |
|---|---|---|---|
| Home Assistant, in a container | no figure published; about 0.5 GiB est. (about 1.1 GB measured inside the appliance) | small | No add-ons in a container. Configured and updated from Git |
| Home Assistant, the appliance (HA OS) as a VM | 2 GB minimum (doc) | small | Add-ons; updates itself outside Git |
| Vaultwarden (password manager) | 12 to 58 MB measured | tiny (SQLite) | Never public; behind the household path only |
| Syncthing (Obsidian sync) | no figure published; about 0.1 GiB est. | the vault's size | Or the LiveSync plugin with CouchDB, about 256 MB in its own example |
| Immich (photos and video) | 6 GB minimum, 8 recommended; 4 GB with machine learning off (doc) | library plus 10 to 20 % | Needs bulk storage. Its machine learning needs x86-64-v2, which this CPU has; the VM's CPU type must be `host` |
| Ente (photos, the alternative) | 1 GB minimum (doc) | originals in S3-compatible storage | Machine learning runs on the phones |
| Jellyfin or Plex (media) | Jellyfin 8 GB recommended, 4 may do (doc); Plex about 0.5 measured | the library | No hardware transcoding worth relying on: direct play only |
| A shared drive | Nextcloud about 1 GB measured; Seafile 2 GB minimum (doc); Syncthing or a share much less | the files | Needs bulk storage |
| Reverse proxy (Caddy or Traefik) | tens of MB est. | - | One address and one certificate for every application |
| Identity | Authentik 715 MiB measured (server, worker, PostgreSQL; Redis is gone since 2025.10); Pocket ID or Authelia far less | - | Worth it from about three applications with logins |

What this means: Home Assistant, the password manager and Obsidian sync fit easily in any shape. Photos, media and the drive wait for storage in every shape, because the SSD cannot hold them.

## Recommendation: C now, Kubernetes as a learning track beside it

1. **C, an applications VM.** It gives you Home Assistant, the password manager and Obsidian sync soon, built the way `stg1` was built (OpenTofu module, pve1's firewall on the device, an Ansible role, pinned versions, nightly backup, a fence test), so most of the work is already proven. Each application is one pull request: its Compose file pinned by digest, its backup, its restore test, its documentation.
2. **Kubernetes as a learning track.** Not on Node 1 while `stg1` holds 4 GiB: B and C together need 10.9 GiB of the 6.50 to 7.46. Two ways: a throwaway Talos cluster on the workstation's Hyper-V when you want to learn, which risks nothing at home; or, once `stg1` moves off Node 1, B or A on Node 1, with the applications moving in one at a time.
3. **The household plan stays as approved** and becomes the way to reach the applications from away: its listener rule E20 points at the applications VM's proxy. Its lockdown step (H.4) is worth doing early, because it protects everything after it.

Why not B: it buys Kubernetes on Node 1 at the price section 4 already refused (one node, upgrades as outages, the API starved by applications), and it leaves no room for anything beside it. Why not A: it does not fit while `stg1` is there, and its first application is months away, against your stated preference.

## Steps, if C is chosen

| # | Step | Needs the owner | Changes a device |
|---|---|---|---|
| C.0 | This document approved with the decisions below; ADR 0008; the changes to sections 4, 15, 16, 18 and 19 of the architecture and the VLAN table of section 6 in the same pull request. The rules E25 to E28 and the exception X38 are reserved there and written with the steps that build them, as ADR 0007 did | decisions (given 2026-12-10) | - |
| C.1 | `apps1` (guest 5030, VLAN 50, 10.0.50.30, 2 vCPU, 4 GiB, 40 GiB; id and address follow section 4's rule of VLAN then host, clear of the cluster's planned addresses) through the OpenTofu module of `stg1`, extended to the servers network; pve1's firewall on its device; the token's right for VLAN 50 exists already | go, at home | pve1 |
| C.2 | Router: the servers zone's rules for `apps1` (outbound web for image pulls and updates; inbound from the trusted network on 443 only; from the workstation on 22). Then a fence test like `just test-staging` | go, at home | router |
| C.3 | Ansible role: the parts of `staging_vm` that are not about developers (apt pins, Docker, unattended security updates, SSH), the reverse proxy with certificates from Let's Encrypt by DNS challenge on the lab's zone, the nightly backup with pve1's | a Cloudflare token limited to that zone's DNS, stored with `just secret-set` | `apps1` |
| C.4 | Home Assistant in a container; the rule from `apps1` to the IoT network for the ESP32 (backlog B5) | which devices it controls | router, `apps1` |
| C.5 | Vaultwarden; its restore test before any real password goes in | - | `apps1` |
| C.6 | Syncthing for the Obsidian vault | - | `apps1` |
| C.7 | One application at a time, each with the same definition of done, as storage allows | each choice | `apps1` |

## Decisions for the owner

| # | Decision | Recommended | Alternatives |
|---|---|---|---|
| N1 | The shape | C now, with Kubernetes on the workstation as a learning track | B, or A once `stg1` moves |
| N2 | `stg1` on Node 1 (B60), and more memory | Stays at 4 GiB while the company needs it; revisit when its production moves or the team grows. **Chosen.** No memory upgrade: the board's 16 GB maximum is installed | Shrink it to 3 GiB (frees 1 GiB); move it to a cloud VM |
| N3 | Home Assistant's form | A container: in Git, updated by pull request | The appliance as a VM, 2 GiB fixed, with add-ons, updating itself outside Git |
| N4 | The first applications, in order | Home Assistant, Vaultwarden, Syncthing | Your order |
| N5 | Storage for photos, media and the drive | Tell me which storage devices you have. Node 1's board has free SATA ports (to count on the board) and only USB 2.0, so an internal disk is the way; USB 2.0 is too slow for a library | Wait; or keep photos on Ente with the originals in a cloud bucket. **Open, backlog B65:** the owner offered Node 2's 2 TB SSD as a NAS. That disk holds the backup server's datastore and 339 GB on a second volume, and decision 38 keeps it in Node 2 as the second backup copy. The owner's answer: the disk stays in the workstation until bulk storage or more space is needed |
| N6 | Identity | None yet: each application's own login with a second factor. Pocket ID when three applications have logins | Authentik now (about 0.7 GiB) |
| N7 | Order against the household plan | The lost-laptop drill (B30), then C.0 to C.5, then the household path H.1 to H.5 with E20 to `apps1`, with H.4 (lockdown) as soon as you want it. **Amended by the owner on 2026-12-10:** C.1 to C.3 first, the drill after | The household path first |

## Not decided here

The exact addresses, ports and versions: the plan of the chosen shape fixes them after reading each project's documentation for the pinned version. The guest id 5030 and the address 10.0.50.30 were checked against section 4's id rule and section 6's address plan on 2026-12-10.
