# NIVASKY team guide

How the app works today, how to work on it, and what is left before real company use. Written 30 December 2026.

## 1. What NIVASKY is

NIVASKY is our own copy of the open source Zulip server (version 14.0-dev, commit `4682dd9`) and its Flutter mobile app, with our design, login rules and encryption added. It runs on our computer. Messages do not pass through Zulip's company servers.

| Part | Job |
|---|---|
| Web app (TypeScript, JavaScript, Handlebars, CSS) | What people see in the browser |
| Mobile app (Flutter) | Android and iOS app, uses the same server API |
| Django (Python) | Login, permissions, saving messages, admin actions |
| Tornado (Python) | Live delivery. Holds an open connection for every online device |
| PostgreSQL | Permanent storage for users, groups and messages |
| RabbitMQ | Passes jobs and events between the server parts |
| Queue workers | Background jobs: emails, link previews, thumbnails |
| Redis, Memcached | Short-lived data and caching |
| tusd | Receives file uploads |

## 2. How a message is sent live

```mermaid
sequenceDiagram
    participant A as Sender
    participant D as Django
    participant P as PostgreSQL
    participant R as RabbitMQ
    participant T as Tornado
    participant B as Receiver
    B->>T: Any news? (connection stays open)
    A->>D: Send message
    D->>D: Check login and permission
    D->>P: Save, encrypted twice
    D->>R: New message event
    R->>T: Event
    T-->>B: Here is the message
    B->>T: Any news? (asks again)
```

1. **Receiver is already waiting.** When the app opens, it registers with the server and keeps one request open to `/json/events` (mobile: `/api/v1/events`). This is called long polling.
2. **Sender presses send.** The browser posts to `/json/messages`. The message appears on the sender's screen at once, before the server answers.
3. **Django checks it.** Is this person logged in, and may they write in this chat?
4. **It is saved.** The text is encrypted twice and stored in PostgreSQL.
5. **An event is created.** Only after the save succeeds, Django sends an event through RabbitMQ to Tornado.
6. **Tornado delivers it.** It answers the waiting request of every online device that may see the message. In our test this took about 0.5 seconds.
7. **The app asks again** and waits for the next event. If nothing happens, the server answers with a heartbeat after about 45 to 55 seconds so the connection stays healthy.

If a device is offline, nothing is lost: it loads missed messages from the server when it reconnects.

### Where this is in the code

| Step | File in `web-server/` |
|---|---|
| Send from browser | `web/src/transmit.ts`, `web/src/echo.ts` |
| Server receives it | `zerver/views/message_send.py` |
| Checks, save, create event | `zerver/actions/message_send.py` (`do_send_messages`) |
| Pass event to Tornado | `zerver/tornado/django_api.py` |
| Choose who receives it | `zerver/tornado/event_queue.py` |
| Browser receives it | `web/src/server_events.js`, `web/src/server_events_dispatch.js`, `web/src/message_events.ts` |
| Mobile | `mobile/lib/api/route/messages.dart`, `events.dart`, `mobile/lib/model/store.dart` |

### Photos and files

The file uploads as soon as it is chosen and shows as a preview card. When you press send, only its link goes inside the message. The server encrypts the file on disk and checks permission every time someone opens it.

## 3. What we changed

