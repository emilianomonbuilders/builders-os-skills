---
id: prd.checkout.overview
altitude: product
doc_kind: product-overview
family: fam.commerce
product: prd.checkout
template: product-overview@1
last_verified: 2026-08-19T09:31:05Z
confidence: medium
autogen: true
summary: Checkout composes the storefront and the payments service into one order-placement path.
derived_from: ["prj.gh1002.arch.overview", "prj.gh1001.arch.overview", "prj.gh1001.arch.interfaces"]
derived_digest: 4f2a9b1c8e30
---
```json wikify
{"evidence":{},
 "claims":{
  "C0":{"kind":"framing","support":[]},
  "C1":{"text_hash":"91cc02de","support":["prj.gh1002.arch.overview#C1","prj.gh1001.arch.overview#C1"]},
  "C2":{"text_hash":"a2dd13ef","support":["prj.gh1002.arch.overview#C2","prj.gh1001.arch.interfaces#C2"]}}}
```

# Checkout

<!-- AUTOGEN:BEGIN block=overview template=product-overview@1 key=1a4f9c2b7e03 -->
This section describes what the checkout product is and which projects deliver it. [C0]

Checkout is delivered by two projects: a storefront web application that customers interact
with, and a payments service that records charges. [C1]

The storefront holds no payment state; every charge is created through the payments service,
so checkout cannot complete while payments is unavailable. [C2]
<!-- AUTOGEN:END block=overview -->
