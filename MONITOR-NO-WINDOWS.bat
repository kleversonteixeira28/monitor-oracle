@echo off
setlocal
title Monitor da empresa no Windows
rem Cria a maquina virtual do monitor neste Windows e liga com a ISO.
rem Precisa do Hyper-V: Windows Pro ou Windows Server.
rem Pode abrir de novo quando quiser: se a maquina ja existe, so mostra a tela.
rem Sem perguntas (como administrador):  MONITOR-NO-WINDOWS.bat /s

set "EU=%~f0"
set "MODO_DIRETO=%~1"

fltmc >nul 2>&1
if not errorlevel 1 goto ADMIN
echo.
echo  O Windows vai pedir permissao de administrador.
powershell -NoProfile -Command "Start-Process -FilePath $env:EU -Verb RunAs"
if errorlevel 1 pause
exit /b

:ADMIN
rem O resto deste arquivo, depois da linha :PS1, e PowerShell.
powershell -NoProfile -Command "& ([scriptblock]::Create(((Get-Content -Raw -LiteralPath $env:EU) -split '(?m)^:PS1\r?$', 2)[1]))"
set "SAIDA=%errorlevel%"
if /i not "%MODO_DIRETO%"=="/s" pause
exit /b %SAIDA%

:PS1
$ErrorActionPreference = 'Stop'
$Nome = 'Monitor da empresa'
$Direto = $env:MODO_DIRETO -eq '/s'

trap {
  Write-Host "`n  Nao deu certo: $($_.Exception.Message)`n" -ForegroundColor Red
  exit 1
}

function Dizer($texto) { Write-Host "  $texto" }
function Parar($texto) { Write-Host "`n  $texto`n" -ForegroundColor Yellow; exit 1 }
function Perguntar($texto) {
  if ($Direto) { return $true }
  (Read-Host "`n  $texto (S/N)") -match '^\s*s'
}
function Escolher($titulo, $lista, $rotulo) {
  $lista = @($lista)
  if ($Direto -or $lista.Count -eq 1) { return $lista[0] }
  Write-Host "`n  $titulo"
  for ($i = 0; $i -lt $lista.Count; $i++) { Dizer "  $($i + 1)  $(& $rotulo $lista[$i])" }
  do { $n = Read-Host '  Numero' } until ($n -match '^\d{1,3}$' -and [int]$n -ge 1 -and [int]$n -le $lista.Count)
  $lista[[int]$n - 1]
}

function Conferir-HyperV {
  if (-not (Get-Command New-VM -ErrorAction SilentlyContinue)) {
    $so = Get-CimInstance Win32_OperatingSystem
    # 98 a 101 = as edicoes Home.
    if (98..101 -contains $so.OperatingSystemSKU) {
      Parar 'Este Windows e Home e nao tem Hyper-V. Use o VirtualBox com a mesma ISO (veja o README).'
    }
    if (-not (Perguntar 'O Hyper-V esta desligado neste Windows. Ligar agora? Vai precisar reiniciar')) { exit 1 }
    Dizer 'Ligando o Hyper-V (alguns minutos)...'
    if ($so.ProductType -eq 1) {
      Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
    } else {
      Install-WindowsFeature Hyper-V -IncludeManagementTools | Out-Null
    }
    Parar 'Hyper-V ligado. Reinicie o Windows e abra este arquivo de novo.'
  }
  if (-not (Get-CimInstance Win32_ComputerSystem).HypervisorPresent) {
    Parar ('O Hyper-V esta instalado, mas nao esta rodando. Reinicie o Windows. Se continuar assim, ' +
      'ligue a virtualizacao na BIOS (Intel VT-x ou AMD SVM).')
  }
}

function Achar-Iso {
  $downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
  $achada = @(Split-Path $env:EU), $downloads |
    ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter 'monitor-empresa.iso' -File -Recurse -Depth 1 -ErrorAction SilentlyContinue } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if ($achada) { return $achada.FullName }
  if ($Direto) { Parar 'Nao achei a monitor-empresa.iso ao lado deste arquivo nem em Downloads.' }
  Dizer 'Nao achei a monitor-empresa.iso. Escolha na janela (se ainda esta no zip, descompacte antes).'
  Add-Type -AssemblyName System.Windows.Forms
  $janela = New-Object System.Windows.Forms.OpenFileDialog
  $janela.Title = 'Escolha a monitor-empresa.iso'
  $janela.Filter = 'ISO|*.iso'
  if ($janela.ShowDialog() -ne 'OK') { Parar 'Sem a ISO nao da para continuar.' }
  $janela.FileName
}

