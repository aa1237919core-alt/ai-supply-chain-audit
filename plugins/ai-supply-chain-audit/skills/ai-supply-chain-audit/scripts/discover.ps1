[CmdletBinding()]
param(
    [string]$StateRoot = (Join-Path $env:LOCALAPPDATA 'AI-SupplyChain-Audit'),
    [string]$OutputPath,
    [string]$SyntheticRoot,
    [ValidateSet('Codex','Claude','OpenCode','Gemini','VSCode','Audit','ScheduledTasks')]
    [string[]]$Products = @('Codex','Claude','OpenCode','Gemini','VSCode','Audit','ScheduledTasks'),
    [string[]]$AdditionalRoots = @()
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not $OutputPath) { $OutputPath = Join-Path $StateRoot 'inventory.json' }

function Get-Sha256([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-StringSha256([string]$Value) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))) -replace '-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Redact-Text([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $value = $Text
    $patterns = @(
        '(?i)(["'']?[A-Za-z0-9_]*(?:api[_-]?key|token|secret|password|passwd|authorization)[A-Za-z0-9_]*["'']?\s*[=:]\s*["'']?)([^"''\s,;}]+)',
        '(?i)\b(bearer\s+)[A-Za-z0-9._~+/=-]{8,}',
        '\b(?:sk|ghp|github_pat|xox[baprs])[-_][A-Za-z0-9_-]{8,}\b'
    )
    $value = [regex]::Replace($value, $patterns[0], '$1<redacted>')
    $value = [regex]::Replace($value, $patterns[1], '$1<redacted>')
    $value = [regex]::Replace($value, $patterns[2], '<redacted>')
    return $value
}

function Get-Domains([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return @() }
    $result = @()
    foreach ($match in [regex]::Matches($Text, '(?i)\b(?:https?|wss?)://([a-z0-9.-]+)')) {
        $hostName = $match.Groups[1].Value.ToLowerInvariant().TrimEnd('.')
        if ($hostName -and $hostName -notmatch '^(localhost|127\.0\.0\.1|::1)$') { $result += $hostName }
    }
    return @($result | Sort-Object -Unique)
}

function Get-EnvNames($Value) {
    $names = @()
    if ($null -eq $Value) { return @() }
    if ($Value -is [Collections.IDictionary]) { $names += @($Value.Keys | ForEach-Object { [string]$_ }) }
    elseif ($Value -is [pscustomobject]) { $names += @($Value.PSObject.Properties.Name) }
    return @($names | Where-Object { $_ -match '^[A-Za-z_][A-Za-z0-9_]*$' } | Sort-Object -Unique)
}

$records = New-Object Collections.Generic.List[object]
function Add-Record {
    param(
        [string]$Product, [string]$Type, [string]$Name, [string]$Path,
        [string]$Source, [string]$Command, [string]$Value,
        [string[]]$Domains = @(), [string[]]$EnvNames = @(),
        [string]$AutoExecutionEvent = '', [string]$ExplicitHash
    )
    $normalizedPath = if ($Path) { [IO.Path]::GetFullPath($Path) } else { '' }
    $hash = if ($ExplicitHash) { $ExplicitHash } elseif ($normalizedPath) { Get-Sha256 $normalizedPath } else { $null }
    $safeCommand = Redact-Text $Command
    $safeValue = Redact-Text $Value
    $identity = "$Product|$Type|$Name|$normalizedPath|$Source"
    $records.Add([pscustomobject][ordered]@{
        id = Get-StringSha256 $identity
        product = $Product
        type = $Type
        name = $Name
        path = $normalizedPath
        source = $Source
        sha256 = $hash
        command = $safeCommand
        value = $safeValue
        domains = @($Domains | Sort-Object -Unique)
        env_names = @($EnvNames | Sort-Object -Unique)
        auto_execution_event = $AutoExecutionEvent
    }) | Out-Null
}

function Get-Product([string]$Path) {
    if ($Path -match '(?i)\\\.codex\\') { return 'Codex' }
    if ($Path -match '(?i)\\\.claude(?:\\|$)|Claude\\claude_desktop') { return 'Claude' }
    if ($Path -match '(?i)opencode') { return 'OpenCode' }
    if ($Path -match '(?i)\\\.gemini\\') { return 'Gemini CLI' }
    if ($Path -match '(?i)\\\.vscode\\|Code\\User') { return 'VS Code' }
    return 'AI Tooling'
}

