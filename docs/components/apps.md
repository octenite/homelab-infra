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

1. `just pve-apply --check --diff`: only the pool, the token's right on it and `5030.fw` may differ. Then `just pve-apply` and `just test-token`.
2. `just tofu apps init`, `just tofu apps plan -out=/dev/shm/apps1.tfplan` (one to add), `just tofu apps apply /dev/shm/apps1.tfplan`: the VM, created stopped. Commit the state copy in the private repository.
3. `just pve-apply --check --diff` must show nothing for `5030.fw` (Proxmox reads a guest's firewall file only once the guest exists).
4. `just openwrt-apply router-m30`: E26, E27 and the zone's local answer (step C.2). Then `ssh ops@10.0.10.10 sudo qm start 5030`, and read pve1's memory (`free -m`) against the 1.5 GiB gate.
5. `ssh -o StrictHostKeyChecking=accept-new -o HostKeyAlias=apps1 ops@10.0.50.30 true` (remembers the host key), then `just test-apps` and `just test-staging`.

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

At home the router answers every name under the lab's zone with 10.0.50.30 (`dhcp.j2`, `lab_zone` in the private inventory). Clients that bypass the router's resolver get no answer: Android's Private DNS, a browser's own DoH, and the workstation's dnscrypt-proxy. Turn Private DNS off on phones at home, or add the names to those clients.

## Removal

The wrapper refuses `destroy` on this root on purpose, and the module carries `prevent_destroy`. With the owner's explicit yes, after exporting each application's data: `ssh ops@10.0.10.10 'sudo qm set 5030 --protection 0 && sudo qm destroy 5030 --purge'`, then `just tofu apps state rm module.apps1.proxmox_virtual_environment_vm.this`, and remove the root, the pool, the grant and the firewall file in a pull request.
