# Qwen warmup script - warms up CUDA Graph and common dialogue scenarios
# All strings are ASCII-only to avoid encoding issues on GBK Windows systems.
$ErrorActionPreference = 'SilentlyContinue'

$url     = "http://127.0.0.1:8080/v1/chat/completions"
$headers = @{ "Content-Type" = "application/json; charset=utf-8" }

# Warmup 1: Short request to trigger initial CUDA Graph capture
Write-Host "[Warmup 1/2] Short text warmup (CUDA Graph capture)..."
$body1 = '{"model":"qwen","messages":[{"role":"user","content":"warmup"}],"max_tokens":5,"temperature":0.7}'
try {
    Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $body1 | Out-Null
    Write-Host "[Warmup 1/2] OK"
} catch {
    Write-Host "[Warmup 1/2] Failed: $_"
}

# Warmup 2: Medium-length prompt to cover 2k-3k token common dialogue scenarios
Write-Host "[Warmup 2/2] Long text warmup (2k-3k token dialogue scenario)..."
$body2obj = [ordered]@{
    model       = "qwen"
    messages    = @(
        @{ role = "system"; content = "You are a knowledgeable assistant. Please keep your answers well-organized and clear." }
        @{ role = "user";   content = "Please provide a detailed overview of the history and development of artificial intelligence, covering the early symbolic AI era, connectionism, machine learning, deep learning, and reinforcement learning phases. For each phase, explain the key representative achievements and their limitations." }
    )
    max_tokens  = 300
    temperature = 0.7
}
$body2  = $body2obj | ConvertTo-Json -Depth 5 -Compress
$bytes2 = [System.Text.Encoding]::UTF8.GetBytes($body2)
try {
    Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $bytes2 | Out-Null
    Write-Host "[Warmup 2/2] OK"
} catch {
    Write-Host "[Warmup 2/2] Failed: $_"
}

Write-Host ""
Write-Host "[Warmup] Complete! Covered short text and 2k-3k token common dialogue scenarios."
