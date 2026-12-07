set -euo pipefail

mkdir -p \
  cmd/finops-audit \
  internal/audit \
  fixtures \
  .github/workflows

cat <<'EOF' > .gitignore
*.exe
*.test
*.out
coverage.out
vendor/
reports/
.DS_Store
.env
.env.*
!.env.example
EOF

cat <<'EOF' > go.mod
module github.com/chrismalloycodes/cloud-finops-guardrails

go 1.22
EOF

cat <<'EOF' > fixtures/sample-inventory.json
[
  {
    "id": "vol-0987654321fedcba0",
    "name": "app-data-ebs-orphaned",
    "kind": "ebs_volume",
    "region": "us-east-1",
    "monthlyCostUsd": 48.00,
    "attached": false,
    "idleDays": 21,
    "tags": {
      "env": "staging"
    }
  },
  {
    "id": "elb-idle-alb-01",
    "name": "legacy-ingress-alb",
    "kind": "load_balancer",
    "region": "us-east-1",
    "monthlyCostUsd": 65.50,
    "attached": true,
    "idleDays": 14,
    "tags": {
      "env": "prod",
      "owner": "platform",
      "cost-center": "cc-104"
    }
  },
  {
    "id": "nodepool-oversized-dev",
    "name": "dev-compute-pool",
    "kind": "node_pool",
    "region": "us-east-1",
    "monthlyCostUsd": 180.00,
    "attached": true,
    "idleDays": 9,
    "tags": {
      "env": "dev",
      "owner": "chris"
    }
  }
]
EOF

cat <<'EOF' > internal/audit/audit.go
package audit

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
)

type Resource struct {
	ID             string            `json:"id"`
	Name           string            `json:"name"`
	Kind           string            `json:"kind"`
	Region         string            `json:"region"`
	MonthlyCostUsd float64           `json:"monthlyCostUsd"`
	Attached       bool              `json:"attached"`
	IdleDays       int               `json:"idleDays"`
	Tags           map[string]string `json:"tags"`
}

type Finding struct {
	ResourceID      string   `json:"resourceId"`
	ResourceName    string   `json:"resourceName"`
	Kind            string   `json:"kind"`
	Region          string   `json:"region"`
	EstimatedSavings float64  `json:"estimatedSavingsUsd"`
	Reasons         []string `json:"reasons"`
}

type Summary struct {
	TotalResources          int     `json:"totalResources"`
	FlaggedResources        int     `json:"flaggedResources"`
	TotalMonthlyCostUsd     float64 `json:"totalMonthlyCostUsd"`
	PotentialMonthlySavings float64 `json:"potentialMonthlySavingsUsd"`
}

type Report struct {
	Summary  Summary   `json:"summary"`
	Findings []Finding `json:"findings"`
}

var requiredTags = []string{"env", "owner", "cost-center"}

func LoadInventory(path string) ([]Resource, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read inventory file: %w", err)
	}

	var resources []Resource
	if err := json.Unmarshal(data, &resources); err != nil {
		return nil, fmt.Errorf("parse inventory json: %w", err)
	}
	return resources, nil
}

func Evaluate(resources []Resource) Report {
	report := Report{
		Findings: make([]Finding, 0),
		Summary: Summary{
			TotalResources: len(resources),
		},
	}

	for _, res := range resources {
		report.Summary.TotalMonthlyCostUsd += res.MonthlyCostUsd

		var reasons []string
		savingsFactor := 0.0

		if res.Kind == "ebs_volume" && !res.Attached && res.IdleDays >= 7 {
			reasons = append(reasons, fmt.Sprintf("unattached EBS volume for %d days", res.IdleDays))
			if savingsFactor < 1.0 {
				savingsFactor = 1.0
			}
		}

		if res.Kind == "load_balancer" && res.IdleDays >= 7 {
			reasons = append(reasons, fmt.Sprintf("idle load balancer for %d days", res.IdleDays))
			if savingsFactor < 0.8 {
				savingsFactor = 0.8
			}
		}

		if res.Kind == "node_pool" && res.IdleDays >= 7 && res.MonthlyCostUsd >= 100 {
			reasons = append(reasons, fmt.Sprintf("potentially oversized node pool ($%.2f/mo, idle %d days)", res.MonthlyCostUsd, res.IdleDays))
			if savingsFactor < 0.4 {
				savingsFactor = 0.4
			}
		}

		var missing []string
		for _, req := range requiredTags {
			val, ok := res.Tags[req]
			if !ok || strings.TrimSpace(val) == "" {
				missing = append(missing, req)
			}
		}
		if len(missing) > 0 {
			reasons = append(reasons, "missing required tags: "+strings.Join(missing, ", "))
		}

		if len(reasons) > 0 {
			est := res.MonthlyCostUsd * savingsFactor
			report.Summary.FlaggedResources++
			report.Summary.PotentialMonthlySavings += est
			report.Findings = append(report.Findings, Finding{
				ResourceID:       res.ID,
				ResourceName:     res.Name,
				Kind:             res.Kind,
				Region:           res.Region,
				EstimatedSavings: est,
				Reasons:          reasons,
			})
		}
	}

	return report
}

func FormatJSON(report Report) ([]byte, error) {
	return json.MarshalIndent(report, "", "  ")
}

