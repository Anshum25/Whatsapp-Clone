@echo off
title NIVASKY chat server
rem The address other computers and phones on this network use. It can change if the router gives this PC a new one.
set "NV_IP="
for /f "usebackq delims=" %%i in (`powershell.exe -NoProfile -Command "(Get-NetIPConfiguration | Where-Object IPv4DefaultGateway | Select-Object -First 1).IPv4Address.IPAddress | Select-Object -First 1"`) do set "NV_IP=%%i"
if not defined NV_IP set "NV_IP=localhost"
rem Only a server that already answers on the network address is left running.
curl.exe -fsS --max-time 5 http://%NV_IP%:9991/health >nul 2>&1
if not errorlevel 1 (
  start "" http://%NV_IP%:9991/
  exit /b
)
wsl.exe -d NIVASKY-Zulip -u root --exec bash -ec "service postgresql status >/dev/null 2>&1 || service postgresql start; service memcached status >/dev/null 2>&1 || service memcached start; service redis-server status >/dev/null 2>&1 || service redis-server start; service rabbitmq-server status >/dev/null 2>&1 || service rabbitmq-server start"
if errorlevel 1 goto failed
rem Stop leftovers from an earlier run: encryption needs the server to be fully stopped.
echo Stopping the old server, if there is one...
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash /home/nivasky/zulip/tools/stop-nivasky
if errorlevel 1 goto failed
echo Checking chat encryption. The server only starts if everything is encrypted.
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash -ec "cd ~/zulip && source .venv/bin/activate && python manage.py encrypt_chats"
if errorlevel 1 goto failed
echo.
echo   NIVASKY address for everyone on this network:  http://%NV_IP%:9991/
echo.
echo It is ready about a minute after this. Leave this window open.
wsl.exe -d NIVASKY-Zulip -u nivasky --exec bash -ec "cd ~/zulip && source .venv/bin/activate && EXTERNAL_HOST=%NV_IP%:9991 exec ./tools/run-dev --interface="
if not errorlevel 1 exit /b
:failed
pause
