param(
    [Parameter(Mandatory = $true)][string]$Godot,
    [ValidateSet("all", "game", "map_editor", "asset_viewer")][string]$App = "all"
)
$ErrorActionPreference = "Stop"
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "../.."))
$logRoot = python (Join-Path $PSScriptRoot "run_godot.py") new-test-dir app-validation
if ($LASTEXITCODE -ne 0) { throw "Could not create the Godot log directory" }
Write-Output "Godot logs: $logRoot"
& (Join-Path $PSScriptRoot "Sync-Packages.ps1") -App $App | Tee-Object -FilePath (Join-Path $logRoot "sync.log")
$selected = if ($App -eq "all") { @("game", "map_editor", "asset_viewer") } else { @($App) }
foreach ($name in $selected) {
    $appRoot = Join-Path $repoRoot "apps/$name"
    foreach ($phase in @("import", "boot")) {
        $log = Join-Path $logRoot "$name-$phase.log"
        $arguments = @("--headless", "--path", $appRoot, "--log-file", "$log.engine")
        if ($phase -eq "import") { $arguments += @("--editor", "--import", "--quit") }
        else { $arguments += @("--", "--smoke-test") }
        $previous = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try { & $Godot @arguments *> $log } finally { $ErrorActionPreference = $previous }
        $exitCode = [int]$LASTEXITCODE
        $output = Get-Content -LiteralPath $log -Raw
        if ($exitCode -ne 0 -or $output -match 'SCRIPT ERROR|Parse Error|Failed to load script|Failed loading resource|Can.t load dependency') {
            throw "$name $phase failed. See $log"
        }
        if ($phase -eq "boot" -and $output -notmatch 'APP startup PASS') {
            throw "$name did not exercise the runtime package. See $log"
        }
    }
    Write-Output "$name import and actual application startup PASS"
}
