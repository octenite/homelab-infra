# Security

This file is the entry point. The full model, with its reasoning, is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) section 15.

Checked against the code on 2026-10-07. Phases 0 to 4 are closed; Phase 3 (hypervisor and backup server) closed on 2026-10-07. The cluster and everything on it are not built.

## Model in brief

| Control | Design | Built on 2026-10-07 |
|---|---|---|
| Default deny at four layers | router zones, the hypervisor firewall, the Talos host firewall, a cluster-wide Cilium policy; each enforced from the phase that introduces it | router zones (Phase 2) and the hypervisor firewall (Phase 3). The Talos and Cilium layers arrive in Phase 6 |
| No inbound path from the internet | the ISP uses carrier-grade NAT; management interfaces are never published | as designed |
| Identity | Authentik with MFA for everything that runs on the platform; the systems underneath it keep independent identities with a second factor | hypervisor: both password accounts require TOTP. Backup server: `root@pam` has a password only (open item 1). Router and access points: SSH key only; LuCI listens on the loopback address and is reached inside the SSH session, behind a password. Authentik arrives in Phase 11 |
| Secrets | SOPS and age for bootstrap material, OpenBao at runtime, External Secrets Operator for delivery; no plaintext secret in Git, CI or OpenTofu state; no ciphertext in this public repository | SOPS and age, in the private companion repository. OpenTofu state encryption is enforced in the code, and the state round trip against the bucket passed on 2026-10-07. OpenBao arrives in Phase 8 |
| Privileged credentials stay on the operator workstation | none enters the cluster or CI | as designed. The operator's keys are stored passphrase-encrypted and are open only during a session of at most 12 hours (`just session-start`, `just session-end`) |
| Backups | encrypted by their producer before they leave the host; producers hold credentials that cannot destroy history | the hypervisor's configuration backup is client-side encrypted, and its token holds `DatastoreBackup` only. No off-site copy exists yet |

## Rules for this repository

1. Never commit a secret, even encrypted. Encrypted files belong in the private companion repositories (`private/`; `iot/` for the firmware secrets).
2. Never commit an identifier: MAC address, e-mail address, network name, serial number.
3. Pin every version. No `latest` tags, and GitHub Actions are pinned by commit SHA.
4. Every exception to the model is recorded with an ID, a reason, and a mitigation or removal task.

What enforces them:

| Check | Where it runs | Covers |
|---|---|---|
| Gitleaks | pre-commit hook on staged changes; `just secrets` in CI on the full history and the working tree | rule 1 |
| Public-tree policy (`just policy`, `policy/public-tree.sh`) | pre-commit hook and `just lint` in CI | rule 1: secret-bearing file names, ciphertext and key material by content. Rule 2: MAC addresses in four spellings and e-mail addresses |
| Trivy, Checkov, Semgrep (`just scan`) | CI | misconfiguration, secrets and vulnerabilities at HIGH and CRITICAL |

The policy test is a net for accidents, not a proof. Network names and serial numbers have no pattern, and rule 3 has no automated check yet (backlog B7). Review remains the control for those.

## Fence test

The backup server VM runs on the operator workstation. The paths to it are fenced by Windows Firewall block rules, Hyper-V port ACLs and nftables in the guest (exceptions E10 and E14 in section 6 of the architecture, X25 and X26 in section 15).

```sh
just test-fences
```

The test opens connections and sends pings from the hypervisor, the router, WSL and the backup server. It changes nothing. It fails when a single probe disagrees with the expectation, and it prints whether the management window is open. The probes from the backup server run only while the window is open.

Status: a passing run is not recorded yet. The last recorded run, made before the current rules were applied on the workstation, had 12 probes disagree. See open item 3.

## Exceptions register

The register is the table in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) section 15, IDs X1 to X29 and X32 to X39; X30 and X31 belong to the household plan of Phase R and enter it when that is built. Firewall exceptions E1 to E17 are in section 6. Exceptions added or changed since Phase 3:

