<#
  Agente Infravex — saúde do PC (Windows)
  Roda pelo Agendador de Tarefas como SYSTEM, sem janela: ao ligar o PC e uma vez por dia.
  Lê informações (atualizações pendentes, disco, antivírus, inventário) e envia ao app.
  Correções automáticas seguras (desligáveis por loja no app): limpa temporários antigos quando o disco
  do sistema fica com menos de 10% livre, atualiza as assinaturas do Defender e ressincroniza o relógio.
  Nunca reinicia, nunca instala atualizações do Windows e não mexe em rede, firewall ou outros aparelhos.

  Atualiza-se sozinho quando o app avisa que há versão nova: só aceita arquivo com assinatura digital
  da Infravex, testa antes de trocar e guarda a versão anterior em agente.ps1.bak.

  Uso:  agente.ps1          (coleta e envia)
        agente.ps1 -Teste   (coleta e mostra na tela, sem enviar e sem corrigir nada: só simula)
        agente.ps1 -MostrarVersao  (só mostra a versão; usado no teste da atualização)
#>
param([switch]$Teste, [switch]$MostrarVersao)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$VERSAO = '1.3'
if ($MostrarVersao) { Write-Output $VERSAO; exit 0 }
$DIR = Join-Path $env:ProgramData 'Infravex\Agente'
$CFG = Join-Path $DIR 'agente.json'
$LOG = Join-Path $DIR 'agente.log'
$AUTO = Join-Path $DIR 'autofix.txt'
if (-not $Teste) { New-Item -ItemType Directory -Force $DIR | Out-Null }

function Write-Log($t) {
  if ($Teste) { Write-Host "  $t"; return }
  try {
    $l = @(if (Test-Path $LOG) { Get-Content $LOG -Encoding UTF8 | Select-Object -Last 200 }) + ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $t)
    [IO.File]::WriteAllLines($LOG, [string[]]$l, (New-Object Text.UTF8Encoding $false))
  } catch {}
}
function Get-Seguro([scriptblock]$b, $padrao = $null) { try { & $b } catch { $padrao } }
function Get-Iso($d) { if ($d) { try { return ([datetime]$d).ToString('yyyy-MM-ddTHH:mm:sszzz') } catch {} } return '' }