function Criar-Maquina {
  $total = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
  if ($total -lt 8) { Parar "Este PC tem $total GB de memoria. O minimo e 8 GB: metade fica para o monitor." }
  $memoria = if ($total -ge 16) { 8 } else { 4 }

  $iso = Achar-Iso

  $discos = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.FileSystemType -eq 'NTFS' -and $_.SizeRemaining -ge 60GB } |
      Sort-Object { "$($_.DriveLetter):" -ne $env:SystemDrive }, DriveLetter)
  if (-not $discos) { Parar 'Nenhum disco deste PC tem 60 GB livres.' }
  $volume = Escolher 'Em qual disco guardar a maquina virtual? (prefira um SSD)' $discos {
    param($d) '{0}:  {1} GB livres  {2}' -f $d.DriveLetter, [math]::Floor($d.SizeRemaining / 1GB), $d.FileSystemLabel }
  # O arquivo cresce conforme o uso. A folga e para nunca lotar o disco do Windows.
  $tamanho = [math]::Min(120, [math]::Floor($volume.SizeRemaining / 1GB) - 20)
  $pasta = "$($volume.DriveLetter):\MonitorEmpresa"
  $arquivo = "$pasta\monitor.vhdx"
  if (Test-Path -LiteralPath $arquivo) {
    Parar "Ja existe um disco de uma instalacao anterior em $arquivo. Se nao precisa mais dele, apague e abra de novo."
  }

  $comutador = $null
  $existentes = @(Get-VMSwitch -SwitchType External)
  if ($existentes) {
    $comutador = Escolher 'Qual rede do Hyper-V usar?' $existentes { param($c) "$($c.Name)  ($($c.NetAdapterInterfaceDescription))" }
    $rede = "$($comutador.Name) (ja existe no Hyper-V)"
  } else {
    # 1 = conectada. 9 = Wi-Fi, que vai para o fim da lista.
    $placas = @(Get-NetAdapter -Physical | Where-Object { $_.InterfaceOperationalStatus -eq 1 } | Sort-Object { $_.NdisPhysicalMedium -eq 9 }, Name)
    if (-not $placas) { Parar 'Nenhuma placa de rede conectada. Ligue o cabo de rede e abra de novo.' }
    $placa = Escolher 'Qual placa esta na rede da empresa?' $placas {
      param($p) "$($p.Name)  ($($p.InterfaceDescription))$(if ($p.NdisPhysicalMedium -eq 9) { '  Wi-Fi: pode nao funcionar, prefira o cabo' })" }
    $rede = $placa.Name
  }

  Write-Host "`n  Vou criar a maquina virtual `"$Nome`":"
  Dizer "  ISO:      $iso"
  Dizer "  Disco:    $arquivo (ate $tamanho GB)"
  Dizer "  Memoria:  $memoria GB dos $total GB deste PC"
  Dizer "  Rede:     $rede"
  Dizer '  Ela liga sozinha junto com o Windows.'
  if (-not $comutador) { Dizer '  A rede deste PC pode cair por alguns segundos. Salve o que estiver aberto na rede.' }
  if (-not (Perguntar 'Posso criar?')) { exit 1 }

  if (-not $comutador) {
    Dizer 'Ligando a rede da maquina virtual...'
    $comutador = New-VMSwitch -Name 'Rede da empresa' -NetAdapterName $placa.Name -AllowManagementOS $true
  }
  Dizer 'Criando a maquina virtual...'
  New-Item -ItemType Directory -Force -Path $pasta | Out-Null
  New-VM -Name $Nome -Generation 2 -MemoryStartupBytes ($memoria * 1GB) -SwitchName $comutador.Name -Path $pasta `
    -NewVHDPath $arquivo -NewVHDSizeBytes ($tamanho * 1GB) | Out-Null
  try {
    $ajustes = @{
      Name = $Nome; ProcessorCount = 2; StaticMemory = $true
      AutomaticStartAction = 'Start'; AutomaticStartDelay = 30; AutomaticStopAction = 'ShutDown'
    }
    # O Windows 10/11 tira copia da maquina a cada partida, e isso enche o disco.
    if ((Get-Command Set-VM).Parameters.ContainsKey('AutomaticCheckpointsEnabled')) { $ajustes.AutomaticCheckpointsEnabled = $false }
    Set-VM @ajustes
    $dvd = Add-VMDvdDrive -VMName $Nome -Path $iso -Passthru
    # Disco antes do DVD: vazio, ele cai na ISO; instalado, nunca mais volta para ela.
    Set-VMFirmware -VMName $Nome -EnableSecureBoot Off -BootOrder (Get-VMHardDiskDrive -VMName $Nome), $dvd
  } catch {
    # So o que acabou de ser criado aqui, ainda vazio.
    Remove-VM -Name $Nome -Force
    Remove-Item -LiteralPath $arquivo
    throw
  }
}

