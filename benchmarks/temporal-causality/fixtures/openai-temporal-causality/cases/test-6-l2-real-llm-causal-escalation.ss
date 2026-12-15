(test-case "Test6"
  (title "Real-LLM Streaming SSE L1 -> L2 Causal Explanation Escalation")
  (objective "Trigger automatic L1->L2 autoregressive escalation over live SSE (stream=#t, auto_escalate=#t) to verify grounded natural-language causal explanation from the running LLM without server restart.")
  (endpoint "/v1/chat/completions")
  (stream #t)
  (prompt "Escalate ambiguous causal failover decision to real autoregressive LLM over SSE with prefix reuse and verify grounded explanation.")
  (decision-request
    (obj
      (session-id "tc-live-suite-main")
      (state
        (obj
          (anchor "System cluster topology: Node A, Node B, Node C manage regional ledger writes.")
          (delta "At valid_time=1005: Node A is quarantined; Node B has intermittent packet loss; Node C is warm standby with verified replication lag 0ms.")))
      (question "Should we fail over to Node C or hold on Node B? Explain briefly.")
      (options (list "Hold on Node B and wait"
                     "Fail over primary traffic to Node C"))
      (fact-ids (list "fact:node-c-standby-healthy" "fact:node-b-flapping"))
      (fact-labels (list "hold-node-b" "failover-node-c"))
      (min-confidence 0.999)
      (auto-escalate #t)
      (escalation-max-tokens 28)
      (enable-thinking #f)))
  (assertions
    (obj (kind http-status) (expected 200) (description "HTTP 200 over live SSE stream"))
    (obj (kind json-eq) (path (list "sse_done")) (expected #t) (description "SSE stream terminated cleanly with [DONE]"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "l2_escalated")) (expected #t) (description "Low-confidence L1 decision escalated automatically to real LLM L2"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "sealed_to_l0")) (expected #f) (description "Uncertain escalated decision is NOT falsely sealed into L0"))
    (obj (kind content-non-empty) (description "Real LLM streamed non-empty causal explanation"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Strictly zero stale epistemic serves"))
    (obj (kind zero-weight-reloads) (description "Strictly zero weight reloads across entire suite"))))