# ---------------- atualização automática (só aceita versão assinada pela Infravex) ----------------
$CHAVE_PUBLICA = '<RSAKeyValue><Modulus>saBafFn6gKlWrQcZD4E+Nw58TCbQRFkLZgpjuparx2AtHGbyDaWDXdsL2qyFxdHRuZ/iwiLJWWaEoChDfbJKU+tPgMohJUMkKnFWe4l2xELto87Fg8cMtmBCzi+wlSTYZ8OlkzcP/BYlD2wL70gMBiqETWeFRBqi3LniRJ0KIZ13sBWnF43t806vy2AqDkH/8+q+cw3yJ/+kM7eUZdOSRr7xRH4t6X4p6oFELnj3t3kkHf+G5Hq6Qngh8bNhMmAr9rOx5xWozbmZbf+Mz2bXutPl34ZPh7DWtwIXo60PBwg3Ngj7xZqH2CjgP0mNJBcuZj5o07TcoFlqer8lVmRpTuOpdQfYyWBI5AaML3jn2bW7XMQW0Cv1k4WmhyRP6jO0il3jlkfLZcmUvVR4B6dhZvhijS8pRLvZAVsap0T9D9dPdM5lTATvMfwIqJx+o7ZS0H3F5owHAq1VHtoBc6T3rprTy82gMsQ356ocA38Y219Utn7kJTRfh4yJ/Lm2jKXN</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>'
function Get-VersaoTexto([string]$t) { if ($t -match "(?m)^\`$VERSAO = '([0-9.]+)'") { return $Matches[1] } return '' }
function Update-Infravex([string]$nome, [string]$versaoNova) {
  # Baixa a versão nova, confere a assinatura digital, testa e só então troca o arquivo (a anterior fica em .bak).
  $alvo = $PSCommandPath
  if (-not $alvo -or -not (Test-Path $alvo)) { return @{ ok = $false; erro = 'caminho do programa desconhecido' } }
  try { if ([version]$versaoNova -le [version]$VERSAO) { return $null } } catch { return $null }
  $vDisco = Get-VersaoTexto ([IO.File]::ReadAllText($alvo))
  if ($vDisco -and [version]$vDisco -gt [version]$VERSAO) { return @{ ok = $true; de = $VERSAO; para = $vDisco; jaEstava = $true } }
  $base = 'https://app.infravex.com.br/farejador/'; $t = [DateTime]::UtcNow.Ticks
  $wc = New-Object Net.WebClient
  $wc.Headers.Add('User-Agent', "Infravex/$VERSAO")
  try {
    $bytes = $wc.DownloadData("$base$nome`?t=$t")
    $sig = [Convert]::FromBase64String(([Text.Encoding]::ASCII.GetString($wc.DownloadData("$base$nome.sig?t=$t"))).Trim())
  } catch { return @{ ok = $false; erro = "download falhou: $($_.Exception.Message)" } } finally { $wc.Dispose() }
  $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
  try { $rsa.PersistKeyInCsp = $false; $rsa.FromXmlString($CHAVE_PUBLICA); $valida = $rsa.VerifyData($bytes, 'SHA256', $sig) }
  catch { $valida = $false } finally { $rsa.Dispose() }
  if (-not $valida) { return @{ ok = $false; erro = 'assinatura digital inválida: arquivo recusado' } }
  $txt = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
  $vArq = Get-VersaoTexto $txt
  if (-not $vArq -or [version]$vArq -le [version]$VERSAO) { return @{ ok = $false; erro = "o arquivo assinado (v$vArq) não é mais novo que v$VERSAO" } }
  $er = $null; [void][Management.Automation.Language.Parser]::ParseInput($txt, [ref]$null, [ref]$er)
  if (@($er).Count) { return @{ ok = $false; erro = "v$vArq tem erro de sintaxe" } }
  $tmp = "$alvo.novo.ps1"
  [IO.File]::WriteAllBytes($tmp, $bytes)
  $saida = ''; $cod = 1
  try { $ErrorActionPreference = 'Continue'; $saida = & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $tmp -MostrarVersao 2>$null; $cod = $LASTEXITCODE } catch { $cod = 1 }
  if ($cod -ne 0 -or ([string]$saida).Trim() -ne $vArq) {
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    return @{ ok = $false; erro = "v$vArq não passou no teste de inicialização; continua na v$VERSAO" }
  }
  Copy-Item $alvo "$alvo.bak" -Force
  Move-Item $tmp $alvo -Force
  return @{ ok = $true; de = $VERSAO; para = $vArq }
}

# ---------------- para onde enviar ----------------
# google = sistema atual; copia = sistema atual e mais uma cópia para a Cloudflare (período de teste); nuvem = Cloudflare.
# Quem decide é o servidor, na resposta de cada envio. De lá vem só a palavra: os endereços são estes, fixos no arquivo assinado.
$GOOGLE = 'https://script.google.com/macros/s/AKfycbyHf9XI8n27J9DZlzi9OZSdT__EeJr-mDB-UoPGzK46uGZdrenduff588SxYuRpQ9PWOA/exec'
$NUVEM = 'https://app.infravex.com.br/api'
$PILOTO = 'https://infravex-itsm.infravextecnologia.workers.dev/api'
$ARQDEST = Join-Path $DIR 'destino.txt'
$script:FalhasNuvem = 0
function Get-Destino {
  try { $d = [IO.File]::ReadAllText($ARQDEST).Trim(); if (@('copia', 'nuvem') -ccontains $d) { return $d } } catch {}
  return 'google'
}
function Set-Destino([string]$d) {
  if (@('google', 'copia', 'nuvem') -cnotcontains $d -or $d -eq (Get-Destino)) { return }
  try { [IO.File]::WriteAllText($ARQDEST, $d); Write-Log "destino dos envios: $d" } catch { Write-Log "não consegui guardar o destino: $($_.Exception.Message)" }
}
function Send-Infravex([string]$url, [string]$body, [int]$seg) {
  $p = @{ Uri = $url; Method = 'Post'; Body = [Text.Encoding]::UTF8.GetBytes($body); ContentType = 'text/plain; charset=utf-8'; UseBasicParsing = $true; TimeoutSec = $seg }
  if ($url -ne $GOOGLE) { $p.MaximumRedirection = 0; $p.UserAgent = "Infravex/$VERSAO" }
  $r = Invoke-WebRequest @p
  $j = $null; try { $j = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json } catch {}
  if (-not $j -or (-not $j.ok -and -not $j.erro)) { throw 'resposta inesperada do servidor' }
  return $j
}
function Send-Destino([string]$body, [int]$seg) {
  # na Cloudflare: se ela não responder (ou disser que o sistema voltou), manda pelo Google, que repassa ou assume
  if ((Get-Destino) -eq 'nuvem') {
    try {
      $j = Send-Infravex $NUVEM $body ([math]::Min($seg, 30))
      $script:FalhasNuvem = 0
      if ($j.erro -ne 'mudou') { return $j }
    } catch {
      $script:FalhasNuvem++
      if ($script:FalhasNuvem -le 3 -or $script:FalhasNuvem % 60 -eq 0) { Write-Log "Cloudflare não respondeu, enviando pelo Google: $($_.Exception.Message)" }
    }
  }
  $j = Send-Infravex $GOOGLE $body $seg
  if ($j.ok -and $j.destino) { Set-Destino ([string]$j.destino) }
  return $j
}

