#!/usr/bin/env bash
# Crée les ressources AWS du contrat dans Floci. IDEMPOTENT : peut être relancé sans erreur.
# Exécuté par le service `init` (image amazon/aws-cli) avec AWS_ENDPOINT_URL=http://floci:4566.
set -euo pipefail

BUCKET_NAME="${BUCKET_NAME:-uploads}"
QUEUE_NAME="${QUEUE_NAME:-jobs}"
DLQ_NAME="${QUEUE_NAME}-dlq"
TABLE_NAME="${TABLE_NAME:-results}"
MAX_RECEIVE_COUNT="${MAX_RECEIVE_COUNT:-3}"

# En mode Swarm, les identifiants arrivent par Docker secrets (comme pour l'API et le worker)
[ -f /run/secrets/aws_access_key_id ] && AWS_ACCESS_KEY_ID="$(cat /run/secrets/aws_access_key_id)"
[ -f /run/secrets/aws_secret_access_key ] && AWS_SECRET_ACCESS_KEY="$(cat /run/secrets/aws_secret_access_key)"
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_PAGER=""

echo "==> Attente de Floci sur ${AWS_ENDPOINT_URL}"
for _ in $(seq 1 30); do
  aws s3api list-buckets >/dev/null 2>&1 && break
  sleep 2
done

# --- S3 : bucket ---------------------------------------------------------------
if aws s3api head-bucket --bucket "$BUCKET_NAME" >/dev/null 2>&1; then
  echo "==> Bucket ${BUCKET_NAME} : existe déjà"
else
  echo "==> Bucket ${BUCKET_NAME} : création"
  aws s3api create-bucket --bucket "$BUCKET_NAME" >/dev/null
fi

# --- SQS : DLQ puis queue principale + RedrivePolicy ---------------------------
# get-queue-url || create-queue : idempotent, quels que soient les attributs existants.
queue_url() {
  aws sqs get-queue-url --queue-name "$1" --query QueueUrl --output text 2>/dev/null \
    || aws sqs create-queue --queue-name "$1" --query QueueUrl --output text
}

DLQ_URL="$(queue_url "$DLQ_NAME")"
echo "==> DLQ ${DLQ_NAME} : ${DLQ_URL}"
DLQ_ARN="$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" \
  --attribute-names QueueArn --query Attributes.QueueArn --output text)"

QUEUE_URL="$(queue_url "$QUEUE_NAME")"
echo "==> Queue ${QUEUE_NAME} : ${QUEUE_URL}"

# La RedrivePolicy est une chaîne JSON dans un JSON : on échappe ses guillemets.
REDRIVE="{\"deadLetterTargetArn\":\"${DLQ_ARN}\",\"maxReceiveCount\":\"${MAX_RECEIVE_COUNT}\"}"
aws sqs set-queue-attributes --queue-url "$QUEUE_URL" \
  --attributes "{\"RedrivePolicy\":\"${REDRIVE//\"/\\\"}\"}"
echo "==> RedrivePolicy : ${QUEUE_NAME} -> ${DLQ_NAME} (maxReceiveCount=${MAX_RECEIVE_COUNT})"

# --- DynamoDB : table ----------------------------------------------------------
if aws dynamodb describe-table --table-name "$TABLE_NAME" >/dev/null 2>&1; then
  echo "==> Table ${TABLE_NAME} : existe déjà"
else
  echo "==> Table ${TABLE_NAME} : création"
  aws dynamodb create-table --table-name "$TABLE_NAME" \
    --attribute-definitions AttributeName=job_id,AttributeType=S \
    --key-schema AttributeName=job_id,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST >/dev/null
fi
aws dynamodb wait table-exists --table-name "$TABLE_NAME"

echo "==> Init terminée"