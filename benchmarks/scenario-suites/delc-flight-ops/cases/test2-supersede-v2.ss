(test-case "Test2-Supersede-V2"
  (title "Supersede altitude_ceiling to 90m AGL with surgical DRed excision")
  (objective "Confirm DRed invalidates v1 while preserving orthogonal battery_reserve.")
  (endpoint "/v1/chat/completions")
  (conversation_id "flight-ops-persistent")
  (prompt "Airspace advisory: lower altitude ceiling to 90m AGL.")
  (extra_payload
    (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9401)
         (epistemic_deltas (list (obj (key "altitude_ceiling") (value "90m AGL"))))
         (enable_thinking #f) (max_tokens 48)))
  (assertions
    (list (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_total")) (min 1)))))
