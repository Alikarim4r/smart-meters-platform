# Apps, Roles and Critical Flows

`entry_app`: technician/site-admin field entry; assigned sites only; current business-date behavior; submit readings/photos; offline/sync. Technician corrections are not an unrestricted edit path.

`admin_app`: super/site admin governance; users/approvals, organizations/sites/meters, catalog, utility network, corrections, COP and conservation administration where enabled.

`dashboard_app`: read/analysis surface for authorized roles; site/category views, KPIs, charts, alerts, reports, network and conservation insights.

Authorization must be enforced server-side by RLS/RPC, never UI-only. New flows must preserve role and site scoping.
