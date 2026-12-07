# Защита push от ИИ-агентов: pull без вопросов, push - только с паролем ключа.
# Запускать в СВОЁМ терминале (не через агента), из папки репозитория:
#   powershell -ExecutionPolicy Bypass -File scripts/dev/setup-push-guard.ps1
# Подробности: docs/push-guard.md
# Не 'Stop': в PowerShell 5.1 любой вывод ssh-keygen/ssh-keyscan в stderr
# обрывал бы скрипт. Ошибки проверяются явно (throw).
$ErrorActionPreference = 'Continue'
$sshDir  = Join-Path $HOME '.ssh'
$keyPath = Join-Path $sshDir 'id_github'
$config  = Join-Path $sshDir 'config'
$known   = Join-Path $sshDir 'known_hosts'
# Официальный отпечаток GitHub: https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
$ghFingerprint = 'SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU'
$utf8 = New-Object System.Text.UTF8Encoding $false  # без BOM, иначе ssh не прочитает config

if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory $sshDir | Out-Null }

# 1. Ключ с паролем (пароль вводите сами, пустым не оставляйте)
if (-not (Test-Path $keyPath)) {
    Write-Host '1. Создаём ключ. Введите пароль (passphrase) - НЕ пустой.' -ForegroundColor Cyan
    ssh-keygen -t ed25519 -C 'github-push' -f $keyPath
    if (-not (Test-Path $keyPath)) { throw 'Ключ не создан.' }
} else {
    Write-Host "1. Ключ уже есть: $keyPath"
}
# Пустой пароль - защиты нет: проверяем, что без пароля ключ не открывается
# Командная строка собирается вручную: PowerShell 5.1 выбрасывает пустой аргумент ''
$psi = New-Object System.Diagnostics.ProcessStartInfo 'ssh-keygen', "-y -P `"`" -f `"$keyPath`""
$psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$proc = [System.Diagnostics.Process]::Start($psi)
[void]$proc.StandardOutput.ReadToEnd(); [void]$proc.StandardError.ReadToEnd(); $proc.WaitForExit()
if ($proc.ExitCode -eq 0) { throw "У ключа $keyPath нет пароля. Задайте: ssh-keygen -p -f $keyPath" }

# 2. Настройка SSH для github.com
$configText = if (Test-Path $config) { Get-Content $config -Raw } else { '' }
if ($configText -match '(?im)^\s*Host\s+.*\bgithub\.com\b') {
    Write-Host "2. В $config уже есть Host github.com - проверьте, что там IdentityFile ~/.ssh/id_github и AddKeysToAgent no"
} else {
    $block = "`n# GitHub: отдельный ключ с паролем, пароль спрашивается на каждый push`nHost github.com`n  IdentityFile ~/.ssh/id_github`n  IdentitiesOnly yes`n  AddKeysToAgent no`n"
    [IO.File]::AppendAllText($config, $block, $utf8)
    Write-Host "2. Добавлен Host github.com в $config"
}

# 3. Ключ сервера GitHub - только если отпечаток совпал с официальным
ssh-keygen -F github.com *> $null
if ($LASTEXITCODE -ne 0) {
    $hostKey = (ssh-keyscan -t ed25519 github.com 2>$null) | Select-Object -First 1
    $tmp = New-TemporaryFile
    [IO.File]::WriteAllText($tmp, "$hostKey`n", $utf8)
    $fp = (ssh-keygen -lf $tmp) -split ' ' | Select-Object -Index 1
    Remove-Item $tmp
    if ($fp -ne $ghFingerprint) { throw "Отпечаток github.com не совпал ($fp). Не продолжаем." }
    [IO.File]::AppendAllText($known, "$hostKey`n", $utf8)
    Write-Host '3. Ключ сервера github.com проверен и добавлен'
} else {
    Write-Host '3. github.com уже в known_hosts'
}

# 4. pull/fetch - по HTTPS, push - по SSH
$fetchUrl = git remote get-url origin
if ($fetchUrl -match 'github\.com[:/](.+?)(\.git)?$') {
    $repo = $Matches[1]
    git remote set-url origin "https://github.com/$repo.git"
    git remote set-url --push origin "git@github.com:$repo.git"
    Write-Host '4. Адреса репозитория:'
    git remote -v
} else {
    throw "origin не на github.com: $fetchUrl"
}

# 5. Что осталось сделать руками
Write-Host "`nОсталось (руками, см. docs/push-guard.md):" -ForegroundColor Cyan
Write-Host '  a) Добавить публичный ключ в GitHub: Settings -> SSH and GPG keys -> New SSH key:'
Get-Content "$keyPath.pub"
Write-Host '  b) Проверить: ssh -T git@github.com (спросит пароль ключа)'
Write-Host '  c) Заменить сохранённый HTTPS-вход на токен только для чтения (шаг 3 в docs/push-guard.md)'
