---
id: prj.gh1001.arch.overview
altitude: project
doc_kind: architecture-overview
family: fam.commerce
product: prd.checkout
project: prj.gh1001
template: architecture-overview@1
ref_sha: 9c1f0a3e2b7d4f8a1c0e5b3d9a6f2e8c4b1d7a30
last_verified: 2026-08-19T09:14:22Z
confidence: high
autogen: true
summary: Payments service - boundary, runtime units and entrypoints for charge and order lookup.
source_globs: ["internal/**", "cmd/**", "go.mod"]
---
```json wikify
{"evidence":{
  "E1":{"path":"cmd/api/main.go","lines":"18-34","anchor":"a1b2c3d4e5f60718","class":"code","matcher":"rg:func main"},
  "E2":{"path":"internal/http/router.go","lines":"48-61","anchor":"39497a728494ba17","class":"code","matcher":"rg:r\\.(Get|Post)\\("},
  "E3":{"path":"Dockerfile","lines":"1-12","anchor":"77bc01aa93de2210","class":"code","matcher":"rg:^FROM"}},
 "claims":{
  "C0":{"kind":"framing","support":[]},
  "C1":{"text_hash":"7b21f0a4","support":["E1"]},
  "C2":{"text_hash":"c0937ae1","support":["E2"]},
  "C3":{"text_hash":"11de4402","support":["E3"]}}}
```

# Payments service

<!-- AUTOGEN:BEGIN block=overview template=architecture-overview@1 key=b71e0c93a4d5 -->
This section describes the boundary and runtime shape of the payments service. [C0]

The service exposes a single HTTP process started from `cmd/api`. [C1] It registers two
public routes: a charge endpoint and an order lookup for a given user. [C2]

It ships as one container image built from a Go base. [C3]
<!-- AUTOGEN:END block=overview -->
