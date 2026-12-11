# A file share on the workstation (Node 2) for the home desktop: one folder,
# read and write, under one account of its own. Idempotent: every run
# converges the account, the folder, the share and the firewall rules, reads
# each one back, and prints only what it changed.
#
# Run in an elevated PowerShell:
#   powershell -ExecutionPolicy Bypass -File scripts\node2\share.ps1          switch on and check
#   ... -Check                                                               check only; changes nothing
#   ... -Off                                                                 close it; the share, the account and the block rules stay
#
# Design: exception X39 in docs/ARCHITECTURE.md (owner decision 2026-12-12);
# component docs/components/file-share.md.
#
# What the desktop reaches
#   The share Transfer, which is the folder F:\Transfer and nothing else,
#   with the account 'transfer': a local account that is in no group with
#   rights (no administrator, no Remote Desktop), is hidden from the sign-in
#   screen, and never signs in at the keyboard, so Windows makes no profile
#   for it. The first run asks for its password; it is typed by the owner
#   and stored nowhere but in Windows.
#   The share encrypts its traffic (SMB 3) and offers no offline copies.
#
# Who is admitted
#   As for Remote Desktop (rdp.ps1, X34): TCP 445 only from the desktop,
#   192.168.1.242, only to the workstation's two home addresses, only on a
#   Private network. Block rules turn away every other source on 139 and
#   445, IPv6 included; they win over any allow rule, so they hold when
#   Settings switches File and Printer Sharing on. Windows' own allow rules
#   on 139 and 445 are kept off.
#
# The rule names start with share-: pbs-vm.ps1 removes every homelab-* rule
# and rdp.ps1 every rdp-* rule that it does not manage itself.

[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Off
)

$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = @{ '*:ErrorAction' = 'Stop' }

# ---- settings -------------------------------------------------------------
$Desktop = '192.168.1.242'                          # the home desktop, wired to AP2's access port
$HomeAddresses = @('192.168.1.196', '192.168.1.197') # the workstation's dock port and Wi-Fi adapter
$ShareName = 'Transfer'
$SharePath = 'F:\Transfer'
$Account = 'transfer'
$AllowPorts = @('445')
$BlockPorts = @('139', '445')                       # SMB, and SMB over NetBIOS, which nothing here needs
# Groups the account must never be in: each gives it more than one folder.
# Administrators, Remote Desktop Users, Backup Operators, Remote Management
# Users, Hyper-V Administrators.
$ForbiddenGroups = @('S-1-5-32-544', 'S-1-5-32-555', 'S-1-5-32-551', 'S-1-5-32-580', 'S-1-5-32-578')
$HideKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
$UacKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
# Every IPv6 source. The firewall refuses '::/0' (measured 2026-10-19) and
# reads this range back as written.
$AllIpv6 = '::-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff'
# ---------------------------------------------------------------------------

$changes = New-Object System.Collections.ArrayList
$problems = New-Object System.Collections.ArrayList
function Step($msg) { [void]$changes.Add($msg); Write-Host "change: $msg" }
function Note($msg) { Write-Host "note:   $msg" }
function Problem($msg) { [void]$problems.Add($msg); Write-Host "NOT OK: $msg" }
# A finding that matters while the share is open. Under -Off only a note:
# travel.ps1 -Away refuses the trip when this script fails, and none of
# these keeps the share from being closed.
function Finding($msg) { if ($Off) { Note $msg } else { Problem $msg } }

