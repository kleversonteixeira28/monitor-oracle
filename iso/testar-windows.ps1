# Roda o MONITOR-NO-WINDOWS.bat num Hyper-V de verdade e confere se a ISO liga.
# Quem roda e o GitHub (.github/workflows/iso.yml), como administrador.
#   iso\testar-windows.ps1 -Entrega <pasta com a ISO e o .bat> -Provas <pasta>
param([Parameter(Mandatory)][string]$Entrega, [Parameter(Mandatory)][string]$Provas)
$ErrorActionPreference = 'Stop'
$Nome = 'Monitor da empresa'
$Entrega = (Resolve-Path $Entrega).Path
$Provas = (New-Item -ItemType Directory -Force $Provas).FullName
$Atalho = Join-Path $Entrega 'MONITOR-NO-WINDOWS.bat'

function Conferir($texto, $ok) {
  if (-not $ok) { throw "FALHOU: $texto" }
  Write-Host "    ok: $texto"
}

Add-Type -AssemblyName System.Drawing
function Foto($arquivo) {
  $wmi = 'root\virtualization\v2'
  $maquina = Get-WmiObject -Namespace $wmi -Class Msvm_ComputerSystem -Filter "ElementName='$Nome'"
  $servico = Get-WmiObject -Namespace $wmi -Class Msvm_VirtualSystemManagementService
  $pontos = $servico.GetVirtualSystemThumbnailImage($maquina.__PATH, 1024, 768).ImageData
  $imagem = New-Object System.Drawing.Bitmap 1024, 768, ([System.Drawing.Imaging.PixelFormat]::Format16bppRgb565)
  $area = New-Object System.Drawing.Rectangle 0, 0, 1024, 768
  $trava = $imagem.LockBits($area, 'WriteOnly', $imagem.PixelFormat)
  [Runtime.InteropServices.Marshal]::Copy($pontos, 0, $trava.Scan0, $pontos.Length)
  $imagem.UnlockBits($trava)
  $imagem.Save((Join-Path $Provas $arquivo), [System.Drawing.Imaging.ImageFormat]::Png)
}

Write-Host '==> Rodando o atalho'
cmd /c $Atalho /s | Tee-Object (Join-Path $Provas 'atalho.txt')
Conferir 'o atalho terminou sem erro' ($LASTEXITCODE -eq 0)
Start-Sleep 15
Foto 'windows-menu.png'

Write-Host '==> Conferindo a maquina virtual'
$vm = Get-VM -Name $Nome
Conferir 'ligada' ($vm.State -eq 'Running')
Conferir 'liga junto com o Windows' ($vm.AutomaticStartAction -eq 'Start')
Conferir 'desliga com calma' ($vm.AutomaticStopAction -eq 'ShutDown')
Conferir 'sem copias automaticas' (-not $vm.AutomaticCheckpointsEnabled)
Conferir 'memoria fixa' (-not $vm.DynamicMemoryEnabled)
$partida = Get-VMFirmware -VMName $Nome
Conferir 'inicializacao segura desligada' ($partida.SecureBoot -eq 'Off')
Conferir 'disco antes do DVD' ($partida.BootOrder[0].Device -is [Microsoft.HyperV.PowerShell.HardDiskDrive])
$rede = Get-VMSwitch -Name (Get-VMNetworkAdapter -VMName $Nome).SwitchName
Conferir 'na rede de fora' ($rede.SwitchType -eq 'External')

Write-Host '==> Esperando o Linux da ISO responder ao Hyper-V'
$limite = (Get-Date).AddMinutes(8)
while ("$((Get-VM -Name $Nome).Heartbeat)" -notlike 'Ok*') {
  if ((Get-Date) -gt $limite) { Foto 'windows-travou.png'; throw 'FALHOU: o Linux da ISO nao respondeu em 8 minutos' }
  Start-Sleep 5
}
Write-Host '    ok: o Linux ligou'
Start-Sleep 120
Foto 'windows-primeira-tela.png'

Write-Host '==> Abrindo o atalho pela segunda vez'
cmd /c $Atalho /s | Out-Null
Conferir 'a segunda vez nao da erro' ($LASTEXITCODE -eq 0)
Conferir 'continua uma maquina so' (@(Get-VM).Count -eq 1)
Write-Host '==> Atalho aprovado'