function Walk-Json {
    param($Node, [string]$FilePath, [string]$JsonPath = '$', [string]$Product)
    if ($null -eq $Node) { return }
    if ($Node -is [Collections.IDictionary]) {
        $properties = @($Node.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Key; Value = $_.Value } })
    }
    elseif ($Node -is [pscustomobject]) { $properties = @($Node.PSObject.Properties) }
    elseif ($Node -is [Collections.IEnumerable] -and $Node -isnot [string]) {
        $index = 0
        foreach ($item in $Node) { Walk-Json $item $FilePath "$JsonPath[$index]" $Product; $index++ }
        return
    }
    else { return }

    foreach ($property in $properties) {
        $name = [string]$property.Name
        $value = $property.Value
        $nextPath = "$JsonPath.$name"
        if ($name -match '^(?i)mcpServers?$' -and $null -ne $value) {
            foreach ($server in @($value.PSObject.Properties)) {
                $command = ''
                $envNames = @()
                if ($server.Value) {
                    $commandPart = $server.Value.command
                    $argsPart = @($server.Value.args)
                    $command = (@($commandPart) + $argsPart | Where-Object { $null -ne $_ }) -join ' '
                    $envNames = Get-EnvNames $server.Value.env
                }
                Add-Record $Product 'mcp' $server.Name $FilePath "$nextPath.$($server.Name)" $command '' (Get-Domains $command) $envNames 'client_start'
            }
        }
        elseif ($name -match '(?i)hook' -and $null -ne $value) {
            $serialized = $value | ConvertTo-Json -Depth 20 -Compress
            # The hook structure may contain arbitrary environment values. Record its
            # full-file hash and derived domains, while commands are collected by the
            # recursive command branch below; never persist the raw hook object.
            Add-Record $Product 'hook' $nextPath $FilePath $nextPath '' '' (Get-Domains $serialized) @() 'configured_event'
        }
        elseif ($name -match '(?i)command|executable' -and $value -is [string]) {
            Add-Record $Product 'command' $nextPath $FilePath $nextPath ([string]$value) '' (Get-Domains ([string]$value)) @() ''
        }
        elseif ($name -match '(?i)permission|approval|sandbox|danger|trust|allow|deny') {
            $serialized = if ($value -is [string] -or $value -is [ValueType]) { [string]$value } else { $value | ConvertTo-Json -Depth 10 -Compress }
            Add-Record $Product 'permission' $nextPath $FilePath $nextPath '' $serialized (Get-Domains $serialized) @() ''
        }
        Walk-Json $value $FilePath $nextPath $Product
    }
}

function Inspect-Config([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $product = Get-Product $Path
    $text = [IO.File]::ReadAllText($Path)
    Add-Record $product 'component' ([IO.Path]::GetFileName($Path)) $Path 'config_file' '' '' (Get-Domains $text) @() ''
    if ([IO.Path]::GetExtension($Path) -match '(?i)^\.(json|jsonc)$') {
        try {
            $jsonText = if ($Path -match '(?i)\.jsonc$') { [regex]::Replace($text, '(?m)^\s*//.*$', '') } else { $text }
            Walk-Json ($jsonText | ConvertFrom-Json) $Path '$' $product
        } catch {
            Add-Record $product 'parse_error' ([IO.Path]::GetFileName($Path)) $Path 'json_parse' '' 'invalid_json' @() @() ''
        }
    }
    elseif ([IO.Path]::GetExtension($Path) -match '(?i)^\.(toml|yaml|yml)$') {
        $section = ''
        foreach ($line in ($text -split "`r?`n")) {
            if ($line -match '^\s*\[([^]]+)\]') { $section = $Matches[1]; continue }
            if ($line -match '^\s*([A-Za-z0-9_.-]+)\s*[:=]\s*(.+?)\s*$') {
                $key = $Matches[1]; $raw = $Matches[2].Trim().Trim('"', "'")
                $source = if ($section) { "$section.$key" } else { $key }
                if ($section -match '(?i)mcp' -and $key -match '(?i)command|args|url') { Add-Record $product 'mcp' $section $Path $source $raw '' (Get-Domains $raw) @() 'client_start' }
                elseif ($key -match '(?i)hook|command') { Add-Record $product 'command' $source $Path $source $raw '' (Get-Domains $raw) @() '' }
                elseif ($key -match '(?i)permission|approval|sandbox|danger|trust|allow|deny') { Add-Record $product 'permission' $source $Path $source '' $raw (Get-Domains $raw) @() '' }
            }
        }
    }
}

if ($SyntheticRoot) {
    $profileRoot = [IO.Path]::GetFullPath($SyntheticRoot)
    $roamingRoot = Join-Path $profileRoot 'AppData\Roaming'
    $localRoot = Join-Path $profileRoot 'AppData\Local'
}
else {
    $profileRoot = [Environment]::GetFolderPath('UserProfile')
    $roamingRoot = $env:APPDATA
    $localRoot = $env:LOCALAPPDATA
}

$configPaths = @()
if ($Products -contains 'Codex') { $configPaths += (Join-Path $profileRoot '.codex\config.toml'),(Join-Path $profileRoot '.codex\hooks.json') }
if ($Products -contains 'Claude') { $configPaths += (Join-Path $profileRoot '.claude\settings.json'),(Join-Path $profileRoot '.claude.json'),(Join-Path $roamingRoot 'Claude\claude_desktop_config.json') }
if ($Products -contains 'OpenCode') { $configPaths += (Join-Path $profileRoot '.config\opencode\opencode.json'),(Join-Path $profileRoot '.config\opencode\opencode.jsonc') }
if ($Products -contains 'Gemini') { $configPaths += (Join-Path $profileRoot '.gemini\settings.json') }
if ($Products -contains 'VSCode') { $configPaths += (Join-Path $roamingRoot 'Code\User\settings.json') }
foreach ($path in $configPaths) { Inspect-Config $path }

$manifestRoots = @()
if ($Products -contains 'Codex') { $manifestRoots += (Join-Path $profileRoot '.codex\plugins'),(Join-Path $profileRoot '.agents\skills') }
if ($Products -contains 'Claude') { $manifestRoots += (Join-Path $profileRoot '.claude\plugins') }
if ($Products -contains 'OpenCode') { $manifestRoots += (Join-Path $profileRoot '.config\opencode\plugins') }
if ($Products -contains 'VSCode') { $manifestRoots += (Join-Path $profileRoot '.vscode\extensions') }
$manifestRoots += @($AdditionalRoots | ForEach-Object { [IO.Path]::GetFullPath($_) })
foreach ($root in $manifestRoots) {
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
    Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -in @('package.json', 'plugin.json', 'SKILL.md', 'hooks.json') } |
        Select-Object -First 2500 | ForEach-Object {
            Add-Record (Get-Product $_.FullName) 'component' $_.Directory.Name $_.FullName 'extension_manifest' '' '' @() @() ''
            if ($_.Extension -eq '.json') { Inspect-Config $_.FullName }
        }
}

