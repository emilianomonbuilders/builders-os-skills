---
id: prd.checkout.capability-map
altitude: product
doc_kind: capability-map
family: fam.commerce
product: prd.checkout
template: capability-map@1
last_verified: 2026-08-19T12:33:14Z
confidence: medium
autogen: true
summary: Which projects implement each checkout capability, and how strong the evidence is.
derived_from: ["prj.gh1002.prod.capabilities", "prj.gh1001.prod.capabilities"]
derived_digest: 71bd0e4a2c19
produced_by: computed
---
```json wikify
{"evidence":{},"claims":{}}
```

# Capability map

<!-- AUTOGEN:BEGIN block=capability-map template=capability-map@1 key=2b5a0d3c8f14 -->
| Capability | Implemented by | Interfaces | Scope | Review |
|---|---|---|---|---|
| **Checkout**<br>_also: Buy, Place an order, View order history_ | acme-payments, acme-web | if.6bc749a35548<br>if.9f8b02f0404f | multi-project | **held together by one record: `Buy`** |
| **Nightly settlement report** | acme-payments | _none_ | single-project | - |

Capabilities are grouped by the interfaces that evidence them, not by name, so a
capability called different things in different repositories appears once.
A row marked for review is a merge no human has confirmed.
<!-- AUTOGEN:END block=capability-map -->
