# NIVASKY LAN test releases

GitHub Actions checks portal sources and runs selected Flutter tests on pull requests
and main. Only main pushes or manual main runs publish a seven-day ARM64 debug
artifact. Anyone with artifact access can download that build. Use the signed
LAN copy for updates. The ABI matrix is in .github/workflows/nivasky.yml.
Adding another ABI also needs its own distribution target in the publisher.

## Existing Windows test server

Run from a reviewed checkout in PowerShell 7.4+ after starting the portal.

    pwsh -NoProfile -File ci/Deploy-Nivasky.ps1 -Watch

Omit -Watch for one check. Stop with Ctrl+C. Restart after sign-in.
The watcher checks every two minutes. It needs Git, authenticated gh with read
access, Java 21, Android SDK build-tools 36, the original Windows debug keystore,
D:\NIVASKY-Zulip and the configured NIVASKY-Zulip WSL distribution. It does
not update the Windows checkout. Review and restart the publisher to change it.
Keep main restricted to trusted maintainers. Merged portal code runs as the WSL
application user and has access to the database. Never register a public runner here.

A green Actions run means the artifact is ready. Check the publisher output
for Published and the deployed SHA in ~/.local/share/nivasky/deploy/current.
The initial WSL tree is based on 663b290. Only matching incremental patches
are applied. Changed portal files require a brief restart, database backup,
Django check, two Node tests and reviewed migrations. Review infrastructure
and dependency changes separately. Backups in ~/.local/share/nivasky/deploy
contain private data. Monitor disk usage and retain backups locally.

If validation fails before restart the publisher attempts to reverse the patch
and restart the previous portal. Database migrations are not automatically undone.
For startup failures stop the watcher, inspect ~/zulip/var/log/nivasky-tls.log,
the saved patch and migration plan, and reconcile the running tree with current
before retrying. Keep the database dump until recovery has been verified.

Sign in at https://192.168.0.108:9443/downloads/android/ on the LAN to install
the test app. Android devices need to trust the portal certificate. GitHub's
temporary signing identity differs from the installed v278 test key.

## Live server (https://ec.itfarmer.in)

Every push to main runs the tests, builds the production image, installs it from
scratch on the GitHub machine, and only then replaces the live version. Pull
requests do everything except the last step. Files are in ci/server.

Repository secret: SSH_PRIVATE_KEY. Repository variables: SSH_HOST, SSH_PORT,
SSH_USER, SSH_KNOWN_HOSTS, APP_DOMAIN. The chat keys and database password stay
on the server and must never be added to GitHub.

A release backs up the database to ~/econncet/nivasky-backups, replaces only the
NIVASKY app container and checks the login page and chat encryption. If that
fails the previous version is started again. Database migrations are not undone.
~/econncet/deployed-commit names the live commit. Do not run host.sh or build on
the server by hand any more: the next push would replace it.

A push to main reaches the company. Keep write access to trusted maintainers.

### Android app

The pipeline also builds a release app for the live server. The server signs it
with the key in ~/econncet/apk/signing and offers it to logged in people at
https://ec.itfarmer.in/downloads/android/. Keep a private copy of that folder:
without the key, nobody can update an installed app. Never add it to GitHub.

The office test app is a separate debug build with another signature. Remove it
from a phone before installing the live one.
