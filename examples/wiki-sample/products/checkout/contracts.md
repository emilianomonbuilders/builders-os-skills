---
id: prd.checkout.contracts
altitude: product
doc_kind: contracts
product: prd.checkout
template: contracts@1
last_verified: 2026-08-19T12:33:14Z
confidence: medium
autogen: true
summary: Which projects call which, over what interfaces, and how confident each link is.
derived_from: ["prj.gh1001.arch.interfaces","prj.gh1002.arch.interfaces"]
produced_by: computed
---
```json wikify
{"evidence":{},"claims":{}}
```

# contracts

<!-- AUTOGEN:BEGIN block=contracts template=contracts@1 key=pending -->
```mermaid
flowchart LR
  prj_gh1001["acme-payments"]
  prj_gh1002["acme-web"]
  prj_gh1002 -->|http get /v2/users/:id/orders| prj_gh1001
  prj_gh1002 -->|http post /charges| prj_gh1001

```

| From | To | Interface | Kind | Match cost | Confidence |
|---|---|---|---|---|---|
| acme-web | acme-payments | `http|get|/v2/users/{p}/orders` | http | 1 | medium |
| acme-web | acme-payments | `http|post|/v2/charges` | http | 1 | medium |

Cost is how far apart the two sides descriptions were: 0 is an exact match, higher
means a gateway prefix or version difference had to be absorbed. A weak edge is
reported but may not support a claim anywhere in this wiki.
<!-- AUTOGEN:END block=contracts -->