func FormatMarkdown(report Report) string {
	var b strings.Builder
	b.WriteString("# Cloud FinOps Savings & Tagging Report\n\n")
	b.WriteString("## Summary\n\n")
	b.WriteString(fmt.Sprintf("- **Total Resources Audited:** %d\n", report.Summary.TotalResources))
	b.WriteString(fmt.Sprintf("- **Flagged Resources:** %d\n", report.Summary.FlaggedResources))
	b.WriteString(fmt.Sprintf("- **Tracked Monthly Spend:** $%.2f\n", report.Summary.TotalMonthlyCostUsd))
	b.WriteString(fmt.Sprintf("- **Estimated Monthly Savings:** $%.2f\n\n", report.Summary.PotentialMonthlySavings))

	b.WriteString("## Findings\n\n")
	if len(report.Findings) == 0 {
		b.WriteString("No waste or missing-tag findings detected.\n")
		return b.String()
	}

	for _, f := range report.Findings {
		b.WriteString(fmt.Sprintf("### %s (`%s`)\n", f.ResourceName, f.ResourceID))
		b.WriteString(fmt.Sprintf("- **Type / Region:** `%s` / `%s`\n", f.Kind, f.Region))
		b.WriteString(fmt.Sprintf("- **Estimated Monthly Savings:** $%.2f\n", f.EstimatedSavings))
		b.WriteString(fmt.Sprintf("- **Reasons:** %s\n\n", strings.Join(f.Reasons, "; ")))
	}

	return b.String()
}
EOF

cat <<'EOF' > internal/audit/audit_test.go
package audit

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestEvaluateFlagsWasteAndMissingTags(t *testing.T) {
	resources := []Resource{
		{
			ID:             "vol-1",
			Name:           "orphan-vol",
			Kind:           "ebs_volume",
			Region:         "us-east-1",
			MonthlyCostUsd: 50,
			Attached:       false,
			IdleDays:       14,
			Tags:           map[string]string{"env": "dev"},
		},
		{
			ID:             "lb-healthy",
			Name:           "healthy-alb",
			Kind:           "load_balancer",
			Region:         "us-east-1",
			MonthlyCostUsd: 40,
			Attached:       true,
			IdleDays:       1,
			Tags: map[string]string{
				"env":         "prod",
				"owner":       "sre",
				"cost-center": "cc-200",
			},
		},
	}

	report := Evaluate(resources)
	if report.Summary.TotalResources != 2 {
		t.Fatalf("expected 2 total resources, got %d", report.Summary.TotalResources)
	}
	if report.Summary.FlaggedResources != 1 {
		t.Fatalf("expected 1 flagged resource, got %d", report.Summary.FlaggedResources)
	}
	if report.Summary.PotentialMonthlySavings != 50 {
		t.Fatalf("expected $50 savings, got %.2f", report.Summary.PotentialMonthlySavings)
	}

	md := FormatMarkdown(report)
	if !strings.Contains(md, "orphan-vol") || !strings.Contains(md, "$50.00") {
		t.Fatalf("markdown report missing expected details: %s", md)
	}

	rawJSON, err := FormatJSON(report)
	if err != nil {
		t.Fatalf("json format failed: %v", err)
	}
	var decoded Report
	if err := json.Unmarshal(rawJSON, &decoded); err != nil {
		t.Fatalf("json unmarshal failed: %v", err)
	}
}
EOF

cat <<'EOF' > cmd/finops-audit/main.go
package main

import (
	"flag"
	"fmt"
	"os"
	"path/filepath"

	"github.com/chrismalloycodes/cloud-finops-guardrails/internal/audit"
)

func main() {
	inputPath := flag.String("input", "fixtures/sample-inventory.json", "path to inventory JSON file")
	outDir := flag.String("out-dir", "reports", "directory for generated Markdown and JSON reports")
	flag.Parse()

	resources, err := audit.LoadInventory(*inputPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "error: %v\n", err)
		os.Exit(1)
	}

	report := audit.Evaluate(resources)

	if err := os.MkdirAll(*outDir, 0o750); err != nil {
		fmt.Fprintf(os.Stderr, "error creating output dir: %v\n", err)
		os.Exit(1)
	}

	mdPath := filepath.Join(*outDir, "savings-report.md")
	if err := os.WriteFile(mdPath, []byte(audit.FormatMarkdown(report)), 0o600); err != nil {
		fmt.Fprintf(os.Stderr, "error writing markdown report: %v\n", err)
		os.Exit(1)
	}

	jsonBytes, err := audit.FormatJSON(report)
	if err != nil {
		fmt.Fprintf(os.Stderr, "error formatting json report: %v\n", err)
		os.Exit(1)
	}
	jsonPath := filepath.Join(*outDir, "savings-report.json")
	if err := os.WriteFile(jsonPath, append(jsonBytes, '\n'), 0o600); err != nil {
		fmt.Fprintf(os.Stderr, "error writing json report: %v\n", err)
		os.Exit(1)
	}

	fmt.Printf(
		"Audited %d resources (%d flagged). Estimated monthly savings: $%.2f\nReports written to %s and %s\n",
		report.Summary.TotalResources,
		report.Summary.FlaggedResources,
		report.Summary.PotentialMonthlySavings,
		mdPath,
		jsonPath,
	)
}
EOF

cat <<'EOF' > .github/workflows/ci-finops.yml
name: Validate FinOps Guardrails CLI

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  test-and-audit:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-go@v5
        with:
          go-version: "1.22"
          cache-dependency-path: go.mod

      - name: Vet and run unit tests with race detector
        run: |
          go vet ./...
          go test -race -v ./...

      - name: Run sample fixture audit and upload artifacts
        run: |
          go run ./cmd/finops-audit --input fixtures/sample-inventory.json --out-dir /tmp/finops-reports
          cat /tmp/finops-reports/savings-report.md
          test -s /tmp/finops-reports/savings-report.json

      - name: Upload generated savings reports
        uses: actions/upload-artifact@v4
        with:
          name: finops-savings-reports
          path: /tmp/finops-reports/
EOF

git add .
git commit -m "feat: scaffold cloud-finops-guardrails CLI with fixture audit and reports"
git push
