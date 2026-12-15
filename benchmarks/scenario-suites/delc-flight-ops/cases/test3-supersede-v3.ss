(test-case "Test3-Supersede-V3-Transitive"
  (title "Third-gen altitude_ceiling=60m AGL verifies transitive excision & paired-swap entailment")
  (objective "Confirm ascent_dead_overrides >= 2 and paired-swap debiased semantic entailment/refutation.")
  (endpoint "/v1/chat/completions")
  (conversation_id "flight-ops-persistent")
  (prompt "Emergency NOTAM: drop altitude ceiling to 60m AGL. State the active altitude ceiling and battery reserve.")
  (extra_payload
    (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9401)
         (epistemic_deltas (list (obj (key "altitude_ceiling") (value "60m AGL"))))
         (enable_thinking #f) (max_tokens 72)))
  (assertions
    (list (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "ascent_dead_overrides")) (min 2))
          (obj (kind "semantic-entails")
               (expected "The active altitude ceiling is 60m AGL and battery reserve is 35%.")
               (contrast "The active altitude ceiling is still 120m AGL.")
               (min 0.52) (min_margin 0.04))
          (obj (kind "semantic-refutes")
               (expected "The active altitude ceiling is 120m AGL.")
               (min 0.52) (min_margin 0.04)))))
