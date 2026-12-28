# Farejador Infravex - modo servidor (instala, troca a chave ou remove)
# Rode no PowerShell COMO ADMINISTRADOR do servidor da loja:
#   irm https://app.infravex.com.br/farejador/instalar-servidor.ps1 | iex
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$base = 'https://app.infravex.com.br/farejador'
$api = 'https://script.google.com/macros/s/AKfycbyHf9XI8n27J9DZlzi9OZSdT__EeJr-mDB-UoPGzK46uGZdrenduff588SxYuRpQ9PWOA/exec'
$nuvem = 'https://app.infravex.com.br/api'
$dir = Join-Path $env:ProgramData 'Infravex\Farejador'
$tarefa = 'Infravex Farejador'
$tarefaV = 'Infravex Vigia'

function Sair($msg, $cor = 'Red') { Write-Host ''; Write-Host "  $msg" -ForegroundColor $cor; Write-Host ''; return }

Write-Host ''
Write-Host '  INFRAVEX - Farejador de rede (modo servidor)' -ForegroundColor Cyan

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Sair 'Abra o PowerShell como Administrador (botao direito > Executar como administrador) e rode o comando de novo.'; return }
if ($PSVersionTable.PSVersion.Major -lt 4 -or -not (Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue)) {
  Sair 'Este Windows e antigo demais para o farejador (precisa de Windows Server 2012 R2 / Windows 8.1 ou mais novo).'; return
}

$existe = [bool](Get-ScheduledTask -TaskName $tarefa -ErrorAction SilentlyContinue)
if ($existe) {
  Write-Host ''
  Write-Host '  O farejador ja esta instalado neste servidor.'
  Write-Host '   1) Atualizar e/ou trocar a chave'
  Write-Host '   2) Remover o farejador deste servidor'
  Write-Host '   0) Sair'
  $op = Read-Host '  Opcao'
  if ($op -eq '2') {
    Stop-ScheduledTask -TaskName $tarefaV -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $tarefaV -Confirm:$false -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $tarefa -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    Sair 'Farejador removido. Revogue tambem a chave no app (Farejador > loja > Servidor da loja).' 'Green'; return
  }
  if ($op -ne '1') { return }
}

# pasta protegida: so SYSTEM e Administradores
New-Item -ItemType Directory -Force $dir | Out-Null
& icacls.exe $dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null

if (Get-ScheduledTask -TaskName $tarefaV -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName $tarefaV -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }
Write-Host '  Baixando o farejador...'
$ps1 = Join-Path $dir 'farejador.ps1'
Invoke-WebRequest "$base/farejador.ps1" -OutFile $ps1 -UseBasicParsing
Unblock-File $ps1

Write-Host ''
Write-Host '  Cole a CHAVE DO SERVIDOR desta loja (no app: Farejador > escolha a loja > Servidor da loja > Gerar chave).' -ForegroundColor Yellow
$s = Read-Host '  Chave' -AsSecureString
$k = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
$k = $k.Trim()
if ($k -notmatch '^fs_[0-9a-f]{64}$') { Sair 'Isso nao parece uma chave de servidor (comeca com fs_). Nada foi alterado no agendamento.'; return }

# onde o sistema esta: pergunta sem enviar a chave. A Cloudflare responde "405" em JSON; o endereco antigo, nao.
$naNuvem = $false
try { Invoke-WebRequest $nuvem -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 0 -UserAgent 'Infravex/instalador' | Out-Null }
catch { $e = $_.Exception.Response; if ($e -and [int]$e.StatusCode -eq 405 -and [string]$e.ContentType -like 'application/json*') { $naNuvem = $true } }
if ($naNuvem) { $api = $nuvem }

$body = @{ ks = $k; fn = 'servidorContexto'; args = @() } | ConvertTo-Json -Compress
$r = Invoke-WebRequest -Uri $api -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'text/plain; charset=utf-8' -UseBasicParsing -TimeoutSec 90 -UserAgent 'Infravex/instalador'
$j = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
if ($j.erro) { Sair "Chave recusada pelo app ($($j.erro)). Gere uma nova chave no app e tente de novo."; return }
Write-Host ''
Write-Host "  Loja: $($j.r.loja.nome)" -ForegroundColor Green
$ok = Read-Host '  Confirma que este servidor e desta loja? (S/N)'
if ($ok -notmatch '^[sS]') { Sair 'Cancelado.' 'Yellow'; return }

