#!/bin/sh
# Tu dong Apply stack Oracle cho den khi tao duoc may

INTERVAL="${INTERVAL:-600}"   # giay giua 2 lan thu
JITTER="${JITTER:-60}"        # cong them ngau nhien 0..JITTER giay
MAX_POLL="${MAX_POLL:-90}"    # so lan hoi trang thai job (moi lan 20s)
START_TS=$(date +%s)

ts()      { date -u -d '+7 hours' '+%d/%m %H:%M:%S'; }
log()     { echo "[$(ts)] $*"; }
oneline() { tr '\n' ' ' | head -c 300; }
elapsed() { s=$(( $(date +%s) - START_TS )); echo "$((s/3600))h$(( (s%3600)/60 ))m"; }
fatal() {
  log "LOI NGHIEM TRONG: $*"
  log "Hay sua bien moi truong trong Coolify roi Restart app. Script dung o day."
  sleep infinity
}
wait_next() {
  J=$(awk -v m="$JITTER" 'BEGIN{srand(); print int(rand()*(m+1))}')
  W=$((INTERVAL + J))
  log "cho ${W}s roi thu lai"
  sleep "$W"
}

log "=== OCI auto-apply khoi dong ==="

# 1. Kiem tra bien moi truong
for v in STACK_ID OCI_KEY_B64 OCI_CLI_USER OCI_CLI_TENANCY OCI_CLI_FINGERPRINT OCI_CLI_REGION; do
  eval "val=\${$v}"
  [ -z "$val" ] && fatal "thieu bien $v"
done
case "$STACK_ID" in
  ocid1.ormstack.*) ;;
  *) fatal "STACK_ID phai la OCID dang ocid1.ormstack..., hien dang la: $STACK_ID" ;;
esac

# 2. Giai ma khoa
echo "$OCI_KEY_B64" | tr -d ' \r\n' | base64 -d > /tmp/oci_key.pem 2>/dev/null
chmod 600 /tmp/oci_key.pem
head -1 /tmp/oci_key.pem | grep -q "BEGIN" || fatal "OCI_KEY_B64 giai ma khong ra file PEM hop le"
export OCI_CLI_KEY_FILE=/tmp/oci_key.pem

# 3. Kiem tra ket noi Oracle va stack
STACK_NAME=$(oci resource-manager stack get --stack-id "$STACK_ID" \
  --query 'data."display-name"' --raw-output 2>/tmp/err.txt) \
  || fatal "khong doc duoc stack: $(oneline < /tmp/err.txt)"
log "xac thuc OK | stack: $STACK_NAME | region: $OCI_CLI_REGION | thu moi ~${INTERVAL}s"

ATTEMPT=0; CAP=0; OTHER=0; CONSEC_OTHER=0

while true; do
  ATTEMPT=$((ATTEMPT+1))
  log "--- Lan #$ATTEMPT | da chay $(elapsed) | that bai: het may=$CAP, loi khac=$OTHER ---"

  # Tao apply job
  JOB_ID=$(oci resource-manager job create-apply-job \
    --stack-id "$STACK_ID" --execution-plan-strategy AUTO_APPROVED \
    --query 'data.id' --raw-output 2>/tmp/err.txt)
  case "$JOB_ID" in
    ocid1.ormjob.*) ;;
    *)
      OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
      log "KHONG TAO DUOC JOB: $(oneline < /tmp/err.txt)"
      wait_next; continue ;;
  esac
  log "da tao job ...${JOB_ID#${JOB_ID%?????????}}, dang cho ket qua"

  # Cho job ket thuc
  N=0; STATE=""
  while [ "$N" -lt "$MAX_POLL" ]; do
    STATE=$(oci resource-manager job get --job-id "$JOB_ID" \
      --query 'data."lifecycle-state"' --raw-output 2>/dev/null)
    case "$STATE" in SUCCEEDED|FAILED|CANCELED) break ;; esac
    N=$((N+1))
    [ $((N % 6)) -eq 0 ] && log "  ...van dang chay (${STATE:-khong ro})"
    sleep 20
  done

  case "$STATE" in
    SUCCEEDED)
      log "=========================================="
      log "THANH CONG! Oracle da tao xong may (sau $ATTEMPT lan, $(elapsed))"
      log "Viec can lam: 1) Compute > Instances lay Public IP"
      log "              2) Stop app nay trong Coolify"
      log "              3) Xoa API key trong Oracle (My profile > API keys)"
      log "=========================================="
      sleep infinity ;;
    FAILED)
      sleep 3
      LOGS=$(oci resource-manager job get-job-logs-content --job-id "$JOB_ID" 2>&1)
      if echo "$LOGS" | grep -qiE "out of (host )?capacity"; then
        CAP=$((CAP+1)); CONSEC_OTHER=0
        log "THAT BAI: Oracle het may ARM (Out of capacity) - binh thuong, se thu lai"
      elif echo "$LOGS" | grep -qiE "LimitExceeded|QuotaExceeded"; then
        OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
        log "THAT BAI: vuot han muc (LimitExceeded) - can kiem tra tai khoan Oracle"
      else
        OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
        log "THAT BAI: ly do khac. 8 dong cuoi cua log:"
        echo "$LOGS" | tail -n 8 | sed 's/^/    /'
      fi ;;
    CANCELED)
      OTHER=$((OTHER+1)); log "job bi huy (CANCELED)" ;;
    *)
      OTHER=$((OTHER+1)); CONSEC_OTHER=$((CONSEC_OTHER+1))
      log "job qua lau hoac khong ro trang thai (${STATE:-rong})" ;;
  esac

  [ "$CONSEC_OTHER" -ge 5 ] && log "CANH BAO: $CONSEC_OTHER lan lien tiep that bai vi ly do KHONG phai het may. Vao Oracle > Resource Manager > Jobs xem log."
  wait_next
done