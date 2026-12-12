#!/bin/sh
echo "$OCI_KEY_B64" | base64 -d > /tmp/oci_key.pem
chmod 600 /tmp/oci_key.pem
export OCI_CLI_KEY_FILE=/tmp/oci_key.pem
INTERVAL="${INTERVAL:-600}"

while true; do
  echo "$(date -u) tao apply job"
  JOB_ID=$(oci resource-manager job create-apply-job \
    --stack-id "$STACK_ID" \
    --execution-plan-strategy AUTO_APPROVED \
    --query 'data.id' --raw-output)
  if [ -z "$JOB_ID" ]; then
    echo "khong tao duoc job, thu lai sau"
    sleep "$INTERVAL"
    continue
  fi

  N=0
  STATE=""
  while [ "$N" -lt 90 ]; do
    STATE=$(oci resource-manager job get --job-id "$JOB_ID" \
      --query 'data."lifecycle-state"' --raw-output)
    case "$STATE" in SUCCEEDED|FAILED|CANCELED) break;; esac
    N=$((N+1))
    sleep 20
  done

  echo "$(date -u) job $JOB_ID: $STATE"
  if [ "$STATE" = "SUCCEEDED" ]; then
    echo "XONG: da tao may. Hay dung app nay."
    sleep infinity
  fi
  sleep "$INTERVAL"
done