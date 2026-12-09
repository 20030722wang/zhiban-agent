param(
    [ValidateSet('mock', 'ollama', 'openai')]
    [string]$AIProvider = 'mock',
    [int]$Port = 8080,
    [string]$DatabaseUrl = 'sqlite:///./data/mindbridge-local.sqlite3'
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
Set-Location -LiteralPath $projectRoot
$pythonPath = Join-Path $projectRoot '.venv/Scripts/python.exe'
if (-not (Test-Path -LiteralPath $pythonPath)) {
    throw 'Missing .venv. Create it and install requirements.txt first.'
}
New-Item -ItemType Directory -Path (Join-Path $projectRoot 'data') -Force | Out-Null
$env:AI_PROVIDER = $AIProvider
$env:AGENT_FRAMEWORK = 'event_driven_multi_agent'
$env:DATABASE_URL = $DatabaseUrl
if ($AIProvider -eq 'mock') {
    $env:KNOWLEDGE_VECTOR_ENABLED = 'false'
    $env:KNOWLEDGE_VECTOR_REQUIRED = 'false'
}
Write-Host "MindBridge: http://127.0.0.1:$Port (AI: $AIProvider)"
& $pythonPath -m uvicorn app.main:app --host 127.0.0.1 --port $Port
exit $LASTEXITCODE
