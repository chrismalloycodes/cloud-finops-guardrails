# cloud-finops-guardrails

A zero-cost Go CLI and CI workflow for auditing cloud infrastructure inventory for waste, idle capacity, and missing cost-allocation tags, outputting both Markdown and JSON savings reports.

## Overview

Built for Phase 2 of the DevOps & Platform Engineering Reinvention Plan, `cloud-finops-guardrails` evaluates resource inventory records (using deterministic local fixtures in `fixtures/sample-inventory.json` so it runs cleanly on mobile/Codespaces and GitHub Actions without live cloud billing) and estimates potential monthly savings.

## Waste & Tagging Rules

| Signal | Condition | Estimated Savings Factor |
| :--- | :--- | :--- |
| **Unattached EBS Volume** | `kind == "ebs_volume"`, `!attached`, `idleDays >= 7` | 100% of `monthlyCostUsd` |
| **Idle Load Balancer** | `kind == "load_balancer"`, `idleDays >= 7` | 80% of `monthlyCostUsd` |
| **Oversized Node Pool** | `kind == "node_pool"`, `idleDays >= 7`, `monthlyCostUsd >= 100` | 40% of `monthlyCostUsd` |
| **Missing Required Tags** | Any missing or blank tag among `env`, `owner`, `cost-center` | Flags resource & records missing tag keys |

## CLI Usage

```bash
go run ./cmd/finops-audit --input fixtures/sample-inventory.json --out-dir reports
```

### Flags

* `--input`: Path to the inventory JSON file (default: `fixtures/sample-inventory.json`).
* `--out-dir`: Output directory for generated `savings-report.md` and `savings-report.json` files (default: `reports`).

## Sample Report Output (`savings-report.md`)

```markdown
# Cloud FinOps Savings & Tagging Report

## Summary

- **Total Resources Audited:** 3
- **Flagged Resources:** 3
- **Tracked Monthly Spend:** $293.50
- **Estimated Monthly Savings:** $172.40

## Findings

### app-data-ebs-orphaned (`vol-0987654321fedcba0`)
- **Type / Region:** `ebs_volume` / `us-east-1`
- **Estimated Monthly Savings:** $48.00
- **Reasons:** unattached EBS volume for 21 days; missing required tags: owner, cost-center

### legacy-ingress-alb (`elb-idle-alb-01`)
- **Type / Region:** `load_balancer` / `us-east-1`
- **Estimated Monthly Savings:** $52.40
- **Reasons:** idle load balancer for 14 days

### dev-compute-pool (`nodepool-oversized-dev`)
- **Type / Region:** `node_pool` / `us-east-1`
- **Estimated Monthly Savings:** $72.00
- **Reasons:** potentially oversized node pool ($180.00/mo, idle 9 days); missing required tags: cost-center
```

## Repository Structure

```text
.
├── .github/workflows/ci-finops.yml
├── cmd/finops-audit/main.go
├── fixtures/sample-inventory.json
├── internal/audit/audit.go
├── internal/audit/audit_test.go
└── README.md
```

## Testing & CI

Run local unit tests with the race detector:

```bash
go vet ./...
go test -race -v ./...
```

On every push or pull request to `main`, `.github/workflows/ci-finops.yml` runs `go vet`, `go test -race`, executes the CLI against `fixtures/sample-inventory.json`, and uploads `savings-report.md` and `savings-report.json` as workflow artifacts.
