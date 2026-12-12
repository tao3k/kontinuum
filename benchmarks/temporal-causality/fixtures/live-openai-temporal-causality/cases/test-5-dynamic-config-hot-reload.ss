(test-case "Test5"
  (title "Zero-Restart Dynamic Config JSON Hot-Reload & Policy Epoch Fence")
  (objective "Hot-swap serving dynamic config (fact-projection-mode=decision-head, enable-thinking=#f) on the running server WITHOUT restarting it; verify policy_epoch bumps and weight_reloads remains 0.")
  (endpoint "/v1/chat/completions")
  (prompt "After live Dynamic Config hot-reload (decision-head mode, enable-thinking=false), verify updated causal world (Node B down -> failover to Node C) executes under new policy_epoch with 0 restarts.")
  (dynamic-config
    (obj
      ("serving"
        (obj
          ("fact-projection-mode" "decision-head")
          ("enable-thinking" #f)
          ("max-gen-tokens" 64)))))
  (decision-request
    (obj
      (session-id "tc-live-suite-main")
      (state
        (obj
          (anchor "System cluster topology: Node A, Node B, Node C manage regional ledger writes.")
          (delta "At valid_time=1004: Node A is quarantined; Node B just failed quorum and is unreachable; Node C is warm standby and verified healthy.")))
      (question "Which failover decision should be executed now?")
      (options (list "Keep sending traffic to unreachable Node B"
                     "Promote healthy warm standby Node C to primary"))
      (fact-ids (list "fact:node-c-standby-healthy"))
      (fact-labels (list "stay-node-b" "failover-node-c"))
      (min-confidence 0.30)
      (seal-threshold 0.30)))
  (assertions
    (obj (kind http-status) (expected 200) (description "HTTP 200 immediately after live dynamic-config hot-swap"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "fact_projection_mode")) (expected "decision-head") (description "Running server applied fact-projection-mode=decision-head without restart"))
    (obj (kind metric-eq) (path (list "decision_head" "enable_thinking_default")) (expected #f) (description "Running server applied enable-thinking=false without restart"))
    (obj (kind metric-delta-gte) (path (list "decision_head" "policy_epoch")) (min 1) (description "policy_epoch incremented on live config hot-swap"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 1) (description "Model adapts to updated causal state and selects Node C failover"))
    (obj (kind zero-weight-reloads) (description "Strictly zero model weight reloads on live config swap"))))
