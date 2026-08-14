[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [string]$SourceRoot = $PSScriptRoot,
    [string]$StateRoot = (Join-Path $env:LOCALAPPDATA 'AI-SupplyChain-Audit'),
    [switch]$InitializeBaseline,
    [switch]$InstallDailyTask,
    [switch]$IncludeLogonTask,
    [switch]$InternalSkipTests,
    [int]$InternalFailAfterCopies = 0
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$scriptNames = @('discover.ps1','compare.ps1','scan.ps1','install.ps1','install-task.ps1','remove-task.ps1','run-tests.ps1')
$sourceRootFull = [IO.Path]::GetFullPath($SourceRoot)
$stateRootFull = [IO.Path]::GetFullPath($StateRoot)
foreach ($name in $scriptNames) {
    $path = Join-Path $sourceRootFull $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required source file missing: $path" }
    $tokens=$null; $errors=$null
    [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors.Count -gt 0) { throw "PowerShell parse failed for $name`: $($errors[0].Message)" }
}
if (-not $InternalSkipTests) {
    & (Join-Path $sourceRootFull 'run-tests.ps1') -Root $sourceRootFull -SkipInstallScenario | Out-Null
    if (-not $?) { throw 'Pre-install synthetic tests failed.' }
}

$stage = Join-Path ([IO.Path]::GetTempPath()) ('ai-audit-install-' + [Guid]::NewGuid().ToString('N'))
$timestamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
$backupRoot = Join-Path $stateRootFull "backups\$timestamp"
$created = New-Object Collections.Generic.List[string]
$backedUp = New-Object Collections.Generic.List[object]
try {
    New-Item -ItemType Directory -Path (Join-Path $stage 'scripts') -Force | Out-Null
    foreach ($name in $scriptNames) { Copy-Item -LiteralPath (Join-Path $sourceRootFull $name) -Destination (Join-Path $stage "scripts\$name") }
    $policy = [ordered]@{
        schema_version=1; mode='static-ai-supply-chain-audit'
        boundaries=@('no plugin hook or MCP execution','no broad personal recursion','secret values are not retained')
        monitored=@('components','commands','hooks','mcps','permissions','domains','scheduled_tasks','deployed_files')
        same_user_tamper_resistant=$false
    }
    $policy | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $stage 'policy.json') -Encoding UTF8

    if ($PSCmdlet.ShouldProcess($stateRootFull, 'Install fixed audit runtime allowlist')) {
        New-Item -ItemType Directory -Path (Join-Path $stateRootFull 'scripts') -Force | Out-Null
        $deploy = @([pscustomobject]@{ Source=(Join-Path $stage 'policy.json'); Destination=(Join-Path $stateRootFull 'policy.json') })
        foreach ($name in $scriptNames) { $deploy += [pscustomobject]@{ Source=(Join-Path $stage "scripts\$name"); Destination=(Join-Path $stateRootFull "scripts\$name") } }
        $copyCount = 0
        foreach ($item in $deploy) {
            if (Test-Path -LiteralPath $item.Destination) {
                $relative = $item.Destination.Substring($stateRootFull.Length).TrimStart('\')
                $backup = Join-Path $backupRoot $relative
                New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
                Copy-Item -LiteralPath $item.Destination -Destination $backup -Force
                $backedUp.Add([pscustomobject]@{ Destination=$item.Destination; Backup=$backup }) | Out-Null
            } else { $created.Add($item.Destination) | Out-Null }
            Copy-Item -LiteralPath $item.Source -Destination $item.Destination -Force
            $copyCount++
            if ($InternalFailAfterCopies -gt 0 -and $copyCount -ge $InternalFailAfterCopies) { throw 'Injected deployment failure for synthetic rollback testing.' }
        }
    }
} catch {
    $failure = $_.Exception.Message
    $rollbackErrors = New-Object Collections.Generic.List[string]
    foreach ($item in $backedUp) {
        try { if (Test-Path -LiteralPath $item.Backup) { Copy-Item -LiteralPath $item.Backup -Destination $item.Destination -Force } }
        catch { $rollbackErrors.Add("$($item.Destination): $($_.Exception.Message)") | Out-Null }
    }
    foreach ($path in $created) {
        try { if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force } }
        catch { $rollbackErrors.Add("$path`: $($_.Exception.Message)") | Out-Null }
    }
    if ($rollbackErrors.Count -gt 0) { throw "Installation failed ($failure); rollback was incomplete: $($rollbackErrors -join '; ')" }
    throw "Installation failed and deployed runtime files were rolled back: $failure"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}

if ($InitializeBaseline) {
    & (Join-Path $stateRootFull 'scripts\discover.ps1') -StateRoot $stateRootFull | Out-Null
    & (Join-Path $stateRootFull 'scripts\compare.ps1') -StateRoot $stateRootFull -UpdateBaseline | Out-Null
}
if ($InstallDailyTask -or $IncludeLogonTask) {
    if (-not (Test-Path -LiteralPath (Join-Path $stateRootFull 'baseline.json'))) {
        throw 'Scheduling requires a reviewed baseline. Re-run with -InitializeBaseline only after reviewing inventory.json, or create the baseline manually.'
    }
    & (Join-Path $stateRootFull 'scripts\install-task.ps1') -StateRoot $stateRootFull -IncludeLogon:$IncludeLogonTask
}
[pscustomobject]@{ StateRoot=$stateRootFull; InstalledFiles=8; BackupRoot=if($backedUp.Count){$backupRoot}else{$null}; BaselineInitialized=[bool]$InitializeBaseline; DailyTaskRequested=[bool]($InstallDailyTask -or $IncludeLogonTask); LogonTaskRequested=[bool]$IncludeLogonTask }
