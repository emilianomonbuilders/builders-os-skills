---
id: prd.checkout.gaps
altitude: product
doc_kind: gaps
product: prd.checkout
template: gaps@1
last_verified: 2026-08-19T12:33:15Z
confidence: medium
autogen: true
summary: Where this product does not hold together: broken links, unused surfaces and conflicting limits.
derived_from: ["prj.gh1001.prod.capabilities","prj.gh1002.prod.capabilities"]
produced_by: computed
---
```json wikify
{"evidence":{},"claims":{}}
```

# gaps

<!-- AUTOGEN:BEGIN block=gaps template=gaps@1 key=pending -->
## Calls that resolve to nothing

| From | Target | Reading |
|---|---|---|
| acme-web | `https://api.stripe.com/v1/tokens` | external dependency |

## Interfaces nobody calls

_None._

## Ambiguous links

_None._

## Calls that could not be read statically

_None._

## Conflicting limits

- **timeout** ranges from 2 to 30 s across this product; the strictest value governs any path that crosses both
<!-- AUTOGEN:END block=gaps -->