function ConvertTo-Number([string]$ip) {
    $b = [System.Net.IPAddress]::Parse($ip.Trim()).GetAddressBytes()
    return ([long]$b[0] * 16777216) + ([long]$b[1] * 65536) + ([long]$b[2] * 256) + [long]$b[3]
}
function ConvertFrom-Number([long]$n) {
    return "{0}.{1}.{2}.{3}" -f [math]::Floor($n / 16777216), ([math]::Floor($n / 65536) % 256), ([math]::Floor($n / 256) % 256), ($n % 256)
}
function Get-Value($key, $name) {
    if (-not (Test-Path $key)) { return $null }
    $item = Get-Item $key
    if ($item.GetValueNames() -notcontains $name) { return $null }
    return $item.GetValue($name)
}
function Get-List($list) { (@($list) | ForEach-Object { "$_".Trim() } | Sort-Object) -join ',' }
function Test-Rule($spec) {
    # Windows gives single addresses and ranges back as they were written
    # (measured 2026-10-19), so the lists are compared as text.
    $r = Get-NetFirewallRule -Name $spec.Name -ErrorAction SilentlyContinue
    if (-not $r) { return $false }
    if ("$($r.Enabled)" -ne 'True' -or "$($r.Direction)" -ne 'Inbound' -or "$($r.Action)" -ne $spec.Action -or "$($r.Profile)" -ne $spec.Profile) { return $false }
    $pf = $r | Get-NetFirewallPortFilter
    if ("$($pf.Protocol)" -ne 'TCP' -or (Get-List $pf.LocalPort) -ne (Get-List $spec.Ports)) { return $false }
    $af = $r | Get-NetFirewallAddressFilter
    if ((Get-List $af.LocalAddress) -ne (Get-List $spec.Local) -or (Get-List $af.RemoteAddress) -ne (Get-List $spec.Remote)) { return $false }
    if ((@(($r | Get-NetFirewallInterfaceFilter).InterfaceAlias) -join ',') -ne 'Any') { return $false }
    if ("$(($r | Get-NetFirewallApplicationFilter).Program)" -ne 'Any') { return $false }
    if ("$(($r | Get-NetFirewallServiceFilter).Service)" -ne 'Any') { return $false }
    return $true
}
function Set-Rule($spec) {
    if (Test-Rule $spec) { return }
    if ($Check) { Problem "firewall rule $($spec.Name) is missing or differs: $($spec.Display)"; return }
    Get-NetFirewallRule -Name $spec.Name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -Name $spec.Name -DisplayName $spec.Display -Description 'Managed by scripts/node2/share.ps1 (homelab-infra)' `
        -Direction Inbound -Action $spec.Action -Profile $spec.Profile -Protocol TCP -LocalPort $spec.Ports `
        -LocalAddress $spec.Local -RemoteAddress $spec.Remote | Out-Null
    # Read back: the fence is only as good as the rule that really exists.
    if (-not (Test-Rule $spec)) { throw "firewall rule $($spec.Name) is not in place after creating it" }
    Step "firewall: $($spec.Display)"
}
function Read-NewPassword {
    # Typed by the owner, twice, at this console. It never reaches a file,
    # the repository or a log.
    Write-Host ''
    Write-Host "The account '$Account' does not exist yet. Choose its password: the desktop types it once and may keep it."
    Write-Host 'It opens this one folder and nothing else. It is not shown while you type.'
    $first = Read-Host -AsSecureString 'Password'
    $second = Read-Host -AsSecureString 'Again'
    $a = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($first)
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($second)
    try {
        $same = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($a) -ceq [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b)
        $length = $first.Length
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($a)
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b)
    }
    if (-not $same) { throw 'The two passwords differ. Nothing was created; run again.' }
    if ($length -lt 12) { throw 'Use at least 12 characters: the desktop may store it. Nothing was created; run again.' }
    return $first
}

# ---- checks before anything changes -----------------------------------------
if ($Check -and $Off) { throw '-Check and -Off cannot be combined.' }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run this in an elevated PowerShell.' }
if (-not (Test-Path -LiteralPath (Split-Path -Qualifier $SharePath))) { throw "The drive of $SharePath is not there. Nothing was changed." }
$others = @(
    "0.0.0.0-$(ConvertFrom-Number ((ConvertTo-Number $Desktop) - 1))",
    "$(ConvertFrom-Number ((ConvertTo-Number $Desktop) + 1))-255.255.255.255",
    $AllIpv6
)
$qualified = "$env:COMPUTERNAME\$Account"

# ---- the server -----------------------------------------------------------------
$server = Get-Service LanmanServer
if ($server.Status -ne 'Running') { Finding "the file sharing service (LanmanServer) is $($server.Status): nothing is shared" }
$smb = Get-SmbServerConfiguration
if ($smb.EnableSMB1Protocol) { Finding 'SMB 1 is switched on: switch it off (Windows Features, SMB 1.0/CIFS File Sharing Support)' }
# With this value at 1, a local administrator's password opens the whole
# machine over the network (C$, the service manager). Never set here.
if ((Get-Value $UacKey 'LocalAccountTokenFilterPolicy') -eq 1) { Finding 'LocalAccountTokenFilterPolicy is 1: an administrator password from the desktop would open every drive and the service manager. Remove the value' }

