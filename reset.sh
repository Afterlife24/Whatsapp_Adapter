#!/bin/bash
# reset.sh — Start a fresh WhatsApp conversation for testing.
#
# Calls the adapter's operator API over HTTPS (no SSH or database access).
# For each number it deletes the chat history, session and lead, and makes
# the AI start a brand-new conversation (fresh memory) on the next message.
# Agents, AgentX call history and billing are NOT touched.
#
# Usage:
#   ./reset.sh +917780313547              reset one number
#   ./reset.sh +917780313547 +919985...   reset several numbers
#   ./reset.sh --all                      reset ALL numbers (asks confirmation)
#
# Settings (optional):
#   ADAPTER_URL       default https://adapter.afterlife.org.in
#   ADAPTER_PASSWORD  dashboard password (prompted if not set)

set -euo pipefail

ADAPTER_URL="${ADAPTER_URL:-https://adapter.afterlife.org.in}"
ADAPTER_URL="${ADAPTER_URL%/}"

if [ $# -eq 0 ]; then
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
fi

if [ "$1" == "--all" ]; then
    read -r -p "⚠️  Reset ALL conversations? This cannot be undone. Type 'yes' to confirm: " confirm
    if [ "$confirm" != "yes" ]; then
        echo "Cancelled."
        exit 0
    fi
    BODY='{"all": true}'
else
    # Numbers are passed as arguments, never interpolated into JSON by hand.
    BODY=$(python3 -c 'import json,sys; print(json.dumps({"phone_numbers": sys.argv[1:]}))' "$@")
fi

if [ -z "${ADAPTER_PASSWORD:-}" ]; then
    read -r -s -p "Adapter dashboard password: " ADAPTER_PASSWORD
    echo
fi

COOKIES=$(mktemp)
RESP=$(mktemp)
trap 'rm -f "$COOKIES" "$RESP"' EXIT

# Log in. The password goes in the request body over HTTPS, never on the command line.
LOGIN_BODY=$(ADAPTER_PASSWORD="$ADAPTER_PASSWORD" python3 -c 'import json,os; print(json.dumps({"password": os.environ["ADAPTER_PASSWORD"]}))')
LOGIN_CODE=$(curl -sS -o /dev/null -w '%{http_code}' -c "$COOKIES" \
    -H 'Content-Type: application/json' --data-binary @- \
    "$ADAPTER_URL/adapter/auth/login" <<< "$LOGIN_BODY")
if [ "$LOGIN_CODE" != "200" ]; then
    echo "❌ Login failed (HTTP $LOGIN_CODE). Check ADAPTER_PASSWORD / ADAPTER_URL."
    exit 1
fi

CODE=$(curl -sS -o "$RESP" -w '%{http_code}' -b "$COOKIES" \
    -H 'Content-Type: application/json' --data-binary "$BODY" \
    "$ADAPTER_URL/adapter/sessions/reset")
if [ "$CODE" != "200" ]; then
    echo "❌ Reset failed (HTTP $CODE): $(cat "$RESP")"
    exit 1
fi

python3 - "$RESP" <<'PYEOF'
import json, sys
rows = json.load(open(sys.argv[1])).get("reset", [])
if not rows:
    print("⚠️  Nothing to reset.")
for r in rows:
    print(f"✅ Reset {r['phone_number']}: {r['chats_deleted']} message(s), "
          f"{r['sessions_deleted']} session(s), {r['leads_deleted']} lead(s) deleted. "
          f"The next message starts a fresh AI conversation.")
PYEOF
