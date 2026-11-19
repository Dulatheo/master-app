#!/usr/bin/env bash
# Run ON THE SERVER once: creates deploy/.env with fresh random secrets (mode 600).
# Fill in the WhatsApp values and the phone allowlist afterwards with a text editor.
# Never commit, paste or send this file anywhere.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -e .env ]]; then echo ".env already exists; not overwriting it." >&2; exit 1; fi
umask 077
hex() { openssl rand -hex 32; }
cat > .env <<ENV
# Jazu production secrets. Generated $(date -u +%Y-%m-%dT%H:%M:%SZ). Keep a copy in a password manager.
PUBLIC_ORIGIN=https://jazu.me

# PostgreSQL. The role passwords are applied only on the first start of an empty volume.
POSTGRES_PASSWORD=$(hex)
MASTERAPP_OWNER_PASSWORD=$(hex)
MASTERAPP_API_PASSWORD=$(hex)
AUTH_DB_PASSWORD=$(hex)

# Protects stored sessions and the encrypted GoTrue tokens. Changing it signs everyone out.
AUTH_SECRET=$(hex)
GOTRUE_JWT_SECRET=$(hex)
# Shared by GoTrue and the sms-hook container (Standard Webhooks secret).
SEND_SMS_HOOK_SECRETS=v1,whsec_$(openssl rand -base64 32)

# Comma-separated numbers allowed to sign in, e.g. +77011234567,+77021234567.
# Required: the API refuses to start with an empty list.
PRODUCTION_PHONE_ALLOWLIST=
# To open sign-in to every number later: clear the list above and set this to true.
PRODUCTION_OPEN_SIGN_IN=false

# Store review account (docs/deploy-production.md, 1.13): "77001234567:123456", number without "+",
# also listed in PRODUCTION_PHONE_ALLOWLIST. Works only until the UTC time below; empty: off.
REVIEW_TEST_OTP=
REVIEW_TEST_OTP_VALID_UNTIL=

# WhatsApp Cloud API (Meta → WhatsApp → API Setup). Use a permanent System User token.
WHATSAPP_PHONE_NUMBER_ID=
WHATSAPP_ACCESS_TOKEN=
# An approved template of category "Authentication" with a copy-code button.
WHATSAPP_OTP_TEMPLATE=
WHATSAPP_OTP_TEMPLATE_LANGUAGE=ru
WHATSAPP_GRAPH_VERSION=v23.0
# An approved template of category "Utility" for reminders to clients (docs/deploy-production.md, 1.11).
# Empty: reminders are off.
WHATSAPP_REMINDER_TEMPLATE=
WHATSAPP_REMINDER_TEMPLATE_LANGUAGE=ru
# true when the template has the "Confirm" and "Cancel" buttons (1.11); needs the webhook below.
WHATSAPP_REMINDER_BUTTONS=false
# The same template with a third, link button "Write to the master" (1.11). Empty: no such button.
WHATSAPP_REMINDER_CONTACT_TEMPLATE=
# WhatsApp webhook (docs/deploy-production.md, 1.11.1): Meta for Developers → App settings → Basic → App secret.
# Empty: the webhook is off. The verify token below goes into the webhook settings in Meta as is.
WHATSAPP_APP_SECRET=
WHATSAPP_WEBHOOK_VERIFY_TOKEN=$(hex)

# Push notifications (docs/deploy-production.md, 1.10). Keys are base64 on one line.
APNS_TEAM_ID=J99F52W3Q9
APNS_BUNDLE_ID=me.jazu.app
APNS_KEY_ID_PROD=
APNS_PRIVATE_KEY_BASE64_PROD=
APNS_KEY_ID_SANDBOX=
APNS_PRIVATE_KEY_BASE64_SANDBOX=
FCM_SERVICE_ACCOUNT_BASE64=

# Jazu Premium on Google Play (docs/deploy-production.md, 1.14). Empty: Android purchases answer 503.
# Fill all three together: push settings without the service account stop the API at start.
# The audience is https://api.jazu.me/v1/google-play/notifications.
GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64=
GOOGLE_PLAY_PUSH_AUDIENCE=
GOOGLE_PLAY_PUSH_EMAIL=

# "Help & support" contacts in the apps (GET /v1/support). Empty: the defaults in backend/src/support.ts.
SUPPORT_WHATSAPP=
SUPPORT_EMAIL=
SUPPORT_HOURS=
SUPPORT_SITE_ORIGIN=
ENV
echo "Created $(pwd)/.env. Now fill PRODUCTION_PHONE_ALLOWLIST and the WHATSAPP_* values."