# ---- the account ------------------------------------------------------------------
$user = Get-LocalUser -Name $Account -ErrorAction SilentlyContinue
if (-not $user) {
    if ($Check) { Problem "the account $Account does not exist" }
    elseif (-not $Off) {
        $password = Read-NewPassword
        New-LocalUser -Name $Account -Password $password -FullName 'File transfer' `
            -Description 'Opens the share Transfer from the home desktop; managed by scripts/node2/share.ps1 (homelab-infra)' `
            -PasswordNeverExpires -UserMayNotChangePassword -AccountNeverExpires | Out-Null
        $user = Get-LocalUser -Name $Account
        Step "account $Account created (in no group; it opens the share and nothing else)"
    }
}
if ($user) {
    if (-not $user.Enabled) { Finding "the account $Account is disabled: the desktop cannot open the share (Enable-LocalUser $Account)" }
    foreach ($sid in $ForbiddenGroups) {
        $group = Get-LocalGroup -SID $sid -ErrorAction SilentlyContinue
        if (-not $group) { continue }
        $member = @(Get-LocalGroupMember -SID $sid -ErrorAction SilentlyContinue | Where-Object { "$($_.SID)" -eq "$($user.SID)" })
        if ($member.Count -eq 0) { continue }
        if ($Check) { Problem "the account $Account is in the group $($group.Name): it reaches more than one folder"; continue }
        Remove-LocalGroupMember -SID $sid -Member $user.SID
        Step "account ${Account}: removed from $($group.Name)"
    }
    if ((Get-Value $HideKey $Account) -ne 0) {
        if ($Check) { Problem "the account $Account is shown on the sign-in screen" }
        else {
            if (-not (Test-Path $HideKey)) { New-Item -Path $HideKey -Force | Out-Null }
            New-ItemProperty -Path $HideKey -Name $Account -PropertyType DWord -Value 0 -Force | Out-Null
            Step "account ${Account}: hidden from the sign-in screen"
        }
    }
}

