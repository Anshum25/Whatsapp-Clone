@echo off
title NIVASKY chat server
rem The certificate and app are scoped to the reserved LAN address.
set "NV_IP="
for /f "usebackq delims=" %%i in (`powershell.exe -NoProfile -Command "(Get-NetIPConfiguration | Where-Object IPv4DefaultGateway | Select-Object -First 1).IPv4Address.IPAddress | Select-Object -First 1"`) do set "NV_IP=%%i"
if not "%NV_IP%"=="192.168.0.108" (
  echo NIVASKY requires 192.168.0.108. Check the LAN address before starting.
  goto failed
)
rem Only a server that already answers on the network address is left running.
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash -c "curl -fsS --max-time 8 --cacert ~/.config/nivasky/tls/portal.pem https://%NV_IP%:9443/health" >nul 2>&1
if not errorlevel 1 (
  start "" https://%NV_IP%:9443/
  exit /b
)
rem Stop leftovers from an earlier run: encryption needs the server to be fully stopped.
echo Stopping the old server, if there is one...
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash /home/nivasky/zulip/tools/stop-nivasky
if errorlevel 1 goto failed
rem A server that froze can keep the port even after it is stopped. Only restarting its Linux system frees it.
netstat.exe -ano | findstr.exe /r /c:":9991 .*LISTENING" >nul
if errorlevel 1 goto services
echo The old server is stuck. Restarting its Linux system...
wsl.exe -d NIVASKY-Zulip -u root --exec bash -c "service postgresql stop; service rabbitmq-server stop; service redis-server stop; true"
wsl.exe --terminate NIVASKY-Zulip
timeout.exe /t 5 /nobreak >nul
netstat.exe -ano | findstr.exe /r /c:":9991 .*LISTENING" >nul
if not errorlevel 1 (
  echo Port 9991 is still in use. Restart this PC, then open NIVASKY again.
  goto failed
)
:services
wsl.exe -d NIVASKY-Zulip -u root --exec bash -ec "service postgresql status >/dev/null 2>&1 || service postgresql start; service memcached status >/dev/null 2>&1 || service memcached start; service redis-server status >/dev/null 2>&1 || service redis-server start; service rabbitmq-server status >/dev/null 2>&1 || service rabbitmq-server start"
if errorlevel 1 goto failed
echo Checking chat encryption. The server only starts if everything is encrypted.
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash -ec "cd ~/zulip && source .venv/bin/activate && python manage.py encrypt_chats"
if errorlevel 1 goto failed
echo.
echo   NIVASKY address for everyone on this network:  https://%NV_IP%:9443/
echo.
rem The output goes to a file: a click in this window would otherwise pause the whole server.
echo It is ready about a minute after this. Leave this window open.
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash -ec "cd ~/zulip && source .venv/bin/activate && NIVASKY_TLS_DIR=/home/nivasky/.config/nivasky/tls EXTERNAL_HOST=%NV_IP%:9443 exec ./tools/run-dev --interface=%NV_IP% >var/log/nivasky-server.log 2>&1"
if not errorlevel 1 exit /b
:failed
pause
