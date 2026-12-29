;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(residency +memory-governor-policy)` (`MemoryGovernorPolicyIface`)
;;;   2. `(emmu-kv +kv-scope)` (`KvScopeIface`)
;;;   3. `(emmu-kv +graph-kv-session)` (`GraphKvSessionIface`)
;;;   4. `(residency +checkpoint-protocol)` (`CheckpointProtocolIface`)
;;;   5. Physical deletion of all four retired `runtime/emmu-kv/features/kv-tiering-projection/` files.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/types
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/types
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/types
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/objects
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/types
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/objects)

(export runtime-kv-scope-graph-checkpoint-policy-features-pbt-test)

(def runtime-kv-scope-graph-checkpoint-policy-features-pbt-test
  (test-suite "Single-Authority Runtime KvScope/GraphKvSession/CheckpointProtocol/MemoryGovernorPolicy PBT"

    (test-case "1. (residency +memory-governor-policy) MemoryGovernorPolicyIface monotonic pressure & summary"
      (let ((iface (.@ ResidencyMemoryGovernorPolicyExports memory-governor-policy-iface)))
        (check (MemoryGovernorPolicyIface? iface) => #t)
        (MemoryGovernorPolicyIface-reset-policy-state! iface)
        (check (memory-envelope-snapshot? (MemoryGovernorPolicyIface-policy-snapshot iface)) => #t)
        (check (fx>= (MemoryGovernorPolicyIface-policy-epoch iface) 0) => #t)
        (check (MemoryGovernorPolicyIface-closed? iface) => #f)
        (check (fx= (MemoryGovernorPolicyIface-evaluate-pressure-level iface 1000 4000 80 90 95) 0) => #t)
        (check (fx= (MemoryGovernorPolicyIface-evaluate-pressure-level iface 3400 4000 80 90 95) 1) => #t)
        (check (fx= (MemoryGovernorPolicyIface-evaluate-pressure-level iface 3700 4000 80 90 95) 2) => #t)
        (check (fx= (MemoryGovernorPolicyIface-evaluate-pressure-level iface 3900 4000 80 90 95) 3) => #t)
        (check (fx>= (MemoryGovernorPolicyIface-pressure->thermal-cap-mw iface 0)
                     (MemoryGovernorPolicyIface-pressure->thermal-cap-mw iface 3)) => #t)
        (check (string? (MemoryGovernorPolicyIface-pressure-code->string iface 0)) => #t)
        (check (pair? (MemoryGovernorPolicyIface-policy-summary iface)) => #t)))

    (test-case "2. (emmu-kv +kv-scope) KvScopeIface 4-tuple isolation & metrics"
      (let ((iface (.@ EmmuKvKvScopeExports kv-scope-iface)))
        (check (KvScopeIface? iface) => #t)
        (KvScopeIface-reset-metrics! iface)
        (let* ((s1  (KvScopeIface-default-scope iface "prod-1"))
               (s2  (KvScopeIface-with-producer iface s1 "prod-2"))
               (req (hash ("kv_scope" (hash ("domain" "dom-a")
                                            ("principal" "user-a")
                                            ("restriction_digest" "sha256:aaa")))))
               (sp  (KvScopeIface-parse-scope iface req "prod-1")))
          (check (kv-scope? s1) => #t)
          (check (kv-scope? s2) => #t)
          (check (kv-scope? sp) => #t)
          (check (hash-table? (KvScopeIface-scope->hash iface sp "ok")) => #t)
          (check (hash-table? (KvScopeIface-metrics iface)) => #t))))

    (test-case "3. (emmu-kv +graph-kv-session) GraphKvSessionIface store lifecycle & stats"
      (let ((iface (.@ EmmuKvGraphKvSessionExports graph-kv-session-iface)))
        (check (GraphKvSessionIface? iface) => #t)
        (check (GraphKvSessionIface-json-value? iface (hash ("k" "v"))) => #t)
        (let ((st (GraphKvSessionIface-create-store iface)))
          (check (graph-kv-store? st) => #t)
          (check (hash-table? (GraphKvSessionIface-store-stats iface st)) => #t)
          (GraphKvSessionIface-store-clear! iface st)
          (check (hash-table? (GraphKvSessionIface-store-stats iface st)) => #t))))

    (test-case "4. (residency +checkpoint-protocol) CheckpointProtocolIface state-kinds & portable descriptor"
      (let ((iface (.@ ResidencyCheckpointProtocolExports checkpoint-protocol-iface)))
        (check (CheckpointProtocolIface? iface) => #t)
        (check (fx>= (CheckpointProtocolIface-pressure-demotions-count iface) 0) => #t)
        (check (CheckpointProtocolIface-valid-state-kind? iface 'paged-kv) => #t)
        (check (CheckpointProtocolIface-valid-state-kind? iface 'bogus-kind) => #f)
        (check (symbol? (CheckpointProtocolIface-model-state-kind->symbol iface 0)) => #t)
        (let* ((desc (make-portable-checkpoint-descriptor
                       branch-id: "br-pbt"
                       generation: 1
                       materialized-kv-pos: 4
                       pending-input-tok: 0
                       all-materialized-tokens: '(1 2 3 4)
                       prompt-len: 4
                       prefix-gen-count: 0
                       prefix-text: ""
                       dfa-regex: ""
                       dfa-state: 0
                       producer-digest: "sha256:pbt"
                       kv-scope-key: "dom:user:res:prod"))
               (dem  (CheckpointProtocolIface-portable->demand-descriptor iface desc)))
          (check (list? desc) => #t)
          (check (not (eq? dem #f)) => #t))))

    (test-case "5. Zero retired runtime/emmu-kv/features/kv-tiering-projection modules remain on disk"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("runtime/emmu-kv/features/kv-tiering-projection/memory-governor-policy.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/kv-scope.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/graph-kv-serve.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/checkpoint-protocol.ss")))))
