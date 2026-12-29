# AWS order pipeline on LocalStack

A practice project to learn AWS serverless basics. It runs **locally on LocalStack**; it is not a production system and has not been deployed to real AWS.

```
POST /orders → API Gateway → Lambda (receive) → SQS → Lambda (process) → S3
                                                  └─ after 3 failures → dead-letter queue
```

## What it practices

- A queue between receiving and processing, so the API answers `202` without waiting.
- A dead-letter queue for messages that keep failing.
- Idempotent writes: the S3 key is the SQS `messageId`.
- A least-privilege IAM policy (LocalStack does not enforce it by default).

## Run it

Needs Docker, the AWS CLI, `zip` and `curl`.

```bash
docker run -d --name localstack -p 127.0.0.1:4566:4566 -v /var/run/docker.sock:/var/run/docker.sock localstack/localstack:4.0
./deploy.sh
./test.sh
```

To start over, remove the container: `docker rm -f localstack`.

## Known limits

- One IAM role is shared by both functions; each should have its own.
- No authentication on the API.
- The receive function accepts any JSON; it does not validate the order fields.
