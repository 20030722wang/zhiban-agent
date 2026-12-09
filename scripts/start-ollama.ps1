param([string]$ModelsDir = '')
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
if (-not $ModelsDir) { $ModelsDir = Join-Path $projectRoot 'data/ollama-models' }
$env:OLLAMA_MODELS = $ModelsDir
$env:OLLAMA_HOST = '0.0.0.0:11434'
$env:OLLAMA_CONTEXT_LENGTH = '4096'
$env:OLLAMA_NUM_PARALLEL = '1'
$env:OLLAMA_MAX_LOADED_MODELS = '1'
$env:OLLAMA_KEEP_ALIVE = '30m'
$env:LLAMA_ARG_CACHE_RAM = '0'
$env:LLAMA_ARG_CTX_CHECKPOINTS = '0'
if (-not $env:HTTPS_PROXY) {
    $proxyUri = [System.Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]'https://registry.ollama.ai')
    if ($proxyUri.Host -ne 'registry.ollama.ai') {
        $env:HTTPS_PROXY = $proxyUri.GetLeftPart([System.UriPartial]::Authority)
    }
}
$env:NO_PROXY = (@($env:NO_PROXY, 'localhost', '127.0.0.1', 'host.docker.internal') | Where-Object { $_ }) -join ','
$runtime = Join-Path $projectRoot 'target/ollama-runtime/ollama.exe'
if (-not (Test-Path -LiteralPath $runtime)) { $runtime = (Get-Command ollama -ErrorAction Stop).Source }
& $runtime serve
exit $LASTEXITCODE