if (($Products -contains 'Audit') -and (Test-Path -LiteralPath $StateRoot -PathType Container)) {
    foreach ($name in @('policy.json', 'discover.ps1', 'compare.ps1', 'scan.ps1', 'install.ps1', 'install-task.ps1', 'remove-task.ps1', 'run-tests.ps1')) {
        $deployed = if ($name -eq 'policy.json') { Join-Path $StateRoot $name } else { Join-Path $StateRoot "scripts\$name" }
        if (Test-Path -LiteralPath $deployed -PathType Leaf) { Add-Record 'AI Supply Chain Audit' 'deployed_file' $name $deployed 'self_integrity' '' '' @() @() '' }
    }
}

if (($Products -contains 'ScheduledTasks') -and $SyntheticRoot) {
    $taskRoot = Join-Path $profileRoot 'scheduled-tasks'
    if (Test-Path -LiteralPath $taskRoot) {
        Get-ChildItem -LiteralPath $taskRoot -File -Filter '*.xml' | ForEach-Object {
            Add-Record 'Windows Task Scheduler' 'scheduled_task' $_.BaseName $_.FullName 'synthetic_task_definition' '' '' (Get-Domains ([IO.File]::ReadAllText($_.FullName))) @() 'scheduled'
        }
    }
}
elseif (($Products -contains 'ScheduledTasks') -and (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
    try {
        foreach ($task in @(Get-ScheduledTask -ErrorAction Stop)) {
            $actions = @($task.Actions)
            $isOwned = $task.TaskName -like 'AI-SupplyChain-Audit*'
            if (-not $isOwned) {
                $isOwned = @($actions | Where-Object { $_.Execute -and ([string]$_.Arguments -like "*$StateRoot*") }).Count -gt 0
            }
            if ($isOwned) {
                $definition = @($actions | ForEach-Object { "$($_.Execute) $($_.Arguments) cwd=$($_.WorkingDirectory)" }) -join '; '
                Add-Record 'Windows Task Scheduler' 'scheduled_task' $task.TaskName '' "TaskScheduler:$($task.TaskPath)" $definition '' @() @() 'scheduled' (Get-StringSha256 $definition)
            }
        }
    } catch {
        Add-Record 'Windows Task Scheduler' 'collection_error' 'scheduled_tasks' '' 'Get-ScheduledTask' '' 'unavailable' @() @() ''
    }
}

$ordered = @($records | Sort-Object id -Unique)
$inventory = [ordered]@{
    schema_version = 1
    generated_at_utc = [DateTime]::UtcNow.ToString('o')
    collection_mode = if ($SyntheticRoot) { 'synthetic' } else { 'local_bounded' }
    selected_products = @($Products)
    additional_root_count = @($AdditionalRoots).Count
    state_root = [IO.Path]::GetFullPath($StateRoot)
    limitations = @('Static discovery only; no plugin, hook, MCP, or discovered command was executed.', 'Same-user tampering can alter both monitored files and audit state.', 'Discovery is bounded to known AI-tool configuration and extension roots; absence is not proof of absence.')
    components = $ordered
}
$parent = Split-Path -Parent $OutputPath
if ($parent) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
$safeJson = Redact-Text ($inventory | ConvertTo-Json -Depth 30)
$safeJson | Set-Content -LiteralPath $OutputPath -Encoding UTF8
$safeJson | ConvertFrom-Json
