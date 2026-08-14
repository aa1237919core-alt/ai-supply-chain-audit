[CmdletBinding()]
param(
    [string]$StateRoot = (Join-Path $env:LOCALAPPDATA 'AI-SupplyChain-Audit'),
    [string]$InventoryPath,
    [string]$BaselinePath,
    [string]$OutputPath,
    [switch]$UpdateBaseline
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not $InventoryPath) { $InventoryPath = Join-Path $StateRoot 'inventory.json' }
if (-not $BaselinePath) { $BaselinePath = Join-Path $StateRoot 'baseline.json' }
if (-not $OutputPath) { $OutputPath = Join-Path $StateRoot 'comparison.json' }

function Read-Json([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json)
}

function Get-Signature($Component) {
    $stable = [ordered]@{
        product = $Component.product; type = $Component.type; name = $Component.name
        path = $Component.path; source = $Component.source; sha256 = $Component.sha256
        command = $Component.command; value = $Component.value
        domains = @($Component.domains | Sort-Object); env_names = @($Component.env_names | Sort-Object)
        auto_execution_event = $Component.auto_execution_event
    }
    return ($stable | ConvertTo-Json -Depth 10 -Compress)
}

$inventory = Read-Json $InventoryPath
if ($null -eq $inventory) { throw "Inventory not found: $InventoryPath" }
$baseline = Read-Json $BaselinePath
$changes = New-Object Collections.Generic.List[object]
if ($null -ne $baseline) {
    $old = @{}; $new = @{}
    foreach ($item in @($baseline.components)) { $old[[string]$item.id] = $item }
    foreach ($item in @($inventory.components)) { $new[[string]$item.id] = $item }
    foreach ($id in @($new.Keys | Sort-Object)) {
        if (-not $old.ContainsKey($id)) { $changes.Add([pscustomobject]@{ kind='new'; id=$id; type=$new[$id].type; product=$new[$id].product; name=$new[$id].name; before=$null; after=$new[$id] }) | Out-Null }
        elseif ((Get-Signature $old[$id]) -cne (Get-Signature $new[$id])) { $changes.Add([pscustomobject]@{ kind='changed'; id=$id; type=$new[$id].type; product=$new[$id].product; name=$new[$id].name; before=$old[$id]; after=$new[$id] }) | Out-Null }
    }
    foreach ($id in @($old.Keys | Sort-Object)) {
        if (-not $new.ContainsKey($id)) { $changes.Add([pscustomobject]@{ kind='deleted'; id=$id; type=$old[$id].type; product=$old[$id].product; name=$old[$id].name; before=$old[$id]; after=$null }) | Out-Null }
    }
}
$changeArray = $changes.ToArray()
$result = [ordered]@{
    schema_version = 1; generated_at_utc = [DateTime]::UtcNow.ToString('o')
    baseline_present = ($null -ne $baseline); baseline_updated = [bool]$UpdateBaseline
    counts = [ordered]@{ new=@($changeArray | Where-Object kind -eq 'new').Count; changed=@($changeArray | Where-Object kind -eq 'changed').Count; deleted=@($changeArray | Where-Object kind -eq 'deleted').Count; total=$changeArray.Count }
    changes = $changeArray
}
if ($UpdateBaseline) {
    $baselineParent = Split-Path -Parent $BaselinePath
    if ($baselineParent) { New-Item -ItemType Directory -Path $baselineParent -Force | Out-Null }
    Copy-Item -LiteralPath $InventoryPath -Destination $BaselinePath -Force
}
$parent = Split-Path -Parent $OutputPath
if ($parent) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
$result | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
$result
