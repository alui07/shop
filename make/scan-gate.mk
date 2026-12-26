# The severity gate that ends every Trivy scan (`trivy_report` in the Makefile), and its fixtures.
# The commas are literal only outside a make function call, which would split them into further arguments.
TRIVY_GATE_SEVERITIES := HIGH,CRITICAL
TRIVY_GATE = $(TRIVY) convert --scanners vuln,secret,misconfig --format table --severity $(TRIVY_GATE_SEVERITIES) --exit-code 1

.PHONY: scan-gate-test

# good-* reports must pass the gate and bad-* reports must fail it with their finding's id. Run by make/run-fixtures.sh.
scan-gate-test: cache-dirs ## Run the Trivy severity gate on fixture reports
	@sh make/run-fixtures.sh "scan gate" build/scan-gate-results 4 deploy/testdata/scan-gate/cases.tsv -- $(TRIVY_GATE)
