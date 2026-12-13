@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "port="
set "router="
set /p "router=Keenetic LAN IPv4 [192.168.1.1]: "
if not defined router set "router=192.168.1.1"
set /p "port=Entware SSH port [222]: "
if not defined port set "port=222"
powershell.exe -NoProfile -Command "if ($env:router -notmatch '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' -or $env:port -notmatch '^[0-9]{1,5}$' -or [int]$env:port -lt 1 -or [int]$env:port -gt 65535) { exit 1 }"
if errorlevel 1 goto failed
set "out=%TEMP%\KVAS-%RANDOM%-%RANDOM%.html"
if exist "%out%" goto failed
ssh.exe -T -o ConnectTimeout=8 -p %port% root@%router% "tr -d '\r' | sh" < "%~dp0scripts\snapshot.sh" > "%out%"
if errorlevel 1 goto cleanup
powershell.exe -NoProfile -Command "if ((Get-Content -LiteralPath $env:out -Tail 1) -ne '</script></html>') { exit 1 }"
if errorlevel 1 goto cleanup
echo Private snapshot saved in "%out%"
start "" "%out%"
echo Press a key after viewing to delete the snapshot.
pause >NUL
del "%out%"
exit /b 0
:cleanup
del "%out%" 2>NUL
:failed
echo Unable to create snapshot. Check SSH port, host key and Entware access.
pause
exit /b 1