function Get-Inventario {
  $os = Get-CimInstance Win32_OperatingSystem
  $cs = Get-CimInstance Win32_ComputerSystem
  $bios = Get-Seguro { Get-CimInstance Win32_BIOS }
  $cpu = Get-Seguro { @(Get-CimInstance Win32_Processor)[0] }
  $cv = Get-Seguro { Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' }
  $build = [string]$os.BuildNumber; if ($cv -and $cv.UBR) { $build = "$build.$($cv.UBR)" }
  $nic = Get-Seguro {
    $cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
    if ($cfg) { [pscustomobject]@{ ip = [string]@($cfg.IPv4Address)[0].IPAddress; mac = ([string]$cfg.NetAdapter.MacAddress).ToUpper() } }
  }
  $discos = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 5GB } | ForEach-Object {
    [ordered]@{ letra = [string]$_.DeviceID; total = [math]::Round($_.Size / 1GB, 1); livre = [math]::Round($_.FreeSpace / 1GB, 1) }
  })
  [ordered]@{
    host = [string]$env:COMPUTERNAME; dominio = [string]$(if ($cs.PartOfDomain) { $cs.Domain } else { '' })
    usuario = [string]$cs.UserName
    so = ([string]$os.Caption -replace '^Microsoft\s+', ''); versao = [string]$(if ($cv -and $cv.DisplayVersion) { $cv.DisplayVersion } elseif ($cv) { $cv.ReleaseId } else { '' })
    build = $build; servidor = ([int]$os.ProductType -ne 1)
    fabricante = [string]$cs.Manufacturer; modelo = [string]$cs.Model; serial = [string]$(if ($bios) { $bios.SerialNumber } else { '' })
    cpu = [string]$(if ($cpu) { ($cpu.Name -replace '\s+', ' ').Trim() } else { '' })
    ram = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    boot = Get-Iso $os.LastBootUpTime
    ip = [string]$(if ($nic) { $nic.ip } else { '' }); mac = [string]$(if ($nic) { $nic.mac } else { '' })
    discos = $discos
  }
}

function Get-Atualizacoes {
  $r = [ordered]@{ pend = 0; crit = 0; seg = 0; lista = @(); ultima = ''; erro = '' }
  # busca no Windows Update (pode levar alguns minutos); roda em segundo plano com limite de 12 min
  $job = Start-Job -ScriptBlock {
    $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $res = $s.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
    $o = @()
    foreach ($u in $res.Updates) {
      $cats = @($u.Categories | ForEach-Object { $_.Name })
      $o += [pscustomobject]@{ t = [string]$u.Title; sev = [string]$u.MsrcSeverity; seg = [bool]($cats -match 'Security|Seguran|Critical|Cr.tic') }
    }
    $o
  }
  if (Wait-Job $job -Timeout 720) {
    try {
      $ups = @(Receive-Job $job -ErrorAction Stop)
      $r.pend = $ups.Count
      $r.crit = @($ups | Where-Object { $_.sev -eq 'Critical' }).Count
      $r.seg = @($ups | Where-Object { $_.seg -or $_.sev }).Count
      $r.lista = @($ups | Select-Object -First 12 | ForEach-Object { [string]$_.t })
    } catch { $r.erro = ([string]$_.Exception.Message).Trim() }
  } else { $r.erro = 'A busca no Windows Update demorou demais (mais de 12 min).' }
  Remove-Job $job -Force -ErrorAction SilentlyContinue
  if ($r.erro.Length -gt 200) { $r.erro = $r.erro.Substring(0, 200) }
  # data da última atualização instalada
  $ult = Get-Seguro { (New-Object -ComObject Microsoft.Update.AutoUpdate).Results.LastInstallationSuccessDate }
  $hf = Get-Seguro { @(Get-HotFix | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending)[0].InstalledOn }
  $d = @($ult, $hf) | Where-Object { $_ -and ([datetime]$_).Year -gt 2000 } | Sort-Object -Descending | Select-Object -First 1
  $r.ultima = Get-Iso $d
  return $r
}

