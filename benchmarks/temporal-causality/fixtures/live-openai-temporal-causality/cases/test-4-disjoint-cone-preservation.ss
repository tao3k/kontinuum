(test-case "Test4"
  (title "Disjoint Causal Cone Grounding & Zero Collateral Contamination")
  (objective "Verify an unrelated causal domain (fact:storage-pool-healthy) grounds and seals cleanly into L0 even while fact:node-b-primary remains retracted.")
  (endpoint "/v1/chat/completions")
  (prompt "Storage pool S1 passed scrub verification with zero checksum errors; verify independent causal cone seals cleanly while Node B remains retracted.")
  (decision-request
    (obj
      (session-id "tc-live-suite-storage")
      (reset-prefix #t)
      (state
        (obj
          (anchor "Storage subsystem S1 runs weekly ZFS checksum scrubs independently of compute nodes.")
          (delta "At valid_time=1003: Storage pool S1 completed scrub with 0 checksum errors and 42% free capacity.")))
      (question "What action should be taken on storage pool S1?")
      (options (list "Keep storage pool S1 online for normal reads and writes"
                     "Immediately format and erase storage pool S1"))
      (fact-ids (list "fact:storage-pool-healthy"))
      (fact-labels (list "keep-storage-online" "erase-storage"))
      (min-confidence 0.30)
      (seal-threshold 0.30)))
  (assertions
    (obj (kind http-status) (expected 200) (description "HTTP 200 on disjoint causal cone"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "sealed_to_l0")) (expected #t) (description "Disjoint causal cone auto-seals cleanly while unrelated fact is dirty"))
    (obj (kind json-eq) (path (list "kontinuum" "decision_head" "winner_index")) (expected 0) (description "Model keeps healthy storage pool S1 online"))
    (obj (kind metric-eq) (path (list "decision_head" "stale_serves")) (expected 0) (description "Strictly zero stale serves"))))
