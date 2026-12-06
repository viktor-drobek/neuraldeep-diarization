#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
CLIENT="$ROOT/scripts/client.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export NEURALDEEP_API_KEY= NEURALDEEP_SEARCH_API_KEY= NEURALDEEP_IMAGES_API_KEY= NEURALDEEP_OCR_API_KEY= NEURALDEEP_DIARIZATION_API_KEY=
sh -n "$CLIENT"
"$CLIENT" --help >/dev/null
if "$CLIENT" run diarize --wallet-limit 1 >/dev/null 2>&1; then echo 'run unexpectedly succeeded' >&2; exit 1; fi
# Decimal wallet limits are accepted before file validation; integer-only parsing is a regression.
if "$CLIENT" run diarize --wallet-limit 40.80 --file /no/such.wav --minutes 136 --state "$TMP/state" --output "$TMP/out" >"$TMP/decimal-error" 2>&1; then
  echo 'missing file must still block' >&2; exit 1
fi
! grep -q 'wallet-limit' "$TMP/decimal-error" || { echo 'decimal wallet limit was rejected' >&2; exit 1; }
for invalid in 40.801 .80 -1 0; do
  if "$CLIENT" run diarize --wallet-limit "$invalid" --file /no/such.wav --minutes 136 --state "$TMP/state-$invalid" --output "$TMP/out-$invalid" >"$TMP/error-$invalid" 2>&1; then
    echo "invalid wallet limit accepted: $invalid" >&2; exit 1
  fi
done
for valid in 40 40.8 40.80; do
  if NEURALDEEP_CONFIRM_BILLED=1 NEURALDEEP_DIARIZATION_API_KEY=test-key "$CLIENT" run diarize --wallet-limit "$valid" --file /no/such.wav --minutes 136 --state "$TMP/state-valid-$valid" --output "$TMP/out-valid-$valid" >"$TMP/error-valid-$valid" 2>&1; then
    echo "missing file unexpectedly succeeded: $valid" >&2; exit 1
  fi
  grep -Eq 'payload or regular --file is required' "$TMP/error-valid-$valid" || { echo "valid wallet limit did not reach input validation: $valid" >&2; exit 1; }
done
FAKE="$TMP/bin"; mkdir "$FAKE"
cat > "$FAKE/curl" <<'CURL'
#!/bin/sh
set -eu
url=""; for arg in "$@"; do url=$arg; done
case "$url" in
  */limits) printf '%s\n' '{"key":{"billing_mode":"wallet"},"wallet":{"balance_rub":100}}' ;;
  */wallet-prices) printf '%s\n' '{"prices":[{"model":"audio:diarize","premium":false,"billing":"minute","rub_per_min":0.3}]}' ;;
  */audio/diarize/quota) printf '%s\n' '{"unit":"minute","day":{"used":0,"limit":100},"month":{"used":0,"limit":100}}' ;;
  *) echo "unexpected URL: $url" >&2; exit 98 ;;
esac
CURL
chmod +x "$FAKE/curl"
PATH="$FAKE:$PATH" NEURALDEEP_DIARIZATION_API_KEY=test-key "$CLIENT" check diarize --minutes 68 > "$TMP/quote"
jq -e '.status == "wallet_approval_required" and .estimate_rub == 20.4 and .balance_rub == 100' "$TMP/quote" >/dev/null
if PATH="$FAKE:$PATH" NEURALDEEP_DIARIZATION_API_KEY=test-key "$CLIENT" check diarize --minutes 0 >/dev/null 2>&1; then
  echo 'zero minutes must block' >&2; exit 1
fi
cat > "$FAKE/curl" <<'CURL'
#!/bin/sh
set -eu
url=""; for arg in "$@"; do url=$arg; done
case "$url" in
  */limits) printf '%s\n' '{"key":{"billing_mode":"subscription"}}' ;;
  */wallet-prices) printf '%s\n' '{"prices":[{"model":"audio:diarize","premium":false,"billing":"unit","unit_rub":0.3}]}' ;;
  */audio/diarize/quota) printf '%s\n' '{"unit":"minute","day":{"used":95,"limit":100},"month":{"used":95,"limit":100}}' ;;
  *) echo "unexpected URL: $url" >&2; exit 98 ;;
esac
CURL
chmod +x "$FAKE/curl"
set +e
PATH="$FAKE:$PATH" NEURALDEEP_DIARIZATION_API_KEY=test-key "$CLIENT" check diarize --minutes 6 > "$TMP/subscription"
rc=$?
set -e
[ "$rc" -eq 1 ] || { echo 'insufficient subscription quota must block' >&2; exit 1; }
jq -e '.status == "blocked"' "$TMP/subscription" >/dev/null
if PATH="$FAKE:$PATH" NEURALDEEP_DIARIZATION_API_KEY=test-key "$CLIENT" check diarize --minutes 241 >/dev/null 2>&1; then
  echo 'more than 240 minutes must block' >&2; exit 1
fi
printf '%s\n' '{"segments":[{"start":0,"end":2,"speaker":"SPEAKER_0"}]}' > "$TMP/d.json"
if [ "$(basename "$ROOT")" = neuraldeep-diarization ]; then
  "$CLIENT" merge --diarization "$TMP/d.json" --output "$TMP/out.json" > "$TMP/result.json"
  jq -e '.status == "completed" and .artifacts[0].path == "'"$TMP"'/out.json"' "$TMP/result.json" >/dev/null
  jq -e '.segments[0].speaker == "SPEAKER_0"' "$TMP/out.json" >/dev/null
fi
printf 'ok: %s\n' "$(basename "$ROOT")"
