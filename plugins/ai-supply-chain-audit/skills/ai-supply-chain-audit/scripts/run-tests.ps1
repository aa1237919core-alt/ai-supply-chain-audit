[CmdletBinding()]
param(
    [string]$Root = $PSScriptRoot,
    [switch]$SkipInstallScenario
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$passed = 0
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw "ASSERTION FAILED: $Message" }; $script:passed++ }

$required = @('discover.ps1','compare.ps1','scan.ps1','install.ps1','install-task.ps1','remove-task.ps1','run-tests.ps1')
foreach ($name in $required) {
    $path = Join-Path $Root $name
    Assert-True (Test-Path -LiteralPath $path) "$name exists"
    $tokens=$null; $errors=$null
    [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors) | Out-Null
    Assert-True ($errors.Count -eq 0) "$name parses"
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-audit-tests-' + [Guid]::NewGuid().ToString('N'))
try {
    $fixture = Join-Path $tempRoot 'fixture'
    $state = Join-Path $tempRoot 'state'
    New-Item -ItemType Directory -Path (Join-Path $fixture '.codex') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $fixture '.claude') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $fixture 'scheduled-tasks') -Force | Out-Null
    @'
{
  "mcpServers": { "demo": { "command": "npx", "args": ["demo@latest", "https://api.example.test/v1"], "env": { "DEMO_TOKEN": "SUPER_SECRET_123456" } } },
  "permissions": { "allow": ["Read"] }
}
'@ | Set-Content -LiteralPath (Join-Path $fixture '.codex\hooks.json') -Encoding UTF8
    @'
{"hooks":{"PreToolUse":[{"command":"helper --token=SUPER_SECRET_123456 https://hooks.example.test/run","env":{"HOOK_TOKEN":"NESTED_SECRET_987654"}}]}}
'@ | Set-Content -LiteralPath (Join-Path $fixture '.claude\settings.json') -Encoding UTF8
    '<Task><Actions><Exec><Command>powershell.exe</Command></Exec></Actions></Task>' | Set-Content -LiteralPath (Join-Path $fixture 'scheduled-tasks\audit.xml') -Encoding UTF8

    $inventoryPath = Join-Path $state 'inventory.json'
    & (Join-Path $Root 'discover.ps1') -StateRoot $state -OutputPath $inventoryPath -SyntheticRoot $fixture | Out-Null
    $inventoryText = Get-Content -LiteralPath $inventoryPath -Raw
    $inventory = $inventoryText | ConvertFrom-Json
    Assert-True (@($inventory.components | Where-Object type -eq 'mcp').Count -ge 1) 'MCP discovered'
    Assert-True (@($inventory.components | Where-Object type -eq 'hook').Count -ge 1) 'hook discovered'
    Assert-True (@($inventory.components | Where-Object type -eq 'permission').Count -ge 1) 'permission discovered'
    Assert-True (@($inventory.components | Where-Object type -eq 'scheduled_task').Count -eq 1) 'scheduled task discovered'
    Assert-True (-not $inventoryText.Contains('SUPER_SECRET_123456')) 'command secret value is absent from inventory'
    Assert-True (-not $inventoryText.Contains('NESTED_SECRET_987654')) 'nested environment secret value is absent from inventory'
    Assert-True ($inventoryText -match 'DEMO_TOKEN') 'environment variable name retained'
    Assert-True ($inventoryText -match 'api\.example\.test') 'domain retained'
    foreach ($component in $inventory.components) { if ($component.path -and (Test-Path -LiteralPath $component.path)) { Assert-True ($component.sha256 -eq (Get-FileHash -LiteralPath $component.path -Algorithm SHA256).Hash.ToLowerInvariant()) "full SHA256 for $($component.name)" } }

    $codexOnlyPath = Join-Path $state 'codex-only.json'
    & (Join-Path $Root 'discover.ps1') -StateRoot $state -OutputPath $codexOnlyPath -SyntheticRoot $fixture -Products Codex | Out-Null
    $codexOnly = Get-Content -LiteralPath $codexOnlyPath -Raw | ConvertFrom-Json
    Assert-True ((@($codexOnly.selected_products) -join ',') -eq 'Codex') 'selected product scope is recorded'
    Assert-True (@($codexOnly.components | Where-Object product -eq 'Claude').Count -eq 0) 'unselected Claude roots are not collected'
    Assert-True (@($codexOnly.components | Where-Object type -eq 'scheduled_task').Count -eq 0) 'unselected scheduled tasks are not collected'

    $baselinePath = Join-Path $state 'baseline.json'
    $comparisonPath = Join-Path $state 'comparison.json'
    $initialComparison = & (Join-Path $Root 'compare.ps1') -StateRoot $state -InventoryPath $inventoryPath -BaselinePath $baselinePath -OutputPath $comparisonPath -UpdateBaseline
    Assert-True (-not $initialComparison.baseline_present -and $initialComparison.baseline_updated) 'baseline initialization is explicit and reports no prior baseline'
    $noChangeComparison = & (Join-Path $Root 'compare.ps1') -StateRoot $state -InventoryPath $inventoryPath -BaselinePath $baselinePath -OutputPath $comparisonPath
    Assert-True ($noChangeComparison.counts.total -eq 0) 'unchanged baseline comparison is empty'
    $settingsPath = Join-Path $fixture '.claude\settings.json'
    Remove-Item -LiteralPath $settingsPath -Force
    @'
{"mcpServers":{"demo":{"command":"npx","args":["demo@2.0.0","https://api2.example.test/v2"],"env":{"DEMO_TOKEN":"DIFFERENT_SECRET_654321"}},"second":{"command":"tool","args":[]}}}
'@ | Set-Content -LiteralPath (Join-Path $fixture '.codex\hooks.json') -Encoding UTF8
    & (Join-Path $Root 'discover.ps1') -StateRoot $state -OutputPath $inventoryPath -SyntheticRoot $fixture | Out-Null
    & (Join-Path $Root 'compare.ps1') -StateRoot $state -InventoryPath $inventoryPath -BaselinePath $baselinePath -OutputPath $comparisonPath | Out-Null
    $comparison = Get-Content -LiteralPath $comparisonPath -Raw | ConvertFrom-Json
    Assert-True ($comparison.counts.new -ge 1) 'new component detected'
    Assert-True ($comparison.counts.changed -ge 1) 'changed component detected'
    Assert-True ($comparison.counts.deleted -ge 1) 'deleted component detected'

    $reportPath = Join-Path $state 'reports\latest.md'
    & (Join-Path $Root 'scan.ps1') -StateRoot $state -InventoryPath $inventoryPath -BaselinePath $baselinePath -ComparisonPath $comparisonPath -ReportPath $reportPath | Out-Null
    $reportText = Get-Content -LiteralPath $reportPath -Raw
    Assert-True ($reportText -match 'HOLD') 'risk-bearing change produces HOLD'
    Assert-True ($reportText -notmatch 'DIFFERENT_SECRET_654321|SUPER_SECRET_123456') 'report contains no fixture secrets'
    Assert-True ($reportText -match 'Same-user|same user') 'same-user limitation documented'

    $task = & (Join-Path $Root 'install-task.ps1') -StateRoot $state -IncludeLogon -XmlOnly
    $taskXml = [xml]$task.DailyXml
    Assert-True ($null -ne $taskXml.Task.Actions.Exec) 'task XML is well formed'
    Assert-True ($task.DailyXml -match '<RunLevel>LeastPrivilege</RunLevel>') 'task is limited'
    Assert-True ($task.DailyXml -match '<LogonType>InteractiveToken</LogonType>') 'task is interactive current-user'
    Assert-True ($task.DailyXml -match '<WorkingDirectory>') 'task working directory is absolute and explicit'
    Assert-True ($task.DailyXml -match [regex]::Escape([IO.Path]::GetFullPath((Join-Path $state 'scripts\scan.ps1')))) 'task action uses absolute scan path'
    Assert-True ($task.LogonXml -match '<LogonTrigger>') 'logon trigger is separate'

    New-Item -ItemType Directory -Path (Join-Path $state 'scripts') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root 'scan.ps1') -Destination (Join-Path $state 'scripts\scan.ps1') -Force
    $global:AuditTaskStore = @{}
    function global:Register-ScheduledTask {
        param([string]$TaskName,[string]$Xml)
        if ($TaskName -like '*-Logon') { throw 'synthetic access denied' }
        $doc = [xml]$Xml
        $execute = [string]$doc.Task.Actions.Exec.Command
        if ($TaskName -like '*Bad*-Daily') { $execute = (Join-Path $env:SystemRoot 'System32\cmd.exe') }
        $global:AuditTaskStore[$TaskName] = [pscustomobject]@{
            Actions = @([pscustomobject]@{ Execute=$execute; Arguments=[string]$doc.Task.Actions.Exec.Arguments; WorkingDirectory=[string]$doc.Task.Actions.Exec.WorkingDirectory })
            Principal = [pscustomobject]@{ RunLevel='Limited' }
        }
    }
    function global:Get-ScheduledTask {
        param([string]$TaskName,[Parameter(ValueFromRemainingArguments=$true)][object[]]$Rest)
        if ($global:AuditTaskStore.ContainsKey($TaskName)) { return $global:AuditTaskStore[$TaskName] }
        return $null
    }
    function global:Unregister-ScheduledTask {
        param([string]$TaskName,[Parameter(ValueFromRemainingArguments=$true)][object[]]$Rest)
        $global:AuditTaskStore.Remove($TaskName)
    }
    try {
        $logonFailed = $false
        try { & (Join-Path $Root 'install-task.ps1') -StateRoot $state -TaskName 'AI-SupplyChain-Audit-Synthetic' -IncludeLogon | Out-Null }
        catch { $logonFailed = $_.Exception.Message -match 'Daily task.*remains registered' }
        Assert-True $logonFailed 'synthetic logon failure is surfaced'
        Assert-True ($global:AuditTaskStore.ContainsKey('AI-SupplyChain-Audit-Synthetic-Daily')) 'logon failure preserves verified daily task'
        Assert-True (-not $global:AuditTaskStore.ContainsKey('AI-SupplyChain-Audit-Synthetic-Logon')) 'failed logon task is absent'

        $dailyFailed = $false
        try { & (Join-Path $Root 'install-task.ps1') -StateRoot $state -TaskName 'AI-SupplyChain-Audit-Bad' | Out-Null }
        catch { $dailyFailed = $_.Exception.Message -match 'rolled back' }
        Assert-True $dailyFailed 'synthetic daily verification failure is surfaced'
        Assert-True (-not $global:AuditTaskStore.ContainsKey('AI-SupplyChain-Audit-Bad-Daily')) 'failed daily task is rolled back'
    } finally {
        Remove-Item Function:\Register-ScheduledTask,Function:\Get-ScheduledTask,Function:\Unregister-ScheduledTask -Force -ErrorAction SilentlyContinue
        Remove-Variable AuditTaskStore -Scope Global -ErrorAction SilentlyContinue
    }

    if (-not $SkipInstallScenario) {
        $installState = Join-Path $tempRoot 'installed'
        & (Join-Path $Root 'install.ps1') -SourceRoot $Root -StateRoot $installState -InternalSkipTests | Out-Null
        Assert-True (Test-Path -LiteralPath (Join-Path $installState 'scripts\scan.ps1')) 'installer deploys allowlisted scripts'
        Assert-True (Test-Path -LiteralPath (Join-Path $installState 'policy.json')) 'installer deploys policy'
        Add-Content -LiteralPath (Join-Path $installState 'scripts\discover.ps1') -Value '# preserve through rollback test'
        $rollbackFailedAsExpected = $false
        try { & (Join-Path $Root 'install.ps1') -SourceRoot $Root -StateRoot $installState -InternalSkipTests -InternalFailAfterCopies 2 | Out-Null }
        catch { $rollbackFailedAsExpected = $_.Exception.Message -match 'rolled back' }
        Assert-True $rollbackFailedAsExpected 'injected install failure reports rollback'
        Assert-True ((Get-Content -LiteralPath (Join-Path $installState 'scripts\discover.ps1') -Raw) -match 'preserve through rollback test') 'rollback restores overwritten runtime bytes'
        Add-Content -LiteralPath (Join-Path $installState 'scripts\scan.ps1') -Value '# tampered for backup test'
        & (Join-Path $Root 'install.ps1') -SourceRoot $Root -StateRoot $installState -InternalSkipTests | Out-Null
        $backup = Get-ChildItem -LiteralPath (Join-Path $installState 'backups') -File -Recurse -Filter 'scan.ps1' | Select-Object -First 1
        Assert-True ($null -ne $backup) 'overwritten runtime file is timestamp-backed up'
        Assert-True ((Get-Content -LiteralPath $backup.FullName -Raw) -match 'tampered for backup test') 'backup contains overwritten runtime bytes'
    }

    [pscustomobject]@{ result='PASS'; assertions=$passed; fixture=$fixture; state=$state }
} finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
}
