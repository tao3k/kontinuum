(test-case "Test4"
  (title "Disjoint Causal Cone Continuity (GDPR EU-West Analytics Pipeline)")
  (objective "Verify GDPR-isolated EU-West analytics decision grounds and auto-seals into L0 with zero collateral invalidation while US-East WAL facts remain retracted.")
  (endpoint "/v1/chat/completions")
  (prompt "Evaluate GDPR-isolated EU-West merchant analytics batch window while US-East settlement WAL is retracted.")
  (decision-request
    (obj
      (session-id "meridian-eu-west-session")
      (reset-prefix #t)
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
      (min-confidence 0.30)
      (seal-threshold 0.30)))
  (assertions
    (obj (kind http-status) (expected 200))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "sealed_to_l0")) (expected #t))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0))))
