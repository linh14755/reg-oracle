#!/bin/bash
# Tu dong Apply Oracle Resource Manager stack cho toi khi tao duoc may (retry vo han).

INTERVAL="${INTERVAL:-300}"      # giay giua 2 lan thu
JITTER="${JITTER:-60}"           # cong them ngau nhien 0..JITTER giay
MAX_POLL="${MAX_POLL:-120}"      # so lan hoi trang thai job (moi lan 15s => 30 phut)
TZ_OFFSET="${TZ_OFFSET:-+7 hours}"
START_TS=$(date +%s)
KEY=/home/oci/oci_key.pem
ERR=$(mktemp)

ts()      { date -u -d "$TZ_OFFSET" '+%d/%m %H:%M:%S'; }
log()     { echo "[$(ts)] $*"; }
oneline() { tr '\n' ' ' | head -c 400; }
elapsed() { local s=$(( $(date +%s) - START_TS )); echo "$((s/3600))h$(( (s%3600)/60 ))m"; }
idle()    { sleep infinity & wait $!; }
fatal() {
  log "LOI NGHIEM TRONG: $*"
  log "Sua bien moi truong trong Coolify roi Redeploy/Restart. Script dung o day."
  idle
}
wait_next() {
  local j w
  j=$(awk -v m="$JITTER" 'BEGIN{srand(); print int(rand()*(m+1))}')
  w=$((INTERVAL + j))
  log "cho ${w}s roi thu lai"
  sleep "$w"
}
trap 'log "nhan tin hieu dung, thoat"; exit 0' TERM INT

log "=== OCI auto-apply khoi dong ==="

# 1. Bien moi truong
for v in STACK_ID OCI_KEY_B64 OCI_CLI_USER OCI_CLI_TENANCY OCI_CLI_FINGERPRINT OCI_CLI_REGION; do
  [ -z "${!v}" ] && fatal "thieu bien $v"
done
case "$STACK_ID" in
  ocid1.ormstack.*) ;;
  *) fatal "STACK_ID phai dang ocid1.ormstack..., hien: $STACK_ID" ;;
esac

# 2. Giai ma key
umask 077
echo "$OCI_KEY_B64" | tr -d ' \r\n' | base64 -d > "$KEY" 2>/dev/null
head -1 "$KEY" | grep -q "BEGIN" || fatal "OCI_KEY_B64 giai ma khong ra file PEM hop le"
export OCI_CLI_KEY_FILE="$KEY"

# Goi oci co retry noi bo cho 429/5xx
ocix() { oci --connection-timeout 15 --read-timeout 60 --max-retries 3 "$@"; }

# 3. Kiem tra xac thuc + stack
STACK_NAME=$(ocix resource-manager stack get --stack-id "$STACK_ID" \
  --query 'data."display-name"' --raw-output 2>"$ERR") \
  || fatal "khong doc duoc stack: $(oneline < "$ERR")"
log "xac thuc OK | stack: $STACK_NAME | region: $OCI_CLI_REGION | thu moi ~${INTERVAL}s"

ATTEMPT=0; CAP=0; OTHER=0; CONSEC_OTHER=0

# Neu dang co job chay do lan truoc (container restart) thi cho no xong, tranh 409 Conflict
wait_idle_stack() {
  local n=0 c
  while [ $n -lt 120 ]; do
    c=$(ocix resource-manager job list --stack-id "$STACK_ID" --all \
        --query 'length(data[?"lifecycle-state"==`IN_PROGRESS` || "lifecycle-state"==`ACCEPTED`])' \
        --raw-output 2>/dev/null)
    [ "${c:-0}" = "0" ] && return 0
    n=$((n+1)); sleep 15
  done
}

while true; do
  ATTEMPT=$((ATTEMPT+1))
  log "--- Lan #$ATTEMPT | da chay $(elapsed) | het may=$CAP, loi khac=$OTHER ---"
  wait_idle_stack

  JOB_ID=$(ocix resource-manager job create-apply-job \
    --stack-id "$STACK_ID" --execution-plan-strategy AUTO_APPROVED \
    --display-name "auto-apply-$ATTEMPT" \
    --query 'data.id' --raw-output 2>"$ERR")
  case "$JOB_ID" in
    ocid1.ormjob.*) ;;
    *)
      OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
      log "KHONG TAO DUOC JOB: $(oneline < "$ERR")"
      if grep -qE "NotAuthenticated|NotAuthorized|\"status\": 40[13]" "$ERR" && [ "$CONSEC_OTHER" -ge 3 ]; then
        fatal "loi xac thuc/phan quyen lien tiep - kiem tra API key, fingerprint, policy Resource Manager"
      fi
      wait_next; continue ;;
  esac
  log "da tao job ...${JOB_ID: -9}, dang cho ket qua"

  N=0; STATE=""
  while [ "$N" -lt "$MAX_POLL" ]; do
    STATE=$(ocix resource-manager job get --job-id "$JOB_ID" \
      --query 'data."lifecycle-state"' --raw-output 2>/dev/null)
    case "$STATE" in SUCCEEDED|FAILED|CANCELED) break ;; esac
    N=$((N+1))
    [ $((N % 8)) -eq 0 ] && log "  ...van dang chay (${STATE:-khong ro})"
    sleep 15
  done

  case "$STATE" in
    SUCCEEDED)
      IP=$(ocix resource-manager job get-job-logs-content --job-id "$JOB_ID" 2>&1 | grep -oE 'public_ip = "[^"]+"' | tail -1)
      log "=========================================="
      log "THANH CONG! Da tao xong may sau $ATTEMPT lan, $(elapsed) ${IP:+| $IP}"
      log "Viec can lam: 1) Compute > Instances lay Public IP (ssh ubuntu@IP)"
      log "              2) STOP app nay trong Coolify"
      log "              3) Xoa API key trong Oracle (My profile > API keys)"
      log "=========================================="
      idle ;;
    FAILED)
      sleep 3
      LOGS=$(ocix resource-manager job get-job-logs-content --job-id "$JOB_ID" 2>&1)
      if echo "$LOGS" | grep -qiE "out of (host )?capacity|OutOfHostCapacity"; then
        CAP=$((CAP+1)); CONSEC_OTHER=0
        log "THAT BAI: Oracle het may ARM (Out of host capacity) - binh thuong, se thu lai"
      elif echo "$LOGS" | grep -qiE "LimitExceeded|QuotaExceeded"; then
        OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
        log "THAT BAI: vuot han muc (LimitExceeded) - kiem tra Limits/Always Free con du khong"
      elif echo "$LOGS" | grep -qiE "TooManyRequests|429|InternalError|500|502|503"; then
        OTHER=$((OTHER+1))
        log "THAT BAI tam thoi (Oracle 429/5xx) - thu lai"
      else
        OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
        log "THAT BAI: ly do khac. 10 dong cuoi cua log:"
        echo "$LOGS" | tail -n 10 | sed 's/^/    /'
      fi ;;
    CANCELED)
      OTHER=$((OTHER+1)); log "job bi huy (CANCELED)" ;;
    *)
      OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
      log "job qua lau hoac khong ro trang thai (${STATE:-rong})" ;;
  esac

  [ "$CONSEC_OTHER" -ge 5 ] && log "CANH BAO: $CONSEC_OTHER lan lien tiep that bai KHONG phai do het may. Xem Resource Manager > Jobs."
  wait_next
done
