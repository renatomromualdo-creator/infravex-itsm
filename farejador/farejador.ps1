<#
  Farejador de rede — Infravex ITSM
  Faz uma varredura leve da rede da loja (internet, Wi-Fi, aparelhos, portas de risco)
  e envia o resultado para o app. Só roda em redes vinculadas a uma loja.

  Uso:  farejador.ps1            (normal: identifica a loja, fareja e envia)
        farejador.ps1 -Teste     (fareja sem enviar; salva o resultado num arquivo)
        farejador.ps1 -TrocarChave
        farejador.ps1 -Servidor  (modo servidor: roda pelo Agendador de Tarefas como SYSTEM,
                                  usa a chave própria da loja, sem janela nem perguntas)
        farejador.ps1 -MostrarVersao (só mostra a versão; usado no teste da atualização)
  Atualiza-se sozinho quando o app avisa que há versão nova: só aceita arquivo com assinatura digital
  da Infravex, testa antes de trocar e guarda a versão anterior em farejador.ps1.bak.
#>
param([switch]$Teste, [switch]$TrocarChave, [switch]$Auto, [switch]$Servidor, [switch]$Vigia, [switch]$MostrarVersao)
if ($Vigia) { $Servidor = [switch]$true }
if ($Servidor) { $Auto = [switch]$true }

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$VERSAO = '1.14'
if ($MostrarVersao) { Write-Output $VERSAO; exit 0 }
$APP = 'https://app.infravex.com.br/'
$DIR = if ($Servidor) { Join-Path $env:ProgramData 'Infravex\Farejador' } else { Join-Path $env:LOCALAPPDATA 'Infravex\Farejador' }
$CFGSRV = Join-Path $DIR 'servidor.json'
$LOG = Join-Path $DIR $(if ($Vigia) { 'vigia.log' } else { 'farejador.log' })
$CFG = Join-Path $DIR 'config.json'
$HIST = Join-Path $DIR 'historico'
New-Item -ItemType Directory -Force $DIR, $HIST | Out-Null

$PORTAS = [ordered]@{
  21 = 'FTP'; 22 = 'SSH'; 23 = 'Telnet'; 80 = 'HTTP'; 443 = 'HTTPS'; 445 = 'SMB'; 554 = 'RTSP'
  1433 = 'SQL Server'; 3306 = 'MySQL'; 3389 = 'RDP'; 5432 = 'PostgreSQL'; 5900 = 'VNC'
  8000 = 'Hikvision'; 8080 = 'HTTP-alt'; 8291 = 'Winbox'; 9100 = 'Impressora'; 34567 = 'DVR XMEye'; 37777 = 'DVR Intelbras/Dahua'
}

# ---------------- utilidades ----------------
function Write-Titulo($t) { if (-not $Auto) { Write-Host ''; Write-Host "  $t" -ForegroundColor Cyan } }
function Write-Passo($t) { if (-not $Auto) { Write-Host "   • $t" -ForegroundColor Gray } }
function Write-Log($t) {
  if (-not $Servidor) { return }
  try {
    $l = @(if (Test-Path $LOG) { Get-Content $LOG -Encoding UTF8 | Select-Object -Last 300 }) + ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $t)
    [IO.File]::WriteAllLines($LOG, [string[]]$l, (New-Object Text.UTF8Encoding $false))
  } catch {}
}
function ConvertTo-Mac($m) {
  $x = ([string]$m).ToUpper() -replace '[^0-9A-F]', ''
  if ($x.Length -ne 12 -or $x -eq '000000000000' -or $x -eq 'FFFFFFFFFFFF') { return '' }
  return ($x -replace '(..)(?!$)', '$1-')
}
function Test-MacAleatorio($m) { return ($m.Length -ge 2 -and '26AE'.Contains($m.Substring(1, 1))) }
function Get-Media($v) { if (@($v).Count) { return [math]::Round((@($v) | Measure-Object -Average).Average, 1) } return $null }

$script:Achados = New-Object System.Collections.ArrayList
function Add-Achado($sev, $titulo, $det, $sug) {
  [void]$script:Achados.Add([ordered]@{ sev = $sev; titulo = $titulo; det = $det; sug = $sug })
}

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

