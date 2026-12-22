# Component: applications machine `apps1`

## Purpose

The household's applications in one Debian VM with Docker Compose: first Home Assistant, Vaultwarden and Syncthing, then one application at a time. Decided in ADR 0008 (`../adr/0008-applications-vm-first.md`): the cluster does not fit on Node 1 beside the staging VM, and the owner wants the applications first. Plan and steps: `../phases/next-step-proposal.md`, steps C.1 to C.7.

## Architecture

```text
household (VLAN 20) ── HTTPS 443 (E26) ──┐
workstation ── SSH 22 (E27) ─────────────┤
                                         ▼
              apps1  10.0.50.30  VLAN 50, zone servers, guest 5030 on pve1
              fences: router zone servers (E5 out, E26 and E27 in)
                      + pve1's own filter for the device (5030.fw)
```

| Item | Value |
|---|---|
| Guest | VM 5030 `apps1`, pool `apps`, protected against deletion, starts at boot |
| Size | 2 vCPU (`x86-64-v2-AES`), 4096 MiB fixed, 40 GB thin on `local-lvm` |
| OS | Debian 13 genericcloud image, the same pin as `stg1` (`roots/apps/image.auto.tfvars.json` and `pve_vm_images`, compared by `scripts/tofu/lint.sh`) |
| Network | 10.0.50.30/24, gateway, resolver and clock 10.0.50.1; IPv4 only. Guest id and address follow section 4's rule (VLAN, then host) and stay clear of the cluster's planned addresses |
| Out (E5) | the internet on tcp 443; the public resolvers 1.1.1.1 and 9.9.9.9 on port 53 |
| In | tcp 443 from the trusted network (E26); SSH from the workstation's two addresses (E27); nothing else |

The pool `apps` and the token's right on it come from the hypervisor play (`pve_pools`, `pve_acls_fixed`). The module allows exactly two pool and VLAN pairs (`staging/40`, `apps/50`) and refuses an address, gateway or resolver outside the VLAN's own network (`roots/apps/tests/placement.tftest.hcl`).

### Memory

4 GiB is fixed and comes out of pve1's 16 GB whether used or not. With `stg1` (4 GiB) beside it, 3.26 GiB remain above the 1.5 GiB gate when the containers are counted at their working sets, or 2.30 at their limits (ADR 0008). The host's memory is read after the first start and before every new application.

## Dependencies

- pve1; VLAN 50 on the router and the bridge (both exist since Phase 2 and Phase 3).
- The backup server pbs1, nightly window.

## Deployment

From nothing, at home, with an operator session:

1. `just pve-apply --check --diff`. Only these may differ: the pool, the token's right on it, `5030.fw` and the backup list (`5030` in the nightly backup's guests). A dry run skips the pool and access tasks, so only the file differences show. Then `just pve-apply` and `just test-token`.
2. `just tofu apps init`, `just tofu apps plan -out=/dev/shm/apps1.tfplan` (one to add), `just tofu apps apply /dev/shm/apps1.tfplan`: the VM, created stopped. Commit the state copy in the private repository.
3. `just pve-apply --check --diff` must show nothing for `5030.fw` (Proxmox reads a guest's firewall file only once the guest exists).
4. `just openwrt-apply router-m30`: E26, E27 and the zone's local answer (step C.2). Then `ssh ops@10.0.10.10 sudo qm start 5030`, and read pve1's memory (`free -m`) against the 1.5 GiB gate.
5. `ssh -o StrictHostKeyChecking=accept-new -o HostKeyAlias=apps1 ops@10.0.50.30 true` (remembers the host key), then `just test-apps` and `just test-staging`.

6. `just apps-apply`, then again: the second run must show `changed=0`. Not a dry run first: on a blank VM a dry run stops at the Docker packages, because it never writes their repository. Dry runs (`--check --diff`) are useful from then on. Without the Cloudflare token the proxy is installed and stays down, and the play says so.
7. The VM is in the nightly backup through `pve_backup_guests`. That list arrives with step 1's `just pve-apply`, and a guest named there that does not exist fails the night. So steps 1 and 2 are done in one session, before 02:30.

### The owner's steps

**The Cloudflare token for the certificates.** In the Cloudflare dashboard of the owner's account, go to My Profile → API Tokens → Create Token → "Edit zone DNS" template:
- permissions: Zone / DNS / Edit and Zone / Zone / Read;
- zone resources: Include, Specific zone, the lab's zone, and no other;
- client IP filtering optional; set an expiry if you want to rotate it.

Copy the token, then store it at a hidden prompt:
`just secret-set private/ansible/inventory/host_vars/apps1/secrets.sops.yaml apps_vm_cloudflare_dns_token`.
Then run `just apps-apply`. The play waits until `https://apps1.<zone>/ping` answers with a certificate that verifies, which can take a few minutes the first time.

## Software

| Item | Value |
|---|---|
| Docker | Docker CE and the Compose plugin at the same exact versions as `stg1` (`group_vars/apps.yaml`); log caps; live-restore; weekly prune of unused images |
| Proxy | Traefik v3.8.1 pinned by digest (`apps_vm_traefik_image`, Renovate proposes the next). The Compose project is `/opt/apps/proxy`. It runs as uid 65532 with a read-only root, no capabilities and no-new-privileges, within 128 MB. It listens on 8443 inside, published as 10.0.50.30:443. No Docker socket: routes come only from files in `/opt/apps/proxy/dynamic/` |
| Certificates | One Let's Encrypt certificate for `<zone>` and `*.<zone>`, through Cloudflare DNS records (lego's `cloudflare` provider). The DNS check asks the router only, 30 seconds after the record is written. The router asks upstream over HTTPS; plain DNS to a public resolver is answered by the internet provider's own cache instead (backlog B68), and the zone's own nameservers are not reachable (E5). The token is a Compose file secret (`CF_DNS_API_TOKEN_FILE`), readable by the proxy's user only |
| Host | qemu-guest-agent; unattended Debian security upgrades with a reboot at 04:45 when the kernel needs one (`stg1` reboots at 04:30); 1 GiB swap file; time from the router; IPv6 off; journal capped at 500 MB |
| SSH | keys only, no root, the operator account only |

