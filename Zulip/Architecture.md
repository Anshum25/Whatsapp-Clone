# NIVASKY internal messaging

[Browse the source map](Source-map.html) · [Server design](web-server/docs/overview/architecture-overview.md) · [Development setup](web-server/docs/development/setup-recommended.md) · [Production requirements](web-server/docs/production/requirements.md)

## What we have

The server and web checkout is 14.0-dev+git at 4682dd9. The Flutter checkout identifies itself as 30.0.275+275 at e822dcf. These are source snapshots. No company accounts, server, database, domain, mobile signing identity or push credentials have been configured. Ubuntu 24.04 is imported as NIVASKY-Zulip under D:\NIVASKY-Zulip using WSL 1. The documented Windows development path requires WSL 2 and systemd. The Windows Virtual Machine Platform feature is disabled.

## One message, end to end

1. [Web submit](web-server/web/src/transmit.ts) posts to /json/messages. [Flutter submit](mobile/lib/api/route/messages.dart) calls the API message endpoint. Both clients target one organization.
2. [Django routing](web-server/zproject/urls.py) dispatches to [send_message_backend](web-server/zerver/views/message_send.py). [Message actions](web-server/zerver/actions/message_send.py) validate recipients and permissions, process content, create the PostgreSQL message and applicable per-user records, and schedule an event on transaction commit.
3. [Tornado](web-server/zerver/tornado/) delivers events to the appropriate queues. The [browser](web-server/web/src/server_events.js) and [Flutter store](mobile/lib/model/store.dart) use long polling. Clients keep an HTTP request open until there are events or a timeout, then request the next batch. [Flutter event API](mobile/lib/api/route/events.dart).
4. [Queue workers](web-server/zerver/worker/) handle background tasks such as email and mobile alerts. An inactive phone needs a separate [push delivery path](web-server/docs/production/mobile-push-notifications.md). Test it independently from live chat.
5. PostgreSQL holds durable history. Redis handles short-lived state such as rate limits. Memcached caches frequently accessed data. RabbitMQ queues jobs. Drift and SQLite on the phone hold local data such as app settings.

## Where to customize

| Work | Start here | Keep in mind |
|---|---|---|
| Organization name, logo, invites and channel access | Built-in organization settings | Test settings before changing code |
| Browser conversation list and composer | web-server/web/src, web/templates, web/styles | TypeScript, JavaScript, jQuery, Handlebars and CSS. Webpack bundles assets. Server HTML uses Jinja2 in web-server/templates |
| Mobile screens | mobile/lib/widgets, lib/model, lib/api | Shared Dart and Flutter code. Native app identifiers and signing live under android and ios |
| Employee login | web-server/zproject/backends.py and web-server/zproject/settings.py | Start with invite-only accounts. Evaluate company SSO when the identity provider is known |
| Permissions and messages | web-server/zerver/views, actions, models | Enforce permissions server-side. Test web and mobile with users outside private channels |
| Deployment | web-server/scripts, puppet, docs/production | Production nginx routes requests to Django via uWSGI and to Tornado. Supervisor manages application processes |
| Regression tests | web-server/zerver/tests, web/tests, web/e2e-tests and mobile/test, mobile/integration_test | Run focused tests for features changed, then exercise two accounts across clients |

## Proposed rollout

1. Enable WSL 2 and systemd for local development or use a dedicated Ubuntu VM. Keep Linux working copies on the Linux filesystem. Provision the development environment and run tools/run-dev on localhost port 9991 with synthetic accounts.
2. Create a private pilot organization. Use direct messages for one-to-one chats, group DMs for small fixed sets of people and private channels for departments with changing membership. Trial a simple topic policy before making UI changes.
3. Test two-way delivery, read state, reconnect, search, uploads, access after employee removal and notification delivery on real phones. Official mobile clients can be used for the first pilot. A branded build needs its own signing, identifiers and push configuration. iOS builds need macOS and Xcode.
4. Use a supported stable release on a separate dedicated Ubuntu server. Start with 2 vCPU, 4 GB RAM, 2 GB swap and 50 GB SSD for a small text-first pilot. Confirm headcount, upload volume and retention before sizing production. Configure DNS, TLS, SMTP, off-host backups and a restore test. Keep the development environment private.

## Scope of review

The source map reads tracked Git blobs, infers areas from directories and extracts symbols or headings where possible. It includes assets, fixtures, translations and generated files. It excludes Git internals and untracked files. The message path and infrastructure were reviewed separately. No runtime tests or line-by-line audit were performed.
