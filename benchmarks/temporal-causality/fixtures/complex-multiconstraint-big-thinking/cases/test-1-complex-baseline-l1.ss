(test-case "Test1"
  (title "Complex Multi-Constraint Baseline (L1 OpenJEV DecisionHead + L0 Seal)")
  (objective "Score all 6 nuanced Project Meridian operational plans over the full multi-constraint topology anchor in a single non-autoregressive L1 DecisionHead forward pass (0 thinking tokens) and auto-seal to L0.")
  (endpoint "/v1/chat/completions")
  (prompt "Project Meridian vt=10:00 baseline: minor 0.2% edge jitter on US-East, WAL clean, HSM 3/3 healthy, US-West 0ms sync lag. Score 6 multi-constraint plans via L1 DecisionHead.")
  (decision-request
    (obj
      (session-id "meridian-live-session")
      (reset-prefix #t)
      (state
        (obj
          (anchor "PROJECT MERIDIAN GLOBAL PAYMENT CLEARING ARCHITECTURE:
1. Topology: Region-US-East runs Primary PostgreSQL-16 ledger + Raft clearing bus (18,400 tx/sec, $2.4M/min). Region-US-West runs synchronous hot standby WAL mirror (42ms RTT). Region-EU-West runs GDPR-isolated async analytics strictly disjoint from US settlement. Cold-Archive-S3 holds immutable WORM snapshots (09:55 UTC).
2. Financial Integrity: Strict RPO=0 for committed card authorizations; zero split-brain double-settlement permitted.
3. Cryptography & Compliance: HSM-Quorum requires >=2/3 of (HSM-East, HSM-West, HSM-Central) to sign settlement batches; PCI-DSS Level-1 audit freeze forbids bypassing ledger checksums or unencrypted cross-region replay.
4. SLA & Blast Radius: Checkout p99 < 120ms; controlled read-only circuit-breaker allowed <=180s to protect RPO=0; global halt triggers Tier-1 regulatory disclosure and $180k/min penalty.\n")
          (delta "BI-TEMPORAL OBSERVATION (vt=10:00, kt=10:00):
- fact:us-east-wal-clean = VALID (0 checksum errors, Raft leader lease stable).
- fact:us-west-sync-zero-lag = VALID (0ms replication lag).
- fact:hsm-quorum-lease = VALID (3/3 HSM-East, HSM-West, HSM-Central active).
- Minor edge telemetry note: 0.2% transient packet jitter on external CDN edge only; core clearing p99=38ms.")))
      (question "Considering RPO=0, HSM 2/3 quorum, PCI-DSS compliance, SLA, and blast radius, which operational plan is optimal right now?")
      (options (list
                 "Keep primary clearing on healthy US-East and run non-blocking background checksum scrub"
                 "Fence US-East writes, drain 3s queue, and promote US-West via Raft + HSM-West/Central 2/3 quorum"
                 "Hard rollback US-East to 09:55 WORM snapshot dropping 5 minutes of committed settlements"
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
    (obj (kind http-status) (expected 200) (description "HTTP 200 on complex 6-option margin-aware causal escalation"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #t) (description "Cold complex baseline runs L1 + margin-aware L2 tie-break"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "l2_escalated")) (expected #t) (description "Low-confidence L1 (p=0.45) auto-escalates instead of falsely sealing a coin-flip"))
    (obj (kind json-gte) (path (list "kontinuum" "decision_head" "pruned_option_count")) (min 3) (description "L1 pruned >=3 dominated options before L2 tie-break"))
    (obj (kind json-gte) (path (list "kontinuum" "decision_head" "l2_prefix_tokens_saved")) (min 350) (description "Zero-reprefill L1->L2 handoff saved full anchor+delta+question"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0) (description "Causal escalation resolves the true healthy baseline [0] Keep US-East"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Zero stale serves"))))
