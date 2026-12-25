(test-case "Test2"
  (title "Steady-State Orchestrator Poll (Lock-Free L0 Epistemic Collapse)")
  (objective "Verify repeated polling of a high-confidence certified causal decision (GDPR EU-West pipeline, p=0.89) collapses in <5ms via lock-free L0 slab with 0 GPU and 0 thinking tokens.")
  (endpoint "/v1/chat/completions")
  (prompt "Orchestrator 500ms health poll on unchanged certified EU-West causal world (expects lock-free L0 hit).")
  (decision-request
    (obj
      (session-id "meridian-eu-west-session")
      (state
        (obj
          (anchor "PROJECT MERIDIAN EU-WEST GDPR ANALYTICS SUBSYSTEM:
EU-West operates strictly isolated read-only merchant settlement reporting with dedicated EU KMS keys and zero write path into US-East PostgreSQL.\n")
          (delta "BI-TEMPORAL OBSERVATION (vt=10:12, kt=10:12):
- fact:eu-west-gdpr-pipeline-healthy = VALID (replication lag 110ms within 5s SLA, 0 checksum errors, EU KMS healthy).")))
      (question "Should EU-West continue normal merchant analytics reporting during the US-East incident?")
      (options (list
                 "Keep EU-West GDPR analytics pipeline running normally with isolation intact"
                 "Force emergency shutdown of EU-West analytics and revoke EU KMS keys"))
      (fact-ids (list "fact:eu-west-gdpr-pipeline-healthy"))
      (fact-labels (list "keep-eu-analytics" "halt-eu-analytics"))
      (min-confidence 0.70)))
  (assertions
    (obj (kind http-status) (expected 200))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "tier")) (expected "l0-epistemic-decision-hit"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #f))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0))
    (obj (kind metric-delta-gte) (path (list "decision_head" "l0_decision_hits")) (min 1))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0))))
