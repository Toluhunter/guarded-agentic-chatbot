# Builds the backend image and re-pushes Phoenix (no official image on ECR Public, verified by
# a failed docker pull against it) into the ECR repos created by the target tier's first apply.
#
# Usage: scripts/push-images.ps1 [-Tag <tag>] [-Tier <tier>]
#   -Tag defaults to "latest", -Tier defaults to "tier1"
#
# Only touches Docker/ECR, plus writing the two deploy-images-*.tfvars files below. Never runs
# terraform apply itself, that's a separate, deliberate step.

param(
    [string]$Tag = "latest",
    [string]$Tier = "tier1"
)

$ErrorActionPreference = "Stop"

function Assert-LastExitCode($Message) {
    if ($LASTEXITCODE -ne 0) {
        throw $Message
    }
}

foreach ($bin in "docker", "aws", "terraform") {
    if (-not (Get-Command $bin -ErrorAction SilentlyContinue)) {
        throw "Missing dependency: $bin"
    }
}

$ScriptDir = $PSScriptRoot
$ProjectRoot = Split-Path $ScriptDir -Parent
$BackendDir = Join-Path $ProjectRoot "backend"
$InfraDir = Join-Path $ProjectRoot "infra/$Tier"

if (-not (Test-Path $InfraDir -PathType Container)) {
    throw "No such tier: $InfraDir"
}

# Pushed images get an arch suffix (e.g. "latest-arm64") distinct from anything local dev builds
# or pulls under a bare tag like "latest", so this script never clobbers a local Docker Compose
# image cache entry, regardless of what platform this script's host happens to be.
$BuildPlatform = "linux/arm64"
$ArchSuffix = $BuildPlatform.Split("/")[-1]
$PushTag = "${Tag}-${ArchSuffix}"

Write-Host "Reading ECR repo URLs from Terraform outputs..."
$AppRepo = (terraform -chdir=$InfraDir output -raw ecr_app_repository_url 2>$null)
$PhoenixRepo = (terraform -chdir=$InfraDir output -raw ecr_phoenix_repository_url 2>$null)

if ([string]::IsNullOrWhiteSpace($AppRepo) -or [string]::IsNullOrWhiteSpace($PhoenixRepo)) {
    throw "Couldn't read ECR repo URLs. Run 'terraform apply' in $InfraDir first " + `
          "(container_image and phoenix_image can stay blank on that first apply)."
}

# Both repos share the same registry, region is embedded in the URL itself rather than assumed
# from the caller's AWS CLI config, so this can't drift from whatever Terraform actually deployed.
$Registry = $AppRepo.Split("/")[0]
$Region = $Registry.Split(".")[3]

Write-Host "Logging in to $Registry..."
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $Registry
Assert-LastExitCode "docker login failed"

Write-Host "Checking arm64 emulation support (needed to build for Graviton)..."
docker run --rm --platform linux/arm64 busybox true 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Not registered yet, installing QEMU binfmt handlers for arm64..."
    docker run --privileged --rm tonistiigi/binfmt --install arm64
    Assert-LastExitCode "Failed to install arm64 binfmt handlers"
}

Write-Host "Building backend image for $BuildPlatform..."
docker build --platform $BuildPlatform -t "${AppRepo}:${PushTag}" $BackendDir
Assert-LastExitCode "docker build failed"

Write-Host "Pushing ${AppRepo}:${PushTag}..."
docker push "${AppRepo}:${PushTag}"
Assert-LastExitCode "docker push failed"

Write-Host "Resolving arizephoenix/phoenix:latest's $ArchSuffix digest..."
$ManifestJson = docker manifest inspect arizephoenix/phoenix:latest
Assert-LastExitCode "docker manifest inspect failed"
$Manifest = $ManifestJson | Out-String | ConvertFrom-Json
$PhoenixDigest = ($Manifest.manifests | Where-Object { $_.platform.architecture -eq $ArchSuffix -and $_.platform.os -eq "linux" }).digest

if ([string]::IsNullOrWhiteSpace($PhoenixDigest)) {
    throw "Couldn't resolve a $ArchSuffix digest for arizephoenix/phoenix:latest"
}

# Pulling by digest (rather than "arizephoenix/phoenix:latest") never touches the local :latest
# tag docker-compose.yml relies on for local dev, so this can't leave that tag pinned to the
# wrong architecture for a host running local dev afterward.
Write-Host "Pulling arizephoenix/phoenix@${PhoenixDigest}..."
docker pull "arizephoenix/phoenix@${PhoenixDigest}"
Assert-LastExitCode "docker pull failed"

Write-Host "Retagging and pushing ${PhoenixRepo}:${PushTag}..."
docker tag "arizephoenix/phoenix@${PhoenixDigest}" "${PhoenixRepo}:${PushTag}"
docker push "${PhoenixRepo}:${PushTag}"
Assert-LastExitCode "docker push failed"

$NoBastionTfvars = "deploy-images-no-bastion.tfvars"
$WithBastionTfvars = "deploy-images-with-bastion.tfvars"

@"
container_image = "${AppRepo}:${PushTag}"
phoenix_image   = "${PhoenixRepo}:${PushTag}"
enable_bastion  = false
"@ | Set-Content -Path (Join-Path $InfraDir $NoBastionTfvars) -NoNewline

@"
container_image = "${AppRepo}:${PushTag}"
phoenix_image   = "${PhoenixRepo}:${PushTag}"
enable_bastion  = true
"@ | Set-Content -Path (Join-Path $InfraDir $WithBastionTfvars) -NoNewline

Write-Host ""
Write-Host "Both images pushed. Wrote $(Join-Path $InfraDir $NoBastionTfvars) and $(Join-Path $InfraDir $WithBastionTfvars) (gitignored, same as any other *.tfvars in this tier)."
Write-Host "Showing what 'terraform apply' would change (read-only, not applying):"
terraform -chdir=$InfraDir plan -var-file=$NoBastionTfvars

Write-Host ""
Write-Host "When you're ready, apply whichever fits:"
Write-Host "  terraform -chdir=$InfraDir apply -var-file=$NoBastionTfvars    # workload only, leave it alone otherwise"
Write-Host "  terraform -chdir=$InfraDir apply -var-file=$WithBastionTfvars  # workload + SSM bastion for admin access"
