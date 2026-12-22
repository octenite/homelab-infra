# Component: Proxmox Backup Server (VM on the workstation)

## Purpose

The local backup target: nightly backups of the hypervisor's configuration and, from Phase 5, images of the guests, deduplicated and verified. It runs as a Hyper-V VM on Node 2, the Windows workstation, because Node 1 has no memory to spare and a backup server should not live on the host it protects. It is the second copy of the 3-2-1 rule. The off-site copy is a separate component and does not exist yet.

## Architecture

- `pbs1`, Proxmox Backup Server 4.2, Hyper-V Generation 1, 2 vCPU, 1.5 GiB (1536 MiB) of fixed memory: below the vendor's guidance, by the owner's decision of 2026-10-20 (B51, exception X35; 4 GiB from 2026-10-06 until then, see "Memory"). Checkpoints are disabled. It runs for a nightly window, not all day (owner decision 2026-10-20, B51; see "Nightly window"). It is not started with Windows. A clean shutdown follows the host.
- Disks under `F:\homelab\pbs1\disks`: `system.vhdx` (32 GiB, IDE) and `datastore.vhdx` (128 GiB, fixed size, SCSI).
- The datastore disk is attached exactly when no install medium is in the drive. With two disks present the installer's disk names are not stable, and it once installed onto the datastore disk.
- Boot order: system disk first, then DVD. An empty system disk falls through to the installer. An installed one never re-enters it.
- Datastore `pbs1`: one GPT partition, ext4, found by its filesystem or partition label, mounted at `/mnt/datastore/pbs1` with `defaults,nofail,x-systemd.device-timeout=10s,x-systemd.before=proxmox-backup-proxy.service`. The VM boots without the disk instead of stopping in emergency mode; with the disk, the server's proxy waits for the mount.
- Jobs, inside the nightly window: prune daily at 02:50 (keep 7 daily, 4 weekly, 3 monthly), garbage collection Sundays 02:55, verification Sundays 03:00 (weekly; snapshots verified again after 30 days).
- Notifications: the product's own system sends job failures and update notices to the owner's Telegram chat through a webhook target. The datastore uses notification mode `notification-system`.
- Memory budget on the workstation: Windows about 6 GiB, WSL capped at 5 GB, the VM 1.5 GiB fixed.

### Memory

1.5 GiB (1536 MiB), static, since 2026-10-20 (B51; exception X35 in `docs/ARCHITECTURE.md`). PBS 4.2's documentation asks for 2 GB to evaluate and 4 GiB plus 1 GiB per TiB in use. The extra buys page cache; this VM has no ZFS and a datastore of a few hundred MiB. The owner's reason: on a 16 GB laptop the 4 GiB competed with the applications, the VM could not start once they held the memory, and it was running at 02:30 on 2 of the 12 nights before the change.

Measured on 2026-10-20 with a sampler in the guest reading `/proc` every second. "In use" is `MemTotal` less `MemAvailable`: what cannot be given back. Hyper-V's "memory demand" is not usage: for a Linux guest it includes a reserve of about 490 MiB at 4 GiB.

At 4 GiB the VM had run two hours; at 1.5 GiB it was measured cold, minutes after its first start at the new size (`MemTotal` 1398 MiB).

| Load | In use, peak, at 4 GiB | at 1.5 GiB | Committed, peak, at 4 GiB | at 1.5 GiB |
|---|---|---|---|---|
| Idle | 510 MiB | 298 MiB | 126 MiB | 118 MiB |
| The nightly host backup (2.5 MiB, seconds) | 511 MiB | 298 MiB | 147 MiB | 141 MiB |
| Garbage collection (33 chunks) | 512 MiB | 341 MiB | 158 MiB | 155 MiB |
| Verification of every snapshot | 533 MiB | 366 MiB | 210 MiB | 203 MiB |
| The security-update run: at 4 GiB `apt-daily-upgrade` (20 s); at 1.5 GiB `unattended-upgrade` with nothing left to install | 645 MiB | 354 MiB | 544 MiB | 238 MiB |
| The DR builder's answer-file check (`PVE_BUILDER=pbs1 just pve-media validate`) | 585 MiB | 352 MiB | 240 MiB | 198 MiB |
| GC, verification, `apt-get update` and the backup at once | 564 MiB | 373 MiB | 152 MiB | 164 MiB |
| The DR builder's image for pve1 (`PVE_BUILDER=pbs1 just pve-media iso`: a 1.5 GB download, a 1.7 GB image, 217 s) | - | 378 MiB | - | 184 MiB |

