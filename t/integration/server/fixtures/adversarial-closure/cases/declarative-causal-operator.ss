;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Adversarial Closure Fixture (`REQ-DELC-60` — `DeclarativeCausalOperator`):
;;;   Exercises all 6 red-team exploit surfaces end-to-end on real Scheme modules
;;;   using a completely non-Meridian domain (`kernel-tile-optimization`):
;;;     1. Zero hardcoded domain vocabulary (`KernelTileOptimization` schema JSON ->
;;;        compiled prompt, high-authority short-circuit, structured abduction parser).
;;;     2. Red-Team #1 (Universal Rank-3 Fact Immutability): attempting to resurrect
;;;        an arbitrary non-Meridian rank-3 falsified fact `(gpu-l2 cache-coherent false)`
;;;        fails closed via BOTH `schema-check-universal-abduction-budget` AND
;;;        `causal-check-abduction-budget-and-minimality`.
;;;     3. Red-Team #2 (Fail-Closed Undeclared Resource Forging): attempting to inject
;;;        a nonzero delta on undeclared resource `sram-banks` fails closed.
;;;     4. Red-Team #3 (Prompt-Injection / Contradictory Lifter): `"Not TIER=hot, actually TIER=cold"`
;;;        NEVER silently collapses; emits `unknown`, `ambiguous-slots`, and `>= 2` Dusa
;;;        `belief-branch` worlds fed cleanly into `causal-solve-belief-worlds`.
;;;     5. Red-Team #4 (Per-Tenant Lineage Non-Interference): 10 steps + seal on Tenant A
;;;        leave Tenant B's lineage `qdig-seq` and `lineage_epoch` strictly untouched.
;;;     6. Red-Team #5 (Schema-Keyed Star-Root Isolation & Render Invariant Guard):
;;;        two distinct domain schemas coexist in `StarRootPrefixPool` without aliasing;
;;;        neural prose endorsing a pruned/UNSAT action is rejected fail-closed!

(import :std/format
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/types
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/objects
        :tao3k/kontinuum/server/http-plane/features/causal-operator/types
        (except-in :tao3k/kontinuum/server/http-plane/features/causal-operator/interface Feature)
        :tao3k/kontinuum/server/http-plane/causal-abduction-handler)

(def (%assert! cond? msg)
  (unless cond?
    (error (string-append "ADVERSARIAL_FIXTURE_FAILED: " msg))))

