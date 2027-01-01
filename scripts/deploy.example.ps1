# Copy this template to `deploy.ps1` (gitignored) in the repository root and customize paths locally.
# Never commit real LAN IPs, usernames, or SSH key paths into tracked files.

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path "$repoRoot\RareHunter")) {
    $repoRoot = $PSScriptRoot
}

# 0. Run mandatory static checks before deploying
python "$repoRoot\scripts\validate.py"
if ($LASTEXITCODE -ne 0) {
    throw "Validation failed; aborting deployment."
}

$addons = @("RareHunter", "HunterCoop", "GoblinFlip")
$localAddonsRoot = "D:\World of Warcraft\_forever_\Interface\AddOns"

Write-Host "[1/2] Syncing addons to local WoW client..." -ForegroundColor Cyan
foreach ($a in $addons) {
    New-Item -ItemType Directory -Force -Path "$localAddonsRoot\$a" | Out-Null
    Copy-Item -Path "$repoRoot\$a\*" -Destination "$localAddonsRoot\$a\" -Force
}

# Optional: Sync to partner's PC over LAN SSH (uncomment and configure in your gitignored deploy.ps1)
# $remoteHost = "user@<PARTNER_LAN_IP>"
# $sshKey     = "$HOME\.ssh\<PARTNER_SSH_KEY>"
# $remoteAddonsRoot = "D:\World of Warcraft\_forever_\Interface\AddOns"
# Write-Host "[2/2] Syncing addons to partner ($remoteHost)..." -ForegroundColor Cyan
# & $env:ComSpec /c "tar -cf - -C ""$repoRoot"" RareHunter HunterCoop GoblinFlip | ssh -i $sshKey -o BatchMode=yes $remoteHost ""tar -xf - -C \""$remoteAddonsRoot\"""""
# if ($LASTEXITCODE -ne 0) { throw "Remote SSH sync failed." }

Write-Host "Deployment complete! Run /reload in game." -ForegroundColor Green
