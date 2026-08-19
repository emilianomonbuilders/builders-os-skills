---
id: prj.gh1001.prod.capabilities
altitude: project
doc_kind: capabilities
family: fam.commerce
product: prd.checkout
project: prj.gh1001
template: capabilities@1
ref_sha: 9c1f0a3e2b7d4f8a1c0e5b3d9a6f2e8c4b1d7a30
last_verified: 2026-08-19T09:14:22Z
confidence: high
autogen: true
summary: What the payments service lets a user do - place an order and view order history.
source_globs: ["internal/**"]
---
```json wikify
{"evidence":{
  "E1":{"path":"internal/http/router.go","lines":"53-53","anchor":"cc41d0b5a08e3f29","class":"code","matcher":"rg:r\\.Post"},
  "E2":{"path":"internal/http/router.go","lines":"52-52","anchor":"be31c0a49f7d2e18","class":"code","matcher":"rg:r\\.Get"}},
 "claims":{
  "C1":{"text_hash":"d2233aa4","support":["E1"]},
  "C2":{"text_hash":"e3344bb5","support":["E2"]}}}
```

# Capabilities

<!-- AUTOGEN:BEGIN block=capabilities template=capabilities@1 key=d93ab2154c7f -->
A customer can place an order, which the service records as a charge. [C1]

A customer can review the orders they have already placed. [C2]
<!-- AUTOGEN:END block=capabilities -->
