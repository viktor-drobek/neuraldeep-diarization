#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
CLIENT="$ROOT/scripts/client.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export NEURALDEEP_API_KEY= NEURALDEEP_SEARCH_API_KEY= NEURALDEEP_IMAGES_API_KEY= NEURALDEEP_OCR_API_KEY= NEURALDEEP_DIARIZATION_API_KEY=
sh -n "$CLIENT"
"$CLIENT" --help >/dev/null
if "$CLIENT" run --wallet-limit 1 >/dev/null 2>&1; then echo 'run unexpectedly succeeded' >&2; exit 1; fi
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
printf '%s\n' '{"segments":[{"start":0,"end":2,"speaker":"SPEAKER_0"}]}' > "$TMP/d.json"
if [ "$(basename "$ROOT")" = neuraldeep-diarization ]; then
  "$CLIENT" merge --diarization "$TMP/d.json" --output "$TMP/out.json" > "$TMP/result.json"
  jq -e '.status == "completed" and .artifacts[0].path == "'"$TMP"'/out.json"' "$TMP/result.json" >/dev/null
  jq -e '.segments[0].speaker == "SPEAKER_0"' "$TMP/out.json" >/dev/null
fi
printf 'ok: %s\n' "$(basename "$ROOT")"
