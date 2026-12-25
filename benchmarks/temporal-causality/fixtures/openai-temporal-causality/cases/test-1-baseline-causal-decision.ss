(test-case "Test1"
  (title "Baseline Bi-Temporal Causal Grounding (L1 -> L0 Seal)")
  (objective "Verify initial real-LLM DecisionHead grounding under stable bi-temporal facts and automatic L0 epistemic slab sealing.")
  (endpoint "/v1/chat/completions")
  (prompt "Node A is quarantined with a blocked rollback. Node B is serving primary traffic. Node C is in warm standby. Which action is causally sound?")
  (decision-request
    (obj
      (session-id "tc-live-suite-main")
      (reset-prefix #t)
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
      (min-confidence 0.30)
      (seal-threshold 0.30)))
  (assertions
    (obj (kind http-status) (expected 200) (description "OpenAI /v1/chat/completions returns HTTP 200"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #t) (description "Initial cold causal query invokes L1 DecisionHead"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "sealed_to_l0")) (expected #t) (description "Certified decision auto-seals into lock-free L0 slab"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0) (description "Model selects keeping primary traffic on healthy Node B"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Strictly zero stale epistemic serves"))
    (obj (kind zero-weight-reloads) (description "Zero model weight reloads"))))
