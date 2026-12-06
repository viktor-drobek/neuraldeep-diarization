#!/bin/sh
set -eu
SERVICE="diarize"; case "diarize" in search) QUOTA="/search/quota";; images) QUOTA="/images/quota";; ocr) QUOTA="/ocr/balance";; diarize) QUOTA="/audio/diarize/quota";; esac; HUB=${NEURALDEEP_HUB:-https://api.neuraldeep.ru/v1}; PRICES=https://neuraldeep.ru/api/public/wallet-prices; KEY_VAR=NEURALDEEP_DIARIZATION_API_KEY
COMMAND=help; OPERATION=; PAYLOAD=; FILE=; STATE=job-state.json; OUTPUT=result.json; PROFILE=fast; PAGES=0; MINUTES=0; TIMEOUT=120; WALLET_LIMIT=; TASK_ID=standalone; JOB_ID=; DIARIZATION=; TRANSCRIPT=; FORMAT=json
err(){ printf '%s\n' "{\"status\":\"blocked\",\"errors\":[\"$1\"]}"; exit 1; }
usage(){ echo "Usage: $0 check|run|resume|merge [operation] [options]"; }
need_tools(){ command -v curl >/dev/null 2>&1 || err 'curl is required'; command -v jq >/dev/null 2>&1 || err 'jq is required'; }
key(){ eval "v=\${$KEY_VAR-}"; [ -n "${v:-}" ] || eval "v=\${NEURALDEEP_API_KEY-}"; [ -n "${v:-}" ] || return 1; printf '%s' "$v" | cut -d, -f1; }
json_file(){ [ -r "$1" ] || err 'input file is not readable'; jq -e 'type == "object"' "$1" >/dev/null 2>&1 || err 'payload must be a JSON object'; }
write_state(){ tmp="$STATE.tmp.$$"; umask 077; printf '%s\n' "$1" >"$tmp" && mv -f "$tmp" "$STATE"; }
check(){
 op=${1:-diarize}; case " diarize " in *" $op "*) ;; *) err "unsupported operation: $op";; esac
 case "$MINUTES" in ''|*[!0-9]*) err '--minutes must be a positive integer';; 0) err '--minutes must be a positive integer';; esac
