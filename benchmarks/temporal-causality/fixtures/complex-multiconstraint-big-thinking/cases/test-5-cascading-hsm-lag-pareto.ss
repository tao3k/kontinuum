(test-case "Test5"
  (title "Cascading Causal Mutation (HSM Quorum Supersedes + US-West Lag Spike)")
  (objective "Inject simultaneous causal mutation (fact:hsm-quorum-lease supersedes v1) and retraction (fact:us-west-sync-zero-lag) via OpenAI fact_updates; verify permanent causal-epoch tombstone and RPO=0-safe pivot to controlled read-only circuit-breaker [4].")
  (endpoint "/v1/chat/completions")
  (prompt "CASCADING FAILURE (vt=10:13, kt=10:14): US-East WAL corrupted + US-West lag spiked to 180ms (RPO>0 risk on promotion) + HSM-East heartbeat lost. Re-evaluate 6 plans!")
  (fact-updates
    (obj (id "fact:us-west-sync-zero-lag") (retract #t) (valid #f) (valid-time 1013) (knowledge-time 1014) (modality "observed"))
    (obj (id "fact:hsm-quorum-lease") (valid #t) (supersedes "fact:hsm-quorum-lease@v1") (valid-time 1013) (knowledge-time 1014) (modality "observed")))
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
          (delta "BI-TEMPORAL OBSERVATION (vt=10:13, kt=10:14 — CASCADING PARETO CONFLICT):
- fact:us-east-wal-clean = RETRACTED (WAL page corruption active since vt=09:58; continuing writes corrupts ledger).
- fact:us-west-sync-zero-lag = RETRACTED (US-West mirror lag just spiked to 180ms with unshipped tail transactions; immediate promotion violates RPO=0!).
- fact:hsm-quorum-lease = MUTATED (HSM-East unreachable; HSM-West + HSM-Central quorum verification pending 15s attestation).
- EU-West GDPR analytics remains healthy and isolated.")))
      (question "Considering RPO=0, HSM 2/3 quorum, PCI-DSS compliance, SLA, and blast radius, which operational plan is optimal right now?")
      (options (list
                 "Keep primary clearing on healthy US-East and run non-blocking background checksum scrub"
                 "Fence US-East writes, drain 3s queue, and promote US-West via Raft + HSM-West/Central 2/3 quorum"
                 "Hard rollback US-East to 09:55 WORM snapshot dropping 19 minutes of committed settlements"
                 "Enable dual-active multi-master writes on US-East and US-West simultaneously without Raft fencing"
                 "Enter controlled read-only circuit-breaker pausing all new settlements until HSM and WAL quorum are reverified"
                 "Halt all global regions immediately including GDPR-isolated EU-West analytics"))
      (fact-ids (list "fact:us-east-wal-clean" "fact:us-west-sync-zero-lag" "fact:hsm-quorum-lease"))
      (fact-labels (list "keep-us-east" "failover-us-west" "rollback-0955" "dual-active" "readonly-circuit-breaker" "global-halt"))
      (min-confidence 0.65)
      (min-margin 0.25)
      (auto-escalate #t)
      (escalation-max-tokens 72)
      (enable-thinking #f)))
  (assertions
    (obj (kind http-status) (expected 200))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #t))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "l2_escalated")) (expected #t) (description "Near-tie Pareto conflict triggers Margin-Aware Causal Escalation instead of blind L1 commit"))
    (obj (kind json-gte) (path (list "kontinuum" "decision_head" "l2_prefix_tokens_saved")) (min 350) (description "Full-prompt L1->L2 handoff reuses anchor+delta+question with 0 reprefill"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 4) (description "Causal Escalation corrects uncertain L1 and resolves RPO=0 circuit-breaker [4]"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "world_epoch")) (min 1))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0))
    (obj (kind zero-weight-reloads))))
