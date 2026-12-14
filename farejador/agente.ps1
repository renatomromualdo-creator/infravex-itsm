<#
  Agente Infravex — saúde do PC (Windows)
  Roda pelo Agendador de Tarefas como SYSTEM, sem janela: ao ligar o PC e uma vez por dia.
  Só LÊ informações (atualizações pendentes, disco, antivírus, inventário) e envia ao app.
  Não instala, não altera e não apaga nada no Windows.

  Uso:  agente.ps1          (coleta e envia)
        agente.ps1 -Teste   (coleta e mostra na tela, sem enviar)
#>
param([switch]$Teste)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$VERSAO = '1.0'
$API = 'https://script.google.com/macros/s/AKfycbyHf9XI8n27J9DZlzi9OZSdT__EeJr-mDB-UoPGzK46uGZdrenduff588SxYuRpQ9PWOA/exec'
$DIR = Join-Path $env:ProgramData 'Infravex\Agente'
$CFG = Join-Path $DIR 'agente.json'
$LOG = Join-Path $DIR 'agente.log'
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

# ---------------- execução ----------------
try {
  if (-not $Teste) {
    if (-not (Test-Path $CFG)) { throw 'Agente sem chave. Rode o instalador do agente.' }
    Add-Type -AssemblyName System.Security
    $c = Get-Content $CFG -Raw | ConvertFrom-Json
    $chave = [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($c.chave), $null, 'LocalMachine'))
  }
  $t0 = Get-Date
  $inv = Get-Inventario
  $dados = [ordered]@{ v = $VERSAO; em = Get-Iso (Get-Date) }
  foreach ($k in $inv.Keys) { $dados[$k] = $inv[$k] }
  $dados.updates = Get-Atualizacoes
  $dados.reiniciar = Get-Reiniciar
  $dados.av = Get-Antivirus $inv.servidor
  $dados.firewall = Get-Firewall
  $dados.seg = [int]((Get-Date) - $t0).TotalSeconds
  $json = $dados | ConvertTo-Json -Depth 6 -Compress
  if ($Teste) { $dados | ConvertTo-Json -Depth 6; return }
  $body = @{ ka = $chave; fn = 'agente'; args = @($json) } | ConvertTo-Json -Depth 3 -Compress
  $r = Invoke-WebRequest -Uri $API -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'text/plain; charset=utf-8' -UseBasicParsing -TimeoutSec 90
  $j = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
  if ($j.erro -eq 'chave') { throw 'Chave do agente recusada (trocada ou revogada no app). Rode o instalador do agente de novo.' }
  if ($j.erro) { throw "App: $($j.erro)" }
  Write-Log ("ok: {0} updates pendentes, antivírus {1}, {2} s" -f $dados.updates.pend, $(if ($dados.av.ativo) { 'ativo' } else { 'DESATIVADO' }), $dados.seg)
} catch {
  Write-Log ("ERRO (linha {0}): {1}" -f $_.InvocationInfo.ScriptLineNumber, $_.Exception.Message)
  if ($Teste) { throw }
  exit 1
}