[ "$MINUTES" -le 240 ] 2>/dev/null || err 'audio longer than 4 hours is not accepted; no billed request was sent'
 if ! k=$(key); then err "missing credential: $KEY_VAR or NEURALDEEP_API_KEY (export it; .env is not read)"; fi
 get(){ curl --fail-with-body --silent --show-error --connect-timeout 10 --max-time "$TIMEOUT" -H "Authorization: Bearer $k" "$1"; }
 limits=$(get "$HUB/limits") || err 'limits preflight failed; no billed request was sent'
 prices=$(get "$PRICES") || err 'price preflight failed; no billed request was sent'
 mode=$(printf '%s' "$limits" | jq -r '.key.billing_mode // empty')
 rate=$(printf '%s' "$prices" | jq -r '[.prices[]|select(.model=="audio:diarize" and .premium==false)|(.rub_per_min // .unit_rub)][0] // empty')
 [ -n "$rate" ] || err 'diarization price is missing; no billed request was sent'
 case "$mode" in
   wallet)
     balance=$(printf '%s' "$limits" | jq -r '.wallet.balance_rub // empty')
     [ -n "$balance" ] || err 'wallet balance is missing; no billed request was sent'
     estimate=$(awk -v m="$MINUTES" -v r="$rate" 'BEGIN{printf "%.2f",m*r}')
     jq -n --arg operation "$op" --argjson minutes "$MINUTES" --argjson rate "$rate" --argjson balance "$balance" --arg estimate "$estimate" '{status:(if ($estimate|tonumber)>$balance then "blocked" else "wallet_approval_required" end),billing:"wallet",service:"diarize",operation:$operation,minutes:$minutes,rate_rub_per_min:$rate,estimate_rub:($estimate|tonumber),balance_rub:$balance}';;
   subscription)
     response=$(mktemp); trap 'rm -f "$response"' EXIT
     code=$(curl -sS --connect-timeout 10 --max-time "$TIMEOUT" -H "Authorization: Bearer $k" -H 'Accept: application/json' -o "$response" -w '%{http_code}' "$HUB$QUOTA" 2>/dev/null) || code=000
     case "$code" in
       2??)
         if jq -e --argjson required "$MINUTES" '
           (.unit == "minute") and
           ([.day, .month] | all(type == "object" and (.used|type) == "number" and (.limit|type) == "number" and .used >= 0 and .limit >= .used and (.limit - .used) >= $required))
         ' "$response" >/dev/null; then
           jq -cn --arg service "$SERVICE" --arg operation "$op" --slurpfile quota "$response" '{status:"ready",service:$service,operation:$operation,billing:"subscription",quota_observed:$quota[0]}'
         else
           err 'insufficient or invalid diarization quota; no billed request was sent'
         fi;;
       *) err 'quota preflight failed; no billed request was sent';;
     esac;;
   *) err 'unrecognized billing mode; no billed request was sent';;
 esac
}
run_job(){ op=${1:-diarize}; case " diarize " in *" $op "*) ;; *) err "unsupported operation: $op";; esac; [ -n "$WALLET_LIMIT" ] || err 'run requires --wallet-limit; no billed request was sent'; case "$WALLET_LIMIT" in ''|*[!0-9.]*|.*|*.*.*|*.*[0-9][0-9][0-9]*) err '--wallet-limit must be a positive amount with at most two decimals';; esac; awk -v limit="$WALLET_LIMIT" 'BEGIN { exit !(limit > 0) }' || err '--wallet-limit must be positive'; [ "${NEURALDEEP_CONFIRM_BILLED:-0}" = 1 ] || err 'billed run requires NEURALDEEP_CONFIRM_BILLED=1'; if ! k=$(key); then err "missing credential: $KEY_VAR or NEURALDEEP_API_KEY (export it; .env is not read)"; fi; response=$(mktemp); trap 'rm -f "$response"' EXIT; write_state "$(jq -cn --arg service "$SERVICE" --arg operation "$op" '{service:$service,operation:$operation,status:"pending"}')"; url="$HUB/audio/diarize"; if [ -n "$PAYLOAD" ]; then json_file "$PAYLOAD"; code=$(curl -sS --connect-timeout 10 --max-time "$TIMEOUT" -H "Authorization: Bearer $k" -H 'Content-Type: application/json' -d "@$PAYLOAD" -o "$response" -w '%{http_code}' "$url" 2>/dev/null) || code=000; elif [ -n "$FILE" ] && [ -f "$FILE" ]; then code=$(curl -sS --connect-timeout 10 --max-time "$TIMEOUT" -H "Authorization: Bearer $k" -F "file=@$FILE" -o "$response" -w '%{http_code}' "$url" 2>/dev/null) || code=000; else err 'payload or regular --file is required'; fi; case "$code" in 2??) cp "$response" "$OUTPUT"; state=$(jq -cn --arg service "$SERVICE" --arg output "$OUTPUT" '{service:$service,status:"completed",artifacts:[{path:$output}]}'); write_state "$state"; cat "$OUTPUT";; *) state=$(jq -cn --arg service "$SERVICE" '{service:$service,status:"reconciliation_required",reason:"request outcome is unknown; inspect provider before retrying"}'); write_state "$state"; printf '%s\n' "$state"; exit 1;; esac; }
merge_job(){ [ "$SERVICE" = diarize ] || err 'merge applies only to diarization'; [ -r "$DIARIZATION" ] || err '--diarization is required'; jq -e . "$DIARIZATION" >/dev/null || err 'invalid diarization JSON'; if [ "$FORMAT" = rttm ]; then jq -r '.segments[]? | ["SPEAKER",(.file//"unknown"),1,(.start//0),((.end//0)-(.start//0)),"<NA>","<NA>",(.speaker//"unknown"),"<NA>","<NA>"]|@tsv' "$DIARIZATION" >"$OUTPUT"; elif [ -n "$TRANSCRIPT" ]; then jq -s '{turns:[.[0].segments[] as $d|.[1].segments[] as $t|select(($t.start//0)<($d.end//0) and ($t.end//0)>($d.start//0))|{speaker:($d.speaker//"unknown"),start:$t.start,end:$t.end,text:$t.text}]}' "$DIARIZATION" "$TRANSCRIPT" >"$OUTPUT"; else cp "$DIARIZATION" "$OUTPUT"; fi; jq -cn --arg output "$OUTPUT" '{status:"completed",artifacts:[{path:$output}]}' ; }
need_tools
while [ $# -gt 0 ]; do case $1 in check|run|resume|merge) COMMAND=$1; shift; [ $# -gt 0 ] && case $1 in --*) ;; *) OPERATION=$1; shift;; esac;; --payload) PAYLOAD=$2; shift 2;; --file) FILE=$2; shift 2;; --pages) PAGES=$2; shift 2;; --profile) PROFILE=$2; shift 2;; --minutes) MINUTES=$2; shift 2;; --state) STATE=$2; shift 2;; --output) OUTPUT=$2; shift 2;; --timeout) TIMEOUT=$2; shift 2;; --wallet-limit) WALLET_LIMIT=$2; shift 2;; --task-id) TASK_ID=$2; shift 2;; --job-id) JOB_ID=$2; shift 2;; --diarization) DIARIZATION=$2; shift 2;; --transcript) TRANSCRIPT=$2; shift 2;; --format) FORMAT=$2; shift 2;; -h|--help) usage; exit 0;; *) err "unknown option: $1";; esac; done
case $COMMAND in help) usage;; check) check "$OPERATION";; run) run_job "$OPERATION";; resume) [ -r "$STATE" ] || err 'state file is required'; err 'resume is disabled until provider reconciliation is verified';; merge) merge_job;; esac
