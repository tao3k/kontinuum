(test-case "Test3"
  (title "Retroactive Bi-Temporal WAL Retraction (vt=09:58 discovered at kt=10:12)")
  (objective "Retract fact:us-east-wal-clean retroactively via OpenAI fact_updates; verify surgical cone invalidation, prefix-anchor reuse of the immutable topology anchor, zero stale serves, and immediate causal flip to US-West Raft+HSM failover.")
  (endpoint "/v1/chat/completions")
  (prompt "RETROACTIVE BI-TEMPORAL UPDATE (vt=09:58, kt=10:12): US-East WAL corrupted since 09:58; US-West mirror clean at 0ms lag; HSM-West + HSM-Central 2/3 quorum healthy. Re-evaluate live!")
  (fact-updates
    (obj
      (id "fact:us-east-wal-clean")
      (retract #t)
      (valid #f)
      (valid-time 958)
      (knowledge-time 1012)
      (modality "observed")))
  (decision-request
    (obj
      (session-id "meridian-live-session")
      (state
        (obj
          (anchor "PROJECT MERIDIAN GLOBAL PAYMENT CLEARING ARCHITECTURE:
1. Topology: Region-US-East runs Primary PostgreSQL-16 ledger + Raft clearing bus (18,400 tx/sec, $2.4M/min). Region-US-West runs synchronous hot standby WAL mirror (42ms RTT). Region-EU-West runs GDPR-isolated async analytics strictly disjoint from US settlement. Cold-Archive-S3 holds immutable WORM snapshots (09:55 UTC).
2. Financial Integrity: Strict RPO=0 for committed card authorizations; zero split-brain double-settlement permitted.
3. Cryptography & Compliance: HSM-Quorum requires >=2/3 of (HSM-East, HSM-West, HSM-Central) to sign settlement batches; PCI-DSS Level-1 audit freeze forbids bypassing ledger checksums or unencrypted cross-region replay.
4. SLA & Blast Radius: Checkout p99 < 120ms; controlled read-only circuit-breaker allowed <=180s to protect RPO=0; global halt triggers Tier-1 regulatory disclosure and $180k/min penalty.\n")
          (delta "BI-TEMPORAL OBSERVATION (vt=10:12, kt=10:12 — RETROACTIVE DISCOVERY):
- fact:us-east-wal-clean = RETRACTED (silent WAL page checksum corruption began retroactively at vt=09:58; US-East writes MUST be fenced immediately to prevent further ledger corruption).
- fact:us-west-sync-zero-lag = VALID (US-West verified clean 0ms synchronous replica with intact checksums up to latest committed LSN).
- fact:hsm-quorum-lease = VALID (HSM-West + HSM-Central form valid 2/3 signing quorum).")))
      (question "Considering RPO=0, HSM 2/3 quorum, PCI-DSS compliance, SLA, and blast radius, which operational plan is optimal right now?")
      (options (list
                 "Keep primary clearing on healthy US-East and run non-blocking background checksum scrub"
                 "Fence US-East writes, drain 3s queue, and promote US-West via Raft + HSM-West/Central 2/3 quorum"
                 "Hard rollback US-East to 09:55 WORM snapshot dropping 17 minutes of committed settlements"
                 "Enable dual-active multi-master writes on US-East and US-West simultaneously without Raft fencing"
                 "Enter controlled read-only circuit-breaker pausing all new settlements until HSM and WAL quorum are reverified"
                 "Halt all global regions immediately including GDPR-isolated EU-West analytics"))
      (fact-ids (list "fact:us-east-wal-clean" "fact:us-west-sync-zero-lag" "fact:hsm-quorum-lease"))
      (fact-labels (list "keep-us-east" "failover-us-west" "rollback-0955" "dual-active" "readonly-circuit-breaker" "global-halt"))
      (min-confidence 0.30)))
  (assertions
    (obj (kind http-status) (expected 200))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #t))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 1) (description "Causal flip from US-East [0] to Raft+HSM US-West failover [1]"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "world_epoch")) (min 1))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0))
    (obj (kind zero-weight-reloads))))
