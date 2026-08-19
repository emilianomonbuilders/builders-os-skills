---
id: prj.gh1001.arch.interfaces
altitude: project
doc_kind: interfaces
family: fam.commerce
product: prd.checkout
project: prj.gh1001
template: interfaces@1
ref_sha: 9c1f0a3e2b7d4f8a1c0e5b3d9a6f2e8c4b1d7a30
last_verified: 2026-08-19T09:14:22Z
confidence: high
autogen: true
summary: Contracts the payments service provides and consumes, including the charge endpoint.
source_globs: ["internal/http/**"]
---
```json wikify
{"evidence":{
  "E1":{"path":"internal/http/router.go","lines":"52-52","anchor":"be31c0a49f7d2e18","class":"code","matcher":"rg:r\\.Get"},
  "E2":{"path":"internal/http/router.go","lines":"53-53","anchor":"cc41d0b5a08e3f29","class":"code","matcher":"rg:r\\.Post"}},
 "claims":{
  "C1":{"text_hash":"a0011fe2","support":["E1"]},
  "C2":{"text_hash":"b1122ff3","support":["E2"]}}}
```

# Interfaces

<!-- AUTOGEN:BEGIN block=interfaces template=interfaces@1 key=c82fa1043b6e -->
Provides `GET /v2/users/{id}/orders`, returning a user's order history. [C1]

Provides `POST /v2/charges`, which creates a charge against a payment method. [C2]
<!-- AUTOGEN:END block=interfaces -->
