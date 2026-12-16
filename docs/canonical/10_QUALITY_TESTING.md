# Quality & Testing

Definition of done requires relevant static analysis, unit/widget/integration tests, database/RLS tests where affected, and visual/runtime verification for UI work.

High-risk changes require regression against reading calculations, authorization boundaries, offline behavior, network integrity and conservation calculations as applicable.

A green command without examining the intended behavior is insufficient. Report commands, results, failures, residual risks and anything not tested.
