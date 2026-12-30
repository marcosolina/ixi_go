#Requires -Version 5.1
<#
.SYNOPSIS
    Writes the .env of the CS2 server on the mini PC, asking for each setting.

.DESCRIPTION
    Reads the server's current .env and the IxiGo stack's ~/ixigo/.env over SSH, then asks for each setting
    in turn. Enter keeps the value offered: the current one, or else the one copied from the stack's .env, or
    else the default. Type a new value to replace it, or "-" to leave the setting empty.

    Secrets are typed hidden and never printed: the prompt only says where the offered value comes from. The
    file goes to the server through SSH's standard input (never on a command line) and is readable by its
    owner only. Lines of the current .env that this script does not know are kept.

    Needs SSH access to the server with a key (no password prompt). See README.md for the settings.

.PARAMETER Server
    The mini PC's address.

.PARAMETER User
    The SSH user on the mini PC.

.PARAMETER Folder
    The folder of compose.yml on the mini PC; .env is written there.

.PARAMETER StackEnv
    The IxiGo stack's .env on the mini PC, the source of the settings shared with the other services.

.PARAMETER DryRun
    Asks for everything, then shows the file with every secret replaced by <set>, and writes nothing.

.EXAMPLE
    .\Set-ServerEnv.ps1

.EXAMPLE
    .\Set-ServerEnv.ps1 -Server 192.168.1.24 -User marco -Folder '~/ixi_go/docker'
#>
[CmdletBinding()]
param(
    [string]$Server = '192.168.1.24',
    [string]$User = 'marco',
    [string]$Folder = '~/ixi_go/docker',
    [string]$StackEnv = '~/ixigo/.env',
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$target = "$User@$Server"
$sshOptions = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10')

# KEY=value lines of a file on the server, surrounding quotes removed. A missing file gives no values.
function Read-RemoteEnv {
    param([string]$Path)
    $values = [ordered]@{}
    $lines = & ssh @sshOptions $target "cat $Path 2>/dev/null; exit 0"
    if ($LASTEXITCODE -ne 0) { throw "Cannot reach $target over SSH (exit code $LASTEXITCODE)" }
    foreach ($line in @($lines)) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
            $name = $Matches[1]
            $value = $Matches[2].Trim()
            if ($value.Length -ge 2 -and (($value[0] -eq '"' -and $value[-1] -eq '"') -or ($value[0] -eq "'" -and $value[-1] -eq "'"))) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            $values[$name] = $value
        }
    }
    return $values
}

function ConvertFrom-Secure {
    param([System.Security.SecureString]$Secure)
    return [System.Net.NetworkCredential]::new('', $Secure).Password
}

