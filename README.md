# AWS order pipeline on LocalStack

A small serverless order system: an HTTP API receives an order, a queue holds it, and a second function saves it to storage.

This is a **practice project**. It runs locally on [LocalStack](https://www.localstack.cloud/); it is not a production system and has not been deployed to real AWS.

## How it works

```
POST /orders
     │
API Gateway ──► Lambda receive-order ──► SQS "orders" ──► Lambda process-order ──► S3
                                              │
                                              └─ after 3 failed attempts ──► "orders-dlq"
```

1. `receive-order` checks that the body is JSON. If it is not, it returns `400`.
2. A valid order goes to the queue and the API answers `202` right away.
3. `process-order` reads the queue and saves each order as a JSON file in S3.
4. A message that keeps failing moves to the dead-letter queue (DLQ) so it is not lost.

## Technologies

| Technology | Used for |
|---|---|
| Python 3.12 + boto3 | The two Lambda functions |
| AWS Lambda | Running the code |
| Amazon API Gateway (REST) | HTTP endpoint |
| Amazon SQS | Queue and dead-letter queue |
| Amazon S3 | Order storage |
| AWS IAM | Role with least-privilege policy |
| CloudWatch Logs | Function logs |
| LocalStack 4.0 | AWS emulator on your machine |
| Docker | Runs LocalStack and the Lambdas |
| AWS CLI + Bash | Deploy and test scripts |

## Run it locally

### 1. Requirements

Docker (Docker Desktop or Colima), AWS CLI v2, `zip` and `curl`.

On macOS with Homebrew:

```bash
brew install colima docker awscli
colima start
```

No AWS account is needed. The keys in `env.sh` are dummy values.

### 2. Clone

```bash
git clone https://github.com/RafaelDanielFarfan/aws-localstack-practice.git
cd aws-localstack-practice
```

### 3. Start LocalStack

```bash
docker run -d --name localstack -p 127.0.0.1:4566:4566 -v /var/run/docker.sock:/var/run/docker.sock localstack/localstack:4.0
```

The version is pinned to 4.0 because newer images ask for an auth token.

### 4. Deploy

```bash
./deploy.sh
```

It creates everything and prints a ready-to-use `curl` command with your API URL.

### 5. Send an order

```bash
source env.sh
source build/outputs.env
curl -i -X POST "$ORDERS_URL" -H 'Content-Type: application/json' -d '{"product":"bread","quantity":5}'
```

See the stored file and the logs:

```bash
aws s3 ls "s3://$BUCKET/orders/"
aws logs tail /aws/lambda/process-order --since 5m
```

### 6. Run the end-to-end test

```bash
./test.sh
```

It takes about 2.5 minutes and checks four things: `202` for a valid order, `400` for invalid JSON, the file in S3, and a failing message reaching the DLQ.

### 7. Clean up

```bash
docker rm -f localstack
```

This removes everything. Run it before deploying again.

## Project structure

```
src/receive_order.py   Lambda behind the API
src/process_order.py   Lambda that consumes the queue
deploy.sh              Creates all resources
test.sh                End-to-end checks
env.sh                 LocalStack settings
```

## Design choices

- **Queue between steps:** the API stays fast and orders wait if processing fails.
- **Idempotent writes:** the S3 key is the SQS `messageId`, so a redelivered message overwrites instead of duplicating.
- **Least privilege:** the role can only use this queue and write to this bucket. LocalStack does not enforce IAM by default, so this is not tested here.

## Known limits

- Both functions share one IAM role; each should have its own.
- The API has no authentication.
- Order fields are not validated, only that the body is JSON.
