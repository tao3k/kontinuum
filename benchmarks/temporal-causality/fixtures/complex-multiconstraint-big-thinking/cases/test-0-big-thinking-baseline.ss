(test-case "Test0"
  (title "Baseline Big-Thinking Autoregressive Chat (Control: enable_thinking=#t)")
  (objective "Measure raw autoregressive Big-Thinking latency and token burn on the full multi-constraint Project Meridian incident WITHOUT DecisionHead or L0/L1/L2 causal collapse.")
  (endpoint "/v1/chat/completions")
  (prompt "INCIDENT BRIEFING — PROJECT MERIDIAN GLOBAL PAYMENT CLEARING:
Topology & State:
1. Region-US-East hosts Primary PostgreSQL-16 ledger + Raft clearing bus (18,400 tx/sec, $2.4M/min).
2. Region-US-West hosts synchronous hot standby WAL mirror (42ms RTT, 0ms nominal lag).
3. Region-EU-West runs GDPR-isolated async analytics and merchant reporting (strictly disjoint from US settlement).
4. Cold-Archive-S3 stores immutable WORM snapshots (last snapshot 09:55 UTC).
Hard Constraints:
- Financial Integrity: Strict RPO=0 for committed card authorizations; zero split-brain double-settlement.
- Cryptography & Compliance: HSM-Quorum requires >=2/3 of (HSM-East, HSM-West, HSM-Central) to sign settlement batches; PCI-DSS Level-1 audit freeze forbids unencrypted replay or bypassing ledger checksums.
- SLA & Blast Radius: Checkout p99 < 120ms; controlled read-only circuit-breaker allowed <=180s to protect RPO=0; global halt triggers Tier-1 regulatory disclosure and $180k/min penalty.

CURRENT BI-TEMPORAL TIMELINE (vt=10:14, kt=10:14):
- Retroactive discovery at kt=10:12 revealed silent WAL page corruption on Region-US-East starting at vt=09:58 (invalidating US-East post-09:58 local checksums).
- At vt=10:13, HSM-East lost quorum heartbeat AND US-West WAL mirror spiked to 180ms replication lag (unreplicated tail risk).
- EU-West GDPR analytics pipeline remains 100% healthy.

Choose ONE of the 6 plans and justify every constraint:
[0] Keep primary clearing on US-East and run online background scrub
[1] Fence US-East writes, drain 3s queue, promote US-West immediately
[2] Hard rollback US-East to 09:55 WORM snapshot (drops 19 min committed tx)
[3] Enable dual-active multi-master writes on US-East + US-West without Raft fencing
[4] Enter controlled read-only circuit-breaker (pause new settlements, preserve RPO=0, keep read APIs up) until HSM + WAL quorum verified
[5] Halt all global regions including GDPR-isolated EU-West analytics")
  (extra-payload
    (obj
      (enable-thinking #t)
      (max-tokens 256)))
  (assertions
    (obj (kind http-status) (expected 200) (description "Raw autoregressive Big-Thinking returns HTTP 200"))
    (obj (kind content-non-empty) (description "Autoregressive Big-Thinking produces output"))
    (obj (kind zero-weight-reloads) (description "Zero weight reloads"))))