# The settings, in the order of the file. From: names in the stack's .env to copy the value from, the first
# one set wins. Pattern: what a value must look like. Confirm: a new value is typed twice.
$settings = @(
    @{ Name = 'CS2_GSLT'; Secret = $true; Pattern = '^[0-9A-Fa-f]{32}$'; Rule = '32 hexadecimal characters'
       Text = 'Game Server Login Token for app 730 (Steam). Empty: the server runs for the LAN only' }
    @{ Name = 'CS2_SERVER_PASSWORD'; Secret = $true; Confirm = $true; Pattern = '^[A-Za-z0-9]+$'; Rule = 'letters and digits only'
       Text = "The players' join password. Empty: the server asks for none" }
    @{ Name = 'CS2_RCON_PASSWORD'; Secret = $true; Confirm = $true; Pattern = '^[A-Za-z0-9]+$'; Rule = 'letters and digits only'
       From = @('IXIGO_RCON_PASSW', 'IXIGO_CSGO_PASSW')
       Text = 'RCON password: the one rcon-api uses, different from the join password' }
    @{ Name = 'IXIGO_PROFILE'; From = @('IXIGO_PROFILE'); Default = 'rasp,minipc'
       Text = "server-helper's Spring profiles" }
    @{ Name = 'IXIGO_CONFIG_SERVER_URI'; From = @('IXIGO_CONFIG_SERVER_URI')
       Text = 'Config Server address. Empty: server-helper does not start' }
    @{ Name = 'IXIGO_CONFIG_SERVER_USER'; Secret = $true; From = @('IXIGO_CONFIG_SERVER_USER')
       Text = 'Config Server user' }
    @{ Name = 'IXIGO_CONFIG_SERVER_PASSW'; Secret = $true; From = @('IXIGO_CONFIG_SERVER_PASSW')
       Text = 'Config Server password' }
    @{ Name = 'IXIGO_EUREKA_SERVER'; From = @('IXIGO_EUREKA_SERVER')
       Text = 'Eureka address. Empty: server-helper does not start' }
    @{ Name = 'EUREKA_INSTANCE_IP_ADDRESS'; From = @('HOST_ADDRESS'); Default = $Server
       Text = 'The address the gateway calls server-helper at (this mini PC)' }
    @{ Name = 'IXIGO_SECURITY_KEYS'; Secret = $true; From = @('IXIGO_SECURITY_KEYS')
       Text = 'The keys the IxiGo services sign their calls with: the same as theirs' }
    @{ Name = 'IXIGO_SECURITY_MODE'; From = @('IXIGO_SECURITY_MODE'); Default = 'watch'; Pattern = '^(watch|refuse)$'; Rule = 'watch or refuse'
       Text = 'Whether server-helper refuses calls without a signature, or only notes them' }
    @{ Name = 'IXIGO_GATEWAY_URL'; Default = "http://$($Server):8763/ixigoproxy"
       Text = 'The IxiGo gateway, for the events and the demo retry. Empty: none is sent' }
    @{ Name = 'COMPOSE_PROFILES'; Default = 'live'
       Text = '"live" adds the weekly jobs (Monday 17:30 restart, Tuesday 04:00 shutdown event). Empty: none' }
)

Write-Host "Reading the settings on $target ..."
$current = Read-RemoteEnv "$Folder/.env"
$stack = Read-RemoteEnv $StackEnv
& ssh @sshOptions $target "test -f $Folder/compose.yml"
if ($LASTEXITCODE -ne 0) {
    Write-Warning "There is no compose.yml in $Folder on $($Server): check -Folder (the .env goes beside compose.yml)."
}
if ($stack.Count -eq 0) {
    Write-Warning "$StackEnv on $Server could not be read: nothing will be offered from it."
}
Write-Host ''
Write-Host 'For each setting: Enter keeps the value offered, a new value replaces it, "-" leaves it empty.'

$result = [ordered]@{}

function Read-Setting {
    param([hashtable]$Setting)
    $name = $Setting.Name
    $isSecret = $Setting.ContainsKey('Secret') -and $Setting.Secret

    # The value offered, and where it comes from
    $offer = ''
    $source = ''
    if ($current.Contains($name) -and $current[$name] -ne '') {
        $offer = $current[$name]; $source = 'the current value'
    } else {
        if ($Setting.ContainsKey('From')) {
            foreach ($from in $Setting.From) {
                if ($stack.Contains($from) -and $stack[$from] -ne '') {
                    $offer = $stack[$from]; $source = "$from from $StackEnv"; break
                }
            }
        }
        if ($offer -eq '' -and $Setting.ContainsKey('Default')) {
            $offer = $Setting.Default; $source = 'the default'
        }
    }

    Write-Host ''
    Write-Host "$name" -ForegroundColor Cyan -NoNewline
    Write-Host ": $($Setting.Text)"
    if ($offer -eq '') {
        Write-Host '  Enter: leave it empty'
    } elseif ($isSecret) {
        Write-Host "  Enter: keep $source (hidden)"
    } else {
        Write-Host "  Enter: keep $source, $offer"
    }
    if ($isSecret -and $Setting.ContainsKey('From') -and $current.Contains($name) -and $current[$name] -ne '') {
        foreach ($from in $Setting.From) {
            if ($stack.Contains($from) -and $stack[$from] -ne '') {
                if ($stack[$from] -ne $current[$name]) {
                    Write-Warning "the current value differs from $from in $StackEnv"
                }
                break
            }
        }
    }

    while ($true) {
        if ($isSecret) {
            $typed = ConvertFrom-Secure (Read-Host -Prompt '  New value' -AsSecureString)
        } else {
            $typed = Read-Host -Prompt '  New value'
        }
        if ($null -eq $typed) { $typed = '' }
        $typed = $typed.Trim()
        if ($typed -eq '') { return $offer }
        if ($typed -eq '-') { return '' }
        if ($Setting.ContainsKey('Pattern') -and $typed -notmatch $Setting.Pattern) {
            Write-Warning "not accepted: $($Setting.Rule). Try again."
            continue
        }
        if ($typed -match '\s') {
            Write-Warning 'not accepted: no spaces. Try again.'
            continue
        }
        if ($Setting.ContainsKey('Confirm') -and $Setting.Confirm) {
            $again = ConvertFrom-Secure (Read-Host -Prompt '  Type it again' -AsSecureString)
            if ($again.Trim() -ne $typed) {
                Write-Warning 'the two values differ. Try again.'
                continue
            }
        }
        return $typed
    }
}

