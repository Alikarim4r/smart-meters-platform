# Verification & Review Gates

Gate 1 Scope: exact goal, acceptance criteria and protected areas. Gate 2 Evidence: inspect canonical docs and targeted code. Gate 3 Implementation: minimal scoped changes. Gate 4 Automated verification: relevant analysis/tests/SQL. Gate 5 Runtime/visual verification where applicable. Gate 6 Independent review for material changes. Gate 7 Closure: diff, risks, rollback and readiness.

Suggested manual high-assurance workflow: ChatGPT planning → implementation agent → ChatGPT review → independent Claude review → ChatGPT reconciliation → Codex final audit → human approval → post-approval check. Adapt providers when unavailable; preserve independent review roles.

PASS requires evidence. A blocked gate is reported as BLOCKED, never silently skipped.