# ---------------- chave e API ----------------
function Get-ChaveServidor {
  if (-not (Test-Path $CFGSRV)) { throw 'Chave do servidor não configurada. Rode o instalador do modo servidor.' }
  Add-Type -AssemblyName System.Security
  $c = Get-Content $CFGSRV -Raw | ConvertFrom-Json
  $b = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($c.chave), $null, 'LocalMachine')
  return [Text.Encoding]::UTF8.GetString($b)
}
function Get-Chave {
  if ($Servidor) { return Get-ChaveServidor }
  $c = if (Test-Path $CFG) { Get-Content $CFG -Raw | ConvertFrom-Json } else { $null }
  if ($c -and $c.chave -and -not $TrocarChave) {
    $s = ConvertTo-SecureString $c.chave
    return [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
  }
  if ($Auto) { throw 'Chave não configurada. Rode o farejador manualmente uma vez.' }
  Write-Host ''
  Write-Host '  Primeira vez: cole a chave do farejador (no app: Configurações > Chave do farejador > Copiar chave).' -ForegroundColor Yellow
  $s = Read-Host '  Chave' -AsSecureString
  [pscustomobject]@{ chave = (ConvertFrom-SecureString $s) } | ConvertTo-Json | Set-Content $CFG -Encoding UTF8
  return [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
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
$script:FilaCopia = New-Object System.Collections.ArrayList; $script:FalhasCopia = 0
function Send-Copia([string]$body, [bool]$guardar) {
  # período de teste: repete o envio para a Cloudflare. Uma falha aqui nunca atrapalha a loja. O sinal do vigia fica guardado (até 3 h) e vai depois.
  if ((Get-Destino) -ne 'copia') { $script:FilaCopia.Clear(); return }
  if ($guardar) { [void]$script:FilaCopia.Add($body); while ($script:FilaCopia.Count -gt 36) { $script:FilaCopia.RemoveAt(0) } }
  try {
    if ($guardar) {
      for ($i = 0; $i -lt 6 -and $script:FilaCopia.Count; $i++) {
        $b = [regex]::Replace([string]$script:FilaCopia[0], '(\\"agora\\":)\d+', ('${1}' + [int][math]::Floor(([datetime]::UtcNow - [datetime]'1970-01-01').TotalMinutes)))
        $j = Send-Infravex $PILOTO $b 10; if ($j.erro) { throw "recusado: $($j.erro)" }
        $script:FilaCopia.RemoveAt(0)
      }
    } else { $j = Send-Infravex $PILOTO $body 10; if ($j.erro) { throw "recusado: $($j.erro)" } }
    if ($script:FalhasCopia) { Write-Log "cópia para a Cloudflare voltou após $($script:FalhasCopia) falha(s)"; $script:FalhasCopia = 0 }
  } catch {
    $script:FalhasCopia++
    if ($script:FalhasCopia -le 3 -or $script:FalhasCopia % 60 -eq 0) { Write-Log "cópia para a Cloudflare falhou: $($_.Exception.Message)" }
  }
}
function Invoke-Api($fn, [object[]]$fnArgs = @()) {
  $body = $(if ($Servidor) { @{ ks = $script:Chave; fn = $fn; args = $fnArgs } } else { @{ k = $script:Chave; fn = $fn; args = $fnArgs } }) | ConvertTo-Json -Depth 5 -Compress
  # no servidor da loja (farejada agendada), se a API demorar ou falhar, tenta de novo até 2 vezes antes de desistir
  $tentativas = $(if ($Servidor -and -not $Vigia) { 3 } else { 1 })
  for ($n = 1; ; $n++) {
    try {
      $j = Send-Destino $body $(if ($fn -eq 'pulso') { 20 } else { 90 })
      if ($j.erro -eq 'pausa') { throw 'sistema em manutenção, tento de novo sozinho' }
      break
    } catch {
      if ($n -ge $tentativas) { throw }
      Write-Log "API não respondeu ($fn, tentativa $n de $tentativas): $($_.Exception.Message)"
      Start-Sleep -Seconds (Get-Random -Minimum 20 -Maximum 60)
    }
  }
  if ($j.erro -eq 'chave') {
    if ($Servidor) { throw 'Chave do servidor recusada (revogada ou trocada no app). Gere uma nova e rode o instalador de novo.' }
    if (Test-Path $CFG) { Remove-Item $CFG -Force }
    throw 'Chave inválida. Rode o farejador de novo e cole a chave atual do app.'
  }
  if ($j.erro) { throw "Servidor: $($j.erro)" }
  $script:UltimaResp = $j
  if ($Servidor -and @('vigia', 'pulso', 'salvarFarejo', 'registrarErro') -contains $fn) { Send-Copia $body ($fn -eq 'vigia') }
  return $j.r
}

# ---------------- rede atual ----------------
function Get-RedeAtual {
  $rotas = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -ne '0.0.0.0' }
  $rota = $rotas | Sort-Object { $_.RouteMetric + (Get-NetIPInterface -InterfaceIndex $_.ifIndex -AddressFamily IPv4).InterfaceMetric } | Select-Object -First 1
  if (-not $rota) { return $null }
  $idx = $rota.ifIndex; $gw = $rota.NextHop
  $ip = Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 | Select-Object -First 1
  $ad = Get-NetAdapter -InterfaceIndex $idx
  $dns = @((Get-DnsClientServerAddress -InterfaceIndex $idx -AddressFamily IPv4).ServerAddresses)
  $null = (New-Object Net.NetworkInformation.Ping).Send($gw, 1000)
  $nb = Get-NetNeighbor -InterfaceIndex $idx -IPAddress $gw -ErrorAction SilentlyContinue | Select-Object -First 1
  $wifi = ($ad.PhysicalMediaType -match '802\.11') -or ($ad.NdisPhysicalMedium -eq 9)
  [pscustomobject]@{
    idx = $idx; ip = $ip.IPAddress; prefixo = [int]$ip.PrefixLength; gateway = $gw
    gwMac = (ConvertTo-Mac $nb.LinkLayerAddress); dns = $dns; adaptador = $ad.InterfaceDescription
    tipo = $(if ($wifi) { 'Wi-Fi' } else { 'Cabo' }); velLink = [string]$ad.LinkSpeed
    dhcp = [string](Get-NetIPInterface -InterfaceIndex $idx -AddressFamily IPv4).Dhcp
  }
}

# ---------------- Wi-Fi (netsh) ----------------
function Get-Pares($texto) {
  foreach ($l in ($texto -split "`r?`n")) { if ($l -match '^\s*(.+?)\s+:\s(.*)$') { [pscustomobject]@{ k = $matches[1].Trim(); v = $matches[2].Trim() } } }
}
function Get-WifiInfo {
  $out = (netsh wlan show interfaces) | Out-String
  if ($out -match 'locali[sz]a|location') { return @{ erro = 'localizacao' } }
  $w = [ordered]@{}
  foreach ($p in (Get-Pares $out)) {
    switch -Regex ($p.k) {
      '^SSID$' { $w.ssid = $p.v }
      '^(Sinal|Signal)' { $w.sinal = [int]($p.v -replace '\D', '') }
      '^(Canal|Channel)' { $w.canal = [int]($p.v -replace '\D', '') }
      '^(Banda|Band)' { $w.banda = $p.v }
      '^(Autentica|Authentication)' { $w.auth = $p.v }
      '^(Cifra|Cipher)' { $w.cifra = $p.v }
      '^(Tipo de r|Radio type)' { $w.radio = $p.v }
      '^(Taxa de recep|Receive rate)' { $w.taxaRx = $p.v }
    }
  }
  if (-not $w.ssid) { return $null }
  # redes vizinhas: pede uma busca nova ao Windows; guarda só a contagem por canal (não guarda nomes)
  try {
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class InfravexWlan {
  [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(uint v, IntPtr r, out uint nv, out IntPtr h);
  [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr h, IntPtr r);
  [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr list);
  [DllImport("wlanapi.dll")] static extern int WlanScan(IntPtr h, ref Guid g, IntPtr ssid, IntPtr ie, IntPtr r);
  [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);
  public static int Scan() {
    uint nv; IntPtr h; if (WlanOpenHandle(2, IntPtr.Zero, out nv, out h) != 0) return -1;
    IntPtr list; int n = 0;
    if (WlanEnumInterfaces(h, IntPtr.Zero, out list) == 0) {
      int count = Marshal.ReadInt32(list);
      for (int i = 0; i < count; i++) {
        Guid g = (Guid)Marshal.PtrToStructure(new IntPtr(list.ToInt64() + 8 + i * 532), typeof(Guid));
        if (WlanScan(h, ref g, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) == 0) n++;
      }
      WlanFreeMemory(list);
    }
    WlanCloseHandle(h, IntPtr.Zero); return n;
  }
}
'@
    if ([InfravexWlan]::Scan() -gt 0) { Start-Sleep -Seconds 5 }
  } catch {}
  $viz = @{}; $cur = $null; $ssidCur = ''
  $outN = (netsh wlan show networks mode=bssid) | Out-String
  foreach ($l in ($outN -split "`r?`n")) {
    if ($l -match '^SSID \d+\s*:\s?(.*)$') { $ssidCur = $matches[1].Trim(); continue }
    if ($l -match '^\s*BSSID \d+') { $cur = @{ ssid = $ssidCur }; continue }
    if ($cur -and $l -match '^\s*(Sinal|Signal)\s*:\s*(\d+)') { $cur.sinal = [int]$matches[2] }
    if ($cur -and $l -match '^\s*(Canal|Channel)\s*:\s*(\d+)') {
      $cur.canal = [int]$matches[2]
      if ($cur.ssid -ne $w.ssid -and $cur.sinal -ge 30) { $viz["$($cur.canal)"] = 1 + [int]$viz["$($cur.canal)"] }
      $cur = $null
    }
  }
  $w.vizinhas = $viz
  return $w
}

# ---------------- testes de internet ----------------
function Measure-Ping($alvo, $n = 20) {
  $p = New-Object Net.NetworkInformation.Ping; $t = @(); $perdas = 0
  for ($i = 0; $i -lt $n; $i++) {
    try { $r = $p.Send($alvo, 1000); if ($r.Status -eq 'Success') { $t += [int]$r.RoundtripTime } else { $perdas++ } } catch { $perdas++ }
    Start-Sleep -Milliseconds 80
  }
  $jit = $null
  if ($t.Count -gt 1) { $d = for ($i = 1; $i -lt $t.Count; $i++) { [math]::Abs($t[$i] - $t[$i - 1]) }; $jit = Get-Media $d }
  [ordered]@{ alvo = $alvo; med = (Get-Media $t); max = $(if ($t.Count) { ($t | Measure-Object -Maximum).Maximum } else { $null }); perda = [math]::Round(100 * $perdas / $n); jitter = $jit }
}
function Measure-Dns($servidores) {
  foreach ($s in $servidores) {
    $tempos = @(); $falhas = 0
    foreach ($nome in 'www.google.com', 'www.microsoft.com', 'www.gov.br') {
      $sw = [Diagnostics.Stopwatch]::StartNew()
      try { Resolve-DnsName $nome -Server $s -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop | Out-Null; $tempos += $sw.ElapsedMilliseconds } catch { $falhas++ }
    }
    [ordered]@{ srv = $s; ms = (Get-Media $tempos); falhas = $falhas }
  }
}
function Measure-Download {
  try {
    $req = [Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=30000000')
    $req.Timeout = 10000; $req.ReadWriteTimeout = 10000
    $res = $req.GetResponse(); $st = $res.GetResponseStream()
    $buf = New-Object byte[] 65536; $tot = 0; $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 10) { $n = $st.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $tot += $n }
    $seg = $sw.Elapsed.TotalSeconds; $res.Close()
    if ($seg -gt 0) { return [math]::Round($tot * 8 / $seg / 1e6, 1) }
  } catch {}
  return $null
}

# ---------------- varredura da rede local ----------------
function ConvertTo-IpNum($ip) { $b = [Net.IPAddress]::Parse($ip).GetAddressBytes(); [Array]::Reverse($b); return [uint64][BitConverter]::ToUInt32($b, 0) }
function ConvertFrom-IpNum([uint64]$n) { $b = [BitConverter]::GetBytes([uint32]$n); [Array]::Reverse($b); return (New-Object Net.IPAddress (,$b)).ToString() }

function Get-Aparelhos($rede) {
  $pref = [math]::Max($rede.prefixo, 22)
  $tam = [uint64][math]::Pow(2, 32 - $pref)
  $ipn = ConvertTo-IpNum $rede.ip
  $base = $ipn - ($ipn % $tam)
  $lista = @(for ($x = $base + 1; $x -lt $base + $tam - 1; $x++) { if ($x -ne $ipn) { ConvertFrom-IpNum $x } })
  $vivos = @{}
  for ($i = 0; $i -lt $lista.Count; $i += 128) {
    $lote = $lista[$i..([math]::Min($i + 127, $lista.Count - 1))]
    $ts = foreach ($a in $lote) { $p = New-Object Net.NetworkInformation.Ping; [pscustomobject]@{ ip = $a; p = $p; t = $p.SendPingAsync($a, 800) } }
    try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($ts | ForEach-Object { $_.t })) } catch {}
    foreach ($x in $ts) { if ($x.t.Status -eq 'RanToCompletion' -and $x.t.Result.Status -eq 'Success') { $vivos[$x.ip] = [int]$x.t.Result.RoundtripTime }; $x.p.Dispose() }
  }
  Start-Sleep -Milliseconds 800
  $macs = @{}
  Get-NetNeighbor -InterfaceIndex $rede.idx -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object {
    $m = ConvertTo-Mac $_.LinkLayerAddress
    $n = ConvertTo-IpNum $_.IPAddress
    if ($m -and $n -gt $base -and $n -lt $base + $tam - 1 -and $n -ne $ipn) {
      $estadoOk = @('Reachable', 'Delay', 'Probe') -contains [string]$_.State
      if ($estadoOk -or $vivos.ContainsKey($_.IPAddress)) { $macs[$_.IPAddress] = $m }
    }
  }
  $ips = @($vivos.Keys) + @($macs.Keys) | Sort-Object -Unique { ConvertTo-IpNum $_ }
  $ap = foreach ($a in $ips) { [ordered]@{ ip = $a; mac = [string]$macs[$a]; nome = ''; portas = @(); ping = $vivos.ContainsKey($a) } }
  return [pscustomobject]@{ lista = @($ap); faixa = "$(ConvertFrom-IpNum $base)/$pref"; capacidade = [int]($tam - 2); limitada = ($rede.prefixo -lt 22) }
}

function Add-Nomes($aps) {
  $ts = foreach ($a in $aps) { [pscustomobject]@{ a = $a; t = [Net.Dns]::GetHostEntryAsync($a.ip) } }
  try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($ts | ForEach-Object { $_.t }), 4000) } catch {}
  foreach ($x in $ts) { if ($x.t.Status -eq 'RanToCompletion' -and $x.t.Result.HostName -ne $x.a.ip) { $x.a.nome = ($x.t.Result.HostName -split '\.')[0] } }
}