An application is one pull request:
- its Compose project under `/opt/apps/<name>`, with images pinned by digest;
- joined to the Docker network `proxy`, publishing no port of its own;
- its route file in `dynamic/`;
- its backup, its restore test and its section in this page.

Nothing is changed on the VM by hand (exception X38).

## Fences

What stands between the applications and the rest of the home is outside the VM: the router's zone `servers` and pve1's filter on the VM's device. That filter locks the source address and MAC, drops both ways, and repeats the router's ports.

`just test-apps` covers four parts:
- what pve1 stores for guest 5030;
- the filter as pve1 reads it;
- probes from inside the VM: the internet open on tcp 443 only, lookups at the router and at the two public resolvers only, and every address at home closed, including the staging VM and the ESP32;
- probes from the workstation: SSH open, 443 reachable, and every other port closed.

Before the proxy runs, port 443 answers with a refusal. The router answers a port it does not admit with a refusal too, so until something listens the row only requires "reachable". Once the VM reports a listener on 443, the row requires "open" from the workstation, which proves E26 through the router and pve1.

`just test-staging` probes the VM's ports 22 and 443 from the staging VM; both must be closed.

## Name

At home the router answers every name under the lab's zone with 10.0.50.30 (`dhcp.j2`, `lab_zone` in the private inventory), except the zone itself and `www`. Those two are the owner's public portfolio staging site and resolve to Cloudflare. Clients that bypass the router's resolver get no answer: Android's Private DNS, a browser's own DoH, and the workstation's dnscrypt-proxy. Turn Private DNS off on phones at home, or add the names to those clients.

## Security considerations

- The VM is the household's: it will hold passwords (Vaultwarden) and controls devices (Home Assistant). It is reached from the trusted network on 443 only, and from the workstation on 22. It reaches nothing at home until Home Assistant's rule (E28).
- The Cloudflare token can edit every record in the lab's zone (X24). It lives in the private repository, encrypted, and on the VM in one file readable by the proxy's user only. Rotation: roll the token in the dashboard, `just secret-set`, then `just apps-apply`; the handler restarts the proxy.
- The proxy does not see the Docker socket, so a flaw in it cannot start containers.
- Applications on the VM are deployed by Ansible push, not reconciled by Argo CD (X38).

## Backup

Nightly, in the same run as pve1's own configuration and `stg1` (`pbs-host-backup`, 02:30, retried until 03:15): `vzdump 5030 --mode snapshot` to `pbs-node2`, encrypted with the storage's key, the filesystems frozen by the guest agent. The success ping fires only when all are backed up. Each application adds the backup its kind needs (for example an export of the password vault) in its own pull request.

## Restore

Whole VM, from the hypervisor (the VM must be stopped; protection prevents an overwrite of a running one):

```sh
ssh ops@10.0.10.10
sudo qm stop 5030
sudo pvesm list pbs-node2 --vmid 5030          # pick the snapshot
sudo qm set 5030 --protection 0
sudo qmrestore pbs-node2:backup/vm/5030/<time> 5030 --force 1
sudo qm set 5030 --protection 1
just pve-apply                                  # from WSL: the firewall file back
just test-apps
```

Never restored yet: the first restore test is backlog B66, owed before any real password goes into Vaultwarden.

## Troubleshooting

| Symptom | Look at |
|---|---|
| Names under the zone do not resolve at home | `nslookup apps1.<zone> 192.168.1.53`; the client's own DoH or Private DNS (see "Name") |
| Certificate not issued | `docker compose --project-directory /opt/apps/proxy logs traefik`; the token's permissions and zone; the router must see the `_acme-challenge` record. An answer "no such record" is remembered for up to 30 minutes (the zone's negative TTL), so after a failed attempt, or a lookup by hand, wait that long before the next one |
| The browser gets a refusal on 443 | the proxy is down: `docker compose --project-directory /opt/apps/proxy ps`; without a token it stays down on purpose |
| Out of memory | `free -m`, `docker stats`; swap is 1 GiB; pve1's own gate (`free -m` on pve1) |

## Removal

The wrapper refuses `destroy` on this root on purpose, and the module carries `prevent_destroy`. With the owner's explicit yes, after exporting each application's data: `ssh ops@10.0.10.10 'sudo qm set 5030 --protection 0 && sudo qm destroy 5030 --purge'`, then `just tofu apps state rm module.apps1.proxmox_virtual_environment_vm.this`, and remove the root, the pool, the grant and the firewall file in a pull request.
