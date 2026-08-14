[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [string]$StateRoot = (Join-Path $env:LOCALAPPDATA 'AI-SupplyChain-Audit'),
    [string]$TaskName = 'AI-SupplyChain-Audit',
    [switch]$IncludeLogon,
    [switch]$XmlOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Escape-Xml([string]$Value) { return [Security.SecurityElement]::Escape($Value) }
function New-TaskXml([string]$Name, [ValidateSet('Daily','Logon')]$TriggerKind) {
    $powerShell = (Get-Command powershell.exe -ErrorAction Stop).Source
    $scan = [IO.Path]::GetFullPath((Join-Path $StateRoot 'scripts\scan.ps1'))
    $working = [IO.Path]::GetFullPath($StateRoot)
    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File `"$scan`" -RunPipeline -ChangedOnly"
    $trigger = if ($TriggerKind -eq 'Daily') {
        '<CalendarTrigger><StartBoundary>2026-01-01T10:37:00</StartBoundary><Enabled>true</Enabled><ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger>'
    } else {
        "<LogonTrigger><Enabled>true</Enabled><Delay>PT3M</Delay><UserId>$(Escape-Xml $userId)</UserId></LogonTrigger>"
    }
    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Static, secret-safe AI supply-chain audit ($TriggerKind).</Description></RegistrationInfo>
  <Triggers>$trigger</Triggers>
  <Principals><Principal id="Author"><UserId>$(Escape-Xml $userId)</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><AllowHardTerminate>true</AllowHardTerminate><StartWhenAvailable>true</StartWhenAvailable><RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable><Enabled>true</Enabled><Hidden>false</Hidden><RunOnlyIfIdle>false</RunOnlyIfIdle><WakeToRun>false</WakeToRun><ExecutionTimeLimit>PT30M</ExecutionTimeLimit><Priority>7</Priority></Settings>
  <Actions Context="Author"><Exec><Command>$(Escape-Xml $powerShell)</Command><Arguments>$(Escape-Xml $arguments)</Arguments><WorkingDirectory>$(Escape-Xml $working)</WorkingDirectory></Exec></Actions>
</Task>
"@
}

$dailyName = "$TaskName-Daily"
$logonName = "$TaskName-Logon"
$dailyXml = New-TaskXml $dailyName 'Daily'
$logonXml = if ($IncludeLogon) { New-TaskXml $logonName 'Logon' } else { $null }
if ($XmlOnly) { [pscustomobject]@{ DailyName=$dailyName; DailyXml=$dailyXml; LogonName=if($IncludeLogon){$logonName}else{$null}; LogonXml=$logonXml }; return }
if (-not (Test-Path -LiteralPath (Join-Path $StateRoot 'scripts\scan.ps1'))) { throw "Deployed scan script not found under $StateRoot" }
if (-not (Test-Path -LiteralPath (Join-Path $StateRoot 'baseline.json'))) { throw "Reviewed baseline not found under $StateRoot. Run discover.ps1, review inventory.json, then run compare.ps1 -UpdateBaseline before scheduling." }
if (-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'ScheduledTasks module is unavailable.' }

function Assert-RegisteredTask([string]$Name) {
    $task = Get-ScheduledTask -TaskName $Name -ErrorAction Stop
    $action = @($task.Actions)[0]
    $expectedPowerShell = [IO.Path]::GetFullPath((Get-Command powershell.exe -ErrorAction Stop).Source)
    $expectedScan = [IO.Path]::GetFullPath((Join-Path $StateRoot 'scripts\scan.ps1'))
    $expectedWorking = [IO.Path]::GetFullPath($StateRoot)
    if ([IO.Path]::GetFullPath([string]$action.Execute) -ne $expectedPowerShell) { throw "Task verification failed for $Name`: unexpected executable." }
    if ([string]$action.Arguments -notlike "*$expectedScan*") { throw "Task verification failed for $Name`: scan path missing from arguments." }
    if ([IO.Path]::GetFullPath([string]$action.WorkingDirectory) -ne $expectedWorking) { throw "Task verification failed for $Name`: unexpected working directory." }
    if ([string]$task.Principal.RunLevel -notin @('Limited','LeastPrivilege')) { throw "Task verification failed for $Name`: task is not least privilege." }
    return $task
}

if (Get-ScheduledTask -TaskName $dailyName -ErrorAction SilentlyContinue) { throw "Task '$dailyName' already exists; remove it explicitly before replacement." }
$dailyCreated = $false
if ($PSCmdlet.ShouldProcess($dailyName, 'Register and verify current-user limited daily audit task')) {
    try {
        Register-ScheduledTask -TaskName $dailyName -Xml $dailyXml | Out-Null
        $dailyCreated = $true
        $null = Assert-RegisteredTask $dailyName
    } catch {
        $failure = $_.Exception.Message
        if ($dailyCreated) { Unregister-ScheduledTask -TaskName $dailyName -Confirm:$false -ErrorAction SilentlyContinue }
        throw "Daily task registration failed and the newly created task was rolled back: $failure"
    }
}
if ($IncludeLogon -and $PSCmdlet.ShouldProcess($logonName, 'Register and verify current-user limited logon audit task')) {
    if (Get-ScheduledTask -TaskName $logonName -ErrorAction SilentlyContinue) { throw "Daily task '$dailyName' remains registered, but logon task '$logonName' already exists." }
    $logonCreated = $false
    try {
        Register-ScheduledTask -TaskName $logonName -Xml $logonXml | Out-Null
        $logonCreated = $true
        $null = Assert-RegisteredTask $logonName
    } catch {
        $failure = $_.Exception.Message
        if ($logonCreated) { Unregister-ScheduledTask -TaskName $logonName -Confirm:$false -ErrorAction SilentlyContinue }
        throw "Daily task '$dailyName' remains registered, but logon task '$logonName' failed and was rolled back: $failure"
    }
}
[pscustomobject]@{ DailyTask=$dailyName; LogonTask=if($IncludeLogon){$logonName}else{$null}; RunLevel='Limited'; LogonType='InteractiveToken'; Verified=$true }
