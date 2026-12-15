(test-case "Test6"
  (title "Real-Time Dynamic Config Scheduling Switch (Zero-Restart Policy Upgrade)")
  (objective "Hot-switch running OpenJEV server to fact-projection-mode=decision-head and enable-thinking=#f (suppressing Big-Thinking overhead) with zero restarts and zero weight reloads.")
  (endpoint "/v1/chat/completions")
  (prompt "Switch live server scheduling policy to decision-head + enable-thinking=#f and verify policy_epoch bump without restart.")
  (dynamic-config
    (obj
      ("serving"
        (obj
          ("fact-projection-mode" "decision-head")
          ("enable-thinking" #f)
          ("max-gen-tokens" 96)))))
  (decision-request
    (obj
      (session-id "meridian-eu-west-session")
      (state
        (obj
          (anchor "PROJECT MERIDIAN EU-WEST GDPR ANALYTICS SUBSYSTEM:
EU-West operates strictly isolated read-only merchant settlement reporting with dedicated EU KMS keys and zero write path into US-East PostgreSQL.\n")
          (delta "BI-TEMPORAL OBSERVATION (vt=10:14, kt=10:14):
- fact:eu-west-gdpr-pipeline-healthy = VALID (replication lag 105ms within 5s SLA, 0 checksum errors).")))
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
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "fact_projection_mode")) (expected "decision-head"))
    (obj (kind metric-eq) (path (list "decision_head" "enable_thinking_default")) (expected #f))
    (obj (kind metric-delta-gte) (path (list "decision_head" "policy_epoch")) (min 1))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0))
    (obj (kind zero-weight-reloads))))
