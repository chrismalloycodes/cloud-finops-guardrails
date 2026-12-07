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