# ---- the folder and the share ---------------------------------------------------------
if (-not (Test-Path -LiteralPath $SharePath)) {
    if ($Check) { Problem "$SharePath does not exist" }
    elseif (-not $Off) { New-Item -ItemType Directory -Path $SharePath | Out-Null; Step "folder $SharePath created" }
}
if ($user -and (Test-Path -LiteralPath $SharePath)) {
    $acl = Get-Acl -LiteralPath $SharePath
    $grant = @($acl.Access | Where-Object {
            -not $_.IsInherited -and "$($_.AccessControlType)" -eq 'Allow' -and $_.IdentityReference.Value -eq $qualified -and
            ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Modify) -eq [Security.AccessControl.FileSystemRights]::Modify -and
            "$($_.InheritanceFlags)" -eq 'ContainerInherit, ObjectInherit'
        })
    if ($grant.Count -eq 0) {
        if ($Check) { Problem "$Account has no explicit Modify right on $SharePath" }
        elseif (-not $Off) {
            $rule = New-Object Security.AccessControl.FileSystemAccessRule($qualified, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow')
            $acl.AddAccessRule($rule)
            Set-Acl -LiteralPath $SharePath -AclObject $acl
            Step "folder ${SharePath}: $Account may read and write"
        }
    }
}
$share = Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue
if ($share -and $share.Path -ne $SharePath) {
    if ($Check) { Problem "the share $ShareName points at $($share.Path), not $SharePath" }
    else { Remove-SmbShare -Name $ShareName -Force; $share = $null; Step "share $ShareName removed: it pointed at another folder" }
}
if (-not $share -and $user -and (Test-Path -LiteralPath $SharePath) -and -not $Check -and -not $Off) {
    New-SmbShare -Name $ShareName -Path $SharePath -ChangeAccess $qualified -EncryptData $true -CachingMode None `
        -FolderEnumerationMode AccessBased -Description 'The home desktop''s transfer folder; managed by scripts/node2/share.ps1 (homelab-infra)' | Out-Null
    $share = Get-SmbShare -Name $ShareName
    Step "share $ShareName = $SharePath, for $Account only, encrypted"
}
if ($share) {
    if (-not $share.EncryptData -or "$($share.CachingMode)" -ne 'None') {
        if ($Check) { Problem "the share $ShareName is not encrypted or offers offline copies" }
        else { Set-SmbShare -Name $ShareName -EncryptData $true -CachingMode None -Force; Step "share ${ShareName}: encrypted, no offline copies" }
    }
    # Exactly one entry: the account, read and write. Anything else is taken away.
    foreach ($entry in @(Get-SmbShareAccess -Name $ShareName)) {
        if ($entry.AccountName -eq $qualified -and "$($entry.AccessControlType)" -eq 'Allow' -and "$($entry.AccessRight)" -eq 'Change') { continue }
        if ($Check) { Problem "the share $ShareName also admits $($entry.AccountName) ($($entry.AccessControlType) $($entry.AccessRight))"; continue }
        Revoke-SmbShareAccess -Name $ShareName -AccountName $entry.AccountName -Force | Out-Null
        Step "share ${ShareName}: $($entry.AccountName) removed"
    }
    $ours = @(Get-SmbShareAccess -Name $ShareName | Where-Object { $_.AccountName -eq $qualified -and "$($_.AccessControlType)" -eq 'Allow' -and "$($_.AccessRight)" -eq 'Change' })
    if ($ours.Count -eq 0 -and $user) {
        if ($Check) { Problem "the share $ShareName does not admit $Account" }
        else { Grant-SmbShareAccess -Name $ShareName -AccountName $qualified -AccessRight Change -Force | Out-Null; Step "share ${ShareName}: $Account may read and write" }
    }
}
elseif (-not $Off) { Problem "the share $ShareName does not exist" }

# ---- firewall ---------------------------------------------------------------------
# Windows' own allow rules on 139 and 445: File and Printer Sharing, remote
# service and event log management, Netlogon. None is wanted.
foreach ($pf in @(Get-NetFirewallPortFilter -All | Where-Object { "$($_.Protocol)" -eq 'TCP' -and (@($_.LocalPort) | Where-Object { $BlockPorts -contains "$_" }) })) {
    if ($pf.InstanceID -like 'share-*') { continue }
    $r = Get-NetFirewallRule -Name $pf.InstanceID -ErrorAction SilentlyContinue
    if (-not $r -or "$($r.Enabled)" -ne 'True' -or "$($r.Direction)" -ne 'Inbound' -or "$($r.Action)" -ne 'Allow') { continue }
    if ($Check) { Problem "the rule $($r.Name) ($($r.DisplayGroup)) is on: it admits port $(@($pf.LocalPort) -join ',') (the block rules still hold)"; continue }
    Disable-NetFirewallRule -Name $r.Name
    Step "firewall: rule $($r.Name) ($($r.DisplayGroup)) off"
}
$rules = @(
    @{ Name = 'share-others-tcp'; Display = "share: TCP $($BlockPorts -join ', ') from nobody but the desktop"; Action = 'Block'; Profile = 'Any'; Ports = $BlockPorts; Local = @('Any'); Remote = $others }
)
if (-not $Off) {
    $rules += @{ Name = 'share-desktop-tcp'; Display = "share: TCP $($AllowPorts -join ', ') from the desktop $Desktop, at home (X39)"; Action = 'Allow'; Profile = 'Private'; Ports = $AllowPorts; Local = $HomeAddresses; Remote = @($Desktop) }
}
foreach ($r in $rules) { Set-Rule $r }
foreach ($r in @(Get-NetFirewallRule -Name 'share-*' -ErrorAction SilentlyContinue)) {
    if (@($rules | ForEach-Object { $_.Name }) -contains $r.Name) { continue }
    if ($Check) { Problem "firewall rule $($r.Name) is not one this script wants"; continue }
    Remove-NetFirewallRule -Name $r.Name
    Step "firewall: rule removed: $($r.Name)"
}

# ---- what is really there ------------------------------------------------------------
if (-not $Off) {
    if (-not (Get-NetTCPConnection -State Listen -LocalPort 445 -ErrorAction SilentlyContinue)) { Problem 'nothing listens on TCP 445' }
    foreach ($a in $HomeAddresses) {
        $ip = Get-NetIPAddress -IPAddress $a -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $ip) { continue }
        $prof = Get-NetConnectionProfile -InterfaceIndex $ip.InterfaceIndex -ErrorAction SilentlyContinue
        if ("$($prof.NetworkCategory)" -ne 'Private') { Note "$a on '$($ip.InterfaceAlias)' is on the network '$($prof.Name)', which Windows treats as $($prof.NetworkCategory): the desktop is not admitted over it" }
    }
}

# ---- summary ----------------------------------------------------------------
Write-Host ''
$open = [bool](Get-NetFirewallRule -Name 'share-desktop-tcp' -ErrorAction SilentlyContinue)
if ($open) { Write-Host "Share open to the desktop $Desktop on a Private network: \\$($HomeAddresses[0])\$ShareName (or \\$($HomeAddresses[1])\$ShareName on Wi-Fi), user $qualified" }
else { Write-Host "Share closed: no allow rule; the block rules turn every source away. $(if ($share) { "The share $ShareName and the account stay." })" }
if ($changes.Count -eq 0 -and $problems.Count -eq 0) { Write-Host 'The file share matches the script. Nothing was changed.' }
elseif ($changes.Count -gt 0) { Write-Host "$($changes.Count) change(s)." }
if ($problems.Count -gt 0) {
    Write-Host "$($problems.Count) check(s) FAILED: the lines marked NOT OK above."
    exit 1
}
