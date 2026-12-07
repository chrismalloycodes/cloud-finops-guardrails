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
