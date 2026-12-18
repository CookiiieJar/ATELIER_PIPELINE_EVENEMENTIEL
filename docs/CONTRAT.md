# 📜 Contrat d'interface — v1

> Source de vérité partagée par l'API, le worker, la plateforme et la CI.
> Toute modification ultérieure passe par une PR relue par les rôles concernés.
>
> Validé par : API ☑ · Worker ☑ · Plateforme ☑ · CI & Ops ☑

## Ressources AWS (Floci)

| Élément | Valeur |
|---|---|
| Endpoint (dans le réseau Docker) | `http://floci:4566` |
| Région | `us-east-1` |
| Bucket S3 | `uploads` |
| Queue SQS | `jobs` |
| Dead-letter queue | `jobs-dlq`, `maxReceiveCount=3` |
| Table DynamoDB | `results`, clé de partition `job_id` (type S), mode `PAY_PER_REQUEST` |
| Clé S3 d'un fichier | `<job_id>/<filename>` (filename passé par `secure_filename`) |

## Message SQS (JSON, publié par l'API)

```json
{
  "job_id": "3f2b8c1e-6d4a-4f7e-9b2a-1c5d8e7f9a0b",
  "bucket": "uploads",
  "key": "3f2b8c1e-6d4a-4f7e-9b2a-1c5d8e7f9a0b/rapport.txt",
  "submitted_at": "2026-12-18T14:30:00+00:00"
}
```

| Champ | Type | Remarque |
|---|---|---|
| `job_id` | string | UUID v4 (36 caractères) |
| `bucket` | string | nom du bucket S3 |
| `key` | string | clé de l'objet S3 |
| `submitted_at` | string | date ISO 8601 UTC |

## Item DynamoDB (`results`)

| Attribut | Type | Écrit par | Remarque |
|---|---|---|---|
| `job_id` | S | API | clé de partition |
| `status` | S | API puis Worker | valeurs possibles : `PENDING`, `DONE`, `FAILED` |
| `filename` | S | API (repris par le Worker) | nom du fichier déposé |
| `submitted_at` | S | API | ISO 8601 UTC |
| `lines` | N | Worker | si `DONE` : nombre de lignes |
| `words` | N | Worker | si `DONE` : nombre de mots |
| `bytes` | N | Worker | si `DONE` : taille en octets |
| `sha256` | S | Worker | si `DONE` : empreinte hexadécimale |
| `processed_at` | S | Worker | ISO 8601 UTC, si `DONE` ou `FAILED` |
| `error` | S | Worker | si `FAILED` : raison (ex. « fichier introuvable ») |

## API HTTP (port 8000)

| Route | Requête | Réponses |
|---|---|---|
| `POST /upload` | multipart/form-data, champ `file` (10 Mo max) | `202 {"job_id": "…"}` · `400 {"error": …}` si `file` manquant · `413` si trop gros |
| `GET /status/<job_id>` | — | `200` avec l'item DynamoDB · `404 {"error": …}` si inconnu |
| `GET /healthz` | — | `200 {"status": "ok", "version": "<APP_VERSION>"}` · `503 {"status": "error"}` si Floci injoignable |
| `GET /metrics` | — | `200` format texte Prometheus |

Ordre de `POST /upload` : S3 → DynamoDB `PENDING` → SQS, puis `202`.

## Gestion des erreurs du worker

| Cas | Décision |
|---|---|
| Succès | item `DONE` avec les stats, `delete_message`, `jobs_processed_total` +1 |
| Fichier S3 absent | item `FAILED` avec `error`, `delete_message`, `jobs_failed_total` +1 (pas de retry) |
| Message illisible (JSON invalide) | pas de suppression, visibilité remise à 0 → retry ; après 3 réceptions → `jobs-dlq`, `jobs_failed_total` +1 |

Le worker ne plante jamais à cause d'un message.

## Métriques Prometheus

| Service | Port | Métriques |
|---|---|---|
| API | 8000 (`/metrics`) | `uploads_total` (Counter), `http_requests_total{route,code}` (Counter), `upload_bytes` (Histogram, 100 o → 10 Mo) |
| Worker | 9100 (`/metrics`) | `jobs_processed_total` (Counter), `jobs_failed_total` (Counter), `job_processing_seconds` (Histogram) |

## Configuration commune

| Variable | Défaut |
|---|---|
| `AWS_ENDPOINT_URL` | `http://floci:4566` |
| `AWS_DEFAULT_REGION` | `us-east-1` |
| `BUCKET_NAME` | `uploads` |
| `QUEUE_NAME` | `jobs` (DLQ : `${QUEUE_NAME}-dlq`) |
| `TABLE_NAME` | `results` |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | `test` / `test` (compose uniquement) |
| `SECRETS_DIR` | `/run/secrets` |
| `APP_VERSION` | fixé au build (`ARG APP_VERSION`) |

**Secrets** : Docker secrets `aws_access_key_id` et `aws_secret_access_key`, lus dans `/run/secrets/<nom>` par l'API, le worker et l'init. S'ils sont absents (mode compose), on utilise les variables d'environnement `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`. En Swarm, ils sont créés par `scripts/swarm-up.sh` et ne figurent jamais en clair dans `stack.yml`.