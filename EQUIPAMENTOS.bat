@echo off
setlocal
cd /d "%~dp0"
set "PLANILHA=empresa\equipamentos.csv"

if not exist "empresa" mkdir "empresa"
if not exist "%PLANILHA%" copy /y "modelos\equipamentos.csv" "%PLANILHA%" >nul
if not exist "empresa\servidor.txt" goto SERVIDOR

:MENU
set /p SERVIDOR=<empresa\servidor.txt
echo.
echo  EQUIPAMENTOS DA EMPRESA                  servidor: %SERVIDOR%
echo  ---------------------------------------------------------
echo   1  Procurar equipamentos na rede (completa a planilha)
echo   2  Abrir a planilha
echo   3  Cadastrar o que esta na planilha
echo   4  Abrir os paineis no navegador
echo   5  Ver enderecos e senhas
echo   6  Parar de pedir a senha do servidor toda vez
echo   7  Trocar o servidor
echo   0  Sair
echo  ---------------------------------------------------------
set "OPCAO="
set /p OPCAO=  Opcao:
if "%OPCAO%"=="1" goto PROCURAR
if "%OPCAO%"=="2" goto ABRIR
if "%OPCAO%"=="3" goto CADASTRAR
if "%OPCAO%"=="4" goto PAINEIS
if "%OPCAO%"=="5" goto SENHAS
if "%OPCAO%"=="6" goto CHAVE
if "%OPCAO%"=="7" goto SERVIDOR
if "%OPCAO%"=="0" exit /b 0
goto MENU

:SERVIDOR
echo.
echo  O IP aparece na tela da maquina onde o monitor foi instalado.
set "IPNOVO="
set /p IPNOVO=  IP do servidor:
if "%IPNOVO%"=="" exit /b 1
set "USUARIO="
set /p USUARIO=  Usuario que voce criou na instalacao:
if "%USUARIO%"=="" exit /b 1
>empresa\servidor.txt echo %USUARIO%@%IPNOVO%
goto MENU

:PROCURAR
echo.
echo  Feche a planilha no Excel antes de continuar.
set "FAIXA="
set /p FAIXA=  Faixa (Enter = a rede do servidor; ex: 192.168.10.0/24):
scp "%PLANILHA%" %SERVIDOR%:equipamentos.csv
if errorlevel 1 goto FALHOU
ssh -t %SERVIDOR% "sudo monitor procurar %FAIXA% --planilha equipamentos.csv"
if errorlevel 1 goto FALHOU
scp %SERVIDOR%:equipamentos.csv "%PLANILHA%"
if errorlevel 1 goto FALHOU
echo.
echo  A planilha foi atualizada. Abra (opcao 2), confira nomes e tipos, salve,
echo  e depois use a opcao 3.
goto MENU

:ABRIR
start "" "%PLANILHA%"
goto MENU

:CADASTRAR
echo.
echo  Salve a planilha antes de continuar.
pause
scp "%PLANILHA%" %SERVIDOR%:equipamentos.csv
if errorlevel 1 goto FALHOU
ssh -t %SERVIDOR% "sudo monitor cadastrar equipamentos.csv"
goto MENU

:PAINEIS
for /f "tokens=2 delims=@" %%A in ("%SERVIDOR%") do start "" "http://%%A:3000"
goto MENU

:SENHAS
ssh -t %SERVIDOR% "sudo monitor senhas"
goto MENU

:CHAVE
if not exist "%USERPROFILE%\.ssh\id_ed25519" ssh-keygen -t ed25519 -f "%USERPROFILE%\.ssh\id_ed25519"
if errorlevel 1 goto FALHOU
type "%USERPROFILE%\.ssh\id_ed25519.pub" | ssh %SERVIDOR% "mkdir -p -m 700 .ssh && cat >> .ssh/authorized_keys && chmod 600 .ssh/authorized_keys"
if errorlevel 1 goto FALHOU
echo.
echo  Feito. A senha do "sudo" continua sendo pedida, de proposito.
goto MENU

:FALHOU
echo.
echo  Nao deu certo. Confira:
echo   - o servidor esta ligado e na mesma rede?
echo   - o IP e o usuario estao certos? (opcao 7)
echo   - a planilha esta fechada no Excel?
goto MENU