function Add-Portas($aps) {
  $pares = foreach ($a in $aps) { foreach ($p in $PORTAS.Keys) { [pscustomobject]@{ a = $a; p = $p } } }
  for ($i = 0; $i -lt @($pares).Count; $i += 300) {
    $lote = @($pares)[$i..([math]::Min($i + 299, @($pares).Count - 1))]
    $ts = foreach ($x in $lote) { $c = New-Object Net.Sockets.TcpClient; [pscustomobject]@{ x = $x; c = $c; t = $c.ConnectAsync($x.a.ip, $x.p) } }
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($ts | ForEach-Object { $_.t }), 1200) } catch {}
    foreach ($y in $ts) { if ($y.t.Status -eq 'RanToCompletion') { $y.x.a.portas += $y.x.p }; try { $y.c.Close() } catch {} }
  }
}

# ---------------- identificação (só no notebook; preenche a "Doc. de visitas" do app) ----------------
# Operadora: descobre o IP público e consulta por DNS (Team Cymru) de qual provedor ele é.
function Get-Operadora {
  try {
    $t = [string](Invoke-WebRequest 'https://1.1.1.1/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 8).Content
    if ($t -notmatch '(?m)^ip=(\d+)\.(\d+)\.(\d+)\.(\d+)\s*$') { return '' }
    $rev = "$($Matches[4]).$($Matches[3]).$($Matches[2]).$($Matches[1])"
    $txt = { param($n) (@(Resolve-DnsName $n -Type TXT -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.Strings })[0].Strings) -join '' }
    $asn = ((((& $txt "$rev.origin.asn.cymru.com") -split '\|')[0]).Trim() -split '\s+')[0]
    if ($asn -notmatch '^\d+$') { return '' }
    $nome = (((& $txt "AS$asn.asn.cymru.com") -split '\|')[-1]).Trim() -replace ',\s*[A-Z]{2}$', ''
    if ($nome -match 'TELEF.NICA') { return 'Vivo' }
    if ($nome -match '\bCLARO\b') { return 'Claro' }
    if ($nome -match '^TIM\b') { return 'TIM' }
    return $nome
  } catch { return '' }
}
# Resposta do protocolo de descoberta da Ubiquiti (UDP 10001): cabeçalho de 4 bytes e campos tipo/tamanho/valor
function ConvertFrom-Ubiquiti([byte[]]$b) {
  $r = @{ nome = ''; modelo = '' }; $cod = ''
  if (-not $b -or $b.Length -lt 7 -or @(1, 2) -notcontains [int]$b[0]) { return $null }
  $i = 4
  while ($i + 3 -le $b.Length) {
    $tp = [int]$b[$i]; $n = 256 * [int]$b[$i + 1] + [int]$b[$i + 2]; $i += 3
    if ($i + $n -gt $b.Length) { break }
    if ($n -and @(0x0B, 0x0C, 0x14, 0x15) -contains $tp) {
      $s = ([Text.Encoding]::UTF8.GetString($b, $i, $n) -replace '[\x00-\x1F]', '').Trim()
      if ($tp -eq 0x0B) { $r.nome = $s } elseif ($tp -eq 0x14) { $r.modelo = $s } else { $cod = $s }
    }
    $i += $n
  }
  if (-not $r.modelo) { $r.modelo = $cod }
  if (-not $r.nome -and -not $r.modelo) { return $null }
  return $r
}
function Get-TituloWeb([string]$html) {
  if ($html -match 'RouterOS\s+v?(\d[\w.]*)') { return "MikroTik RouterOS $($Matches[1])" }
  if ($html -match '(?is)<title[^>]*>(.*?)</title>') {
    $s = ([Net.WebUtility]::HtmlDecode($Matches[1]) -replace '\s+', ' ').Trim()
    if ($s -match '^(index|home|login|untitled|document|web ?service|.*(not found|forbidden|unauthorized|error|bad request|redirect).*)$') { return '' }
    return $s.Substring(0, [math]::Min(60, $s.Length))
  }
  return ''
}
# Só leitura: pergunta aos equipamentos Ubiquiti quem são e lê o título da página inicial dos que têm página web. Não envia senha.
function Add-Identidade($aps) {
  $porIp = @{}; foreach ($a in $aps) { $porIp[$a.ip] = $a }
  $u = $null
  try {
    $u = New-Object Net.Sockets.UdpClient 0
    $u.Client.IOControl(-1744830452, [byte[]](0, 0, 0, 0), $null) | Out-Null  # ignora "porta inalcançável"
    foreach ($a in $aps) { try { [void]$u.Send([byte[]](1, 0, 0, 0), 4, $a.ip, 10001) } catch {} }
    $fim = (Get-Date).AddSeconds(2)
    while ((Get-Date) -lt $fim) {
      if (-not $u.Available) { Start-Sleep -Milliseconds 50; continue }
      $de = New-Object Net.IPEndPoint ([Net.IPAddress]::Any, 0)
      try { $id = ConvertFrom-Ubiquiti ($u.Receive([ref]$de)) } catch { continue }
      $a = $porIp[$de.Address.ToString()]
      if ($a -and $id) { $a.fab = 'Ubiquiti'; if ($id.modelo) { $a.modelo = "Ubiquiti $($id.modelo)" }; if ($id.nome) { $a.nome = $id.nome } }
    }
  } catch {} finally { if ($u) { $u.Close() } }
  try {
    Add-Type -AssemblyName System.Net.Http
    $hc = New-Object Net.Http.HttpClient; $hc.Timeout = [TimeSpan]::FromSeconds(4); $hc.MaxResponseContentBufferSize = 300000
    $ts = foreach ($a in @($aps | Where-Object { -not $_.modelo -and $_.portas -contains 80 } | Select-Object -First 60)) { [pscustomobject]@{ a = $a; t = $hc.GetStringAsync("http://$($a.ip)/") } }
    if (@($ts).Count) { try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($ts | ForEach-Object { $_.t }), 6000) } catch {} }
    foreach ($x in $ts) { if ($x.t.Status -eq 'RanToCompletion') { $m = Get-TituloWeb $x.t.Result; if ($m) { $x.a.modelo = $m } } }
    $hc.Dispose()
  } catch {}
  foreach ($a in $aps) { if (-not $a.modelo -and $a.portas -contains 8291) { $a.modelo = 'MikroTik' } }
}
function Get-TipoProvavel($a, $gw) {
  $p = $a.portas
  if ($a.ip -eq $gw) { return 'Roteador / Firewall' }
  if ($p -contains 8291) { return 'Roteador / Firewall' }
  if ($a.fab -eq 'Ubiquiti') { if ($a.modelo -match '^Ubiquiti (UAP|U\d|UAL|UAC|UFL|E7|NanoHD|LiteAP)') { return 'Antena Wi-Fi' }; if ($a.modelo -match '^Ubiquiti (US|USW|USL|USM|EdgeSwitch)') { return 'Switch' } }
  if ($a.modelo -match '\bEAP\d{3}') { return 'Antena Wi-Fi' }
  if ($p -contains 9100) { return 'Impressora' }
  if (($p -contains 37777) -or ($p -contains 34567) -or ($p -contains 8000) -or ($p -contains 554)) { return 'Câmera / DVR' }
  if (($p -contains 3389) -and (($p -contains 1433) -or ($p -contains 3306) -or ($p -contains 5432))) { return 'Servidor' }
  if (($p -contains 445) -or ($p -contains 3389)) { return 'PC / Caixa' }
  if ($a.mac -and (Test-MacAleatorio $a.mac)) { return 'Celular / pessoal' }
  return ''
}

