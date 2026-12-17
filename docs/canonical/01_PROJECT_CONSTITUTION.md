# Project Constitution

Smart Meters is a production-oriented multi-site utility metering and conservation platform. Protect data integrity, auditability, least privilege, and backward compatibility.

Three active Flutter apps are `entry_app`, `admin_app`, and `dashboard_app`, sharing `smart_meters_core`, with Supabase as backend. The web portal is a project surface. Frozen legacy Firebase apps are reference-only unless the user explicitly authorizes migration work.

Never expose secrets, weaken RLS, rewrite applied migration history, destroy meter/readings/audit data, deploy Production, merge protected branches, or change billing/credentials without explicit authorization.

Prefer additive changes and reversible rollout. Preserve user work. Every implementation task requires verification evidence, not planning-only completion.
