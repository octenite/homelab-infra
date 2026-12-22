# Runbook: upgrade the Proxmox VE host

Use this in the monthly maintenance window. Proxmox packages are not upgraded unattended. Only Debian security updates install themselves, and they never reboot the host: when one of them needs a reboot (a new C library, D-Bus, OpenSSL in a running daemon), the host writes `/var/run/reboot-required` and waits for this runbook.

The host carries a guest that other people use: the staging VM `stg1` (guest 4010, `docs/components/staging.md`). A reboot stops it for a few minutes. Tell its developers the time beforehand.

## Before

Needed: the workstation on one of its two addresses, the repository in WSL. The backup server VM does not have to run: the check below reads pve1's own record of last night's backup.

1. Open a session.

   ```sh
   just session-start
   ```

2. Confirm the host matches Git. The run must end without a failure and with `changed=0`.

   ```sh
   just pve-apply
   ```

3. Confirm last night's backup of the host configuration and of the guests in `pve_backup_guests` (`stg1` and `apps1`).

   ```sh
   export SSH_AUTH_SOCK="$HOME/.ssh/homelab-agent.sock"
   ssh ops@10.0.10.10 'sudo journalctl -t homelab --since yesterday --no-pager | grep "backed up"'
   ```

   One line from last night, `host configuration and guests 4010 5030 backed up`. If the night was missed, open the backup VM's management window and back up first.

4. Read the release notes of the versions about to be installed. A new minor version of Proxmox VE (9.2 to 9.3) has its own notes on the vendor's roadmap page.

5. Note what already waits for a reboot.

   ```sh
   ssh ops@10.0.10.10 'cat /var/run/reboot-required.pkgs 2>/dev/null; uname -r'
   ```

## Upgrade

1. Log in and list what would change.

   ```sh
   ssh ops@10.0.10.10
   sudo apt update
   apt list --upgradable
   ```

2. Upgrade.

   ```sh
   sudo apt full-upgrade
   ```

3. Reboot when a kernel or firmware package was installed, or when `/var/run/reboot-required` exists (step 5 of "Before", or after this upgrade).

   ```sh
   cat /var/run/reboot-required.pkgs
   sudo reboot
   ```

   The first command names what asked for the reboot; an upgrade that installed a kernel or firmware package reboots even when it names nothing.

   Guests stop during the reboot. `stg1` and `apps1` start again by themselves (start at boot): tell the staging team, and the household that its applications are away for a few minutes. `remote1` stays stopped unless the laptop is away (decision D12), and a host upgrade is never done from away.

## After

1. The expected versions are installed.

   ```sh
   ssh ops@10.0.10.10 pveversion -v
   ```

2. The host firewall is enabled and running.

   ```sh
   ssh ops@10.0.10.10 sudo pve-firewall status
   ```

3. The host still matches Git: no failure, `changed=0`. This run also asserts that the nightly backup timer is armed.

   ```sh
   just pve-apply
   ```

4. The API token's scope and the guests' declared state survived the new release: the scope test passes, and no OpenTofu root shows a change.

   ```sh
   just test-token
   for r in pve remote staging apps; do just tofu "$r" plan; done
   ```

5. The staging VM and the applications VM are back and their fences hold.

   ```sh
   just test-staging
   just test-apps
   ```

6. Record the date and the versions in `docs/components/proxmox.md`, "Upgrades".
7. Close the session.

   ```sh
   just session-end
   ```

The upgrade worked when steps 1 to 5 pass.

## If something breaks

The previous kernel stays installed and can be chosen at boot on the console. The host is reproducible: [proxmox.md](../components/proxmox.md), Restore.
