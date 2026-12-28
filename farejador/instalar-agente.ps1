# Agente Infravex - saude do PC (instala, troca a chave ou remove)
# Rode no PowerShell COMO ADMINISTRADOR do PC da loja:
#   irm https://app.infravex.com.br/farejador/instalar-agente.ps1 | iex
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$base = 'https://app.infravex.com.br/farejador'
$api = 'https://script.google.com/macros/s/AKfycbyHf9XI8n27J9DZlzi9OZSdT__EeJr-mDB-UoPGzK46uGZdrenduff588SxYuRpQ9PWOA/exec'
$nuvem = 'https://app.infravex.com.br/api'
$dir = Join-Path $env:ProgramData 'Infravex\Agente'
$tarefa = 'Infravex Agente'

function Sair($msg, $cor = 'Red') { Write-Host ''; Write-Host "  $msg" -ForegroundColor $cor; Write-Host ''; return }

Write-Host ''
Write-Host '  INFRAVEX - Agente de saude do PC' -ForegroundColor Cyan
Write-Host '  So le informacoes (atualizacoes, disco, antivirus). Nao instala nem altera nada no Windows.'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Sair 'Abra o PowerShell como Administrador (botao direito > Executar como administrador) e rode o comando de novo.'; return }
if ($PSVersionTable.PSVersion.Major -lt 4 -or -not (Get-Command Get-NetIPConfiguration -ErrorAction SilentlyContinue)) {
  Sair 'Este Windows e antigo demais para o agente (precisa de Windows 8.1 / Server 2012 R2 ou mais novo).'; return
}

if (Get-ScheduledTask -TaskName $tarefa -ErrorAction SilentlyContinue) {
  Write-Host ''
  Write-Host '  O agente ja esta instalado neste PC.'
  Write-Host '   1) Atualizar e/ou trocar a chave'
  Write-Host '   2) Remover o agente deste PC'
  Write-Host '   0) Sair'
  $op = Read-Host '  Opcao'
  if ($op -eq '2') {
    Unregister-ScheduledTask -TaskName $tarefa -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    Sair 'Agente removido deste PC.' 'Green'; return
  }
  if ($op -ne '1') { return }
}

New-Item -ItemType Directory -Force $dir | Out-Null
& icacls.exe $dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null

Write-Host '  Baixando o agente...'
$ps1 = Join-Path $dir 'agente.ps1'
Invoke-WebRequest "$base/agente.ps1" -OutFile $ps1 -UseBasicParsing
Unblock-File $ps1

Write-Host ''
Write-Host '  Cole a CHAVE DO AGENTE desta loja (no app: Equipamentos > Agente nos PCs).' -ForegroundColor Yellow
$s = Read-Host '  Chave' -AsSecureString
$k = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
$k = $k.Trim()
if ($k -notmatch '^fa_[0-9a-f]{32,64}$') { Sair 'Isso nao parece uma chave de agente (comeca com fa_). Nada foi alterado.'; return }

# onde o sistema esta: pergunta sem enviar a chave. A Cloudflare responde "405" em JSON; o endereco antigo, nao.
$naNuvem = $false
try { Invoke-WebRequest $nuvem -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 0 -UserAgent 'Infravex/instalador' | Out-Null }
catch { $e = $_.Exception.Response; if ($e -and [int]$e.StatusCode -eq 405 -and [string]$e.ContentType -like 'application/json*') { $naNuvem = $true } }
if ($naNuvem) { $api = $nuvem }

$body = @{ ka = $k; fn = 'agenteContexto'; args = @() } | ConvertTo-Json -Compress
$r = Invoke-WebRequest -Uri $api -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'text/plain; charset=utf-8' -UseBasicParsing -TimeoutSec 90 -UserAgent 'Infravex/instalador'
$j = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
if ($j.erro) { Sair "Chave recusada pelo app ($($j.erro)). Confira a chave em Equipamentos > Agente nos PCs."; return }
Write-Host ''
Write-Host "  Loja: $($j.r.loja)" -ForegroundColor Green
Write-Host "  Este PC: $env:COMPUTERNAME"
$ok = Read-Host '  Confirma que este PC e desta loja? (S/N)'
if ($ok -notmatch '^[sS]') { Sair 'Cancelado.' 'Yellow'; return }

Add-Type -AssemblyName System.Security
$enc = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($k), $null, 'LocalMachine')
@{ chave = [Convert]::ToBase64String($enc); loja = $j.r.loja; instalado = (Get-Date -Format s) } | ConvertTo-Json | Set-Content (Join-Path $dir 'agente.json') -Encoding UTF8
$k = $null
if ($naNuvem) { [IO.File]::WriteAllText((Join-Path $dir 'destino.txt'), 'nuvem') }

