(test-case "Test4-Ephemeral-Superposition-Evap"
  (title "Ephemeral 2-bit superposition what-if evaporates with zero post-turn leak")
  (objective "Confirm active_temp_causes_post_turn == 0 and temp_causes_evaporated_total >= 1.")
  (endpoint "/v1/chat/completions")
  (conversation_id "flight-ops-persistent")
  (prompt "Hypothetically what if battery reserve were 15% for this test only? Confirm active reserve stays 35%.")
  (extra_payload
    (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9401)
         (hypothetical_deltas (list (obj (key "battery_reserve") (value "15%"))))
         (enable_thinking #f) (max_tokens 72)))
  (assertions
    (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "active_temp_causes_post_turn")) (expected 0))
          (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "temp_causes_evaporated_total")) (min 1)))))
