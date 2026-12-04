# U-V3 scenario comparison

`cases.csv` is the 66 high-risk case IDs from the three northstar source reports. Each row
points to the source table line. `scenario_basis=explicit-scenario` means the report's
scenario section names the case; `source-row` means the case's own table row is the basis.
`scenario_candidate` and `qa_candidate` are planning flags, not a pass result. The later
case tests and QA review must replace them with observed outcomes.

Each test prints one line starting with `SCENARIO_EVENT ` and a JSON object containing
`case_id`, `screens` (ordered snapshots), `on_dismiss`, `completion`, and `failures`.
The same test is run on the two core revisions. Compare the logs with:

```sh
python3 Tests/ScenarioComparison/compare.py --legacy legacy.log --new new.log --output comparison.csv
```

The script rejects missing, duplicate, malformed, or unmatched case records. Differences
in values are emitted as rows; the four-way assessment remains a separate decision.
`known-differences.csv` records differences already identified before U-V3. A crash has
no event line and must be reported separately with its crash log, not invented as an
ordinary event record.
