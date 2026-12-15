(test-case "Test2"
  (title "Unchanged World-Epoch Lock-Free L0 Epistemic Collapse Hit")
  (objective "Verify repeated causal query under unchanged world_epoch and policy_epoch collapses via lock-free Tier-0 L0 slab with zero GPU invocation.")
  (endpoint "/v1/chat/completions")
  (prompt "Repeat baseline causal decision query under unchanged world_epoch (expects lock-free L0 hit).")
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
    (obj (kind http-status) (expected 200) (description "HTTP 200 on L0 collapse"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "tier")) (expected "l0-epistemic-decision-hit") (description "Served from Tier-0 L0 epistemic slab"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "gpu_invoked")) (expected #f) (description "Zero GPU invocation on L0 hit"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0) (description "Identical winner preserved across L1 -> L0 collapse"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "l0_decision_hits")) (min 1) (description "L0 hit counter incremented"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Strictly zero stale serves"))))