| Change | File in `web-server/` |
|---|---|
| Chat list, new chat, home screen | `web/src/nivasky.js`, `web/templates/nivasky.hbs` |
| Channels: one-way broadcasts that people follow, separate from groups | `web/src/nivasky_channels.ts`, `web/src/nivasky_channels_data.ts`, `web/templates/nivasky_channel_*.hbs`; on the server, `is_broadcast` in `zerver/models/streams.py` and `zerver/views/streams.py` (run `./manage.py migrate` after updating) |
| Meetings: schedule, invite, answer, join, reminders | Web: `web/src/nivasky_meetings.ts`, `nivasky_meetings_data.ts`, `nivasky_meeting_card.ts`, `web/templates/nivasky_meeting_*.hbs`. Server: `zerver/views/meetings.py`, `zerver/actions/meetings.py`, `zerver/lib/meetings.py`, `zerver/models/meetings.py`. Mobile: `mobile/lib/widgets/meetings.dart`, `mobile/lib/model/meeting.dart` (run `./manage.py migrate` after updating) |
| Attachment previews | `web/src/nivasky_attachments.ts` |
| Admin adds users and resets passwords | `web/src/nivasky_users.ts`, `zerver/views/company_users.py` |
| Design | End of `web/styles/zulip.css` (`.nv-app`) |
| Encryption | `zerver/lib/chat_crypto.py`, `zerver/models/encrypted_fields.py` |
| Block all pages except login and chat | `zerver/lib/lockdown.py` |
| Encrypt old chats, apply admin-only rules | `manage.py encrypt_chats`, `manage.py secure_realm` |
| Security tests | `zerver/tests/test_nivasky_security.py` |

### Meetings, how they work

- A meeting invites people, a group, or both. Only they can see it or get its call link from the app. Only the organizer or an administrator can change or cancel it.
- People can join from 10 minutes before the start until one hour after the planned end.
- Reminders go out 10 minutes before and at the start. The existing `deliver_scheduled_messages` job sends them, so it must be running.
- Titles, notes and call names are encrypted like messages. Times and who is invited are not.
- The call itself runs on Jitsi. The default is the public `meet.jit.si`, where the person starting a call may have to sign in, and anyone who gets the call link may be able to enter. Use it for testing only.
- For real use, run our own Jitsi server with token login. Set `JITSI_SERVER_URL` and `JITSI_JWT_APP_ID` in the settings and `jitsi_jwt_secret` in the secrets file. Then only people who join through NIVASKY get in. This has not been tried with a real Jitsi server yet.
- Not included: recording, transcripts, an end date for repeating meetings, moving a meeting to another group, and "Add to calendar" on mobile. Meetings are not part of organization exports.

### Encryption, explained correctly

- Message text and files are encrypted with AES-256-GCM and then again with ChaCha20-Poly1305, using two separate keys.
- A stolen copy of the database alone cannot be read.
- It is **not end-to-end encryption** like WhatsApp. The server holds both keys while it runs, so someone with full control of the server could read chats.
- Not encrypted: file names, user names and emails, group names, and who wrote to whom and when.
- If either key is lost, the chats cannot be recovered.

## 4. The local server

| Item | Value |
|---|---|
| Live code | Linux system `NIVASKY-Zulip` (WSL), folder `/home/nivasky/zulip` |
| Windows copy | `Desktop\NIVASKY\Zulip\web-server`. A copy only: **editing it does not change the running app** |
| Start | Double-click `Start-Zulip.cmd`, keep the window open |
| Address | Shown in that window, now `https://192.168.0.108:9443/` |
| Encryption keys | `/home/nivasky/.config/nivasky/keys` |

What `Start-Zulip.cmd` does: finds this PC's network address, starts the database services, stops an old server, encrypts anything not yet encrypted, then starts NIVASKY. If encryption fails, the server does not start.

Working on it:

- Saved web changes (`web/`) rebuild automatically. Python changes restart the server by themselves.
- Type check: `node_modules/.bin/tsc --noEmit`
- Tests: `./tools/test-backend zerver.tests.test_nivasky_security`
- This server is for **development and testing only**. It contains sample users and stops when the PC is off.

### HTTPS and LAN calling

Use `https://192.168.0.108:9443` for both web and Android. Reserve this address on the router. The old port 9991 redirects browser navigation and rejects API requests. Install Android build 278 or later over 277. Keep the ongoing notification enabled on the phone and the web tab open on the computer. Allow the microphone and camera when prompted. Calls require a local network that permits direct traffic between devices.

The Windows account on the server PC trusts the single public server certificate in `NIVASKY-portal.cer`. Additional computers need their own trust setup. Check the SHA-256 fingerprint against `DCC80EEE382CD5A2A9E5863D1246C9BDEA69960457AC00117F2A4DCA8A606C28` before trusting it. Never distribute the private key.

