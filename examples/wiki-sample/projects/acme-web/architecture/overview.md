---
id: prj.gh1002.arch.overview
altitude: project
doc_kind: architecture-overview
family: fam.commerce
product: prd.checkout
project: prj.gh1002
template: architecture-overview@1
ref_sha: 4f7b2c1d0e9a8b6c5d4e3f2a1b0c9d8e7f6a5b40
last_verified: 2026-08-19T09:16:40Z
confidence: high
autogen: true
summary: Storefront web application - routes, rendering model and its dependency on payments.
source_globs: ["src/**", "package.json"]
---
```json wikify
{"evidence":{
  "E1":{"path":"src/main.tsx","lines":"1-24","anchor":"0011aabb22cc33dd","class":"code","matcher":"rg:createRoot"},
  "E2":{"path":"src/clients/payments.ts","lines":"31-33","anchor":"c0de91b7a4f30012","class":"code","matcher":"rg:axios\\."}},
 "claims":{
  "C0":{"kind":"framing","support":[]},
  "C1":{"text_hash":"1a2b3c4d","support":["E1"]},
  "C2":{"text_hash":"5e6f7a8b","support":["E2"]}}}
```

# Storefront web application

<!-- AUTOGEN:BEGIN block=overview template=architecture-overview@1 key=e04bc3265d80 -->
This section describes how the storefront is assembled. [C0]

The application is a single-page React client mounted from `src/main.tsx`. [C1]

All order and payment data is fetched from the payments service through a single client
module, so the storefront holds no payment state of its own. [C2]
<!-- AUTOGEN:END block=overview -->
