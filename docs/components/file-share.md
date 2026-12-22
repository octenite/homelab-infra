# Component: the file share for the home desktop

Status: applied and in use since 2026-12-12 (owner decision the same day). Four tests are still owed; see "Record" at the end.

## Purpose

The home desktop reads and writes one folder on the workstation (Node 2) over the home network, inside the house: `F:\Transfer`, as the share `\\192.168.1.196\Transfer`. Nothing else on the workstation is shared, and nothing outside the house reaches it.

Why Windows' own file sharing (SMB): both ends have it, it runs at the speed of the wire (about 110 MB/s on gigabit), and the desktop maps it as a drive letter. The alternatives:

| Option | Why not, or when |
|---|---|
| Drives in the Remote Desktop session (`mstsc`, Local Resources, Drives; then `\\tsclient\C` inside the session) | No new port, but slower, and only while a session is open. Still the right tool for a few files |
| A share on the desktop that the workstation copies from | Opens nothing on the admin machine, but the desktop is not managed here and the owner wanted the desktop to reach the workstation |
| Sharing whole drives, or the hidden `C$`, `D$`, `F$`, `G$` | `F:\homelab` holds the backup VM's disks, `D:\Dev` the scripts that run elevated, D: the junction targets of the owner's app data |

## Architecture

- **The folder:** `F:\Transfer` on the 1.45 TB data drive. The account `transfer` has an explicit Modify right on it, inherited by everything inside. The owner's own rights come from the drive as before.
- **The share:** `Transfer`, admitting only `<workstation>\transfer`, with change rights (read, write, delete). It encrypts its traffic (SMB 3; SMB 1 is off and checked), offers no offline copies, and lists only what the account may open.
- **The account:** `transfer`, a local account in no group with rights: not an administrator, not in Remote Desktop Users, Backup Operators, Remote Management Users or Hyper-V Administrators. It is hidden from the sign-in screen. It never signs in at the keyboard, so Windows makes no profile folder for it; the account itself is an entry of a few KB. Its password is chosen by the owner at the first run of the script and is stored nowhere else. The desktop may keep it in its Credential Manager: it opens this folder and nothing else, unlike the owner's password (X34).
- **The path:** the same as Remote Desktop: the desktop at 192.168.1.242 (reserved on the router), AP2's access port, the router's bridge, the workstation. Bridged inside the trusted network: no router rule takes part.

Windows Firewall rules that `scripts/node2/share.ps1` maintains (inbound, TCP):

| Rule | Action | Port | From | To | Profile |
|---|---|---|---|---|---|
| `share-desktop-tcp` | allow | 445 | 192.168.1.242 | 192.168.1.196 and .197 | Private only |
| `share-others-tcp` | block | 139, 445 | every IPv4 address except 192.168.1.242, and every IPv6 address | any | any |
| Windows' own allow rules on 139 or 445 (File and Printer Sharing, Remote Service Management, Remote Event Log Management, Netlogon, Virtual Machine Monitoring; all off on 2026-12-12) | kept off | | | | |

The block rule wins over any allow rule: it holds when File and Printer Sharing is switched on in Settings. The rule names start with `share-`: `pbs-vm.ps1` removes every `homelab-*` rule and `rdp.ps1` every `rdp-*` rule that it does not manage.

**Port 445 is more than the folder.** It also carries Windows' named pipes, among them the service manager. With the account `transfer` they give nothing, and an administrator's password from the desktop gives nothing either, as long as `LocalAccountTokenFilterPolicy` is not 1: Windows then strips a local administrator's rights over the network, so `C$` and the service manager refuse it. The script fails its check if the value is 1. It never sets it.

## Dependencies