# ---------------- análise ----------------
function Invoke-Analise($r, $ctxAtivos) {
  $gw = $r.internet.gw; $ext = $r.internet.ext; $wifiNb = ($r.rede.tipo -eq 'Wi-Fi')
  if ($gw.perda -ge 5) { Add-Achado 'alto' "Perda de $($gw.perda)% até o roteador" "Ping no roteador $($r.rede.gateway)." $(if ($wifiNb) { 'Teste pelo cabo para separar Wi-Fi de rede. Se o problema for o Wi-Fi, reposicione o ponto de acesso ou troque o canal.' } else { 'Verifique cabo, porta do switch e o próprio roteador.' }) }
  elseif ($gw.perda -gt 0) { Add-Achado 'medio' "Perda leve ($($gw.perda)%) até o roteador" '' 'Acompanhe; se repetir, verifique cabo/Wi-Fi.' }
  if ($gw.med -ne $null -and $gw.med -gt $(if ($wifiNb) { 30 } else { 5 })) { Add-Achado 'medio' "Latência alta até o roteador ($($gw.med) ms)" "Máx. $($gw.max) ms." 'Rede local congestionada ou Wi-Fi fraco: verifique switch, loop de rede ou interferência.' }

  $dnsOk = @($r.internet.dns | Where-Object { $_.falhas -lt 3 }).Count -gt 0
  if ($ext.med -eq $null -and $r.internet.down -eq $null -and ($r.download -or -not $dnsOk)) { Add-Achado 'alto' 'Sem acesso à internet' 'Nem ping nem download funcionaram.' 'Verifique o link do provedor, o modem e as rotas do roteador.' }
  elseif ($ext.med -eq $null) { Add-Achado 'info' 'Ping para a internet bloqueado' '8.8.8.8 e 1.1.1.1 não responderam ao ping, mas a internet responde (DNS/download).' 'Normal se o firewall bloqueia ICMP; latência e perda não foram medidas.' }
  else {
    if ($ext.perda -ge 5) { Add-Achado 'alto' "Perda de $($ext.perda)% até a internet" "Ping em $($ext.alvo)." 'Abra chamado com o provedor com este teste; verifique também o modem.' }
    elseif ($ext.perda -gt 0) { Add-Achado 'medio' "Perda leve ($($ext.perda)%) até a internet" '' 'Acompanhe nas próximas visitas.' }
    if ($ext.med -gt 80) { Add-Achado 'medio' "Latência alta na internet ($($ext.med) ms)" '' 'Pode afetar maquininhas/TEF e sistemas na nuvem. Verifique uso de banda e o provedor.' }
    if ($ext.jitter -gt 30) { Add-Achado 'medio' "Oscilação alta (jitter $($ext.jitter) ms)" '' 'Afeta chamadas VoIP e TEF. Verifique saturação do link e QoS.' }
    if ($ext.med -ne $null -and $ext.perda -eq 0 -and $ext.med -le 80 -and $ext.jitter -le 30) { Add-Achado 'ok' "Internet estável ($($ext.med) ms, sem perda)" '' '' }
  }
  if ($r.internet.down -ne $null) {
    if ($r.internet.down -lt 10) { Add-Achado 'medio' "Download baixo no teste ($($r.internet.down) Mbps)" 'Medido em 10 s; pode variar com o uso da loja no momento.' 'Compare com o plano contratado; repita fora do horário de pico.' }
    else { Add-Achado 'ok' "Download de $($r.internet.down) Mbps" '' '' }
  }
  foreach ($c in @($r.correcoes)) { if ($c.ok) { Add-Achado 'ok' "🔧 Corrigido automaticamente: $($c.titulo)" '' '' } }
  $dnsRuins = @($r.internet.dns | Where-Object { $_.falhas -gt 0 })
  foreach ($d in $dnsRuins) { Add-Achado 'alto' "DNS $($d.srv) falhou em $($d.falhas) de 3 consultas" '' 'Remova ou corrija este DNS no DHCP/roteador.' }
  $lento = @($r.internet.dns | Where-Object { $_.ms -gt 150 })
  foreach ($d in $lento) { Add-Achado 'medio' "DNS $($d.srv) lento ($($d.ms) ms)" '' 'Use DNS mais rápido (ex.: 1.1.1.1 / 8.8.8.8) ou o do provedor.' }
  if (@($r.internet.dns).Count -eq 1) { Add-Achado 'info' 'Só um servidor DNS configurado' "DNS: $($r.rede.dns -join ', ')" 'Configure um segundo DNS no DHCP para redundância.' }
  if (-not $dnsRuins.Count -and -not $lento.Count) { Add-Achado 'ok' 'DNS respondendo bem' (($r.internet.dns | ForEach-Object { "$($_.srv): $($_.ms) ms" }) -join ' • ') '' }

  $w = $r.wifi
  if ($w -and $w.erro -eq 'localizacao') { Add-Achado 'info' 'Wi-Fi não analisado' 'O Windows exige a Localização ativa para ler os dados do Wi-Fi.' 'Ative em Configurações > Privacidade e segurança > Localização (e permita para aplicativos da área de trabalho).' }
  elseif ($w) {
    if ($w.sinal -lt 40) { Add-Achado 'alto' "Sinal do Wi-Fi fraco ($($w.sinal)%)" "Rede $($w.ssid), canal $($w.canal)." 'Reposicione o ponto de acesso ou adicione outro AP nesta área.' }
    elseif ($w.sinal -lt 60) { Add-Achado 'medio' "Sinal do Wi-Fi razoável ($($w.sinal)%)" "Rede $($w.ssid)." 'Verifique a cobertura nos pontos de uso (caixa, cozinha, recepção).' }
    if ($w.auth -match 'Abert|Open|WEP') { Add-Achado 'alto' "Wi-Fi sem segurança adequada ($($w.auth))" "Rede $($w.ssid)." 'Configure WPA2-Personal (AES) ou WPA3 com senha forte.' }
    elseif ($w.auth -match '^WPA-' -or $w.cifra -match 'TKIP') { Add-Achado 'medio' "Wi-Fi com criptografia antiga ($($w.auth) / $($w.cifra))" '' 'Mude para WPA2-AES ou WPA3.' }
    $c = [int]$w.canal
    if ($c -ge 1 -and $c -le 14) {
      $sobrep = { param($ch) $s = 0; foreach ($k in $w.vizinhas.Keys) { if ([math]::Abs([int]$k - $ch) -le 4) { $s += $w.vizinhas[$k] } }; $s }
      $n = & $sobrep $c
      if ($n -ge 5) {
        $melhor = 1, 6, 11 | Sort-Object { & $sobrep $_ } | Select-Object -First 1
        Add-Achado 'medio' "Canal $c do Wi-Fi congestionado" "$n redes vizinhas no mesmo canal ou em canais sobrepostos." $(if ($melhor -ne $c) { "Mude para o canal $melhor (menos ocupado agora) ou use 5 GHz." } else { 'Prefira 5 GHz para os aparelhos que suportam.' })
      }
    } elseif ($c -gt 14 -and [int]$w.vizinhas["$c"] -ge 3) { Add-Achado 'medio' "Canal $c (5 GHz) dividido com $($w.vizinhas["$c"]) redes" '' 'Troque para um canal 5 GHz livre.' }
    if ($w.sinal -ge 60 -and $w.auth -notmatch 'Abert|Open|WEP|^WPA-') { Add-Achado 'ok' "Wi-Fi $($w.ssid): sinal $($w.sinal)%, $($w.auth)" "Canal $($w.canal) $($w.banda)" '' }
  }

  $aps = $r.aparelhos
  $uso = [math]::Round(100 * $aps.Count / [math]::Max(1, $r.faixa.capacidade))
  if ($uso -ge 80) { Add-Achado 'medio' "Faixa de IPs quase cheia ($uso%)" "$($aps.Count) aparelhos em $($r.faixa.rede)." 'Aumente a faixa do DHCP ou reduza o tempo de concessão.' }
  if ($r.faixa.limitada) { Add-Achado 'info' 'Rede grande: varredura limitada' "Máscara /$($r.rede.prefixo); farejado só $($r.faixa.rede)." '' }

  $com = { param($p) @($aps | Where-Object { $_.portas -contains $p }) }
  $lst = { param($l) ($l | ForEach-Object { if ($_.nome) { "$($_.nome) ($($_.ip))" } else { $_.ip } }) -join ', ' }
  $x = & $com 23; if ($x.Count) { Add-Achado 'alto' 'Telnet aberto' (& $lst $x) 'Telnet trafega senha sem criptografia: desative e use SSH ou HTTPS.' }
  $x = & $com 5900; if ($x.Count) { Add-Achado 'alto' 'VNC aberto' (& $lst $x) 'Confirme senha forte ou desative; prefira o AnyDesk já usado na loja.' }
  $x = & $com 34567; if ($x.Count) { Add-Achado 'alto' 'DVR com porta 34567 (XMEye)' (& $lst $x) 'Modelo com falhas conhecidas: troque a senha padrão, atualize o firmware e não redirecione essa porta no roteador.' }
  $x = & $com 21; if ($x.Count) { Add-Achado 'medio' 'FTP aberto' (& $lst $x) 'FTP não criptografa senha: desative se não for usado.' }
  $x = & $com 3389; if ($x.Count) { Add-Achado 'medio' "Área de trabalho remota (RDP) ativa em $($x.Count) máquina(s)" (& $lst $x) 'Confirme que a porta 3389 NÃO está redirecionada no roteador e que a NLA está ativa.' }
  $g = $aps | Where-Object { $_.ip -eq $r.rede.gateway } | Select-Object -First 1
  if ($g -and ($g.portas -contains 80) -and -not ($g.portas -contains 443)) { Add-Achado 'medio' 'Painel do roteador só em HTTP' "Roteador $($r.rede.gateway)." 'Ative HTTPS no painel e confirme que a senha padrão foi trocada.' }
  if ($g -and ($g.portas -contains 8291)) { Add-Achado 'info' 'Winbox (MikroTik) acessível na rede' '' 'Restrinja o Winbox por IP ou lista de endereços.' }
  $x = @($aps | Where-Object { ($_.portas -contains 37777) -or ($_.portas -contains 8000) -or ($_.portas -contains 554) })
  if ($x.Count) { Add-Achado 'info' "$($x.Count) câmera(s)/DVR na rede" (& $lst $x) 'Confira se a senha padrão foi trocada e se não há porta redirecionada no roteador.' }
  $x = @($aps | Where-Object { ($_.portas -contains 1433) -or ($_.portas -contains 3306) -or ($_.portas -contains 5432) })
  if ($x.Count) { Add-Achado 'info' 'Banco de dados acessível na rede' (& $lst $x) 'Normal em servidor de PDV; confirme que não usa senha padrão (ex.: sa sem senha).' }

  # inventário do app
  $comIp = @($ctxAtivos | Where-Object { @($_.ips).Count -or @($_.macs).Count })
  foreach ($a in $aps) { $a.tipo = Get-TipoProvavel $a $r.rede.gateway; $a.aleatorio = [bool]($a.mac -and (Test-MacAleatorio $a.mac)) }
  foreach ($at in $comIp) {
    $porMac = $aps | Where-Object { $_.mac -and @($at.macs) -contains $_.mac } | Select-Object -First 1
    $porIp = $aps | Where-Object { @($at.ips) -contains $_.ip } | Select-Object -First 1
    $achado = if ($porMac) { $porMac } else { $porIp }
    if ($achado) {
      $achado.ativoId = $at.id; $achado.ativoNome = $at.nome
      if ($porMac -and @($at.ips).Count -and -not (@($at.ips) -contains $porMac.ip)) { Add-Achado 'medio' "$($at.nome) mudou de IP" "Cadastrado: $(@($at.ips) -join ', ') • Agora: $($porMac.ip)" 'Crie uma reserva no DHCP ou fixe o IP, e atualize o cadastro.' }
    } else {
      Add-Achado 'medio' "Equipamento não encontrado: $($at.nome)" "IP/MAC cadastrado: $((@($at.ips) + @($at.macs)) -join ', ')" 'Verifique se está ligado e na rede, ou se mudou de IP.'
    }
  }
  if (-not $comIp.Count -and -not $script:Avaliacao) { Add-Achado 'info' 'Nenhum equipamento da loja tem IP/MAC cadastrado' '' 'Cadastre os aparelhos encontrados (botão "Cadastrar" no app) para o farejador avisar quando algum sumir ou mudar de IP.' }
  $desc = @($aps | Where-Object { -not $_.ativoId -and -not $_.aleatorio -and $_.ip -ne $r.rede.gateway })
  if ($comIp.Count -and $desc.Count) { Add-Achado 'info' "$($desc.Count) aparelho(s) sem cadastro" (& $lst $desc) 'Cadastre os que forem da loja; investigue os que não reconhecer.' }
  $cel = @($aps | Where-Object { $_.aleatorio }).Count
  if ($cel) { Add-Achado 'info' "$cel aparelho(s) pessoais (celulares) na rede" 'MAC aleatório, típico de celular.' $(if ($w -and $w.ssid) { 'Se forem de clientes/funcionários, separe numa rede de visitantes.' } else { '' }) }
}