function Get-Reiniciar {
  return [bool]((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
    (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}

function Get-Antivirus($servidor) {
  $lista = @()
  if (-not $servidor) {
    $lista = @(Get-Seguro { Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct } @() | ForEach-Object {
      $st = [int]$_.productState
      [ordered]@{ nome = [string]$_.displayName; ativo = [bool](($st -band 0x1000) -ne 0); atualizado = [bool](($st -band 0x10) -eq 0) }
    })
  }
  $mp = Get-Seguro { Get-MpComputerStatus }
  $def = $null
  if ($mp -and $mp.AMRunningMode -notmatch 'Passive|Not running') {
    $def = [ordered]@{ nome = 'Microsoft Defender'; ativo = [bool]($mp.AntivirusEnabled -and $mp.RealTimeProtectionEnabled)
      atualizado = [bool]($mp.AntivirusSignatureLastUpdated -and ((Get-Date) - [datetime]$mp.AntivirusSignatureLastUpdated).TotalDays -le 7)
      assinatura = Get-Iso $mp.AntivirusSignatureLastUpdated }
  }
  if (-not $lista.Count -and $def) { $lista = @($def) }
  elseif ($def) { foreach ($x in $lista) { if ($x.nome -match 'Defender') { $x.assinatura = $def.assinatura } } }
  $principal = @($lista | Where-Object { $_.ativo } | Select-Object -First 1)
  if (-not $principal.Count) { $principal = @($lista | Select-Object -First 1) }
  return [ordered]@{ lista = @($lista); nome = [string]$(if ($principal.Count) { $principal[0].nome } else { '' })
    ativo = [bool]$(if ($principal.Count) { $principal[0].ativo } else { $false })
    atualizado = [bool]$(if ($principal.Count) { $principal[0].atualizado } else { $false })
    assinatura = [string]$(if ($principal.Count -and $principal[0].assinatura) { $principal[0].assinatura } else { '' }) }
}

function Get-Firewall {
  $p = @(Get-Seguro { Get-NetFirewallProfile } @())
  if (-not $p.Count) { return $null }
  return [bool](-not @($p | Where-Object { -not $_.Enabled }).Count)
}

function Get-Relogio {
  # diferença (segundos) entre o relógio do PC e time.windows.com; $null se não der para medir (porta 123 bloqueada)
  $o = Get-Seguro { @(cmd /c "w32tm /stripchart /computer:time.windows.com /samples:2 /dataonly 2>nul") } @()
  $l = @($o | Where-Object { $_ -match ',\s*([+-]?\d+[.,]\d+)s' }) | Select-Object -Last 1
  if ($l -and $l -match ',\s*([+-]?\d+[.,]\d+)s') { return [math]::Round([double]($matches[1] -replace ',', '.'), 1) }
  return $null
}

function Invoke-Correcoes($dominio, [bool]$simular) {
  $out = @()
  # 1) disco do sistema com menos de 10% livre: apaga temporários com mais de 7 dias e downloads antigos do Windows Update
  $c = Get-Seguro { Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" }
  if ($c -and $c.Size -gt 0 -and (100 * $c.FreeSpace / $c.Size) -lt 10) {
    $antes = [math]::Round(100 * $c.FreeSpace / $c.Size)
    if ($simular) { $out += [ordered]@{ tipo = 'disco'; titulo = "Disco $($c.DeviceID) com $antes% livre: limparia arquivos temporários antigos"; antes = "$antes% livre"; depois = ''; ok = $true } }
    else {
      $pastas = @(@{ p = "$env:SystemRoot\Temp"; d = 7 }, @{ p = "$env:SystemRoot\SoftwareDistribution\Download"; d = 10 })
      $pastas += @(Get-ChildItem "$env:SystemDrive\Users" -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { @{ p = (Join-Path $_.FullName 'AppData\Local\Temp'); d = 7 } })
      foreach ($x in $pastas) {
        if (Test-Path $x.p) {
          $lim = (Get-Date).AddDays(-$x.d)
          Get-ChildItem $x.p -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $lim } | Remove-Item -Force -ErrorAction SilentlyContinue
        }
      }
      $c2 = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
      $lib = [math]::Round(($c2.FreeSpace - $c.FreeSpace) / 1GB, 1); $depois = [math]::Round(100 * $c2.FreeSpace / $c2.Size)
      $out += [ordered]@{ tipo = 'disco'; antes = "$antes% livre"; depois = "$depois% livre"; ok = ($lib -ge 0.1)
        titulo = $(if ($lib -ge 0.1) { "Disco $($c.DeviceID) quase cheio: apaguei temporários antigos e liberei $lib GB ($antes% → $depois% livre)" } else { "Disco $($c.DeviceID) quase cheio ($antes% livre): não havia temporários antigos para apagar, precisa de limpeza manual" }) }
    }
  }
  # 2) assinaturas do Microsoft Defender com mais de 3 dias (só quando o Defender é o antivírus em uso)
  $mp = Get-Seguro { Get-MpComputerStatus }
  if ($mp -and $mp.AMRunningMode -notmatch 'Passive|Not running' -and $mp.AntivirusEnabled -and $mp.AntivirusSignatureLastUpdated -and
      ((Get-Date) - [datetime]$mp.AntivirusSignatureLastUpdated).TotalDays -gt 3) {
    $antes = ([datetime]$mp.AntivirusSignatureLastUpdated).ToString('dd/MM')
    if ($simular) { $out += [ordered]@{ tipo = 'av'; titulo = "Assinaturas do Defender de $antes`: atualizaria"; antes = $antes; depois = ''; ok = $true } }
    else {
      $job = Start-Job -ScriptBlock { Update-MpSignature -ErrorAction Stop }
      [void](Wait-Job $job -Timeout 300); Remove-Job $job -Force -ErrorAction SilentlyContinue
      $mp2 = Get-Seguro { Get-MpComputerStatus }
      $ok = [bool]($mp2 -and $mp2.AntivirusSignatureLastUpdated -and ([datetime]$mp2.AntivirusSignatureLastUpdated) -gt ([datetime]$mp.AntivirusSignatureLastUpdated))
      $out += [ordered]@{ tipo = 'av'; antes = $antes; depois = $(if ($ok) { ([datetime]$mp2.AntivirusSignatureLastUpdated).ToString('dd/MM') } else { '' }); ok = $ok
        titulo = $(if ($ok) { "Assinaturas do Defender estavam de $antes`: atualizei" } else { "Assinaturas do Defender de $antes`: tentei atualizar, mas não consegui (verifique a internet ou o Windows Update)" }) }
    }
  }
  # 3) relógio com 1 minuto ou mais de diferença: força a sincronização (não muda a configuração de hora do Windows)
  $off = Get-Relogio
  $script:Relogio = $off
  if ($off -ne $null -and [math]::Abs($off) -ge 60) {
    $sent = if ($off -lt 0) { 'adiantado' } else { 'atrasado' }
    $txt = "Relógio $([math]::Round([math]::Abs($off))) s $sent"
    if ($simular) { $out += [ordered]@{ tipo = 'hora'; titulo = "$txt`: sincronizaria a hora"; antes = "$off s"; depois = ''; ok = $true } }
    else {
      Get-Seguro { Start-Service w32time -ErrorAction Stop } | Out-Null
      Get-Seguro { cmd /c "w32tm /resync /force >nul 2>nul" } | Out-Null
      Start-Sleep -Seconds 3
      $off2 = Get-Relogio; $script:Relogio = $off2
      $ok = ($off2 -ne $null -and [math]::Abs($off2) -lt 60)
      $out += [ordered]@{ tipo = 'hora'; antes = "$off s"; depois = $(if ($off2 -ne $null) { "$off2 s" } else { '' }); ok = $ok
        titulo = $(if ($ok) { "$txt`: sincronizei a hora" } elseif ($dominio) { "$txt`: o PC segue a hora do servidor do domínio ($dominio), que também está errada; acerte a hora no servidor" } else { "$txt`: tentei sincronizar, mas não consegui (porta 123/UDP bloqueada?)" }) }
    }
  }
  return ,$out
}

# ---------------- execução ----------------
try {
  if (-not $Teste) {
    if (-not (Test-Path $CFG)) { throw 'Agente sem chave. Rode o instalador do agente.' }
    Add-Type -AssemblyName System.Security
    $c = Get-Content $CFG -Raw | ConvertFrom-Json
    $chave = [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($c.chave), $null, 'LocalMachine'))
  }
  $t0 = Get-Date
  $auto = -not ((Test-Path $AUTO) -and ((Get-Content $AUTO -Raw).Trim() -eq '0'))
  $dom = Get-Seguro { $cs = Get-CimInstance Win32_ComputerSystem; if ($cs.PartOfDomain) { [string]$cs.Domain } else { '' } } ''
  $script:Relogio = $null
  $correcoes = @(if ($auto) { Invoke-Correcoes $dom ([bool]$Teste) } else { $script:Relogio = Get-Relogio })
  $correcoes = @($correcoes | Where-Object { $_ -is [System.Collections.IDictionary] })
  $inv = Get-Inventario
  $dados = [ordered]@{ v = $VERSAO; em = Get-Iso (Get-Date) }
  foreach ($k in $inv.Keys) { $dados[$k] = $inv[$k] }
  $dados.updates = Get-Atualizacoes
  $dados.reiniciar = Get-Reiniciar
  $dados.av = Get-Antivirus $inv.servidor
  $dados.firewall = Get-Firewall
  $dados.relogio = $script:Relogio
  $dados.autofix = $auto
  $dados.correcoes = @($correcoes)
  $ARQUP = Join-Path $DIR 'atualizacao.json'
  if (Test-Path $ARQUP) { try { $dados.atualiz = Get-Content $ARQUP -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
  foreach ($x in $correcoes) { Write-Log (($(if ($x.ok) { 'corrigido: ' } else { 'tentativa: ' })) + $x.titulo) }
  $dados.seg = [int]((Get-Date) - $t0).TotalSeconds
  $json = $dados | ConvertTo-Json -Depth 6 -Compress
  if ($Teste) { $dados | ConvertTo-Json -Depth 6; return }
  $body = @{ ka = $chave; fn = 'agente'; args = @($json) } | ConvertTo-Json -Depth 3 -Compress
  $j = Send-Destino $body 90
  if ($j.erro -eq 'chave') { throw 'Chave do agente recusada (trocada ou revogada no app). Rode o instalador do agente de novo.' }
  if ($j.erro) { throw "App: $($j.erro)" }
  # período de teste: repete o envio para a Cloudflare; falha aqui não atrapalha
  if ((Get-Destino) -eq 'copia') { try { $c = Send-Infravex $PILOTO $body 15; if ($c.erro) { throw "recusado: $($c.erro)" } } catch { Write-Log "cópia para a Cloudflare falhou: $($_.Exception.Message)" } }
  try { if ($j.autofix -ne $null) { Set-Content $AUTO $(if ($j.autofix) { '1' } else { '0' }) -Encoding ASCII } } catch {}
  Write-Log ("ok: {0} updates pendentes, antivírus {1}, {2} s" -f $dados.updates.pend, $(if ($dados.av.ativo) { 'ativo' } else { 'DESATIVADO' }), $dados.seg)
  # atualização automática: o app informa a versão mais nova (ou nada, se estiver desligada nesta loja)
  if ($j.atualizar -and $j.atualizar.agente) {
    $up = Update-Infravex 'agente.ps1' ([string]$j.atualizar.agente)
    if ($up) {
      $up.em = Get-Iso (Get-Date)
      [IO.File]::WriteAllText($ARQUP, ($up | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding $false))
      Write-Log $(if ($up.ok) { "atualizado: v$($up.de) -> v$($up.para)" } else { "atualização recusada: $($up.erro)" })
    }
  }
} catch {
  Write-Log ("ERRO (linha {0}): {1}" -f $_.InvocationInfo.ScriptLineNumber, $_.Exception.Message)
  if ($Teste) { throw }
  exit 1
}
