---
id: prj.gh1002.prod.capabilities
altitude: project
doc_kind: capabilities
family: fam.commerce
product: prd.checkout
project: prj.gh1002
template: capabilities@1
ref_sha: 4f7b2c1d0e9a8b6c5d4e3f2a1b0c9d8e7f6a5b40
last_verified: 2026-08-19T09:16:40Z
confidence: high
autogen: true
summary: What the storefront lets a customer do - browse, check out and review past orders.
source_globs: ["src/**"]
---
```json wikify
{"evidence":{
  "E1":{"path":"src/pages/Checkout.tsx","lines":"88-140","anchor":"77aa01bc9e3f4d02","class":"code","matcher":"rg:onSubmit"},
  "E2":{"path":"src/pages/Orders.tsx","lines":"20-58","anchor":"88bb12cd0f405e13","class":"code","matcher":"rg:useOrders"}},
 "claims":{
  "C1":{"text_hash":"ee55ff66","support":["E1"]},
  "C2":{"text_hash":"1177ab88","support":["E2"]}}}
```

# Capabilities

<!-- AUTOGEN:BEGIN block=capabilities template=capabilities@1 key=a26de5487f02 -->
A customer can complete checkout from the cart page, which submits a charge. [C1]

A customer can review their past orders. [C2]
<!-- AUTOGEN:END block=capabilities -->

## Notes from the storefront team

Hand-written, outside the fence. The generator must never touch this paragraph.
