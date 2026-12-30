@echo off
setlocal
rem Instala o agente do Zabbix neste Windows. Copie este arquivo para a maquina
rem que vai ser monitorada e rode como administrador.
rem Sem perguntas:  INSTALAR-AGENTE-WINDOWS.bat 192.168.0.10

net session >nul 2>&1
if errorlevel 1 (
  echo.
  echo  Clique com o botao direito e escolha "Executar como administrador".
  echo.
  pause
  exit /b 1
)

set "MONITOR=%~1"
if "%MONITOR%"=="" set /p MONITOR=  IP do servidor de monitoramento:
if "%MONITOR%"=="" exit /b 1

set "MSI=%TEMP%\zabbix_agent2.msi"
echo.
echo  Baixando o agente do site da Zabbix (18 MB)...
curl -fL -o "%MSI%" "https://cdn.zabbix.com/zabbix/binaries/stable/7.0/latest/zabbix_agent2-7.0-latest-windows-amd64-openssl.msi"
if errorlevel 1 goto FALHOU

echo  Instalando...
rem O instalador ja cria a regra no firewall do Windows (porta 10050).
rem SERVER = so este IP pode perguntar alguma coisa ao agente.
start /wait "" msiexec /i "%MSI%" /qn SERVER=%MONITOR% SERVERACTIVE=%MONITOR% HOSTNAME=%COMPUTERNAME%
if errorlevel 1 goto FALHOU
del "%MSI%"

echo.
echo  Pronto. Agora ponha esta maquina na planilha:
echo    nome: %COMPUTERNAME%    tipo: servidor-windows  (ou pc-windows)
ipconfig | findstr /i "IPv4"
echo.
if "%~1"=="" pause
exit /b 0

:FALHOU
echo.
echo  Nao instalou. Leia a mensagem acima.
echo.
if "%~1"=="" pause
exit /b 1