### Calls over the internet

Calls between different networks need help that calls on one local network do not:

- **STUN** lets each device learn its public address. `CALL_STUN_URLS` defaults to Cloudflare's public server, which sees the IP addresses of people in a call, but no audio or video.
- **TURN** relays the encrypted call when a direct connection is impossible, which is common on mobile data and office firewalls. Without it, those calls ring but stay on "Connecting" or report that the device cannot be reached.

To add TURN, install coturn on a server with a public IP address. The Cloudflare website proxy does not carry this traffic, so its DNS record must be "DNS only". In `/etc/turnserver.conf`:

```
listening-port=3478
fingerprint
use-auth-secret
static-auth-secret=<long random value>
realm=turn.yourcompany.com
external-ip=<public IP>
min-port=49160
max-port=49200
no-cli
no-multicast-peers
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.168.0.0-192.168.255.255
denied-peer-ip=127.0.0.0-127.255.255.255
denied-peer-ip=169.254.0.0-169.254.255.255
```

Open 3478 (TCP and UDP) and 49160-49200 (UDP) in the firewall. In the NIVASKY settings file set `CALL_TURN_URLS = ["turn:turn.yourcompany.com:3478?transport=udp", "turn:turn.yourcompany.com:3478?transport=tcp"]`, and in the secrets file set `call_turn_secret` to the same random value. Restart NIVASKY.

### Renewing the LAN certificate

Renew before 31 December 2027. A change of IP or certificate requires updating the server certificate, client trust, the LAN addresses in the launcher and app, and the Android build. The private key and certificate stay in `~/.config/nivasky/tls/` under the WSL server account. Only the public certificate is copied into Android assets and debug network configuration.

### Working with GitHub

- Clone inside Linux or WSL, not in a Windows folder, so file permissions and links stay correct.
- The live code in `/home/nivasky/zulip` is not connected to GitHub. Copy finished changes into `Zulip/web-server`, then commit and push.
- Never commit passwords, `Owner-login.txt`, keys or database backups. `.gitignore` blocks the common ones.

## 5. What can we use from Zulip?

| Item | Can we use it? |
|---|---|
| Server code | Yes. It is our base. Apache 2.0 licence: keep the `LICENSE` file and notices |
| Built-in features | Yes: groups, permissions, search, reactions, editing, read receipts, polls, API, bots (we hid bots) |
| REST API | Yes, for connecting an ERP or other company software. Needs an API key per user |
| Zulip Cloud hosting | No. It runs Zulip's own version, without our design and encryption |
| Official Zulip mobile app | Probably good enough for a first pilot, but shows Zulip branding. Not tested with our server |
| Mobile push service | Only for the official Zulip app. More than 10 users needs a paid or approved plan. Our branded app needs its own push setup |

Connections to outside companies that are still possible today, to decide on before launch:

- **Gravatar**: profile pictures may be requested using a hash of a user's email. Set `ENABLE_GRAVATAR = False`.
- **Link previews**: our server visits links that people post. Set `INLINE_URL_EMBED_PREVIEW = False` to stop this.
- **Video calls and meetings**: use the public `meet.jit.si` service until we run our own Jitsi server (see "Meetings, how they work").

## 6. Going to production

Do not put the local server on the internet. Production is a separate installation.

### Must be known first

1. **The code is in the private GitHub repository `Anshum25/Whatsapp-Clone`.** The production tools expect the server at the top of a repository, but ours is in `Zulip/web-server`. Make a deploy branch from it: `git subtree split --prefix=Zulip/web-server -b server-deploy`, then push that branch.
2. **Our security settings are only in `zproject/dev_settings.py`, which production does not read.** Without the settings in step 4 below, production would run **with chat encryption and page blocking switched off**.
3. **Our version has never been installed in production mode.** Do it on a test server first.

### Server