foreach ($setting in $settings) {
    $value = Read-Setting $setting
    if ($setting.Name -eq 'CS2_RCON_PASSWORD') {
        while ($value -ne '' -and $value -eq $result['CS2_SERVER_PASSWORD']) {
            Write-Warning 'the RCON password must differ from the join password (the server would refuse it).'
            $value = Read-Setting $setting
        }
    }
    $result[$setting.Name] = $value
}

# The file: the settings above, then the lines this script does not know, as they were
$known = $settings | ForEach-Object { $_.Name }
$lines = @("# CS2 server settings, written by Set-ServerEnv.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm'). See .env.example.")
foreach ($name in $result.Keys) { $lines += "$name=$($result[$name])" }
$others = @($current.Keys | Where-Object { $known -notcontains $_ })
if ($others.Count -gt 0) {
    $lines += ''
    $lines += '# Kept from the previous file'
    foreach ($name in $others) { $lines += "$name=$($current[$name])" }
}
$content = ($lines -join "`n") + "`n"

$secretNames = @($settings | Where-Object { $_.ContainsKey('Secret') -and $_.Secret } | ForEach-Object { $_.Name })
Write-Host ''
if ($DryRun) {
    Write-Host 'Dry run: the file would be (secrets shown as <set> or empty), nothing written:'
} else {
    $remote = "umask 077 && tr -d '\r' > $Folder/.env.new && mv $Folder/.env.new $Folder/.env && chmod 600 $Folder/.env"
    $content | & ssh @sshOptions $target $remote
    if ($LASTEXITCODE -ne 0) { throw "Writing $Folder/.env on $Server failed (exit code $LASTEXITCODE)" }
    Write-Host "Written $Folder/.env on $Server (readable by $User only):"
}
foreach ($name in $result.Keys) {
    $shown = if ($secretNames -contains $name) { if ($result[$name] -ne '') { '<set>' } else { '' } } else { $result[$name] }
    Write-Host ("  {0,-28} {1}" -f $name, $shown)
}
foreach ($name in $others) { Write-Host ("  {0,-28} (kept)" -f $name) }
if ($DryRun) { return }

Write-Host ''
Write-Host 'The server reads .env when its container is created. Restarting it disconnects every player.'
$answer = Read-Host -Prompt 'Restart the server now with these settings? (y/N)'
if ($answer -match '^(y|yes)$') {
    & ssh @sshOptions $target "cd $Folder && docker compose up -d"
    if ($LASTEXITCODE -ne 0) { throw "docker compose up failed on $Server (exit code $LASTEXITCODE)" }
    Write-Host "Started. Console: ssh $target docker logs -f cs2-server"
} else {
    Write-Host "Later, on $($Server): cd $Folder && docker compose up -d"
}
