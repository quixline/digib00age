<#
.SYNOPSIS
    Build the digib00age Docker image and push it to GitHub Container Registry
    (GHCR), so other machines can install via setup.sh/setup.ps1 or a plain
    `docker pull` with no git or local build (see packaging/docker/README.txt).

.DESCRIPTION
    Run manually from the repo root on windy after testing locally - this is the
    only "release" step for Docker installs, there is no CI. Builds from the current
    working tree (same COPY pyproject.toml / COPY src/ context as docker-compose.yml's
    build:), tags it with the version you pass, and pushes that tag to
    ghcr.io/quixline/digib00age. :latest is only built and pushed with -Latest.

    One-time prerequisite: `docker login ghcr.io` with a GitHub Personal Access
    Token that has `write:packages` scope. GHCR is real TLS, so no
    insecure-registries setting is needed (unlike the old quixy-registry path).

.PARAMETER Tag
    Version tag for this build, e.g. "v1.1-beta". Required.

.EXAMPLE
    .\packaging\docker\publish.ps1 -Tag v1.1-beta
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Tag,

    # Also move :latest to this build. Off by default: the release compose file pins
    # a version tag, and moving :latest would upgrade (and one-way migrate the
    # database of) anyone still pulling :latest.
    [switch]$Latest
)

$ErrorActionPreference = "Stop"

$RepoRoot = Resolve-Path "$PSScriptRoot\..\.."
$Registry = "ghcr.io/quixline/digib00age"

Write-Host "Building $Registry`:$Tag ..."
$tags = @("-t", "${Registry}:$Tag")
if ($Latest) { $tags += @("-t", "${Registry}:latest") }
docker build -f "$PSScriptRoot\Dockerfile" @tags $RepoRoot
if (-not $?) { throw "docker build failed" }

Write-Host "Pushing ${Registry}:$Tag ..."
docker push "${Registry}:$Tag"
if (-not $?) {
    throw "docker push failed - if this is an auth error, run 'docker login ghcr.io' " +
          "with a PAT that has write:packages scope first."
}

if ($Latest) {
    Write-Host "Pushing ${Registry}:latest ..."
    docker push "${Registry}:latest"
    if (-not $?) { throw "docker push (latest) failed" }
}

Write-Host "Done. ${Registry}:$Tag$(if ($Latest) { " and :latest" }) is live on GHCR."
Write-Host "Remember: the GHCR package visibility must be set to Public (once) for anonymous pulls to work - Package settings on GitHub, Danger Zone."