At 4 GiB no swap was used and no process was killed under any load; memory pressure (`/proc/pressure/memory`) stayed at zero. At 1.5 GiB the same, except that the image build moved 5 pages to swap (none read back) and showed brief pressure (some avg10 2.6), page cache under the image tools; `MemAvailable` never fell below 1019 MiB, 73 % of `MemTotal`. Pass. Not yet seen at 1.5 GiB: a security-update run that installs packages (at 4 GiB, 645 MiB in use), checked on the first night it happens; and the Phase 5 guest image.

The pass rule, now and at the Phase 5 gate: no swap-in, no out-of-memory kill, and `MemAvailable` never below a fifth of `MemTotal`; otherwise the pre-agreed step is 2 GiB.

The VM's proxy served 16 s after `Start-VM` at 1.5 GiB (its journal: the datastore mounted at 13 s).

To read it: `free -m` and `cat /proc/pressure/memory` in the VM through the management window, or from Windows `Get-Counter '\Hyper-V Dynamic Memory VM(pbs1)\Guest Available Memory'`, which is the guest's `MemAvailable` in MiB.

### Nightly window

Since 2026-10-20 (owner decision, B51) the VM runs for the hypervisor's nightly backup and is off the rest of the day. Its main purpose is that backup, and 1.5 GiB held all day competed with the owner's applications. Before the change the VM was started by hand, and it was running at 02:30 on 2 of 12 nights.

| Time | What | Where |
|---|---|---|
| 02:15 | The scheduled task `\homelab\pbs1-night` (SYSTEM) runs `pbs-night.ps1`: it starts the VM, retrying every 30 seconds until 03:10 while Windows lacks the memory, and reports a start that fails ("Start alert", below). It also runs two minutes after every start of Windows and then starts the VM only between 02:10 and 03:15 | the workstation; installed by `pbs-vm.ps1` |
| about 02:16 | The VM serves port 8007 (16 s after the start, measured) | the VM |
| 02:30 | The host backup; inside 02:10 to 03:15 it waits for the VM and retries every minute | pve1 (`docs/components/proxmox.md`, Backup) |
| 02:44, 02:47, 02:50 | Package lists, the server's update check, the security updates (the timers moved into the window, no random delay) | the VM |
| 02:50 | Prune; Sundays 02:55 garbage collection, 03:00 verification | the VM |
| from 03:30, every 2 minutes | `homelab-night-off`: the VM powers itself off when it is idle (below) | the VM |
| 06:30 | If the VM the task started is still up, unrestarted, and the management window is closed: a clean shutdown | the workstation |

`pbs-night.ps1` starts nothing unless the laptop holds a home address (192.168.1.196 or .197), the VM is Off, no install medium is in its drive and both its disks are attached: a VM in the middle of a rebuild is never started by the task. A VM that already runs was started by someone and is left alone. It runs on battery too. The task is enabled by a plain run of `pbs-vm.ps1` and by `-Manage`, and disabled by `-Away`. Both scripts take one lock, so the task never starts the VM while `pbs-vm.ps1` changes it. Log and state: `C:\Program Files\homelab\pbs-night.log` and `pbs-night.json`. A dry run at any time, changing nothing: `powershell -ExecutionPolicy Bypass -File "C:\Program Files\homelab\pbs-night.ps1" -DryRun`.

#### Start alert

Owner decision 2026-11-12 (B57). On 10-27 and 11-05 the VM could not start at 02:15 because the applications held the memory, and nobody knew until the log was read. Now the task tells the owner at the time, with the reason, so that an owner who is awake can act.

| When | What is reported | What to do |
|---|---|---|
| The first start fails | A failure: Windows' error, the memory available, the five largest applications, and until when it keeps trying | Close applications. It tries every 30 seconds until 03:10 and starts by itself |
| It gives up at 03:10 | A failure: the number of tries and the same facts | Nothing that night: pve1 catches up at the next start of the VM |
| No home address after the 3-minute look | A failure with what the links looked like. Away from home it usually reaches nobody, having no network | At home: fix the link, then `Start-VM pbs1` (elevated) before 03:10 |
| The VM starts, also after failures or by hand during the tries | A success, which clears the alert | |

