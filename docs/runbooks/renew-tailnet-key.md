# Runbook: renew the laptop's or the phone's place in the tailnet

Status: written in Phase R step R.11; **corrected on 2026-12-10** after one reading of the client's source at 1.102.4 and 1.106.4, the version installed since 2026-12-05 (backlog B58, B64). That reading was done once, by one reader, with medium confidence on what the devices will do and part of one large file unread; the corrections only add reads and safer commands, so they hold even where the reading is wrong. **Not yet run:** the first key expires on 2027-01-08 (the laptop, enrolled 2026-10-10), the phone's about then (read it in the console). Steps marked "to verify" are read from the vendor's documentation and source, not seen in this lab; the first renewal at home verifies them and corrects this runbook.

The owner's devices hold a key that expires after 90 days (decision D7). The container's key does not expire (exception X27). An expired device is still listed but cannot connect until its owner signs in again.

## How a renewal works under node signing

A renewal gives the device a new node key. Nothing signs that key again because the device is trusted. Instead, the coordination server hands the device its old signature, and the client wraps it in a rotation signature made with the device's own tailnet-lock key (`tka.ResignNKS`, called from `control/controlclient/direct.go`). The same mechanism serves the laptop, the phone and the container.

It works only when the device's existing signature names that same tailnet-lock key as its rotation key (the field `WrappingPubkey`). When the field is missing or names another key, the client logs the error and registers anyway: **the device ends up locked out with no visible error.** Whether the signatures made when node signing was switched on (step R.4) carry the field is decided by the coordination server and cannot be read in the client's source. So it is read on the devices first (steps 1 to 3), and repaired before anything breaks.

The laptop can sign itself even when it is locked out: signing needs only that its own tailnet-lock key is trusted (`TailnetLockSign`). It is stuck only when that key has changed, which happens with a new login profile, a logout or a lost state file. Hence the three "never" lines below.

## Never

- `tailscale login`: it starts a new, empty profile with a new tailnet-lock key that nobody trusts, and a new device with a new address. The laptop is then no longer a signer in the profile it uses.
- `tailscale logout`: it empties the stored keys; the next login makes a new tailnet-lock key.
- Deleting the state file, which is the vendor's advice when the TPM cannot unseal it: on this laptop that removes the tailnet's only trusted key. Use the way out instead (`tailnet-setup.md`, section 7).

## The rule: renew at home, before the trip

`travel.ps1 -Away` reads the laptop's expiry and warns from 14 days before it. When it warns, or before any trip that runs past the date (`tailscale status --json`, field `Self.KeyExpiry`), renew at home. Run everything as the Windows user who owns the Tailscale profile, never elevated to another account and never as SYSTEM. The client is connected for the length of this runbook and disconnected at its end.

### Before: read the signatures (to verify)

Seen on 2026-12-10 with the client stopped (backend `NoState`, the tray application not running): `tailscale lock status` reported the laptop as locked out, and still named the trusted key as its own. The cause is inferred, not proven: with no network map the client has no signature to show. Two readings settle it without connecting: the Tailscale console, **Machines**, shows a **Locked out** badge on a device that really is, and step 1 below reads the signature itself.

1. Connect with a bare `tailscale up`, then read:

   ```
   tailscale lock status
   ```

   The line `Node signature:` must contain `WrappingPubkey: tlpub:...` with the same key as `This node's tailnet-lock key:`. Nothing may be listed as locked out.

2. The phone's signature, read on the laptop:

   ```
   tailscale lock status --json
   ```

   In the phone's entry under the visible peers, `NodeKeySignature` must carry a `WrappingPubkey` equal to the phone's own key, which the phone shows under **Settings**, **Tailnet lock**. The field names of the JSON are to verify.

3. If either signature has no rotation key, or names another key, sign that device's **current** node key again on the laptop, with the device's own tailnet-lock key as the second argument:

   ```
   tailscale lock sign nodekey:<the device's current node key> tlpub:<that device's own tailnet-lock key>
   ```

   For the laptop itself, both keys are the laptop's own (`tailscale lock status` prints them). Read again until steps 1 and 2 pass.

### Renew

4. `tailscale up --force-reauth` with every setting named. The client prints the full command when a bare `tailscale up` with a missing setting is refused; it contains `--shields-up` and `--accept-dns=false`. Use exactly that command with `--force-reauth` added. It stays in the same profile and keeps the tailnet-lock key.
5. Sign in with GitHub in the browser page it opens.
6. `tailscale lock status`: no device locked out, the laptop included. If the laptop is listed as locked out, run on the laptop exactly the command that the output prints; it carries both keys. A command without the `tlpub:` part repairs it once and locks it out again at the next renewal.
7. `tailscale down`, then, in an elevated PowerShell of the same account, `powershell -File scripts\node2\tailscale.ps1 -Check`: the settings and the sealed state are as before.
8. The address stays the same after a renewal (the vendor: an address does not change while the device stays registered). If the console shows a new address, a new device was created: remove the old entry and send a pull request for `policy.hujson`.
9. Check the new date: `tailscale status --json`, `Self.KeyExpiry`, 90 days ahead.

The phone: in the app, the account menu, **Reauthenticate**, at home, with the laptop connected. Then on the laptop `tailscale lock status`, or the console's **Locked out** badge. If the phone is locked out, sign its new key with its own tailnet-lock key from **Settings**, **Tailnet lock**: `tailscale lock sign nodekey:<new> tlpub:<the phone's key>`. Disconnect the laptop at the end.

## If the key expires while away

It needs internet and the GitHub login, whose second factor is on the phone.

1. `travel.ps1 -Connect` fails, or the client's icon asks for a login. `ssh ops@10.0.10.10` times out.
2. Steps 4 to 6 above, on whatever network the laptop has.
3. `travel.ps1 -Connect`, then `ssh ops@10.0.10.10 true`.
4. If step 6 leaves the laptop locked out, it signs itself with the command `tailscale lock status` prints, as long as its tailnet-lock key has not changed and it reaches the coordination server. Whether the server still hands back the old signature once the key has **expired**, rather than being renewed before, is documented by the vendor and not visible in the client's source: to verify, and the reason to renew before the date.
5. If the tailnet-lock key has changed (a new profile, a logout, a lost state), nothing repairs that from the road: no other device can sign (the phone cannot, and the container is not a signer by decision D4), and disabling node signing needs a disablement secret. Remote administration then waits until you are home; nothing at home is affected.
6. Do not, to get in, switch node signing off from the console with a disablement secret while away: it leaves the tailnet open to any device that can log in as you until you are home.

A shorter way exists and is not taken: the console can switch a device's key expiry off. It removes the check that D7 asked for, on the device that holds the signing key.

## How to know it worked

- `tailscale status --json` shows `Self.KeyExpiry` about 90 days ahead and `BackendState` `Running` after `-Connect`.
- `tailscale lock status` shows nothing locked out, and the laptop's `Node signature` still carries its own key as `WrappingPubkey`.
- The policy needed no change (`just tofu tailscale plan` shows none), because the address is the same.

## Sources read on 2026-12-10

The client's source at v1.102.4 and v1.106.4: `control/controlclient/direct.go` (`doLogin`), `tka/sig.go` (`ResignNKS`, `SigRotation`), `ipn/ipnlocal/tailnet-lock.go` (`TailnetLockSign`, the signatures of `lock init`), `cmd/tailscale/cli/up.go`, `cmd/tailscale/cli/login.go`, and the Android client's tailnet-lock settings view. The vendor's pages on Tailnet Lock (kb/1226) and on addresses (kb/1033). `local.go` was read in part.