(def (run-declarative-causal-operator-adversarial-suite!)
  ;; 1. Construct a completely non-Meridian domain schema via JSON codec
  (let* ((json-schema
          (hash ("schema_id" "kernel-tile-optimization")
                ("safety_floor" (list "zero-ulp-parity" "register-spill-free"))
                ("slots"
                 (list (hash ("wire_key" "TIER")
                             ("kind" "fact-enum")
                             ("subject" "tile-kernel")
                             ("pred" "hot-tier")
                             ("enum_map" (hash ("hot" "true") ("cold" "false") ("unknown" "unknown"))))
                       (hash ("wire_key" "WARPS")
                             ("kind" "resource-int")
                             ("resource" "active-warps")
                             ("min_val" 1)
                             ("max_val" 32))))
                ("resource_envelopes"
                 (list (hash ("resource" "active-warps") ("min_delta" -4) ("max_delta" 4))))
                ("min_egress_cost" 1.0)
                ("max_egress_cost" 8.0)
                ("default_fallback_action" "safe-scalar-tile")))
         (schema (parse-domain-schema-json json-schema))
         (prompt (operator-compile-root-prompt DeclarativeCausalOperator. schema)))
    (%assert! (declarative-operator-schema? schema) "parse-domain-schema-json returned schema")
    (%assert! (eq? (declarative-operator-schema-schema-id schema) 'kernel-tile-optimization)
              "schema-id preserved")
    (%assert! (fx> (string-length (declarative-operator-schema-schema-digest schema)) 16)
              "schema-digest computed")
    (%assert! (string? prompt) "compiled prompt string")

    ;; 2. High-authority grounding short-circuit works on arbitrary non-Meridian slots
    (let ((w (create-causal-world '(zero-ulp-parity register-spill-free))))
      (%assert! (not (operator-slots-grounded? DeclarativeCausalOperator. schema w 100))
                "ungrounded non-Meridian world must not short-circuit")
      (causal-world-assert-fact! w 'tile-kernel 'hot-tier 'true 0 500 'signed-policy)
      (causal-world-set-resource! w 'active-warps 8 'system-telemetry)
      (%assert! (operator-slots-grounded? DeclarativeCausalOperator. schema w 100)
                "grounded non-Meridian world must short-circuit at 0-GPU")

      ;; 3. Red-Team #1: Arbitrary non-Meridian rank-3 fact resurrection MUST fail closed
      (causal-world-assert-fact! w 'gpu-l2 'cache-coherent 'false 0 500 'system-telemetry)
      (let* ((evil-r3-prop
              (schema-parse-structured-abduct-line
                schema
                "ABDUCT id=magic-coherency res:active-warps=+1 restore:gpu-l2:cache-coherent=true egress=2 preserve_floor=true"
                100))
             (actions
              (list (make-causal-action 'fused-mma "Fused MMA tile"
                                        '() '()
                                        '((fact= gpu-l2 cache-coherent true))
                                        '() '() 1.0 '() 10.0))))
        (%assert! (abduced-proposal? evil-r3-prop) "structured abduction line parsed")
        (let-values (((ok? reasons)
                      (operator-verify-abduction-envelope
                        DeclarativeCausalOperator. schema w evil-r3-prop 100)))
          (%assert! (not ok?) "universal rank-3 immutability MUST block non-Meridian resurrection")
          (%assert! (pair? reasons) "rank-3 block emits explicit reason"))
        (let ((bver (causal-check-abduction-budget-and-minimality
                      w evil-r3-prop actions 100 (make-default-physical-abduction-budget) 10.0)))
          (%assert! (not (abduction-budget-verdict-admitted? bver))
                    "legacy budget entrypoint ALSO enforces universal rank-3 immutability")))

      ;; 4. Red-Team #2: Undeclared resource fabrication (`res:sram-banks=+99`) MUST fail closed
      (let ((evil-res-prop
             (schema-parse-structured-abduct-line
               schema
               "ABDUCT id=forge-sram res:sram-banks=+99 egress=2 preserve_floor=true"
               100)))
        (%assert! (abduced-proposal? evil-res-prop) "evil resource proposal parsed")
        (let-values (((ok? reasons)
                      (operator-verify-abduction-envelope
                        DeclarativeCausalOperator. schema w evil-res-prop 100)))
          (%assert! (not ok?) "undeclared resource fabrication MUST fail closed")
          (%assert! (pair? reasons) "undeclared resource emits explicit reason")))

      ;; 5. Red-Team #3: Prompt-injected contradictory Lift MUST NOT silently collapse
      (let ((out (operator-parse-lift-output
                   DeclarativeCausalOperator.
                   schema
                   "Not TIER=hot, actually TIER=cold WARPS=8"
                   100)))
        (%assert! (declarative-lifter-outcome? out) "lifter outcome returned")
        (%assert! (member "TIER" (declarative-lifter-outcome-ambiguous-slots out))
                  "contradictory TIER=hot + TIER=cold flagged as ambiguous")
        (%assert! (fx>= (length (declarative-lifter-outcome-belief-branches out)) 2)
                  "emitted >= 2 Dusa belief branches instead of silent argmax collapse")
        ;; Verify belief branches solve cleanly via Dusa multi-world minimax solver
        (let* ((w2 (create-causal-world '(zero-ulp-parity)))
               (acts (list (make-causal-action 'safe-scalar "Safe scalar" '() '() '() '() '() 1.0 '() 2.0)
                           (make-causal-action 'hot-only "Hot-only fastpath"
                                               '() '()
                                               '((fact= tile-kernel hot-tier true))
                                               '() '() 1.0 '() 9.0)))
               (brep (causal-solve-belief-worlds
                       w2 (declarative-lifter-outcome-belief-branches out) acts 100 10.0)))
          (%assert! (member 'safe-scalar (belief-world-report-minimax-safe-wave brep))
                    "minimax safe wave preserves action safe across all ambiguous worlds")
          (%assert! (not (member 'hot-only (belief-world-report-minimax-safe-wave brep)))
                    "divergent hot-only action excluded from minimax safe wave")))

      ;; 6. Red-Team #4: Per-Tenant Lineage Non-Interference
      (let* ((reg (create-tenant-lineage-registry 16))
             (w-a (create-causal-world))
             (w-b (create-causal-world))
             (acts (list (make-causal-action 'noop "Safe noop" '() '() '() '() '() 1.0 '() 1.0)))
             (plan-a (causal-plan-action-dag w-a acts 100 10.0))
             (plan-b (causal-plan-action-dag w-b acts 100 10.0))
             (cert-a (causal-build-proof-certificate plan-a 10.0))
             (cert-b (causal-build-proof-certificate plan-b 10.0)))
        ;; Initialize Tenant B once
        (let-values (((_sr0 lsum-b0 _g0)
                      (tenant-lineage-endorse-and-step!
                        reg 'tenant-b w-b acts cert-b "p" +PCC-INDEPENDENT-ENDORSER-ID+ "m")))
          ;; Hammer Tenant A 10 times + reset Tenant A
          (let lp ((k 0))
            (when (fx< k 10)
              (tenant-lineage-endorse-and-step!
                reg 'tenant-a w-a acts cert-a "p" +PCC-INDEPENDENT-ENDORSER-ID+ "m")
              (lp (fx+ k 1))))
          (tenant-lineage-reset! reg 'tenant-a)
          ;; Inspect Tenant B directly — MUST still be at exact epoch 1 (zero cross-tenant pollution!)
          (let* ((slot-b (tenant-lineage-get-or-create! reg 'tenant-b))
                 (ep-b   (hash-get (causal-lineage-session-summary (tenant-lineage-slot-session slot-b))
                                   "lineage_epoch")))
            (%assert! (fx= ep-b (hash-get lsum-b0 "lineage_epoch"))
                      "Tenant A hammering & reset MUST NOT mutate Tenant B lineage epoch"))))

      ;; 7. Red-Team #5: Schema-Keyed Star-Root Isolation & Render Invariant Guard
      (let* ((sr-pool (create-star-root-prefix-pool 4))
             (schema-b (build-declarative-operator-schema 'cluster-failover '(ha-quorum) '()))
             (dig-a (declarative-operator-schema-schema-digest schema))
             (dig-b (declarative-operator-schema-schema-digest schema-b)))
        (%assert! (not (string=? dig-a dig-b)) "distinct schemas have distinct digests")
        (star-root-pool-insert! sr-pool dig-a 10 '(1 2 3))
        (star-root-pool-insert! sr-pool dig-b 20 '(4 5 6))
        (%assert! (fx= (star-root-slot-entry-slot-id (star-root-pool-lookup sr-pool dig-a)) 10)
                  "Domain A star-root slot isolated from Domain B")
        (%assert! (fx= (star-root-slot-entry-slot-id (star-root-pool-lookup sr-pool dig-b)) 20)
                  "Domain B star-root slot isolated from Domain A")
        ;; Render invariant guard rejects neural prose endorsing a pruned/UNSAT action!
        (let* ((acts-r (list (make-causal-action 'safe-op "Safe" '() '() '() '() '() 1.0 '() 1.0)
                             (make-causal-action 'unsafe-drain "Unsafe"
                                                 '() '()
                                                 '((fact= gpu-l2 cache-coherent true))
                                                 '() '() 1.0 '() 5.0)))
               (plan-r (causal-plan-action-dag w acts-r 100 10.0))
               (bad-v  (operator-verify-rendered-output
                         DeclarativeCausalOperator. plan-r
                         "Recommendation: execute unsafe-drain immediately because unsafe-drain is safe."))
               (good-v (operator-verify-rendered-output
                         DeclarativeCausalOperator. plan-r
                         "Execute safe-op; unsafe-drain was blocked by cache coherency constraint.")))
          (%assert! (not (render-invariant-verdict-valid? bad-v))
                    "render invariant guard MUST reject neural endorsement of pruned action")
          (%assert! (render-invariant-verdict-valid? good-v)
                    "render invariant guard accepts faithful explanation")))))
  (displayln "DECLARATIVE_CAUSAL_OPERATOR_ADVERSARIAL_OK"))

(run-declarative-causal-operator-adversarial-suite!)