- A new Linux server used only for NIVASKY: Ubuntu 24.04, 2 CPUs, 4 GB RAM and 2 GB swap. We suggest a 50 GB SSD or larger.
- A domain, for example `chat.yourcompany.com`, pointing to it.
- An email account for sending system emails (SMTP).
- Choice: a cloud server, or an office server reachable only by VPN. VPN is safer.

### Steps

1. Create and push the `server-deploy` branch described above.
2. Install a standard Zulip server using `docs/production/install.md`, with `--certbot` for HTTPS. Certbot needs the server reachable from the internet; a VPN-only server needs another certificate method.
3. Point `git_repo_url` in `/etc/zulip/zulip.conf` to our repository and deploy the `server-deploy` branch with `scripts/upgrade-zulip-from-git`. See `docs/production/upgrade.md`.
4. Create the company organization and the owner account **first**, because the settings below block the sign-up page. Then add this to `/etc/zulip/settings.py` and restart:

   ```python
   LOCKDOWN = True
   CHAT_KEYS_DIR = "/home/zulip/nivasky-keys"
   AUTHENTICATION_BACKENDS = ("zproject.backends.EmailAuthBackend",)
   CUSTOM_HOME_NOT_LOGGED_IN = "/login/"
   PASSWORD_MIN_LENGTH = 12
   PASSWORD_MIN_GUESSES = 10**8
   SESSION_COOKIE_AGE = 60 * 60 * 24 * 7
   OPEN_REALM_CREATION = False
   WEB_PUBLIC_STREAMS_ENABLED = False
   EMBEDDED_BOTS_ENABLED = False
   ENABLE_GRAVATAR = False
   INLINE_URL_EMBED_PREVIEW = False
   ZULIP_SERVICE_PUSH_NOTIFICATIONS = False
   ZULIP_SERVICE_SUBMIT_USAGE_STATISTICS = False
   ```

   Keep uploads on the local disk. Our file encryption does not cover S3 storage.
5. As the `zulip` user, with the server stopped, run `manage.py encrypt_chats`. It creates the keys and encrypts existing data. Start the server, then run `manage.py secure_realm -r '' --name NIVASKY` (`''` means the main organization) to apply the admin-only rules.
6. Back up the two keys to a safe place that is **not** the same place as the database backups.
7. Start with fresh data. The local database holds sample users and should not be moved to production.
8. Set up a daily `manage.py backup` copied to another machine, and practise one full restore. Backups must include the keys separately.
9. Allow only ports 443 and 80 (and SSH for admins) through the firewall.

### Check before inviting staff

- [ ] Messages arrive live between two people on two devices
- [ ] `manage.py encrypt_chats --check` reports nothing unencrypted
- [ ] Search finds new messages (the search indexer must be able to read the keys in production)
- [ ] Photos and files upload, open, and are refused to people outside the chat
- [ ] A normal member cannot create users or groups
- [ ] A removed employee can no longer log in
- [ ] A backup restores on another machine
- [ ] An outside security review is done

## 7. Remaining work

| Priority | Task | Suited to |
|---|---|---|
| 1 | Create the `server-deploy` branch and test deploying it | Backend |
| 1 | Move the security settings out of `dev_settings.py` so production cannot miss them | Backend |
| 1 | Test server with a domain and HTTPS | Server admin |
| 1 | Backups, key storage and restore test | Server admin |
| 1 | Own Jitsi server with token login, before meetings are used for company calls | Server admin |
| 2 | Build and sign the Android app, test on real phones | Mobile |
| 2 | Push notifications for our branded app (own Firebase and Apple keys, plus server support) | Mobile and backend |
| 2 | Replace sample users with real accounts, turn on two-step login if required | Admin and backend |
| 3 | WhatsApp items not built: blue read ticks on messages, voice notes, own voice/video calls, "typing" design | Web and mobile |
| 3 | iOS app (needs a Mac and an Apple developer account) | Mobile |
| 3 | Plan for bringing in Zulip security updates | Backend |

Our ✓ on a message currently means "sent to the server". It does not mean delivered or read.
