---
id: prj.gh1002.arch.interfaces
altitude: project
doc_kind: interfaces
family: fam.commerce
product: prd.checkout
project: prj.gh1002
template: interfaces@1
ref_sha: 4f7b2c1d0e9a8b6c5d4e3f2a1b0c9d8e7f6a5b40
last_verified: 2026-08-19T09:16:40Z
confidence: high
autogen: true
summary: Contracts the storefront consumes - order history and charge creation from payments.
source_globs: ["src/clients/**"]
---
```json wikify
{"evidence":{
  "E1":{"path":"src/clients/payments.ts","lines":"31-33","anchor":"c0de91b7a4f30012","class":"code","matcher":"rg:axios\\.get"},
  "E2":{"path":"src/clients/payments.ts","lines":"41-44","anchor":"d1ef02c8b5041123","class":"code","matcher":"rg:axios\\.post"}},
 "claims":{
  "C1":{"text_hash":"aa11bb22","support":["E1"]},
  "C2":{"text_hash":"cc33dd44","support":["E2"]}}}
```

# Interfaces

<!-- AUTOGEN:BEGIN block=interfaces template=interfaces@1 key=f15cd4376e91 -->
Consumes `GET ${PAYMENTS_BASE_URL}/api/v2/users/:id/orders` to render order history. [C1]

Consumes `POST https://pay.acme.io/charges` when the customer confirms checkout. [C2]
<!-- AUTOGEN:END block=interfaces -->