It is a healthchecks.io check of its own, delivered on the owner's channels (email, Telegram). The owner creates it with a long period (30 days, grace 1 day): its job is the failure report, which alerts at once whatever the period; the nightly success only brings it up again. A night the task never ran (the laptop off) is not this check's business: pve1's own backup check notices that. The check's address is stored on the laptop only, by `pbs-vm.ps1 -SetAlert` at a hidden prompt, in `C:\Program Files\homelab\pbs-night-alert.txt`, readable by SYSTEM and administrators; `-SetAlert` then sends one test failure and one success. With no address stored the task only logs. `-Away` disables the task, so nothing is reported from the road.

After 03:10 a start by hand no longer gets that night's backup (pve1 stops retrying at 03:15 and is not due again until 26 hours after its last success); the next night's start catches up first, as on 10-30 and 11-03.

#### Away from home

Wake timers stay allowed on AC power and on battery (owner decision 2026-11-03), so a sleeping laptop wakes at about 02:14 wherever it is. A trip made with `travel.ps1 -Away` disables the task and none of this runs; this is for the laptop that leaves without it.

| Step | What |
|---|---|
| Looks | Up to 3 minutes for a home address, every 10 seconds. After a wake the dock or the Wi-Fi need a moment: on 2026-10-29 one look, 33 seconds after the wake, was all the task took |
| Switches the Wi-Fi radio on | After 20 seconds with no address, which gives the dock its chance first, if the radio is off and airplane mode is not on. "No home Wi-Fi" cannot be known with the radio off, and the radio has been found off at home (`docs/runbooks/workstation-restarts.md`). The home network's automatic connection does the rest. With the address found the night runs as usual and, with the dock unplugged, pve1 backs up over Wi-Fi, its third path |
| Logs | The adapters' states, the Wi-Fi radio, the network it joined, AC or battery and the charge, whenever the first look found nothing. These tell the next morning what the laptop saw |
| Puts the radio back | Only if this run switched it on and found no home address: off, as it found it. At home it stays on |
| Back to sleep | Only when this task's timer woke the laptop in the last 10 minutes and Windows has not restarted since: the power log names the task. A laptop that was awake anyway, or restarted, is left on. It wakes again the next night, and the same happens |

Without this step nothing sends it back: PowerToys Awake on this laptop holds it awake indefinitely once it is up (found 2026-11-03), so in a bag it would run until the battery was empty.

Sleep and not a shutdown, because open work survives it and a shutdown can hang on an application's question with nobody there. Hibernation is off on this laptop (exception X23). The cost is about 3.5 minutes awake per night away.

A radio that was off comes on for up to 3 minutes a night. In that time Windows joins only networks set to connect automatically, as it would with the radio left on. Airplane mode keeps it off, and `travel.ps1 -Away` disables the task. The switch is the Native Wifi API's `WlanSetInterface`, which needs no user session.

Known limits:

