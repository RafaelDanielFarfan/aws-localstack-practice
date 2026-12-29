#!/usr/bin/env bash
# Builds the whole order pipeline on LocalStack.
set -euo pipefail
cd "$(dirname "$0")"
source ./env.sh

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET=processed-orders-$ACCOUNT
BUILD=build
mkdir -p "$BUILD"

echo "== S3 bucket"
aws s3 mb "s3://$BUCKET"

echo "== SQS queue and dead-letter queue"
DLQ_URL=$(aws sqs create-queue --queue-name orders-dlq --query QueueUrl --output text)
DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
cat > "$BUILD/queue.json" <<JSON
{"VisibilityTimeout":"30","RedrivePolicy":"{\"deadLetterTargetArn\":\"$DLQ_ARN\",\"maxReceiveCount\":\"3\"}"}
JSON
QUEUE_URL=$(aws sqs create-queue --queue-name orders --attributes "file://$BUILD/queue.json" --query QueueUrl --output text)
QUEUE_ARN=$(aws sqs get-queue-attributes --queue-url "$QUEUE_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)

echo "== IAM role with least privilege"
aws iam create-role --role-name orders-role --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
aws iam attach-role-policy --role-name orders-role --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
cat > "$BUILD/permissions.json" <<JSON
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":["sqs:SendMessage","sqs:ReceiveMessage","sqs:DeleteMessage","sqs:GetQueueAttributes"],"Resource":"$QUEUE_ARN"},
 {"Effect":"Allow","Action":"s3:PutObject","Resource":"arn:aws:s3:::$BUCKET/*"}
]}
JSON
aws iam put-role-policy --role-name orders-role --policy-name orders --policy-document "file://$BUILD/permissions.json"

echo "== Lambda functions"
(cd src && zip -q "../$BUILD/receive_order.zip" receive_order.py && zip -q "../$BUILD/process_order.zip" process_order.py)
ROLE=arn:aws:iam::$ACCOUNT:role/orders-role
aws lambda create-function --function-name receive-order --runtime python3.12 --handler receive_order.handler --zip-file "fileb://$BUILD/receive_order.zip" --role "$ROLE" --environment "Variables={QUEUE_URL=$QUEUE_URL}" >/dev/null
aws lambda create-function --function-name process-order --runtime python3.12 --handler process_order.handler --zip-file "fileb://$BUILD/process_order.zip" --role "$ROLE" --environment "Variables={BUCKET=$BUCKET}" >/dev/null
aws lambda wait function-active-v2 --function-name receive-order
aws lambda wait function-active-v2 --function-name process-order
aws lambda create-event-source-mapping --function-name process-order --event-source-arn "$QUEUE_ARN" --batch-size 1 >/dev/null

echo "== API Gateway"
API_ID=$(aws apigateway create-rest-api --name orders-api --query id --output text)
ROOT_ID=$(aws apigateway get-resources --rest-api-id "$API_ID" --query 'items[?path==`/`].id' --output text)
RES_ID=$(aws apigateway create-resource --rest-api-id "$API_ID" --parent-id "$ROOT_ID" --path-part orders --query id --output text)
aws apigateway put-method --rest-api-id "$API_ID" --resource-id "$RES_ID" --http-method POST --authorization-type NONE >/dev/null
aws apigateway put-integration --rest-api-id "$API_ID" --resource-id "$RES_ID" --http-method POST --type AWS_PROXY --integration-http-method POST --uri "arn:aws:apigateway:$AWS_DEFAULT_REGION:lambda:path/2015-03-31/functions/arn:aws:lambda:$AWS_DEFAULT_REGION:$ACCOUNT:function:receive-order/invocations" >/dev/null
aws lambda add-permission --function-name receive-order --statement-id apigw --action lambda:InvokeFunction --principal apigateway.amazonaws.com --source-arn "arn:aws:execute-api:$AWS_DEFAULT_REGION:$ACCOUNT:$API_ID/*/POST/orders" >/dev/null
aws apigateway create-deployment --rest-api-id "$API_ID" --stage-name dev >/dev/null

URL="$AWS_ENDPOINT_URL/_aws/execute-api/$API_ID/dev/orders"
printf 'ORDERS_URL=%s\nBUCKET=%s\nDLQ_URL=%s\nQUEUE_URL=%s\n' "$URL" "$BUCKET" "$DLQ_URL" "$QUEUE_URL" > "$BUILD/outputs.env"
echo
echo "Ready. Try:"
echo "curl -i -X POST $URL -H 'Content-Type: application/json' -d '{\"product\":\"bread\",\"quantity\":5}'"