function Evitar-Sono {
  # A saida do powercfg muda com o idioma; a ordem dos numeros, nao: o penultimo e "na tomada".
  $numeros = @([regex]::Matches((powercfg /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE | Out-String), '0x[0-9a-f]{8}') | ForEach-Object { [Convert]::ToInt64($_.Value, 16) })
  if ($numeros.Count -lt 5 -or $numeros[-2] -eq 0) { return }
  $minutos = [math]::Round($numeros[-2] / 60)
  if (Perguntar "Este PC dorme depois de $minutos minutos parado, e o monitor para junto. Desligar isso quando estiver na tomada?") {
    powercfg /change standby-timeout-ac 0
    powercfg /change hibernate-timeout-ac 0
  }
}

function Terminar-Instalacao {
  $dvd = Get-VMDvdDrive -VMName $Nome | Where-Object Path
  if (-not $dvd) { Dizer 'A maquina ja esta instalada e ligada.'; return }
  Write-Host "`n  Na janela que abriu (as telas sao em ingles):"
  Dizer '  1  Rede: ponha um IP fixo, ou deixe automatico e reserve o IP no roteador'
  Dizer '  2  Disco: e o disco VIRTUAL, pode apagar. O seu Windows nao e tocado'
  Dizer '  3  Usuario: crie o seu nome e a sua senha'
  Dizer '  Se ela pedir "remove the installation medium", aperte Enter.'
  Dizer '  Depois disso ela termina sozinha em 10 a 30 minutos e mostra os enderecos.'
  if ($Direto) { return }
  while ($true) {
    $ip = (Read-Host "`n  Quando os enderecos aparecerem, digite o IP (Enter = fazer isso depois)").Trim()
    if (-not $ip) { Dizer 'Quando ela terminar, abra este arquivo de novo.'; return }
    Dizer 'Conferindo...'
    try { Invoke-RestMethod "http://${ip}:3000/api/health" -TimeoutSec 15 | Out-Null; break }
    catch { Dizer "O Grafana ainda nao respondeu em http://${ip}:3000. Confira o IP ou espere mais um pouco." }
  }
  # Com a ISO presa, a maquina deixaria de ligar no dia em que o arquivo fosse apagado.
  $dvd | Set-VMDvdDrive -Path $null
  Write-Host "`n  Pronto! O monitor esta em http://${ip}:3000" -ForegroundColor Green
  Dizer 'A ISO ja pode ser apagada. Na janela da maquina, entre com o seu usuario e'
  Dizer 'digite:  sudo monitor senhas'
  explorer.exe "http://${ip}:3000"
}

Write-Host "`n  MONITOR DA EMPRESA NO WINDOWS"
Conferir-HyperV
if (-not (Get-VM -Name $Nome -ErrorAction SilentlyContinue)) { Criar-Maquina }
Evitar-Sono
if ((Get-VM -Name $Nome).State -ne 'Running') { Start-VM -Name $Nome }
if (-not $Direto) { vmconnect.exe localhost $Nome }
Terminar-Instalacao
