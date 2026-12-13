param(
    [Parameter(Mandatory = $true)]
    [string]$Prompt,

    [Parameter(Mandatory = $true)]
    [string]$Out,

    [string]$Provider,
    [string]$Model,
    [string]$Size = "1024x1024",
    [ValidateSet("low", "medium", "high", "auto")]
    [string]$Quality = "medium",
    [string]$UseCase,
    [string]$Scene,
    [string]$Subject,
    [string]$Style,
    [string]$Composition,
    [string]$Lighting,
    [string]$Palette,
    [string]$Materials,
    [string]$Constraints,
    [string]$Negative,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------- credentials
# Provider credentials live in the skill's config.json. OPENAI_API_KEY, when set
# in the environment, always overrides the stored key so a one-off key can be
# used without editing the file.
$skillRoot = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $skillRoot "config.json"

$config = $null
if (Test-Path -LiteralPath $configPath) {
    try {
        $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    } catch {
        throw "Could not parse $configPath : $($_.Exception.Message)"
    }
}

$providerName = if (-not [string]::IsNullOrWhiteSpace($Provider)) {
    $Provider
} elseif ($null -ne $config -and -not [string]::IsNullOrWhiteSpace($config.default_provider)) {
    $config.default_provider
} else {
    "jojocode"
}

$providerConfig = $null
if ($null -ne $config -and $null -ne $config.providers) {
    $providerConfig = $config.providers.$providerName
}

if ($null -eq $providerConfig) {
    $known = if ($null -ne $config -and $null -ne $config.providers) {
        ($config.providers.PSObject.Properties.Name -join ", ")
    } else { "(none)" }
    throw "Unknown provider '$providerName'. Configured providers: $known"
}

$baseUrl = $providerConfig.base_url
if ([string]::IsNullOrWhiteSpace($baseUrl)) {
    throw "Provider '$providerName' has no base_url in config.json."
}

$apiKey = $env:OPENAI_API_KEY
if ([string]::IsNullOrWhiteSpace($apiKey)) {
    $apiKey = $providerConfig.api_key
}
if ([string]::IsNullOrWhiteSpace($apiKey) -and -not $DryRun) {
    throw "No API key available for provider '$providerName'. Set OPENAI_API_KEY or add api_key to config.json."
}

$model = if ($PSBoundParameters.ContainsKey("Model") -and -not [string]::IsNullOrWhiteSpace($Model)) {
    $Model
} elseif (-not [string]::IsNullOrWhiteSpace($providerConfig.model)) {
    $providerConfig.model
} else {
    "gpt-image-2"
}

# Prompt augmentation, mirroring the bundled CLI's field ordering so both code
# paths produce the same prompt text.
$sections = @()
if (-not [string]::IsNullOrWhiteSpace($UseCase)) { $sections += "Use case: $UseCase" }
$sections += "Primary request: $Prompt"
if (-not [string]::IsNullOrWhiteSpace($Style)) { $sections += "Style/medium: $Style" }
if (-not [string]::IsNullOrWhiteSpace($Scene)) { $sections += "Scene/background: $Scene" }
if (-not [string]::IsNullOrWhiteSpace($Subject)) { $sections += "Subject: $Subject" }
if (-not [string]::IsNullOrWhiteSpace($Composition)) { $sections += "Composition/framing: $Composition" }
if (-not [string]::IsNullOrWhiteSpace($Lighting)) { $sections += "Lighting/mood: $Lighting" }
if (-not [string]::IsNullOrWhiteSpace($Palette)) { $sections += "Color palette: $Palette" }
if (-not [string]::IsNullOrWhiteSpace($Materials)) { $sections += "Materials/textures: $Materials" }
if (-not [string]::IsNullOrWhiteSpace($Constraints)) { $sections += "Constraints: $Constraints" }
if (-not [string]::IsNullOrWhiteSpace($Negative)) { $sections += "Avoid: $Negative" }
$fullPrompt = ($sections -join "`n")

$outputPath = [System.IO.Path]::GetFullPath($Out)
$outputDir = Split-Path -Parent $outputPath
New-Item -ItemType Directory -Force -Path $outputDir | Out-Null

if ($DryRun) {
    [pscustomobject]@{
        provider   = $providerName
        endpoint   = "$baseUrl/images/generations"
        model      = $model
        size       = $Size
        quality    = $Quality
        output     = $outputPath
        key_source = if (-not [string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) { "OPENAI_API_KEY env" } else { "config.json" }
        prompt     = $fullPrompt
    } | ConvertTo-Json -Depth 4
    return
}

# ------------------------------------------------------------------- generate
# Models named gpt-image-* normally go through the bundled Codex image CLI, which
# adds size/quality validation and byte handling. That CLI only decodes b64_json
# responses, so it is used only for OpenAI's own endpoint. Providers that answer
# with an image URL (JojoCode does) post straight to the endpoint below, which
# downloads whichever shape comes back. Anything else (for example a
# vendor-prefixed relay id) is posted directly to the provider as well.
$useBundledCli = $model.StartsWith("gpt-image-") -and $baseUrl -like "*openai.com*"

if ($useBundledCli) {
    $codexHome = if ([string]::IsNullOrWhiteSpace($env:CODEX_HOME)) {
        Join-Path $HOME ".codex"
    } else {
        $env:CODEX_HOME
    }
    $imageCli = Join-Path $codexHome "skills\.system\imagegen\scripts\image_gen.py"
    if (-not (Test-Path -LiteralPath $imageCli)) {
        throw "The bundled image generation CLI was not found at: $imageCli"
    }

    $runtimeDir = Join-Path $skillRoot ".venv"
    $python = Join-Path $runtimeDir "Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $python)) {
        $uv = Get-Command uv -ErrorAction SilentlyContinue
        if ($null -eq $uv) {
            throw "uv is required to initialize the skill runtime. Install uv and retry."
        }
        $cacheDir = Join-Path $skillRoot ".uv-cache"
        New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
        $env:UV_CACHE_DIR = $cacheDir
        & $uv.Source venv $runtimeDir
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        & $uv.Source pip install --python $python openai
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    $env:OPENAI_API_KEY = $apiKey
    $env:OPENAI_BASE_URL = $baseUrl

    $arguments = @(
        $imageCli, "generate",
        "--model", $model,
        "--prompt", $Prompt,
        "--size", $Size,
        "--quality", $Quality,
        "--out", $outputPath
    )
    $optional = [ordered]@{
        "--use-case" = $UseCase
        "--scene" = $Scene
        "--subject" = $Subject
        "--style" = $Style
        "--composition" = $Composition
        "--lighting" = $Lighting
        "--palette" = $Palette
        "--materials" = $Materials
        "--constraints" = $Constraints
        "--negative" = $Negative
    }
    foreach ($entry in $optional.GetEnumerator()) {
        if (-not [string]::IsNullOrWhiteSpace($entry.Value)) {
            $arguments += $entry.Key
            $arguments += $entry.Value
        }
    }

    & $python @arguments
    exit $LASTEXITCODE
}

Write-Host "Calling $providerName ($model) via $baseUrl/images/generations ..."

$payload = [ordered]@{
    model  = $model
    prompt = $fullPrompt
    n      = 1
    size   = $Size
}
if (-not [string]::IsNullOrWhiteSpace($Quality)) { $payload.quality = $Quality }

$response = Invoke-RestMethod `
    -Uri "$baseUrl/images/generations" `
    -Method Post `
    -Headers @{ Authorization = "Bearer $apiKey" } `
    -ContentType "application/json" `
    -Body ($payload | ConvertTo-Json -Depth 5 -Compress) `
    -TimeoutSec 600

$item = $response.data[0]
if ($null -eq $item) {
    throw "Provider returned no image data."
}

if (-not [string]::IsNullOrWhiteSpace($item.b64_json)) {
    [System.IO.File]::WriteAllBytes($outputPath, [Convert]::FromBase64String($item.b64_json))
} elseif (-not [string]::IsNullOrWhiteSpace($item.url)) {
    Invoke-WebRequest -Uri $item.url -OutFile $outputPath -TimeoutSec 600
} else {
    throw "Provider returned neither b64_json nor url."
}

Write-Host "Saved: $outputPath"
