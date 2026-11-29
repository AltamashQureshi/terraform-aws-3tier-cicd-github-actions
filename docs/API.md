# API Documentation: Notes API (App Tier)

Machine-readable spec: [openapi.yaml](openapi.yaml)

**Base URL:** `terraform output -raw web_url` (nginx proxies `/api/*` to the private app tier on :8080).
**Auth:** none (demo; access limited by security group to your IP). **Format:** JSON.

## GET /api/health
Checks the app and the database connection.
```bash
curl "$WEB/api/health"
```
`200 {"status":"ok","db":"up"}` or `500 {"error":"..."}` if the DB is unreachable.

## GET /api/notes
Latest 20 notes, newest first.
```bash
curl "$WEB/api/notes"
```
`200`
```json
[ { "id": 3, "text": "hello", "created": "2026-11-24 10:15:00" } ]
```

## POST /api/notes
Create a note (max 255 chars, longer text is truncated).
```bash
curl -X POST "$WEB/api/notes" -H "Content-Type: application/json" -d '{"text":"hello"}'
```
`201 {"ok": true}`; `400 {"error":"text required"}`; `500 {"error":"..."}`.

## GET /
Returns the static frontend (`index.html`) served by nginx.

## Status codes
| Code | Meaning |
|---|---|
| 200 / 201 | Success |
| 400 | Missing or empty `text` |
| 404 | Unknown path |
| 500 | Database or server error |
| 502/504 | nginx cannot reach the app tier |