# agendamento: 10 min depois de ligar o PC e todo dia as 12:00 (se estiver desligado, roda quando ligar), como SYSTEM
$acao = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ps1`""
$g1 = New-ScheduledTaskTrigger -AtStartup; $g1.Delay = 'PT10M'
$g2 = New-ScheduledTaskTrigger -Daily -At '12:00'
$cfg = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 5)
$prin = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $tarefa -Action $acao -Trigger @($g1, $g2) -Settings $cfg -Principal $prin -Description 'Saude do PC (Infravex): atualizacoes, disco e antivirus. So leitura.' -Force | Out-Null

$log = Join-Path $dir 'agente.log'
$antes = if (Test-Path $log) { @(Get-Content $log -Encoding UTF8).Count } else { 0 }
Write-Host ''
Write-Host '  Agente instalado. Fazendo a primeira leitura (a busca de atualizacoes pode levar alguns minutos)...' -ForegroundColor Cyan
$t0 = Get-Date
# o Windows as vezes falha ao abrir o PowerShell em segundo plano (0xC0000142): tenta ate 3 vezes
for ($tent = 1; $tent -le 3; $tent++) {
  Start-ScheduledTask -TaskName $tarefa
  Start-Sleep -Seconds 5
  while (((Get-ScheduledTask -TaskName $tarefa).State -eq 'Running') -and ((Get-Date) - $t0).TotalSeconds -lt 600) { Start-Sleep -Seconds 3; Write-Host '.' -NoNewline }
  $cod = (Get-ScheduledTaskInfo -TaskName $tarefa).LastTaskResult
  if ($cod -ne -1073741502 -and $cod -ne 3221225794) { break }
  Write-Host ''
  Write-Host "  O Windows nao abriu o agente em segundo plano (tentativa $tent de 3)." -ForegroundColor Yellow
  Start-Sleep -Seconds 10
}
Write-Host ''
$novas = @(if (Test-Path $log) { Get-Content $log -Encoding UTF8 | Select-Object -Skip $antes })
$fim = @($novas | Where-Object { $_ -match '  (ok|ERRO)' }) | Select-Object -Last 1
if (-not $fim -and ($cod -eq -1073741502 -or $cod -eq 3221225794)) {
  # a tarefa nao abriu: faz a primeira leitura direto, para a loja ja aparecer no app
  Write-Host '  Fazendo a primeira leitura direto (sem a tarefa)...' -ForegroundColor Yellow
  & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ps1 | Out-Null
  $novas = @(if (Test-Path $log) { Get-Content $log -Encoding UTF8 | Select-Object -Skip $antes })
  $fim = @($novas | Where-Object { $_ -match '  (ok|ERRO)' }) | Select-Object -Last 1
  if ($fim -match '  ok: ') { Write-Host '  Aviso: a tarefa agendada falhou ao abrir neste PC. Ela tenta de novo sozinha (ate 3x, a cada 5 min).' -ForegroundColor Yellow }
}
if ((Get-ScheduledTask -TaskName $tarefa).State -eq 'Running') {
  Write-Host '  A leitura ainda esta rodando (Windows Update lento). Confira no app em alguns minutos.' -ForegroundColor Yellow
} elseif ($fim -match '  ok: ') {
  Write-Host "  PRONTO: $($fim.Substring(21))" -ForegroundColor Green
  Write-Host '  Ja aparece no app (Equipamentos).' -ForegroundColor Green
} elseif ($fim) {
  Write-Host '  A primeira leitura FALHOU:' -ForegroundColor Red
  Write-Host "  $($fim.Substring(21))" -ForegroundColor Red
  Write-Host '  Mande um print desta tela para o suporte da Infravex.' -ForegroundColor Yellow
} else {
  Write-Host "  A tarefa nao chegou a rodar o agente (codigo $cod)." -ForegroundColor Red
  if (-not $novas.Count) { Write-Host '  Possivel bloqueio de scripts por politica do Windows/antivirus neste computador.' -ForegroundColor Yellow }
  Write-Host '  Mande um print desta tela para o suporte da Infravex.' -ForegroundColor Yellow
}
Write-Host ''
Write-Host '  - Roda sozinho 10 min depois de ligar o PC e todo dia as 12h.'
Write-Host "  - Registro: $log"
Write-Host '  - Para atualizar, trocar a chave ou remover: rode o mesmo comando de novo.'
Write-Host ''