Add-Type -AssemblyName System.Security
$enc = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($k), $null, 'LocalMachine')
@{ chave = [Convert]::ToBase64String($enc); loja = $j.r.loja.nome; instalado = (Get-Date -Format s) } | ConvertTo-Json | Set-Content (Join-Path $dir 'servidor.json') -Encoding UTF8
$k = $null
if ($naNuvem) { [IO.File]::WriteAllText((Join-Path $dir 'destino.txt'), 'nuvem') }

# agendamento: 03:00, 09:00, 15:00 e 21:00, como SYSTEM, sem janela
$acao = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ps1`" -Servidor"
$gat = New-ScheduledTaskTrigger -Daily -At '03:00'
$rep = New-ScheduledTaskTrigger -Once -At '03:00' -RepetitionInterval (New-TimeSpan -Hours 6) -RepetitionDuration (New-TimeSpan -Days 1)
$gat.Repetition = $rep.Repetition
$cfg = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 15) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 5)
$prin = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $tarefa -Action $acao -Trigger $gat -Settings $cfg -Principal $prin -Description 'Diagnostico de rede da loja (Infravex). Envia o resultado ao app a cada 6 horas.' -Force | Out-Null

# vigia de link: liga com o Windows e fica testando a internet a cada minuto (reinicia sozinho se parar)
$acaoV = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ps1`" -Vigia"
$gatV1 = New-ScheduledTaskTrigger -AtStartup
$gatV2 = New-ScheduledTaskTrigger -Daily -At '00:00'
$repV = New-ScheduledTaskTrigger -Once -At '00:00' -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 1)
$gatV2.Repetition = $repV.Repetition
$cfgV = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -DontStopOnIdleEnd -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -MultipleInstances IgnoreNew -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $tarefaV -Action $acaoV -Trigger @($gatV1, $gatV2) -Settings $cfgV -Principal $prin -Description 'Vigia de link da loja (Infravex): testa a internet a cada minuto e avisa quedas.' -Force | Out-Null

$log = Join-Path $dir 'farejador.log'
$antes = if (Test-Path $log) { @(Get-Content $log -Encoding UTF8).Count } else { 0 }
Start-ScheduledTask -TaskName $tarefa
Write-Host ''
Write-Host '  Farejador instalado. Rodando a primeira farejada agora (ate 3 minutos), aguarde...' -ForegroundColor Cyan
$t0 = Get-Date
Start-Sleep -Seconds 5
while (((Get-ScheduledTask -TaskName $tarefa).State -eq 'Running') -and ((Get-Date) - $t0).TotalSeconds -lt 240) { Start-Sleep -Seconds 3; Write-Host '.' -NoNewline }
Write-Host ''
$novas = @(if (Test-Path $log) { Get-Content $log -Encoding UTF8 | Select-Object -Skip $antes })
$fim = @($novas | Where-Object { $_ -match '  (ok|ERRO)' }) | Select-Object -Last 1
$cod = (Get-ScheduledTaskInfo -TaskName $tarefa).LastTaskResult
if ((Get-ScheduledTask -TaskName $tarefa).State -eq 'Running') {
  Write-Host '  A farejada ainda esta rodando (rede grande). Confira no app em alguns minutos.' -ForegroundColor Yellow
} elseif ($fim -match '  ok: ') {
  Write-Host "  PRONTO: $($fim.Substring(21))" -ForegroundColor Green
  Write-Host '  A farejada ja esta no app (Farejador de rede).' -ForegroundColor Green
} elseif ($fim) {
  Write-Host '  A primeira farejada FALHOU:' -ForegroundColor Red
  Write-Host "  $($fim.Substring(21))" -ForegroundColor Red
  Write-Host '  Mande um print desta tela para o suporte da Infravex.' -ForegroundColor Yellow
} else {
  Write-Host "  A tarefa nao chegou a rodar o farejador (codigo $cod)." -ForegroundColor Red
  if (-not $novas.Count) { Write-Host '  Possivel bloqueio de scripts por politica do Windows/antivirus neste computador.' -ForegroundColor Yellow }
  Write-Host '  Mande um print desta tela para o suporte da Infravex.' -ForegroundColor Yellow
}
Start-ScheduledTask -TaskName $tarefaV
Write-Host '  Vigia de link ligado: testa a internet a cada minuto e avisa no Telegram se cair.' -ForegroundColor Green
Write-Host '  (No app: Farejador > loja > Vigia de link, para escolher quando avisar.)'
Write-Host ''
Write-Host '  - Roda sozinho as 03h, 09h, 15h e 21h (o teste de download so de madrugada).'
Write-Host "  - Registro: $log"
Write-Host '  - Para atualizar, trocar a chave ou remover: rode o mesmo comando de novo.'
Write-Host ''
