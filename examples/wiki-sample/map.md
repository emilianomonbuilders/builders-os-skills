# Wiki map

This file is the entrypoint. It lists **every file in this wiki** with a description of what
is in it, so an agent can decide what to read without reading everything.

## How to read this wiki

The wiki has two altitudes, and which one you want depends on the question:

| You are asking | Read |
|---|---|
| What does the organization offer, and which systems deliver it? | `products/` |
| Which projects implement a given capability? | `products/<product>/capability-map.md` |
| What will this change touch, and what does it cost? | `products/<product>/contracts.md` and `constraints.md` |
| Where is this promise not actually implemented? | `products/<product>/gaps.md` |
| How does one system actually work? | `projects/<project>/architecture/` |
| What does one system do for users, and what limits does it impose? | `projects/<project>/product/` |

**Projects are the only source of truth.** Everything in `products/` is derived from
`projects/`, which is derived from source code. A product document never states a fact of its
own: it cites project documents, which cite files and line numbers at a pinned commit.

To verify any product-altitude statement, follow its citation down. `conventions.md` is the
full contract — identifiers, citation format, confidence, staleness, and the exact procedure
for tracing a claim to code. Read it before relying on anything here.

Machine-readable equivalents: `index.json` mirrors this file, and `graph.json` holds the
cross-project interface and capability graph.

Anything marked `(no description)` is a file with no frontmatter summary — usually
hand-written or a non-document asset. It is listed because a reader who cannot see a file
cannot ask about it.

## Coverage

- Files: 24
- Documented (carry an id): 10
- Without a description: 12
- Projects: 2
- Products: 1

## Scaffolding

```
├── products/
│   └── checkout/
│       ├── capability-map.md
│       │     > Which projects implement each checkout capability, and how strong the evidence is.
│       ├── contracts.md
│       │     > Which projects call which, over what interfaces, and how confident each link is.
│       ├── gaps.md
│       │     > Where this product does not hold together: broken links, unused surfaces and conflicting limits.
│       └── overview.md
│             > Checkout composes the storefront and the payments service into one order-placement path.
├── projects/
│   ├── acme-payments/
│   │   ├── architecture/
│   │   │   ├── interfaces.md
│   │   │   │     > Contracts the payments service provides and consumes, including the charge endpoint.
│   │   │   └── overview.md
│   │   │         > Payments service - boundary, runtime units and entrypoints for charge and order lookup.
│   │   └── product/
│   │       └── capabilities.md
│   │             > What the payments service lets a user do - place an order and view order history.
│   └── acme-web/
│       ├── architecture/
│       │   ├── interfaces.md
│       │   │     > Contracts the storefront consumes - order history and charge creation from payments.
│       │   └── overview.md
│       │         > Storefront web application - routes, rendering model and its dependency on payments.
│       └── product/
│           └── capabilities.md
│                 > What the storefront lets a customer do - browse, check out and review past orders.
├── conventions.md
│     > The contract for reading this wiki - identifiers, citations, confidence and staleness.
├── graph.json
│     > (no description)
├── index.json
│     > (no description)
└── map.md
      > Wiki map
```

## Machine state

Generator-private. Consumers can ignore all of it; it is listed here because this
map promises to account for every file.

```
└── _state/
    ├── entities/
    │   ├── prj.gh1001.capabilities.jsonl
    │   │     > (no description)
    │   ├── prj.gh1001.constraints.jsonl
    │   │     > (no description)
    │   ├── prj.gh1002.capabilities.jsonl
    │   │     > (no description)
    │   └── prj.gh1002.constraints.jsonl
    │         > (no description)
    ├── interfaces/
    │   ├── prj.gh1001.consumes.jsonl
    │   │     > (no description)
    │   ├── prj.gh1001.provides.jsonl
    │   │     > (no description)
    │   ├── prj.gh1002.consumes.jsonl
    │   │     > (no description)
    │   └── prj.gh1002.provides.jsonl
    │         > (no description)
    ├── mermaid/
    │   └── checkout.mmd
    │         > (no description)
    └── capabilities.json
          > (no description)
```

## Indexes

### By product

- **prd.checkout** — 10 documents across 2 projects

### By project

- **prj.gh1001** (fam.commerce) — 3 documents
- **prj.gh1002** (fam.commerce) — 3 documents

### Freshness

| Document | Id | Confidence | Last verified |
|---|---|---|---|
| `projects/acme-payments/architecture/interfaces.md` | prj.gh1001.arch.interfaces | high | 2026-08-19T09:14:22Z |
| `projects/acme-payments/architecture/overview.md` | prj.gh1001.arch.overview | high | 2026-08-19T09:14:22Z |
| `projects/acme-payments/product/capabilities.md` | prj.gh1001.prod.capabilities | high | 2026-08-19T09:14:22Z |
| `projects/acme-web/architecture/interfaces.md` | prj.gh1002.arch.interfaces | high | 2026-08-19T09:16:40Z |
| `projects/acme-web/architecture/overview.md` | prj.gh1002.arch.overview | high | 2026-08-19T09:16:40Z |
| `projects/acme-web/product/capabilities.md` | prj.gh1002.prod.capabilities | high | 2026-08-19T09:16:40Z |
| `products/checkout/overview.md` | prd.checkout.overview | medium | 2026-08-19T09:31:05Z |
| `products/checkout/capability-map.md` | prd.checkout.capability-map | medium | 2026-08-19T12:33:14Z |
| `products/checkout/contracts.md` | prd.checkout.contracts | medium | 2026-08-19T12:33:14Z |
| `products/checkout/gaps.md` | prd.checkout.gaps | medium | 2026-08-19T12:33:15Z |


---

_Generated by wikify 0.1.0 at 2026-08-19T12:33:15Z. Do not edit: this file is rebuilt on every run._
