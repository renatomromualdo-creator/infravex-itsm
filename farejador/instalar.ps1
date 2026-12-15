# Instalador do Farejador de rede Infravex.
# Uso (PowerShell):  irm https://renatomromualdo-creator.github.io/infravex-itsm/farejador/instalar.ps1 | iex
# Rodar de novo atualiza o farejador para a versao mais recente.
& {
  $ErrorActionPreference = 'Stop'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $base = 'https://renatomromualdo-creator.github.io/infravex-itsm/farejador'
  $dir = Join-Path $env:LOCALAPPDATA 'Infravex\Farejador'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $ps1 = Join-Path $dir 'farejador.ps1'
  $ico = Join-Path $dir 'farejador.ico'
  Invoke-WebRequest "$base/farejador.ps1?t=$(Get-Date -Format yyyyMMddHHmmss)" -OutFile $ps1 -UseBasicParsing
  try { Invoke-WebRequest "$base/farejador.ico" -OutFile $ico -UseBasicParsing } catch {}
  Unblock-File $ps1
  $ws = New-Object -ComObject WScript.Shell
  $locais = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))
  $atalhos = @(@('Farejador Infravex', '', 'Farejador de rede Infravex'), @('Validar Wi-Fi Infravex', ' -Validar', 'Mede o Wi-Fi nos pontos de um Projeto Wi-Fi do app'))
  foreach ($p in $locais) {
    foreach ($a in $atalhos) {
      $l = $ws.CreateShortcut((Join-Path $p "$($a[0]).lnk"))
      $l.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
      $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$ps1`"$($a[1])"
      $l.WorkingDirectory = $dir
      $l.Description = $a[2]
      if (Test-Path $ico) { $l.IconLocation = "$ico,0" }
      $l.Save()
    }
  }
  Write-Host ''
  Write-Host '  Farejador Infravex instalado.' -ForegroundColor Green
  Write-Host '  Use o atalho "Farejador Infravex" na area de trabalho ou no menu Iniciar.'
  Write-Host '  Para validar um Projeto Wi-Fi na visita: atalho "Validar Wi-Fi Infravex".'
  Write-Host '  Na primeira vez ele pede a chave do app (Configuracoes > App no celular).'
  Write-Host ''
}
