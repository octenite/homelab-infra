# ADR-0008: The first applications run in one VM with Docker Compose; Kubernetes waits for memory

- Status: Accepted. The owner approved the proposal with its recommended defaults on 2026-12-10
- Date: 2026-12-10
- Deciders: repository owner
- Supersedes: none. It defers the two Talos VMs of `../ARCHITECTURE.md` section 4 and Phases 5 to 14 of section 16; it does not cancel them. The full reasoning, figures and steps are in `../phases/next-step-proposal.md`

## Context

On 2026-10-09 the owner said they want applications first and the platform as they learn. Since 2026-11-14 the staging VM `stg1` holds 4 GiB of Node 1 (ADR 0007), memory that section 4 had given to the cluster's worker (backlog B60).

Measured on 2026-12-10, Node 1 has 6.50 to 7.46 GiB left for new guests after the host, `stg1`, the two remote-access containers and the 1.5 GiB headroom gate. The lower figure counts the containers at their limits, the higher at their working sets. More memory is not possible: the board has two slots, both hold 8 GB, and Gigabyte's specification for the GA-H61M-S1 gives 16 GB as the maximum (revisions 2.0 and 2.2 read; the board's own revision is not recorded). The firmware's own table claims 32 GB, which the board's maker does not list.

| Shape | Needs | Fits beside `stg1` |
|---|---|---|
| A. The approved cluster: two Talos VMs and the full platform | 12.4 GiB | no, about 4 GiB short |
| B. One Talos VM with a lean platform | 6.7 GiB | 0.76 GiB left by working sets, 0.20 short by limits |
| C. One applications VM with Docker Compose | 4.2 GiB | yes, 3.26 / 2.30 GiB left |

The first applications the owner named are small: Home Assistant (about 0.5 GiB in a container), Vaultwarden (tens of MB), Syncthing (about 0.1 GiB). Photos, media and a shared drive need bulk storage, which Node 1 does not have.

## Decision

The owner chose the recommended default of every decision in the proposal:

1. **N1, shape C.** One Debian VM, `apps1`: guest 5030, VLAN 50 (zone `servers`), 10.0.50.30, 2 vCPU, 4 GiB, 40 GiB. It is built the way `stg1` was: the OpenTofu module, pve1's firewall on its device, an Ansible role, a nightly backup, a fence test from inside. The guest id and the address follow the rule of section 4, VLAN then host, and stay clear of the cluster's planned addresses (.10, .11, .21, .22, .200 to .219).
2. **Kubernetes is learned on the workstation.** A throwaway Talos cluster in Hyper-V, when the owner wants it. It holds nothing the household uses. It comes to Node 1 when `stg1` leaves Node 1 or a smaller cluster is planned, through a plan of its own and the owner's approval.
3. **N2, memory.** `stg1` stays at 4 GiB while the company needs it. No memory upgrade is counted: the board's maximum is installed.
4. **N3, Home Assistant runs as a container,** in Git and updated by pull request, without add-ons. The appliance (HA OS) as its own VM is not taken.
5. **N4, order:** Home Assistant, then Vaultwarden, then Syncthing for the Obsidian vault.
6. **N6, identity:** none yet. Each application has its own login with a second factor. Pocket ID comes when three applications have logins; Authentik stays the design for the cluster.
7. **N7, order against the household plan:** the lost-laptop drill (B30), then steps C.0 to C.5, then the household path H.1 to H.5 with its listener rule pointing at `apps1`'s proxy. The lockdown switch (H.4) can come earlier whenever the owner wants it. **Amended by the owner later on 2026-12-10:** steps C.1 to C.3 are built now, before the drill. They need neither the remote path nor the household path, and the drill still gates any trip that relies on the tunnel.
8. **How applications are deployed.** Each application is one pull request: its Compose file with images pinned by digest, its backup, its restore test, its documentation. Ansible pushes it to the VM. Renovate opens pull requests for new image digests. Git stays the only source; no change is made on the VM by hand.

N5, storage for photos, media and the drive, is **not** decided here. The owner offered Node 2's 2 TB SSD on 2026-12-10; that disk holds the backup server's datastore and 339 GB on a second volume whose contents were not read, and decision 38 keeps it in Node 2 as the second backup copy. Backlog B65 holds the question. The owner's answer on 2026-12-10: the disk stays in the workstation until bulk storage or more space is needed, so decision 38 stands. B65 is taken up when an application first needs that space; it does not hold up C.1 to C.6.

## Alternatives considered

| Alternative | Why not |
|---|---|
| A, the approved cluster | It does not fit beside `stg1`, and its first application is months away against the owner's stated preference |
| B, one Talos VM now | It reverses section 4's topology decision: every upgrade is a full outage, and a busy application can starve the cluster's API. It leaves no room on Node 1 for anything beside it, and it is 0.20 GiB short when the containers are counted at their limits |
| Applications on `stg1` | That VM is the company's, and the lab treats it as hostile (X36) |
| Home Assistant OS as a VM | 2 GiB fixed, and it updates itself outside Git |
| Authentik now | About 0.7 GiB for one or two logins |

## Consequences

- **Memory.** Node 1 then holds `stg1` and `apps1` at 4 GiB each. Above the 1.5 GiB gate, 3.26 GiB remain by working sets or 2.30 by limits. `apps1` may grow into that space; the gate is checked again before each new application.
- **A deviation from "Argo CD is the deployment authority"** (CLAUDE.md section 10). Ansible pushes; nothing pulls from Git and heals drift by itself. Drift shows only when the play runs again in check mode. This is recorded in `../ARCHITECTURE.md` section 18, decision 44 and exception X38. Moving an application into Kubernetes later is a migration, one application at a time.
- **Network.** `apps1` is the first guest in the `servers` zone. Its rules E25 to E28 are reserved in section 6 and written with the steps that build it. The household plan's listener rule (E20) will point at `apps1`'s proxy instead of the cluster's household listener; that change is made in the household plan's own pull request.
- **Backup.** `apps1` joins the nightly backup to `pbs1`, like `stg1`. Each application's data also gets the backup its kind needs (for example, an export of the password vault). No real password goes into Vaultwarden before its restore test passes.
- **TLS.** The reverse proxy on `apps1` gets certificates from Let's Encrypt by DNS challenge on the lab's zone. That needs a Cloudflare token limited to the zone's DNS, which the owner stores with `just secret-set` (step C.3). Exception X24 applies: such a token can edit every record in the zone.
- **Removal.** Destroy the VM with OpenTofu and revert the network's pull requests. Export each application's data first.
