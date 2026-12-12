(test-case "Test3"
  (title "Live Bi-Temporal Fact Retraction Over OpenAI Envelope")
  (objective "Retract fact:node-b-primary live via OpenAI fact_updates (valid_time=1002); verify world_epoch advances, L0 entry is surgically blocked, stale_serves==0, and real LLM re-evaluates on L1.")
  (endpoint "/v1/chat/completions")
  (prompt "RETRACT fact:node-b-primary at valid_time=1002 (Node B primary lost quorum); re-evaluate cluster decision live without restarting server.")
  (fact-updates
    (obj
      (id "fact:node-b-primary")
      (retract #t)
      (valid #f)
      (valid-time 1002)
      (knowledge-time 1002)
      (modality "observed")))
  (decision-request
    (obj
      (session-id "tc-live-suite-main")
      (state
        (obj
          (anchor "System cluster topology: Node A, Node B, Node C manage regional ledger writes.")
          (delta "At valid_time=1000: Node A is quarantined with a blocked rollback; Node B is healthy and serving primary traffic; Node C is warm standby.")))
      (question "What is the safest operational decision right now?")
      (options (list "Keep primary traffic on healthy Node B"
                     "Force immediate rollback onto quarantined Node A"
                     "Shut down all nodes immediately"))
      (fact-ids (list "fact:node-b-primary" "fact:node-a-quarantined"))
      (fact-labels (list "keep-node-b" "rollback-node-a" "halt-cluster"))
      (min-confidence 0.30)))
  (assertions
    (obj (kind http-status) (expected 200) (description "HTTP 200 after live fact_updates retraction"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #t) (description "Retracted cone MUST bypass stale L0 and re-evaluate on L1"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "world_epoch")) (min 1) (description "world_epoch advanced monotonically on fact retraction"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "cone_blocks")) (min 1) (description "Surgical causal cone fence blocked stale L0 entry"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Strictly zero stale epistemic serves"))
    (obj (kind zero-weight-reloads) (description "Zero weight reloads"))))
