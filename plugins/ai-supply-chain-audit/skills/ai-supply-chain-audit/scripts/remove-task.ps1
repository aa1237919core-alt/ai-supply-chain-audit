[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [string]$TaskName = 'AI-SupplyChain-Audit',
    [switch]$IncludeLogon
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'ScheduledTasks module is unavailable.' }
$names = @("$TaskName-Daily")
if ($IncludeLogon) { $names += "$TaskName-Logon" }
foreach ($name in $names) {
    $existing = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    if ($null -ne $existing -and $PSCmdlet.ShouldProcess($name, 'Unregister audit task')) { Unregister-ScheduledTask -TaskName $name -Confirm:$false }
}