- The router's reservation of 192.168.1.242 for the desktop (`templates/router-m30/dhcp.j2`; see `remote-desktop.md`).
- The service `LanmanServer` (Windows' file sharing server), running and automatic, as Windows ships it.
- The workstation at home, awake, with the network that holds 192.168.1.196 or .197 set to Private.

## Deployment

1. The workstation, in an elevated PowerShell, in the repository:

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\node2\share.ps1
   ```

   The first run asks for the account's password, twice, and refuses fewer than 12 characters. It creates the account, the folder, its right, the share and the rules, reads everything back, and ends with the address to use. `-Check` changes nothing and ends with exit code 1 when something is not as intended.
2. The desktop, once: in File Explorer, This PC, "Map network drive". Folder `\\192.168.1.196\Transfer`, tick "Connect using different credentials", user `<workstation name>\transfer` (the workstation's name is in its Settings, System, About; the names stay out of this repository), the password from step 1, "Remember my credentials" if wanted. On Wi-Fi the workstation is `\\192.168.1.197\Transfer`, but see Troubleshooting.
3. Checks:
   - At the desktop: copy a file in, read it back, delete it.
   - At the desktop, as `transfer`: `\\192.168.1.196\C$` and `\\192.168.1.196\F$` must be refused ("Access is denied"). This is what X39 rests on: the account reaches the one share and no drive.
   - In WSL with a session open: `just test-fences`. Port 445 on the workstation stays silent to the router. The hypervisor's probe is refused by the router's zone first, so it never reaches the workstation's rule. SMB resets a connection that does not speak SMB (measured on loopback 2026-12-12), so the router's probe reads `answered` on an open port and is a real test of the block rule.

`travel.ps1` closes the share for a trip and opens it again at home: `share.ps1 -Off` on `-Away`, plain on `-Home` (`docs/components/travel-mode.md`).

## Configuration

| What | Where |
|---|---|
| The desktop's address, the workstation's home addresses, the folder, the share's name, the account, the ports | `scripts/node2/share.ps1`, settings block |
| The account's password | Windows only. A new one: `net user transfer *` in an elevated prompt, then the new one on the desktop |

Run the script again after a feature update of Windows, after anyone switched File and Printer Sharing on in Settings, and whenever in doubt (`-Check`).

## Security considerations

- Exception X39 (`docs/ARCHITECTURE.md`, section 15).
- **Only the share's root confines the account.** By the file system it is an ordinary local account. The roots of F: and D: grant every signed-in account Modify (read on 2026-12-12), which reaches `F:\homelab` and the repository on D:. Network access goes through the share, which serves only `F:\Transfer`. A junction made inside the folder on the workstation would be followed by the server: never make one there.
- **What comes in is untrusted.** Whatever the desktop writes into the folder is from a household machine. Nothing in it is run, opened as a script, or copied into the repository without a look.
- **By address.** A device in the trusted network that takes 192.168.1.242 while the desktop is off reaches the login, and then still needs the account's password.
- **Away from home.** `travel.ps1 -Away` removes the allow rule. Without `-Away`, the rule still needs a Private network and one of the two home addresses.
- **Tailscale, the backup VM, the direct link:** no path. The client accepts no inbound connection, and `pbs-vm.ps1`'s rules block everything from the VM and the direct link.
- **Audit.** Each session of the account is event 4624 with logon type 3 for `transfer` in the Security log; `Get-SmbSession` lists open ones.

## Backup

The folder is a place to move files through, not a copy of anything: it is in no backup. What should be kept is moved out of it.

## Restore

After a reinstall of Windows: run `share.ps1`. It creates the account again and asks for a new password; type the new one on the desktop. The folder survives if F: does.

## Troubleshooting

| Symptom | Cause and action |
|---|---|
| The desktop cannot reach the share | On the workstation, `share.ps1 -Check`. On the desktop, `ipconfig` must show 192.168.1.242, and `Test-NetConnection 192.168.1.196 -Port 445` must succeed. The workstation must be at home, awake, and on a Private network |
| It works on the dock and not on Wi-Fi | Windows treats the main Wi-Fi network as Public on this laptop, and the allow rule wants Private; the script prints a `note:` line. Use the dock, or make the main Wi-Fi network Private in Settings |
| "The specified network password is not correct" | The user name is `<workstation name>\transfer`, not the desktop's name. A forgotten password: `net user transfer *` on the workstation |
| "Access is denied" on the folder | `share.ps1 -Check` names the missing right or share entry; a plain run puts it back |
| `the rule ... is on` | Something switched one of Windows' own sharing rules on. The block rule held anyway. A plain run switches it off |
| `LocalAccountTokenFilterPolicy is 1` | A tool or a guide set it. Remove the value at `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System` |

## Removal

1. `powershell -ExecutionPolicy Bypass -File scripts\node2\share.ps1 -Off`.
2. In an elevated PowerShell: `Remove-SmbShare -Name Transfer -Force`, `Remove-LocalUser transfer`, `Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' -Name transfer`, `Get-NetFirewallRule -Name 'share-*' | Remove-NetFirewallRule`. Move what is left in `F:\Transfer` and delete the folder.
3. By pull request: delete the script and this document, the travel-mode steps, the router probe of 445, and X39.

## Record

Read on 2026-12-22 (pull request 78), on the workstation, on Wi-Fi:

| Step | Result |
|---|---|
| `share.ps1` | run by the owner; the account's password was set on 2026-12-12 at 00:43 IST |
| `share.ps1 -Check`, elevated | everything matches the script, nothing changed, exit code 0 |
| Who the share admits | one entry: `transfer`, Allow, Change |
| Files written through the account | `transfer` owns 1,034 files and folders in the first levels of `F:\Transfer`, all created on 2026-12-12; its last logon is that day at 19:22 IST |
| Junctions inside the folder | none |

Still owed:

- The block rule from another source: `just test-fences`, with an operator session open. A probe from WSL was tried and proves nothing: an unused port was as silent as 445.
- The drift test: switch `FPS-SMB-In-TCP` on; the router's probe stays silent, `-Check` ends with exit code 1, and a plain run switches it off.
- A second plain run of `share.ps1`, which must change nothing.
- At the desktop, as `transfer`: `\\192.168.1.196\C$` and `\\192.168.1.196\F$` are refused.
