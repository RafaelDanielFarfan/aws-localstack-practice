import json
import os

import boto3

s3 = boto3.client("s3")


def handler(event, context):
    for record in event["Records"]:
        order = json.loads(record["body"])
        # Keyed by messageId: a redelivered message overwrites instead of duplicating.
        key = f"orders/{record['messageId']}.json"
        s3.put_object(Bucket=os.environ["BUCKET"], Key=key, Body=json.dumps(order))
        print("order saved:", key)