- Somebody who picks the laptop up in those few minutes sees it go to sleep once, and wakes it with a key. Windows has a call for this, `IsSystemResumeAutomatic`, and the log records its answer, but it gates nothing yet. In the rehearsal it read true with nobody there and PowerToys Awake running. That is one reading, a person being there has not been measured, and a wrong answer would leave the laptop awake in a bag.
- A laptop at home that finds no home address in the 3 minutes (the router down, the home network's automatic connection off, airplane mode, the dock unplugged) also goes back to sleep and misses that night's backup, which pve1 catches up the next time the VM runs. The log says why.
- After a wake at home with the address found, the laptop stays awake after the backup, as it did before.
- After a sleep of more than 5 hours Task Scheduler may end the run before it writes its last line, and the task's last result then reads as stopped. Nothing follows from that.

Rehearsal, about 10 minutes each, on battery, with a real timer wake: `scripts\tests\pbs-night-away.ps1`, elevated, where the radio comes on and the laptop joins the home network, and with `-NoHomeWifi`, where it finds nothing, puts the radio back and really sleeps. It prints what to do, and `-Result` reads the outcome and removes its task. It never starts the VM. Before the radio step existed, the sleep was rehearsed on 2026-11-03, on battery with the radio off, and all eight checks passed: the timer woke the laptop at 05:10:45, it looked for 3 minutes and went to sleep at 05:14:02, and the sleep call held until the power button at 05:15:42.

`homelab-night-off` powers the VM off only when all of these hold, and stays up on anything else, an error included:
- this boot was the window's (between 02:05 and 03:20 today): a VM started by hand at another time is never powered off;
- no task runs on the server;
- no package run is going;
- nobody is logged in: the management window's SSH sessions count;
- `/run/homelab/stay-up` does not exist.

Its decisions go to the journal (`journalctl -t homelab`); `homelab-night-off --dry-run` prints one.

Missed times are caught up. When the VM next starts, the server runs any overdue prune, GC or verification at once, and the package timers are persistent. When pve1 next reaches the VM, it backs up by itself if the last good backup is more than 26 hours old. So `Start-VM pbs1` by day catches up a missed night; that VM then runs until it is stopped (`Stop-VM pbs1`).

To work on the VM by day: `Start-VM pbs1`, then the management window as usual. At night, inside the window, touch `/run/homelab/stay-up` in the VM, or keep an SSH session open, so that it does not power itself off.

Network legs of the VM:

| Leg | Switch | VM address | Workstation side | Carries |
|---|---|---|---|---|
| `nat` | `pbs-nat`, internal, with a NAT for 10.0.98.0/29 | 10.0.98.3/29, gateway 10.0.98.1 | 10.0.98.1 | Internet egress and the two forwarded ports |
| `p2p` | `p2p`, external, on the direct-link adapter | 10.0.99.3/29, no gateway | 10.0.99.2 | The primary path from the hypervisor (10.0.99.1) |

The direct-link adapter is the USB 2.5 GbE adapter, or the laptop's own gigabit port when the USB adapter has no link. The `p2p` leg is configured on a run with an adapter present.

Paths from the hypervisor to port 8007:

| Order | Address | How |
|---|---|---|
| 1 | 10.0.99.3 | Direct link |
| 2 | 192.168.1.196 | Workstation dock port, forwarded to the VM (E14) |
| 3 | 192.168.1.197 | Workstation Wi-Fi, forwarded to the VM (E14) |

The hypervisor picks the first path on which the backup server itself answers. See [proxmox.md](proxmox.md), Backup.

### Why Generation 1

The Proxmox installer's early environment has no synthetic Hyper-V storage or keyboard driver. On a Generation 2 VM it finds neither its DVD nor the console keyboard (seen 2026-10-06). The emulated IDE and PS/2 devices of a Generation 1 VM work, and the installed system uses the synthetic drivers. Secure Boot is therefore unavailable (X7).

## Dependencies

- The workstation: switched on at 02:15 (the window wakes it from sleep when wake timers are allowed, on AC power and on battery), at home, Hyper-V enabled, a volume `F:`.
- WSL2 with an open operator session for every recipe. Ansible reaches the VM only through the management window (see Fences).
- The hypervisor: `just pbs-media` builds the install image there. With the hypervisor down no recipe can build the image.
- Nothing in the lab depends on the backup server.

## Deployment

Recipes run in WSL in the repository with a session open (`just session-start`). `pbs-vm.ps1` runs in an elevated PowerShell in the repository directory. Every run of it converges the switches, NAT, VM, disks, port ACLs, firewall rules, port forwards and the WSL memory cap, and prints only what it changed.

1. Build the install image. It lands in `F:\homelab\iso\pbs1-auto.iso`.

   ```sh
   just pbs-media
   ```

   Expect `image ready and verified: /mnt/f/homelab/iso/pbs1-auto.iso`.

2. Create the VM and start the unattended install. The datastore disk stays detached during the install.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Iso F:\homelab\iso\pbs1-auto.iso
   ```

   The installer needs no input. Wait until the VM console shows the login prompt of the installed system.

3. Detach the medium. This also deletes the image (it embeds the root password hash) and attaches the datastore disk.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Eject
   ```

4. Open the management window.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Manage
   ```

   Expect `management window: OPEN (SSH from WSL through port 2222). Close it with a plain run when the work is done.`

5. First contact, once, as root: operator account, keys, root login over SSH closed.

   ```sh
   just pbs-bootstrap
   ```

6. Configure the server from Git.

   ```sh
   just pbs-apply
   ```

   A second run reports `changed=0`.

7. Connect the hypervisor: backup user and token, storage entry, encryption key. Attended. Commit the private repository afterwards.

   ```sh
   just pve-backup-init
   ```

   Expect `Backup path ready and checked`.

8. Close the management window with a plain run.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1
   ```

   Expect `management window: closed.`

9. Run the deny test (see Fences).

   ```sh
   just test-fences
   ```

Later changes: steps 4, 6 and 8.

## Configuration

| What | Where |
|---|---|
| VM size, disk sizes, switch names, addresses, the adapters' static MAC addresses, port ACLs, firewall rules, forwards, WSL cap | `scripts/node2/pbs-vm.ps1`, settings block |
| Install layout, address, keys | `infrastructure/pbs/answer.toml.tmpl`, rendered by `scripts/pbs/build-install-iso.sh` |
| Root password | private repository, `proxmox/pbs1.sops.yaml` |
| Host policy: repositories, SSH, direct-link address, guest firewall, datastore, jobs, notifications | `infrastructure/ansible/roles/pbs_host/` |
| Datastore name and path, retention, who may reach the VM | `infrastructure/ansible/playbooks/group_vars/pbs.yaml` |
| Job schedules, the recreate flag | `infrastructure/ansible/roles/pbs_host/defaults/main.yaml` |
| How Ansible reaches the VM (WSL gateway, port 2222, host key alias `pbs1`) | private inventory, `ansible/inventory/hosts.yaml` |
| Telegram bot token and chat | private inventory, `ansible/inventory/group_vars/all/` |

Unattended upgrades install Debian security updates only. Proxmox packages are upgraded by hand.

## Fences

### Why block rules

On the workstation many Windows services shared one `svchost` process (X25): the registry value `SvcHostSplitThresholdInKB` had been raised far above the installed memory. A built-in allow rule scoped to one service in that process then admitted every port the process listened on, from any source, and the port forwards listened in that process. Address-scoped allow rules alone restricted nothing (found by the deny test of 2026-10-06).

Block rules win over allow rules. `pbs-vm.ps1` maintains the rules below by content on every run, reads each one back after creating it, and removes any other rule named `homelab-*`. Rules name addresses, never interfaces: a rule bound to an interface stops matching when the virtual adapter is created again.

| Rule | Action | Port | Source | Present |
|---|---|---|---|---|
| `homelab-block-direct-link` | Block | any | 10.0.99.0 to 10.0.99.7 | always |
| `homelab-block-backup-vm` | Block | any | 10.0.98.2 to 10.0.98.6 | always |
| `homelab-pbs1-8007-others` | Block | TCP 8007 | every address except 10.0.10.10; with `-Away` every address | always |
| `homelab-pbs1-ssh-others` | Block | TCP 2222 | every address outside 172.16.0.0/12 | always |
| `homelab-pbs1-8007` | Allow | TCP 8007 | 10.0.10.10 (E14) | not with `-Away` |
| `homelab-pbs1-ssh-wsl` | Allow | TCP 2222 | 172.16.0.0/12, the range WSL takes its network from | only with `-Manage` |

The remedy at the root, the default split threshold, was applied on 2026-10-07 by `scripts/node2/workstation.ps1` (`docs/phases/phase-3.md`). The block rules stay as the second layer.

### Port forwards

| Listens on | Forwards to | Present |
|---|---|---|
| 0.0.0.0:8007 | 10.0.98.3:8007 | not with `-Away` |
| 0.0.0.0:2222 | 10.0.98.3:22 | only with `-Manage` |

Both listen on every address of the workstation. The firewall rules above are what limits them. A forwarded connection reaches the VM from 10.0.98.1, so the guest cannot tell the hypervisor from any other source: the workstation's rules are the control on this path.

### Away from home

The backup port is admitted by source address. When the laptop travels it accepts a route to 10.0.10.10 through the Tailscale tunnel (Phase R, `docs/phases/phase-r-plan.md`), and that address then no longer proves which path a packet took. So the forward does not exist on the road:

| Action | Command (elevated PowerShell) | Effect |
|---|---|---|
| Before leaving | `powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Away` | Removes the 8007 forward and `homelab-pbs1-8007`; `homelab-pbs1-8007-others` blocks the port for every source. The management window is closed and the nightly window's task disabled. `-Away` cannot be combined with another switch |
| Back at home | `powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1` | Restores the forward and the rule for the hypervisor, and enables the nightly window again |

No mode is stored. The last lines of the script's output name the state of the backup port and of the nightly window. `scripts\node2\travel.ps1` calls both forms: `-Away` shuts the VM down and converges `-Away`, `-Home` converges the plain form; it does not start the VM, the nightly window does (`docs/components/travel-mode.md`). While the laptop is away the hypervisor has no backup target, and the dead-man's switch reports the missed runs; the first night back, or a `Start-VM pbs1` by day, catches up.

### Management window

SSH to the VM exists only while the management window is open (X26).

| Action | Command (elevated PowerShell) | Effect |
|---|---|---|
| Open | `powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Manage` | Adds the 2222 forward and `homelab-pbs1-ssh-wsl` |
| Close | `powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1` | Removes both |

The window is opened and closed by hand. Nothing closes it after a time. `just pbs-bootstrap`, `just pbs-apply`, `just pve-backup-init` and `PVE_BUILDER=pbs1 just pve-media iso` need it open. `just test-fences` prints which state is live: `management window: open` or `management window: closed`.

### Port ACLs on the VM's adapters

The second layer. They belong to an adapter and vanish with it, so every run asserts them and removes any other entry.

| Adapter | Entries, both directions |
|---|---|
| `nat` | Deny 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10. Allow 10.0.98.1 |
| `p2p` | Deny everything. Allow 10.0.99.1 |

The VM's NAT traffic leaves with the workstation's address, which the router trusts (E1 to E3). The `nat` ACL is what keeps that trust from the VM: it reaches no private address except its gateway. 100.64.0.0/10 is the range of Tailscale addresses: with the Tailscale client on the workstation, the VM's NAT traffic would otherwise leave through the tunnel as the laptop. IPv6 is unbound from both host-side adapters, so link-local addresses offer no way around the address-based rules. The host side of `p2p` is pinned to the Public profile.

### Guest firewall

nftables in the VM, input policy drop:

| Accepts | From |
|---|---|
| TCP 8007 and ping | 10.0.98.1 (the forward) and 10.0.99.1 (the hypervisor) |
| TCP 22 | 10.0.98.1 (the forward) |

Forwarding is dropped. Output is accepted.

### What is not restricted

The VM's outbound traffic to the internet is not restricted. It needs package repositories and the notification endpoint, and no allow-list exists in the guest or on the workstation. Only the private ranges are closed to it, by the `nat` port ACL.

### Deny test

```sh
just test-fences
```

Run it in WSL with a session open. It only opens TCP connections and sends pings. It ends with `fences hold: <n> probes, all as expected`, or with `FENCES BROKEN` and a non-zero exit code when one probe disagrees.

| From | Expected |
|---|---|
| Hypervisor, direct link | Workstation 10.0.99.2: no port answers, no ping. VM 10.0.99.3: 8007 open, ping answered, 22, 80 and 111 filtered |
| Hypervisor, home network | Each address the workstation holds: 8007 open; 22, 445, 2222 and 3389 closed |
| Router | 8007, 2222, 3389 (Remote Desktop, X34) and 445 (the file share, X39) on the workstation: silent |
| WSL | 8007 closed on the workstation's addresses, on the WSL gateway and on 10.0.99.2 |
| Backup VM (only while the window is open) | Nothing on the hypervisor's direct-link address, nothing on the workstation, nothing in a private range; 9.9.9.9 port 53 and download.proxmox.com port 443 open |

After `pbs-vm.ps1 -Away` the test is `just test-fences away`: the same probes, with 8007 on the workstation's home addresses expected closed.

Status: passed on 2026-10-07 with the window open and with it closed; the results are in `docs/phases/phase-3.md`. Before the rules above were applied on the workstation, 12 probes had disagreed. The away form and the probe of a Tailscale address were added in Phase R, step R.3, and are proven in that step's record.

## Security considerations

- The VM lives on an unencrypted disk of a personal laptop (X23, X7). Readable there: the system disk with the root password hash, the SSH host keys, the server's token database and the Telegram bot token.
- Backups are encrypted on the hypervisor before they leave it. The key is on the hypervisor and, as SOPS ciphertext, in the private repository. It is never readable on the workstation.
- SSH: key-only, the operator account only, and only through the management window. Root has no SSH path and no authorised key. Root's way in is the VM console with the password.
- `root@pam` has no second factor yet. Open item for the owner.
- The install image embeds the root password hash. `-Eject` deletes the workstation's copy. `just pbs-media` removes every copy on the hypervisor when it ends.
- The hypervisor's user and token on the backup server are granted `DatastoreBackup` on the datastore `pbs1` only.

## Backup

The datastore is the backup. Today it is the only copy of the hypervisor's backups outside the hypervisor. The VM's system disk is not backed up: it is rebuilt from Git.

## Restore

Restoring data from this server: [restore-host-config.md](../runbooks/restore-host-config.md). Guest restores follow in Phase 5. A lost or replaced workstation, including a lost datastore: [restore-workstation.md](../runbooks/restore-workstation.md).

### Rebuild the system, keep the datastore

`-WipeDatastore` is never part of a rebuild. It deletes the datastore disk and every backup on it.

Needed: the workstation with the datastore disk file intact, the hypervisor up, a session open.

1. Build the image.

   ```sh
   just pbs-media
   ```

2. Stop the VM, then replace the system disk with an empty one and install. The datastore disk is detached, not changed.

   ```powershell
   Stop-VM pbs1
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -WipeSystem -Yes 'delete pbs1 system' -Iso F:\homelab\iso\pbs1-auto.iso
   ```

3. When the console shows the login prompt of the installed system, detach the medium and open the management window.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Eject
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1 -Manage
   ```

4. The VM has a new SSH host key. Remove the old one, then bootstrap and configure.

   ```sh
   ssh-keygen -R pbs1
   just pbs-bootstrap
   just pbs-apply
   ```

   The role mounts the kept disk by its label and registers the datastore again with its content (`--reuse-datastore true`). It creates the jobs again.

5. Repair the hypervisor's side. Attended.

   ```sh
   just pve-backup-init
   ```

   The backup server gets a new token. The hypervisor's existing storage entry gets the new token and the new certificate fingerprint. The encryption key is not touched. Commit the private repository.

6. Close the window, then run the deny test.

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\pbs-vm.ps1
   ```

   ```sh
   just test-fences
   ```

It worked when `just pve-backup-init` ends with `Backup path ready and checked` and `sudo pbs-host-restore list` on the hypervisor shows the snapshots from before the rebuild.

`-Recreate -Yes 'recreate pbs1'` is not a reinstall. It removes the VM definition and keeps both disk files, so an installed system disk boots again as it was. Use it when the definition itself is wrong or lost.

This sequence has not been rehearsed end to end. It counts as verified once a rehearsal is recorded in the phase record.

### What the role refuses

| Refusal | Meaning | Action |
|---|---|---|
| The server lists the datastore, but the mount point holds no chunk store | The disk was replaced or wiped. Every backup on it is gone | Attach the right disk. Only if the loss is intended, run once with the flag below: the server forgets the old datastore, keeps its jobs and access entries, and creates an empty one |
| The disk has a partition on which no filesystem is recognised | A first setup was interrupted before formatting, or a datastore's filesystem is damaged | Interrupted first setup: run once with the flag. Disk that held backups: do not. Try a filesystem repair first, as the message says |
| The disk holds something that is not the datastore | A stray disk, or the wrong disk attached | Read the `lsblk` output in the message. No flag overrides this |

The flag is `pbs_host_datastore_recreate`, off by default. `just pbs-apply` hands extra arguments to the play. Run it with a session and the management window open:

```sh
just pbs-apply -e pbs_host_datastore_recreate=true
```

Warning: with the flag the role formats a partition without a filesystem and creates an empty datastore over a missing chunk store. Use it for one run, and only when the backups on that disk are known to be gone or never existed.

## Troubleshooting

| Symptom | Check |
|---|---|
| The hypervisor cannot reach the backup server | Is the VM running: `Get-VM pbs1`. Then `sudo pbs-target` on the hypervisor prints the address in use. `just test-fences` shows which path answers |
| `just pbs-apply` or `just pbs-bootstrap` cannot connect | The management window is closed, or the VM is off. Run `pbs-vm.ps1 -Manage` |
| SSH reports a changed host key for `pbs1` | The system was reinstalled: `ssh-keygen -R pbs1` |
| The installer stops with "no device with valid ISO found", or the console cannot send keys | The VM is Generation 2. Rebuild the definition: `pbs-vm.ps1 -Recreate -Yes 'recreate pbs1'` |
| The VM boots into an initramfs shell complaining about `pbs-OLD` | The system disk carried an older install. Stop the VM, then `pbs-vm.ps1 -WipeSystem -Yes 'delete pbs1 system' -Iso ...`, then `-Eject` |
| The play stops with "no disk carries the label pbs1 and no empty disk exists" | The datastore disk is not attached: an install medium is still in the drive. Run `pbs-vm.ps1 -Eject` |
| The play refuses the datastore disk | See "What the role refuses" |
| The VM has no internet | `Get-NetNat pbs-nat` and `Get-VMNetworkAdapterAcl -VMName pbs1` on the workstation |
| The direct link is not used | `Get-VMSwitch p2p` and the adapter's link on the workstation. The `p2p` adapter is added to the VM only while the VM is off |
| No Telegram message arrives | `/etc/proxmox-backup/notifications.cfg` in the VM, and `just pbs-apply` |
| The VM did not start at night | `C:\Program Files\homelab\pbs-night.log` says why (away from home, a medium in the drive, too little memory, the VM already running). `Get-ScheduledTask -TaskPath \homelab\ -TaskName pbs1-night` and its last result in Task Scheduler. A sleeping laptop wakes only when wake timers are allowed (`pbs-vm.ps1` notes it when they are not, on AC power or on battery) |
| The log says `not on the home network` at home | Read the states in that line and the line before it. `Wi-Fi radio off`: airplane mode, or the line before says why it could not be switched on. The radio on but nothing joined: the router, or the main network's automatic connection (Settings, Wi-Fi, Manage known networks). `Ethernet` adapters down with the dock on the desk: the dock fell off USB. pve1 catches the backup up the next time the VM runs |
| The laptop was found asleep after a wake it did not need, or awake with the log saying `refused to sleep` | The away path of "Nightly window". A refused sleep leaves the laptop on as it was; the error number is in the log |
| The VM did not power itself off | `journalctl -t homelab` in the VM: each check says why it stayed up. It was started outside the window, a task or package run went on, someone was logged in, or `/run/homelab/stay-up` exists. The 06:30 backstop shuts it down unless the management window is open |
| `just test-fences` says pbs1 does not answer | The VM is off outside its window: `Start-VM pbs1`, then the test |

## Removal

Stop the VM first: `Stop-VM pbs1`. Everything `pbs-vm.ps1` creates on the workstation, including the nightly window's task `\homelab\pbs1-night` (`Unregister-ScheduledTask -TaskPath \homelab\ -TaskName pbs1-night`) and the folder `C:\Program Files\homelab`:

| Item | Remove with |
|---|---|
| VM `pbs1` (its port ACLs go with it) | `Remove-VM pbs1` |
| Disk files and VM directory `F:\homelab\pbs1`. Deleting `disks\datastore.vhdx` deletes every local backup | Delete the directory |
| Install image `F:\homelab\iso\pbs1-auto.iso`, if one is left | Delete the file |
| NAT `pbs-nat` | `Remove-NetNat pbs-nat` |
| Switch `pbs-nat` with the host address 10.0.98.1/29 | `Remove-VMSwitch pbs-nat` |
| Switch `p2p` with the host address 10.0.99.2/29 | `Remove-VMSwitch p2p` |
| Firewall rules `homelab-block-direct-link`, `homelab-block-backup-vm`, `homelab-pbs1-8007-others`, `homelab-pbs1-ssh-others`, `homelab-pbs1-8007`, `homelab-pbs1-ssh-wsl` | `Get-NetFirewallRule -Name 'homelab-*' \| Remove-NetFirewallRule` |
| Forward 8007 | `netsh interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=8007` |
| Forward 2222, if the window is open | `netsh interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=2222` |
| The line `memory=5GB` in `%USERPROFILE%\.wslconfig`. The script only rewrites an existing `memory` line | Edit the file, then `wsl --shutdown` |
| IP Helper service set to start automatically | Leave it, unless nothing else uses port forwards |

On the other hosts: remove rule E14 from the router's firewall template and apply it; on the hypervisor remove the storage entry `pbs-node2` and the units `pbs-failover.timer`, `pbs-host-backup.timer` and `pbs-keepalive.service`; remove the `pbs` group from the private inventory. No recipe does this.