# ================= vigia de link (modo servidor, roda sempre) =================
# A cada minuto mede a internet (latência e perda), o roteador e os equipamentos, e manda um "pulso" ao app.
# A cada 5 min manda o sinal completo (histórico de minuto, quedas e resumo dos equipamentos).
if ($Vigia) {
  $mtx = New-Object Threading.Mutex($false, 'Global\InfravexFarejadorVigia')
  try { if (-not $mtx.WaitOne(0)) { exit 0 } } catch [Threading.AbandonedMutexException] {}
  $ARQV = Join-Path $DIR 'vigia-estado.json'
  function Save-Vigia { try { [IO.File]::WriteAllText($ARQV, ($script:V | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding $false)) } catch {} }
  function Test-Alvo($ip) { try { return ((New-Object Net.NetworkInformation.Ping).Send($ip, 1500).Status -eq 'Success') } catch { return $false } }
  function Test-Internet {
    foreach ($ip in '8.8.8.8', '1.1.1.1', '208.67.222.222') { if (Test-Alvo $ip) { return $true } }
    try {
      $c = New-Object Net.Sockets.TcpClient; $ar = $c.BeginConnect('1.1.1.1', 443, $null, $null)
      $ok = $ar.AsyncWaitHandle.WaitOne(2500) -and $c.Connected; $c.Close(); return $ok
    } catch { return $false }
  }
  # 5 pings em dois destinos (um por segundo); vale o destino que respondeu melhor
  # $extra: destinos de teste dos links da loja (cada um preso a um link no roteador)
  function Measure-Link($extra = @()) {
    $al = @('8.8.8.8', '1.1.1.1'); $tm = @{}; foreach ($d in $al) { $tm[$d] = @() }
    foreach ($d in $extra) { $tm[$d] = @() }
    for ($i = 0; $i -lt 5; $i++) {
      $t0 = Get-Date
      $ts = foreach ($d in @($al) + @($extra)) { $k = $null; try { $k = (New-Object Net.NetworkInformation.Ping).SendPingAsync($d, 1500) } catch {}; [pscustomobject]@{ d = $d; t = $k } }
      $tasks = [Threading.Tasks.Task[]]@($ts | Where-Object { $_.t } | ForEach-Object { $_.t })
      if ($tasks.Count) { try { [void][Threading.Tasks.Task]::WaitAll($tasks, 2500) } catch {} }
      foreach ($x in $ts) { if ($x.t -and $x.t.IsCompleted -and -not $x.t.IsFaulted -and $x.t.Result.Status -eq 'Success') { $tm[$x.d] += [int]$x.t.Result.RoundtripTime } }
      $falta = 1000 - ((Get-Date) - $t0).TotalMilliseconds
      if ($i -lt 4 -and $falta -gt 20) { Start-Sleep -Milliseconds ([int]$falta) }
    }
    $b = $al | Sort-Object @{ e = { -$tm[$_].Count } }, @{ e = { if ($tm[$_].Count) { ($tm[$_] | Measure-Object -Average).Average } else { 99999 } } } | Select-Object -First 1
    $v = @($tm[$b])
    $script:LkMed = @{}
    foreach ($d in $extra) { $q = @($tm[$d]); $script:LkMed[$d] = @{ ms = $(if ($q.Count) { [int][math]::Round(($q | Measure-Object -Average).Average) } else { -1 }); perda = [int](100 * (5 - $q.Count) / 5) } }
    if ($v.Count) { return [pscustomobject]@{ net = $true; ms = [int][math]::Round(($v | Measure-Object -Average).Average); max = [int]($v | Measure-Object -Maximum).Maximum; perda = [int](100 * (5 - $v.Count) / 5) } }
    # nenhum ping respondeu: confirma por outro caminho (há redes que bloqueiam ping)
    $n = Test-Internet
    return [pscustomobject]@{ net = [bool]$n; ms = -1; max = -1; perda = $(if ($n) { -1 } else { 100 }) }
  }
  # Por onde sai cada destino: endereço que responde no 2o e no 3o salto (o 1o é o roteador da loja).
  function Get-Caminhos($destinos) {
    $buf = New-Object byte[] 32; $r = @{}
    $ts = foreach ($d in $destinos) { foreach ($s in 2, 3) { $k = $null; try { $k = (New-Object Net.NetworkInformation.Ping).SendPingAsync($d, 1200, $buf, (New-Object Net.NetworkInformation.PingOptions $s, $true)) } catch {}; [pscustomobject]@{ d = $d; s = $s; t = $k } } }
    $tasks = [Threading.Tasks.Task[]]@($ts | Where-Object { $_.t } | ForEach-Object { $_.t })
    if ($tasks.Count) { try { [void][Threading.Tasks.Task]::WaitAll($tasks, 3000) } catch {} }
    foreach ($d in $destinos) {
      $r[$d] = @{ 2 = ''; 3 = '' }
      foreach ($x in $ts) { if ($x.d -eq $d -and $x.t -and $x.t.IsCompleted -and -not $x.t.IsFaulted -and [string]$x.t.Result.Status -in 'TtlExpired', 'TimeExceeded') { $r[$d][$x.s] = [string]$x.t.Result.Address } }
    }
    return $r
  }
  # mesmo caminho? $true/$false; $null = não deu para saber
  function Test-MesmoCaminho($a, $b) {
    if (-not $a -or -not $b) { return $null }
    if ($a[2] -and $b[2]) { return ($a[2] -eq $b[2]) }
    if ($a[3] -and $b[3]) { return ($a[3] -eq $b[3]) }
    return $null
  }
  # Estado de cada link neste minuto. $script:LkCam guarda o caminho conhecido de cada link (aprendido quando são diferentes).
  function Get-EstadoLinks($links) {
    $cam = Get-Caminhos (@($links | ForEach-Object { $_.alvo }) + '8.8.8.8')
    $r = foreach ($l in $links) { $m = $script:LkMed[$l.alvo]; [pscustomobject]@{ id = $l.id; alvo = $l.alvo; est = $(if ($m.perda -lt 100) { 'ok' } else { 'off' }); ms = $m.ms; perda = $m.perda; c = $cam[$l.alvo] } }
    $r = @($r); $on = @($r | Where-Object { $_.est -eq 'ok' })
    $junto = @{}
    for ($i = 0; $i -lt $on.Count; $i++) { for ($j = $i + 1; $j -lt $on.Count; $j++) { if ((Test-MesmoCaminho $on[$i].c $on[$j].c) -eq $true) { $junto[$on[$i].id] = $on[$j].id; $junto[$on[$j].id] = $on[$i].id } } }
    foreach ($x in $on) {
      if (-not $junto[$x.id]) { if ($on.Count -ge 2 -and ($x.c[2] -or $x.c[3])) { $script:LkCam[$x.id] = $x.c }; continue }
      # dois destinos pelo mesmo link: se dá para ver que este desviou para o link do outro, ele caiu; senão falta a rota no roteador
      $meu = $script:LkCam[$x.id]; $doOutro = $script:LkCam[$junto[$x.id]]
      if ($meu -and $doOutro) {
        if ((Test-MesmoCaminho $x.c $meu) -eq $true) { continue }
        if ((Test-MesmoCaminho $x.c $doOutro) -eq $true) { $x.est = 'off'; $x.ms = -1; $x.perda = 100; continue }
      }
      $x.est = 'rota'
    }
    $script:LkUso = ''
    $u = @($r | Where-Object { $_.est -eq 'ok' -and (Test-MesmoCaminho $_.c $cam['8.8.8.8']) -eq $true }); if ($u.Count -eq 1) { $script:LkUso = $u[0].id }
    return $r
  }
  function Get-MinutoUtc { [int][math]::Floor(([datetime]::UtcNow - [datetime]'1970-01-01').TotalMinutes) }
  function Get-Gateway {
    try { return (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1).NextHop } catch { return '' }
  }
  # testa os equipamentos cadastrados da loja (ping em paralelo; quem falhar tem uma 2a chance)
  function Test-Equipamentos($lista) {
    $ts = foreach ($a in $lista) {
      $t = $null; try { $t = (New-Object Net.NetworkInformation.Ping).SendPingAsync([string]$a.alvo, 1200) } catch {}
      [pscustomobject]@{ a = $a; t = $t }
    }
    $tasks = [Threading.Tasks.Task[]]@($ts | Where-Object { $_.t } | ForEach-Object { $_.t })
    if ($tasks.Count) { try { [void][Threading.Tasks.Task]::WaitAll($tasks, 8000) } catch {} }
    # 2a chance, também em paralelo, para quem não respondeu
    $ts2 = @{}
    foreach ($x in $ts) { if ($x.t -and -not $x.t.IsFaulted -and -not ($x.t.IsCompleted -and $x.t.Result.Status -eq 'Success')) { try { $ts2[[string]$x.a.id] = (New-Object Net.NetworkInformation.Ping).SendPingAsync([string]$x.a.alvo, 1500) } catch {} } }
    if ($ts2.Count) { try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($ts2.Values), 6000) } catch {} }
    foreach ($x in $ts) {
      $r = 'off'; $ms = $null; $ipv = ''
      if (-not $x.t -or $x.t.IsFaulted) { $r = if ([string]$x.a.alvo -match '^\d{1,3}(\.\d{1,3}){3}$') { 'off' } else { 'nome' } }
      elseif ($x.t.IsCompleted -and $x.t.Result.Status -eq 'Success') { $r = 'ok'; $ms = [int]$x.t.Result.RoundtripTime; $ipv = [string]$x.t.Result.Address }
      if ($r -eq 'off') {
        $k = $ts2[[string]$x.a.id]
        if ($k -and $k.IsCompleted -and -not $k.IsFaulted -and $k.Result.Status -eq 'Success') { $r = 'ok'; $ms = [int]$k.Result.RoundtripTime; $ipv = [string]$k.Result.Address }
      }
      if ($ipv -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { $ipv = '' }
      [ordered]@{ id = [string]$x.a.id; r = $r; ms = $ms; ip = $ipv }
    }
  }
  function Get-IpPublico {
    try {
      $t = (Invoke-WebRequest 'https://1.1.1.1/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 10).Content
      if ($t -match '(?m)^ip=(.+)$') { return $Matches[1].Trim() }
    } catch {}
    return ''
  }
  try { $script:Chave = Get-Chave } catch { Write-Log "ERRO: $($_.Exception.Message)"; exit 1 }
  $script:V = $null
  if (Test-Path $ARQV) { try { $script:V = Get-Content $ARQV -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
  if (-not $script:V) { $script:V = [pscustomobject]@{ dia = ''; mon = 0; down = 0; quedas = 0; dias = @(); pend = @(); queda = $null } }
  $script:V.dias = @($script:V.dias | Where-Object { $_ }); $script:V.pend = @($script:V.pend | Where-Object { $_ })
  # se a máquina desligou no meio de uma queda, a queda termina no último minuto anotado
  if ($script:V.queda) {
    $q = $script:V.queda
    $q | Add-Member -NotePropertyName fim -NotePropertyValue $q.ult -Force
    if ($q.min -ge 1) { $script:V.pend += $q; $script:V.quedas++ }
    $script:V.queda = $null
  }
  Write-Log "vigia iniciado v$VERSAO"
  $gw = Get-Gateway; $gwEm = Get-Date
  $ultEnvio = [datetime]::MinValue; $ip = ''; $ipEm = [datetime]::MinValue; $falhasEnvio = 0
  $alvos = @(); $alvosEm = [datetime]::MinValue; $updEm = [datetime]::MinValue
  $am = New-Object System.Collections.ArrayList   # medições de minuto ainda não enviadas
  $ev = New-Object System.Collections.ArrayList   # mudanças de estado dos equipamentos ainda não enviadas
  $eqAc = @{}; $eqUlt = @{}; $pulsoApos = [datetime]::MinValue
  # links de internet da loja (quando há mais de um): configuração vem do app a cada sinal
  $links = @(); $lkAm = @{}; $lkOff = @{}; $script:LkCam = @{}; $script:LkMed = @{}; $script:LkUso = ''
  while ($true) {
    $agora = Get-Date
    $dia = $agora.ToString('yyyy-MM-dd')
    if ($script:V.dia -ne $dia) {
      if ($script:V.dia) { $script:V.dias = @($script:V.dias) + [pscustomobject]@{ dia = $script:V.dia; mon = $script:V.mon; down = $script:V.down; quedas = $script:V.quedas } }
      $script:V.dia = $dia; $script:V.mon = 0; $script:V.down = 0; $script:V.quedas = 0
    }
    if (($agora - $gwEm).TotalMinutes -ge 10 -or -not $gw) { $gw = Get-Gateway; $gwEm = $agora }
    $lk = Measure-Link @($links | ForEach-Object { $_.alvo }); $net = $lk.net; $min = Get-MinutoUtc
    $gwMs = -1; $gwOk = $false
    if ($gw) { try { $g = (New-Object Net.NetworkInformation.Ping).Send($gw, 1500); if ($g.Status -eq 'Success') { $gwOk = $true; $gwMs = [int]$g.RoundtripTime } } catch {} }
    [void]$am.Add(@($min, $lk.ms, $lk.max, $lk.perda, $gwMs, [int]$net)); while ($am.Count -gt 1440) { $am.RemoveAt(0) }
    $eq = @(); if ($alvos.Count) { $eq = @(Test-Equipamentos $alvos) }
    foreach ($x in $eq) {
      if (-not $eqAc[$x.id]) { $eqAc[$x.id] = @{ n = 0; k = 0 } }
      $eqAc[$x.id].n++; if ($x.r -eq 'ok') { $eqAc[$x.id].k++ }
      if ($eqUlt[$x.id] -ne $x.r) { $eqUlt[$x.id] = $x.r; [void]$ev.Add(@($min, $x.id, $x.r)) }
    }
    while ($ev.Count -gt 1000) { $ev.RemoveAt(0) }
    $pl = [ordered]@{ net = [int]$net; ms = $lk.ms; perda = $lk.perda; gw = $gwMs; eq = @($eq | ForEach-Object { , @($_.id, $_.r, $(if ($null -eq $_.ms) { -1 } else { $_.ms })) }) }
    $enviou = $false; $mudouLink = $false
    if ($links.Count) {
      $le = @(Get-EstadoLinks $links)
      foreach ($x in $le) {
        if (-not $lkAm[$x.id]) { $lkAm[$x.id] = New-Object System.Collections.ArrayList }
        [void]$lkAm[$x.id].Add(@($min, $x.est, $x.ms, $x.perda)); while ($lkAm[$x.id].Count -gt 1440) { $lkAm[$x.id].RemoveAt(0) }
        # link caído há 2 min, ou que voltou depois disso: manda o sinal na hora, sem esperar os 5 min
        if ($x.est -eq 'off') { $lkOff[$x.id] = 1 + [int]$lkOff[$x.id]; if ($lkOff[$x.id] -eq 2) { $mudouLink = $true; Write-Log "link $($x.id) caiu" } }
        else { if ([int]$lkOff[$x.id] -ge 2) { $mudouLink = $true; Write-Log "link $($x.id) voltou após $($lkOff[$x.id]) min" }; $lkOff[$x.id] = 0 }
      }
      $pl.lk = @($le | ForEach-Object { , @($_.id, $_.est, $_.ms, $_.perda) }); $pl.uso = $script:LkUso
    }
    $script:V.mon++
    $forcar = $false
    if (-not $net) {
      $script:V.down++
      if (-not $script:V.queda) { $script:V.queda = [pscustomobject]@{ ini = $agora.ToString('yyyy-MM-ddTHH:mm:sszzz'); ult = $agora.ToString('yyyy-MM-ddTHH:mm:sszzz'); min = 0; gwFalhou = $false } }
      $script:V.queda.min++; $script:V.queda.ult = $agora.ToString('yyyy-MM-ddTHH:mm:sszzz')
      if (-not $gwOk) { $script:V.queda.gwFalhou = $true }
    } elseif ($script:V.queda) {
      $q = $script:V.queda
      $q | Add-Member -NotePropertyName fim -NotePropertyValue $agora.ToString('yyyy-MM-ddTHH:mm:sszzz') -Force
      $script:V.pend = @($script:V.pend) + $q; $script:V.quedas++; $script:V.queda = $null
      Write-Log "queda: $($q.ini) -> $($q.fim) ($($q.min) min, roteador $(if ($q.gwFalhou) { 'falhou' } else { 'ok' }))"
      $forcar = $true
    }
    Save-Vigia
    if ($net -and ($forcar -or ($mudouLink -and $agora -ge $pulsoApos) -or ($agora - $ultEnvio).TotalMinutes -ge 5)) {
      if (($agora - $ipEm).TotalMinutes -ge 15 -or $forcar) { $n = Get-IpPublico; if ($n) { $ip = $n }; $ipEm = $agora }
      $p = [ordered]@{ v = $VERSAO; host = $env:COMPUTERNAME; ip = $ip; gw = $gw; dia = $script:V.dia; mon = $script:V.mon; down = $script:V.down; quedas = $script:V.quedas
        dias = @($script:V.dias); pend = @($script:V.pend) }
      $querAlvos = (($agora - $alvosEm).TotalMinutes -ge 30)
      $p.querAlvos = $querAlvos
      if ($eq.Count) { $p.eq = @($eq | ForEach-Object { $_.n = $eqAc[$_.id].n; $_.k = $eqAc[$_.id].k; $_ }) }
      $p.agora = Get-MinutoUtc; $p.am = $am.ToArray(); $p.ev = $ev.ToArray(); $p.pl = $pl; $enviou = $true
      if ($links.Count) { $p.lks = @{}; foreach ($x in $links) { $p.lks[$x.id] = @(if ($lkAm[$x.id]) { $lkAm[$x.id].ToArray() }) } }
      try {
        $resp = Invoke-Api 'vigia' @(($p | ConvertTo-Json -Depth 6 -Compress))
        $script:V.dias = @(); $script:V.pend = @(); Save-Vigia
        $am.Clear(); $ev.Clear(); $eqAc = @{}; $lkAm = @{}
        if ($resp -and $resp.PSObject.Properties['links']) {
          $nv = @($resp.links | Where-Object { $_ -and $_.id -and $_.alvo })
          if ((($nv | ForEach-Object { "$($_.id)=$($_.alvo)" }) -join ';') -ne (($links | ForEach-Object { "$($_.id)=$($_.alvo)" }) -join ';')) { $links = $nv; $lkOff = @{}; $script:LkCam = @{}; Write-Log "links monitorados: $($nv.Count)" }
        }
        $ultEnvio = $agora; $falhasEnvio = 0
        if ($querAlvos -and $resp -and $resp.PSObject.Properties['alvos']) {
          $novo = -not $alvos.Count
          $alvos = @($resp.alvos | Where-Object { $_ -and $_.alvo }); $alvosEm = $agora
          if ($novo -and $alvos.Count) { $ultEnvio = $agora.AddMinutes(-4) }
        }
        # versão nova avisada pelo app: atualiza (no máximo 1 tentativa por hora) e reinicia o vigia com o código novo
        $na = $script:UltimaResp.atualizar
        if ($na -and $na.farejador -and ($agora - $updEm).TotalHours -ge 1) {
          $nv = $null; try { $nv = [version][string]$na.farejador } catch {}
          if ($nv -and $nv -gt [version]$VERSAO) {
            $updEm = $agora
            $up = Update-Infravex 'farejador.ps1' ([string]$na.farejador)
            if ($up -and $up.ok) {
              Write-Log "vigia: atualizado v$VERSAO -> v$($up.para); reiniciando"
              try { $mtx.ReleaseMutex() } catch {}
              Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -ArgumentList '-NoProfile -NonInteractive -WindowStyle Hidden -Command "Start-Sleep -Seconds 5; Start-ScheduledTask -TaskName ''Infravex Vigia''"'
              exit 0
            } elseif ($up) {
              Write-Log "vigia: atualização recusada: $($up.erro)"
              try { [void](Invoke-Api 'registrarErro' @("Atualização automática recusada: $($up.erro)", $env:COMPUTERNAME)) } catch {}
            }
          }
        }
      } catch {
        $falhasEnvio++
        if ($falhasEnvio -le 3 -or $falhasEnvio % 60 -eq 0) { Write-Log "ERRO envio: $($_.Exception.Message)" }
        if ($_.Exception.Message -like 'Chave do servidor recusada*') { $ultEnvio = $agora.AddMinutes(55); $pulsoApos = $agora.AddMinutes(60) }
      }
    }
    # pulso: estado deste minuto (nos minutos sem sinal completo). Se falhar, não faz mal: o histórico vai no próximo sinal.
    if ($net -and -not $enviou -and $agora -ge $pulsoApos) {
      try { [void](Invoke-Api 'pulso' @(($pl | ConvertTo-Json -Depth 5 -Compress))) }
      catch { $pulsoApos = $agora.AddMinutes($(if ($_.Exception.Message -like 'Chave do servidor recusada*') { 60 } else { 2 })) }
    }
    $resto = 60 - ((Get-Date) - $agora).TotalSeconds
    if ($resto -gt 1) { Start-Sleep -Seconds ([int]$resto) }
  }
  exit 0
}


try {
  if (-not $Auto) {
    try { $Host.UI.RawUI.WindowTitle = 'Farejador Infravex' } catch {}
    Clear-Host
    Write-Host ''
    Write-Host '  ╔══════════════════════════════════════╗' -ForegroundColor DarkCyan
    Write-Host '  ║   INFRAVEX · Farejador de rede  v1   ║' -ForegroundColor DarkCyan
    Write-Host '  ╚══════════════════════════════════════╝' -ForegroundColor DarkCyan
  }
  # no servidor, a chave vem primeiro: assim qualquer erro da farejada ainda pode ser avisado ao app
  if ($Servidor -and -not $Teste) { $script:Chave = Get-Chave; Write-Log "inicio v$VERSAO (usuario $env:USERNAME)" }
  # farejadas agendadas (03/09/15/21h) de todas as lojas caíam no mesmo minuto e congestionavam a API: espalha até 2,5 min
  if ($Servidor -and -not $Teste -and (Get-Date).Minute -lt 3) { Start-Sleep -Seconds (Get-Random -Minimum 5 -Maximum 150) }
  $rede = Get-RedeAtual
  if (-not $rede) { throw 'Sem conexão de rede com gateway.' }
  Write-Titulo "Rede: $($rede.ip)/$($rede.prefixo) • gateway $($rede.gateway) • $($rede.tipo)"
  $wifi = if ($rede.tipo -eq 'Wi-Fi') { Get-WifiInfo } else { $null }
  if ($Servidor -and $wifi -and $wifi.erro) { $wifi = $null }

  $lojaId = 'teste'; $lojaNome = 'Teste'; $ativos = @()
  if ($Servidor -and -not $Teste) {
    $ctx = Invoke-Api 'servidorContexto'
    $lojaId = $ctx.loja.id; $lojaNome = $ctx.loja.nome; $ativos = @($ctx.ativos)
  }
  elseif (-not $Teste) {
    $script:Chave = Get-Chave
    Write-Passo 'Consultando o app...'
    $ctx = Invoke-Api 'farejoContexto'
    # notebook: se houver versão nova assinada, atualiza e reabre o farejador já na versão nova
    if (-not $Auto -and $script:UltimaResp.atualizar -and $script:UltimaResp.atualizar.farejador) {
      $up = Update-Infravex 'farejador.ps1' ([string]$script:UltimaResp.atualizar.farejador)
      if ($up -and $up.ok) {
        Write-Host "  Farejador atualizado para a versão $($up.para). Reabrindo..." -ForegroundColor Green
        Start-Sleep -Seconds 2
        Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
        exit 0
      } elseif ($up) { Write-Host "  Aviso: atualização automática recusada ($($up.erro)). Seguindo na versão $VERSAO." -ForegroundColor Yellow }
    }
    $avs = @($ctx.avaliacoes)
    $vinc = @($ctx.redes) | Where-Object { $_.gwMac -eq $rede.gwMac } | Select-Object -First 1
    $conhecida = $vinc -and $vinc.lojaId -and ((@($ctx.lojas) + $avs) | Where-Object { $_.id -eq $vinc.lojaId })
    # no modo automático, só fareja lojas fixas (avaliação de possível cliente é sempre manual)
    if ($conhecida -and -not ($Auto -and $vinc.lojaId -like 'av_*')) { $lojaId = $vinc.lojaId }
    else {
      if ($Auto) { exit 0 }
      if ($vinc -and -not $vinc.lojaId) { Write-Host '  Esta rede foi marcada como "não é de cliente".' -ForegroundColor Yellow }
      else { Write-Host '  Rede ainda não vinculada a uma loja.' -ForegroundColor Yellow }
      $lojas = @($ctx.lojas | Sort-Object nome)
      $avs = @($avs | Sort-Object nome)
      $ops = @($lojas) + @($avs)
      if ($lojas.Count) { Write-Host '  Clientes fixos:' -ForegroundColor Gray }
      for ($i = 0; $i -lt $lojas.Count; $i++) { Write-Host ("   {0,2}) {1}" -f ($i + 1), $lojas[$i].nome) }
      if ($avs.Count) { Write-Host '  Avaliações de possíveis clientes:' -ForegroundColor Gray }
      for ($i = 0; $i -lt $avs.Count; $i++) { Write-Host ("   {0,2}) {1}  (avaliação)" -f ($lojas.Count + $i + 1), $avs[$i].nome) }
      Write-Host ''
      Write-Host '    N) NOVA AVALIAÇÃO: possível cliente (ainda não é cliente fixo)' -ForegroundColor Cyan
      Write-Host '    0) Não é rede de cliente (não farejar)'
      $op = (Read-Host '  Qual é esta rede? Número ou N').Trim()
      if ($op -match '^[nN]$') {
        $nm = (Read-Host '  Nome do possível cliente (ex.: Padaria Bom Pão — Mooca)').Trim()
        if (-not $nm) { throw 'Nome não informado.' }
        $ct = (Read-Host '  Contato (nome / telefone, opcional)').Trim()
        $av = Invoke-Api 'novaAvaliacao' @($nm, $ct)
        $lojaId = $av.id; $avs += $av
      }
      elseif ($op -match '^\d+$' -and [int]$op -le $ops.Count) { $lojaId = if ([int]$op -eq 0) { '' } else { $ops[[int]$op - 1].id } }
      else { throw 'Opção inválida.' }
      [void](Invoke-Api 'vincularRede' @($lojaId, $rede.gwMac, $(if ($wifi) { $wifi.ssid } else { '' }), $rede.gateway))
      if (-not $lojaId) { Write-Host '  Ok, esta rede será ignorada.' -ForegroundColor Gray; if (-not $Auto) { Read-Host '  Enter para fechar' | Out-Null }; exit 0 }
      Write-Host '  Rede vinculada. Nas próximas vezes ela é reconhecida sozinha.' -ForegroundColor Green
    }
    $script:Avaliacao = $lojaId -like 'av_*'
    if ($script:Avaliacao) { $lojaNome = 'Avaliação: ' + (@($avs) | Where-Object { $_.id -eq $lojaId } | Select-Object -First 1).nome }
    else { $lojaNome = (@($ctx.lojas) | Where-Object { $_.id -eq $lojaId } | Select-Object -First 1).nome }
    $ativos = @($ctx.ativos | Where-Object { $_.lojaId -eq $lojaId })
  }
  Write-Titulo "Farejando: $lojaNome"
  $ini = Get-Date

  Write-Passo 'Testando roteador e internet (ping)...'
  $pGw = Measure-Ping $rede.gateway
  $pExt = Measure-Ping '8.8.8.8'
  if ($pExt.med -eq $null) { $pExt = Measure-Ping '1.1.1.1' 10 }
  Write-Passo 'Testando DNS...'
  $dns = @(Measure-Dns $rede.dns)
  # correção automática (só no servidor da loja, se ligada no app): DNS falhou -> limpa o cache de DNS do Windows e testa de novo
  $correcoes = @()
  $autoArq = Join-Path $DIR 'autofix.txt'
  $autoOn = -not ((Test-Path $autoArq) -and ((Get-Content $autoArq -Raw).Trim() -eq '0'))
  if ($Servidor -and $autoOn -and @($dns | Where-Object { $_.falhas -gt 0 }).Count) {
    $ruins = @($dns | Where-Object { $_.falhas -gt 0 } | ForEach-Object { $_.srv })
    if ($Teste) { $correcoes += [ordered]@{ tipo = 'dns'; ok = $true; titulo = "DNS $($ruins -join ', ') falhou: limparia o cache de DNS do Windows e testaria de novo"; antes = ''; depois = '' } }
    else {
      try { Clear-DnsClientCache -ErrorAction Stop } catch { cmd /c "ipconfig /flushdns >nul 2>nul" }
      Start-Sleep -Seconds 3
      $dns2 = @(Measure-Dns $ruins)
      foreach ($d in $dns2) {
        $ant = $dns | Where-Object { $_.srv -eq $d.srv } | Select-Object -First 1
        $ok = ($d.falhas -eq 0)
        $correcoes += [ordered]@{ tipo = 'dns'; ok = $ok; antes = "$($ant.falhas) de 3 falharam"; depois = "$($d.falhas) de 3 falharam"
          titulo = $(if ($ok) { "DNS $($d.srv) falhou no 1º teste: limpei o cache de DNS do Windows e o novo teste passou ($($d.ms) ms)" } else { "DNS $($d.srv) continua falhando mesmo após limpar o cache de DNS do Windows: o problema está no DNS, não neste PC" }) }
        if ($ok) { $dns = @($dns | ForEach-Object { if ($_.srv -eq $d.srv) { $d } else { $_ } }) }
      }
    }
  }
  # no servidor, o teste de download roda no máximo 1 vez a cada 20 h (de madrugada, pelo agendamento das 03:00)
  $marca = Join-Path $DIR 'ultimo-download.txt'
  $fazDown = (-not $Servidor) -or -not (Test-Path $marca) -or ((Get-Date) - (Get-Item $marca).LastWriteTime).TotalHours -ge 20
  $down = $null
  if ($fazDown) {
    Write-Passo 'Medindo velocidade de download (10 s)...'
    $down = Measure-Download
    if ($Servidor -and $down -ne $null) { Set-Content $marca (Get-Date -Format s) }
  }
  Write-Passo 'Procurando aparelhos na rede...'
  $var = Get-Aparelhos $rede
  Write-Passo "$($var.lista.Count) aparelho(s) encontrados. Lendo nomes e portas..."
  if ($var.lista.Count) { Add-Nomes $var.lista; Add-Portas $var.lista }
  $oper = ''
  if (-not $Servidor) {
    Write-Passo 'Identificando operadora e modelos dos equipamentos...'
    $oper = Get-Operadora
    if ($var.lista.Count) { Add-Identidade $var.lista }
  }

  $res = [ordered]@{
    v = 1; versao = $VERSAO; lojaId = $lojaId; data = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss'); notebook = $env:COMPUTERNAME
    origem = $(if ($Servidor) { 'servidor' } else { 'notebook' }); download = [bool]$fazDown
    rede = [ordered]@{ ip = $rede.ip; prefixo = $rede.prefixo; gateway = $rede.gateway; gwMac = $rede.gwMac; dns = @($rede.dns); adaptador = $rede.adaptador; tipo = $rede.tipo; velLink = $rede.velLink; dhcp = $rede.dhcp }
    wifi = $wifi
    internet = [ordered]@{ gw = $pGw; ext = $pExt; dns = $dns; down = $down; operadora = $oper }
    faixa = [ordered]@{ rede = $var.faixa; capacidade = $var.capacidade; limitada = $var.limitada }
    aparelhos = @($var.lista)
    correcoes = @($correcoes)
  }
  Invoke-Analise $res $ativos
  $ordem = @{ alto = 0; medio = 1; info = 2; ok = 3 }
  $res.achados = @($script:Achados | Sort-Object { $ordem[$_.sev] })
  $res.duracao = [int]((Get-Date) - $ini).TotalSeconds

  $json = $res | ConvertTo-Json -Depth 8 -Compress
  $arq = Join-Path $HIST ("farejo-{0}-{1}.json" -f $(if ($Teste) { 'teste' } else { $lojaId }), (Get-Date -Format 'yyyyMMdd-HHmm'))
  [IO.File]::WriteAllText($arq, $json, (New-Object Text.UTF8Encoding $false))
  Get-ChildItem $HIST -Filter 'farejo-*.json' | Sort-Object LastWriteTime -Descending | Select-Object -Skip 40 | Remove-Item -Force -ErrorAction SilentlyContinue

  if (-not $Auto) {
    Write-Titulo 'Resultado'
    $cor = @{ alto = 'Red'; medio = 'Yellow'; info = 'Gray'; ok = 'Green' }
    $ico = @{ alto = '[!!]'; medio = '[! ]'; info = '[i ]'; ok = '[ok]' }
    foreach ($a in $res.achados) {
      Write-Host ("   {0} {1}" -f $ico[$a.sev], $a.titulo) -ForegroundColor $cor[$a.sev]
      if ($a.sug) { Write-Host "        → $($a.sug)" -ForegroundColor DarkGray }
    }
  }
  if (-not $Teste) {
    Write-Passo 'Enviando para o app...'
    [void](Invoke-Api 'salvarFarejo' $(if ($Servidor) { @($json, $env:COMPUTERNAME) } else { @($json) }))
    if ($Servidor -and $script:UltimaResp -and $script:UltimaResp.autofix -ne $null) { try { Set-Content (Join-Path $DIR 'autofix.txt') $(if ($script:UltimaResp.autofix) { '1' } else { '0' }) -Encoding ASCII } catch {} }
    if ($Servidor -and $script:UltimaResp -and $script:UltimaResp.atualizar -and $script:UltimaResp.atualizar.farejador) {
      $up = Update-Infravex 'farejador.ps1' ([string]$script:UltimaResp.atualizar.farejador)
      if ($up -and $up.ok) { Write-Log "atualizado: v$($up.de) -> v$($up.para)" }
      elseif ($up) { Write-Log "atualização recusada: $($up.erro)"; try { [void](Invoke-Api 'registrarErro' @("Atualização automática recusada: $($up.erro)", $env:COMPUTERNAME)) } catch {} }
    }
    foreach ($c in $correcoes) { Write-Log (($(if ($c.ok) { 'corrigido: ' } else { 'tentativa: ' })) + $c.titulo) }
    $nA = @($res.achados | Where-Object { $_.sev -eq 'alto' }).Count; $nM = @($res.achados | Where-Object { $_.sev -eq 'medio' }).Count
    Write-Log "ok: $lojaNome • $($var.lista.Count) aparelhos • $nA problema(s), $nM atenção • $($res.duracao) s"
    if (-not $Auto) { Write-Host ''; Write-Host '  ✓ Farejada salva no app (menu Farejador).' -ForegroundColor Green; Write-Host '    Para a documentação da visita: no app, abra a farejada e clique em Gerar documentação.' -ForegroundColor Gray }
  } else { Write-Host ''; Write-Host "  Modo teste: resultado salvo em $arq" -ForegroundColor Green }
} catch {
  $msgErro = $_.Exception.Message
  $linha = $_.InvocationInfo.ScriptLineNumber
  Write-Log "ERRO (linha $linha): $msgErro"
  if ($Servidor -and -not $Teste -and $script:Chave -and $msgErro -notlike 'Chave do servidor recusada*') {
    try { [void](Invoke-Api 'registrarErro' @("$msgErro (linha $linha, v$VERSAO)", $env:COMPUTERNAME)) } catch { Write-Log "ERRO ao avisar o app: $($_.Exception.Message)" }
  }
  if ($Auto) { exit 1 }
  Write-Host ''; Write-Host "  Erro: $($_.Exception.Message)" -ForegroundColor Red
}
if (-not $Auto -and -not $Teste) {
  $o = Read-Host '  Abrir o app agora? (S/N)'
  if ($o -match '^[sS]') { Start-Process $APP }
}
