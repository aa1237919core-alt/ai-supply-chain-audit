[CmdletBinding()]
param(
    [string]$StateRoot = (Join-Path $env:LOCALAPPDATA 'AI-SupplyChain-Audit'),
    [string]$InventoryPath,
    [string]$BaselinePath,
    [string]$ComparisonPath,
    [string]$ReportPath,
    [string]$StatePath,
    [string]$SyntheticRoot,
    [ValidateSet('Codex','Claude','OpenCode','Gemini','VSCode','Audit','ScheduledTasks')]
    [string[]]$Products = @('Codex','Claude','OpenCode','Gemini','VSCode','Audit','ScheduledTasks'),
    [string[]]$AdditionalRoots = @(),
    [switch]$ChangedOnly,
    [switch]$RunPipeline
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not $InventoryPath) { $InventoryPath = Join-Path $StateRoot 'inventory.json' }
if (-not $BaselinePath) { $BaselinePath = Join-Path $StateRoot 'baseline.json' }
if (-not $ComparisonPath) { $ComparisonPath = Join-Path $StateRoot 'comparison.json' }
if (-not $ReportPath) { $ReportPath = Join-Path $StateRoot 'reports\latest.md' }
if (-not $StatePath) { $StatePath = Join-Path $StateRoot 'state\last-run.json' }

if ($RunPipeline) {
    & (Join-Path $PSScriptRoot 'discover.ps1') -StateRoot $StateRoot -OutputPath $InventoryPath -SyntheticRoot $SyntheticRoot -Products $Products -AdditionalRoots $AdditionalRoots | Out-Null
    & (Join-Path $PSScriptRoot 'compare.ps1') -StateRoot $StateRoot -InventoryPath $InventoryPath -BaselinePath $BaselinePath -OutputPath $ComparisonPath | Out-Null
}
if (-not (Test-Path -LiteralPath $InventoryPath)) { throw "Inventory not found; run discover.ps1 or use -RunPipeline: $InventoryPath" }
if (-not (Test-Path -LiteralPath $ComparisonPath)) { & (Join-Path $PSScriptRoot 'compare.ps1') -StateRoot $StateRoot -InventoryPath $InventoryPath -BaselinePath $BaselinePath -OutputPath $ComparisonPath | Out-Null }

$comparison = Get-Content -LiteralPath $ComparisonPath -Raw | ConvertFrom-Json
$changes = @($comparison.changes)
$signals = New-Object Collections.Generic.List[object]
foreach ($change in $changes) {
    $item = if ($null -ne $change.after) { $change.after } else { $change.before }
    $severity = 'INFO'; $reason = 'inventory_change'
    $combined = "$($item.command) $($item.value) $($item.name)"
    if ($change.kind -eq 'new' -and $item.type -in @('hook','mcp','scheduled_task')) { $severity='HOLD'; $reason='new_auto_execution_entrypoint' }
    elseif ($item.type -eq 'permission' -and $combined -match '(?i)danger|bypass|never|full.?access|allow') { $severity='HOLD'; $reason='permission_or_security_control_change' }
    elseif ($combined -match '(?i)(?:@latest|\bmain\b|\bmaster\b)' -and $item.auto_execution_event) { $severity='HOLD'; $reason='mutable_reference_with_auto_execution' }
    elseif ($change.kind -eq 'changed' -and $item.type -in @('hook','scheduled_task','deployed_file')) { $severity='HOLD'; $reason='changed_trusted_entrypoint' }
    $signals.Add([pscustomobject][ordered]@{ severity=$severity; reason=$reason; kind=$change.kind; type=$item.type; product=$item.product; name=$item.name; id=$item.id }) | Out-Null
}
$signalArray = $signals.ToArray()
$verdict = if (-not $comparison.baseline_present) { 'NO_BASELINE' } elseif (@($signalArray | Where-Object severity -eq 'HOLD').Count -gt 0) { 'HOLD' } else { 'PASS' }

$lines = New-Object Collections.Generic.List[string]
$lines.Add('# AI Supply Chain Audit') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("- Verdict: **$verdict**") | Out-Null
$lines.Add("- Generated (UTC): $([DateTime]::UtcNow.ToString('o'))") | Out-Null
$lines.Add("- Changes: new=$($comparison.counts.new), changed=$($comparison.counts.changed), deleted=$($comparison.counts.deleted)") | Out-Null
$lines.Add('- Boundary: static inspection only; discovered plugins, hooks, MCPs, and commands were not executed.') | Out-Null
$lines.Add('- Limitation: a process running as the same user can alter monitored files and this audit state.') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Signals') | Out-Null
$visible = if ($ChangedOnly) { @($signalArray | Where-Object severity -ne 'INFO') } else { @($signalArray) }
if ($visible.Count -eq 0) { $lines.Add('- None.') | Out-Null }
else { foreach ($signal in $visible) { $lines.Add("- [$($signal.severity)] $($signal.reason): $($signal.kind) $($signal.type) $($signal.product) / $($signal.name) (id $($signal.id.Substring(0,12)))") | Out-Null } }
$reportParent = Split-Path -Parent $ReportPath
if ($reportParent) { New-Item -ItemType Directory -Path $reportParent -Force | Out-Null }
$lines | Set-Content -LiteralPath $ReportPath -Encoding UTF8
$state = [ordered]@{ schema_version=1; generated_at_utc=[DateTime]::UtcNow.ToString('o'); verdict=$verdict; counts=$comparison.counts; report=[IO.Path]::GetFullPath($ReportPath); same_user_tamper_resistant=$false }
$stateParent = Split-Path -Parent $StatePath
if ($stateParent) { New-Item -ItemType Directory -Path $stateParent -Force | Out-Null }
$state | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $StatePath -Encoding UTF8
$state
