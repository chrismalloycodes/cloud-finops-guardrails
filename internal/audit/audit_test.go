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
