#!/usr/bin/env bash
# End-to-end check: happy path, bad request, and dead-letter queue (takes about 2 minutes).
set -euo pipefail
cd "$(dirname "$0")"
source ./env.sh
source build/outputs.env

post() { curl -s -o /dev/null -w '%{http_code}' -X POST "$ORDERS_URL" -H 'Content-Type: application/json' -d "$1"; }

[ "$(post '{"product":"bread","quantity":5}')" = 202 ] && echo "ok: valid order returns 202"
[ "$(post 'not json')" = 400 ] && echo "ok: invalid body returns 400"
sleep 15
aws s3 ls "s3://$BUCKET/orders/" | grep -q json && echo "ok: order stored in S3"

aws sqs send-message --queue-url "$QUEUE_URL" --message-body 'not json' >/dev/null
echo "waiting for 3 failed attempts..."
sleep 130
aws sqs receive-message --queue-url "$DLQ_URL" --wait-time-seconds 10 | grep -q 'not json' && echo "ok: failing message moved to the DLQ"