| ID | Exception | State |
|---|---|---|
| X2 | Install images embed a password hash | images are removed after use by the scripts and the host role; the disaster-recovery image on the workstation, and a stick written from it, are deleted by hand |
| X7 | Backup server on a laptop under Hyper-V, Generation 1, no Secure Boot, internet egress not restricted | accepted |
| X18 | Backup server not federated to the identity provider | its second factor is open (item 1) |
| X23 | No disk encryption on the workstation | accepted by the owner; hardening open (item 2) |
| X25 | Shared service process on the workstation makes allow rules ineffective for the forwarded ports; block rules compensate | passing fence test open (item 3) |
| X26 | Management window: a port forward to the backup server's SSH, opened by hand with `pbs-vm.ps1 -Manage` and closed by a plain run | accepted; `just test-fences` shows which state is live |
| X27 | The network key of the remote-access container does not expire | accepted with Phase R; in no backup, replaced by every rebuild, its tag has no rights as a source |
| X28 | Remote administration depends on Tailscale and on the owner's GitHub account | accepted with Phase R; nothing at home depends on either; node signing, the router's rules and pve1's own logins bound a takeover |
| X29 | From outside, pve1 sees one source address, and no traffic log exists | accepted with Phase R; one administrator, one laptop; pve1 logs each login |
| X32 | The phone can complete the owner's GitHub login | accepted by the owner on 2026-10-09; a PIN on each of the two apps, no standing session, printed recovery codes; `docs/runbooks/lost-phone.md` |
| X33 | The OpenTofu token's rights do not confine where a guest lands: with it, a guest can be placed in the management network or behind the hypervisor's own address (found 2026-10-11, Phase R step R.6) | open by the owner's decision of 2026-10-12: work goes on with the one token (item 9) |
| X34 | Remote Desktop into the workstation from the home desktop, admitted by address; a session is the owner's administrator session on the admin machine | accepted by the owner on 2026-10-19; `scripts/node2/rdp.ps1 -Check` reads the rules back, `just test-fences` probes the port |
| X35 | The backup server VM runs with 1.5 GiB, below the vendor's 2 GB evaluation minimum and 4 GiB recommendation (owner decision 2026-10-20, B51) | accepted; measured at 4 GiB and at 1.5 GiB on 2026-10-20 (pass), re-measured at the Phase 5 gate, with a pre-agreed step up to 2 GiB |
| X39 | A file share on the workstation for the home desktop: one folder, read and write, one account of its own, admitted by address | accepted by the owner on 2026-12-12; `scripts/node2/share.ps1 -Check` reads the account, the share and the rules back, `just test-fences` probes the port |

## Open items

| # | Item | Closed by |
|---|---|---|
| 1 | The backup server's `root@pam` has no second factor (X18, backlog B24) | the owner enrols TOTP in the backup server's web interface |
| 2 | The workstation's disks are not encrypted (X23). Nothing readable is stored in a file there, and since 2026-10-07 `scripts/node2/workstation.ps1` keeps the session key off the disk: no WSL swap, an encrypted pagefile, no hibernation. A stolen disk still yields the backup VM's system disk and the ciphertext | disk encryption removes the exception |
| 3 | The fence test (X25, X26) passed on 2026-10-07 with the management window open and, after the restart, with it closed. Nothing runs it on a schedule | run `just test-fences` after every change to the workstation's network or firewall, and after every run of `pbs-vm.ps1` |
| 4 | The root cause of X25 was removed on 2026-10-07: `scripts/node2/workstation.ps1` keeps Windows on one service per process. A tuning tool or a Windows change can raise the threshold again | the script reports and corrects it on every run; the block rules stay as the second layer |
| 6 | The healthchecks ping URL appeared once in a session transcript | a new URL, stored with `just secret-set` |
| 10 | The ping URL of the remote-access container's check was shown in a screenshot in an operator session on 2026-11-07. It can report that one check up or failed, and nothing else | accepted by the owner on 2026-11-08 and not rotated; a new check and `just secret-set` if that changes |
| 11 | The procedure for a lost laptop has never been run (`docs/runbooks/lost-laptop.md`; decision D11 of Phase R, backlog B30). Until it has, the laptop does not travel with the tunnel in earnest | the reduced drill, recorded in `docs/phases/phase-r.md` |
| 7 | No off-site copy of the backups exists (B25) | the off-site buckets, with the datasets of the later phases |
| 8 | The backup server's traffic to the internet is not restricted (X7, B33) | an allow-list, or the owner's acceptance as it stands |
| 9 | A leaked OpenTofu token reaches further than its grants suggest (X33, backlog B43). In normal use nothing changes: the code creates only what it is written to create, and it is validated first. With a stolen token someone could create a guest next to the hypervisor's management address, where SSH is key-only and the web interface needs a password and a second factor. The token is on the workstation only | the owner's decision between a second, narrower token for the remote-access work and keeping the one; until then the validation in the OpenTofu roots and CI, and the tests of step R.7 |

## Secrets register and rotation

Custody and rotation for every class of secret are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) section 9. The per-secret register is [docs/security/secrets-register.md](docs/security/secrets-register.md).

## Reporting a problem

This is a personal homelab. If you find a secret or an identifier in this repository, please open a GitHub security advisory on the repository instead of a public issue.
