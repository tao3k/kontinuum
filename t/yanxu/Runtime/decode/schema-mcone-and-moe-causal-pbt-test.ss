;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Red-Team Unit Tests for Native POO + CLOS-MOP + Reactive `slot-observation`:
;;;   1. Open CLOS-MOP `SchemaFieldType.` hierarchy + downstream domain extension (`DateIsoFieldType.`)
;;;   2. Zero-Prompt JSON Schema compilation + `x-depends-on` DAG + cycle rejection + `:std/encoding/json`
;;;   3. Reactive POO Prototype Schema compilation via `trace-slot-dependencies` (`call-with-slot-read-observer`)
;;;      + `derive-prototype-with-lens` (`slot-lens`) + `causal-cone-affected?` `O(blast_radius)` CEGAR!
;;;   4. Fail-Closed CLOS-MOP `contract-and` Constitutional Guard + `epistemic-lifecycle` + `policy-append`
;;;      + 2-arg `engine-specialize` rejecting prompt-injected red-team mutants!
;;;   5. Per-Row MoE Causal-Cone Zero-Drop Certification (`Lean Theorem 40` + `[RED-NEG 41]`)

(import :std/test
        :std/encoding/json
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .ref object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-mcone-session)

(export schema-mcone-and-moe-causal-pbt-test)

;; Custom downstream domain field-type extension via pure POO + CLOS-MOP (zero compiler edits!)
(.def (DateIsoFieldType. self [JsonStringFieldType.])
  implementation-name: 'iso8601-date-field-type
  type-tag:            "date-iso")

(without-observation
  (lambda ()
    (.defmethod (schema-field-extract (ft (prototype DateIsoFieldType.)) raw-text)
      (let ((s (call-next-method)))
        (if (fx>= (string-length s) 10) (substring s 0 10) s)))))

;; Native Reactive POO Schema Prototype: `verdict` reads `(.@ self arch)` and `(.@ self perf)`
;; — `trace-slot-dependencies` (`call-with-slot-read-observer`) discovers `deps = '(arch perf)` automatically!
(.def (AnalysisReactiveSchema. self [ReactiveConfigLensMixin.])
  arch:    "Apple Silicon UMA"
  perf:    "BPAT and wave latency"
  unrelated: "Orthogonal telemetry"
  verdict: (string-append (.@ self arch) " / " (.@ self perf)))

;; Red-Team Mutant subclass attempting Stage-1 English meta-prompt injection (MUST fail closed in MOP!)
(.def (PromptInjectedMutantCompiler. self [JsonSchemaMconeCompiler.])
  feature-name:     'red-team-prompt-injected-mutant
  prompt-injected?: #t
  plan-llm-tokens:  42)

(def schema-mcone-and-moe-causal-pbt-test
  (test-suite "POO + CLOS-MOP + Reactive slot-observation Schema M-Cone & Causal-Cone MoE Safety"

    (test-case "1. Zero-Prompt W=8 JSON Schema compiles via open CLOS-MOP with 0 LLM tokens & valid AST"
      (let* ((schema (write-json 'string
                       (walist
                         (list (cons "type" "object")
                               (cons "properties"
                                     (walist
                                       (list (cons "memory-layout" (walist (list (cons "type" "string"))))
                                             (cons "kv_cache"      (walist (list (cons "type" "string"))))
                                             (cons "quantization"  (walist (list (cons "type" "string"))))
                                             (cons "attention"     (walist (list (cons "type" "string"))))
                                             (cons "routing"       (walist (list (cons "type" "string"))))
                                             (cons "scheduling"    (walist (list (cons "type" "string"))))
                                             (cons "compilation"   (walist (list (cons "type" "string"))))
                                             (cons "verification"  (walist (list (cons "type" "string")))))))))))
             (lres   (engine-execute JsonSchemaMconeCompiler. schema))
             (dag    (lifecycle-result-value lres)))
        (check (lifecycle-result-admitted? lres) => #t)
        (check (object? dag) => #t)
        (check (.@ dag valid?) => #t)
        (check (.@ dag prompt-injected?) => #f)
        (check (.@ dag plan-llm-tokens) => 0)
        (check (.@ dag plan-llm-ms) => 0.0)
        (check (length (.@ dag fields)) => 8)
        (check (.@ dag wave-count) => 1)
        (check (.@ dag max-wave-width) => 8)
        (let-values (((hs _g _d _node) (parse-thought-graph->holes (.@ dag thought-ast-src))))
          (check (length hs) => 8))))

    (test-case "2. Reactive `slot-observation` automatically discovers POO Schema causal DAG + lens CEGAR isolation!"
      (let* ((dag    (cone-compile-spec
                       PooReactiveSchemaCompiler.
                       (cons AnalysisReactiveSchema. '(arch perf unrelated verdict))))
             (flds   (.@ dag fields))
             (mholes (.@ dag meta-holes))
             (acts   (thought-holes->causal-actions mholes))
             (cworld ((.@ MconeSubgoalEngine. make-world) '(zero-ulp)))
             (_f     (causal-world-assert-fact! cworld 'prompt 'sealed 'true 0 100 'system-telemetry 'p))
             (_r     (causal-world-set-resource! cworld 'gpu-lanes 8))
             (cplan  (causal-plan-action-dag cworld acts 1 8.0))
             (waves  (causal-dag-plan-waves cplan)))
        (check (.@ dag valid?) => #t)
        ;; `arch`, `perf`, `unrelated` have 0 slot-observed deps -> Wave 0 (3 parallel cones);
        ;; `verdict` observed `(arch perf)` via `call-with-slot-read-observer` -> Wave 1!
        (check (.@ dag wave-count) => 2)
        (check (.@ dag max-wave-width) => 3)
        (check (length waves) => 1)
        (check (length (car waves)) => 3)
        ;; Verify idempotent reactive `trace-slot-dependencies` (even after prior memoization!)
        (let* ((fresh-inst (.o (:: self [AnalysisReactiveSchema.])))
               (dag2       (cone-compile-spec
                             PooReactiveSchemaCompiler.
                             (cons AnalysisReactiveSchema. '(arch perf unrelated verdict)))))
          (check (.@ dag2 wave-count) => 2)
          (let-values (((v0 deps) (trace-slot-dependencies (lambda () (.@ fresh-inst verdict)))))
            (check v0 => "Apple Silicon UMA / BPAT and wave latency")
            (check (causal-cone-affected? deps '(unrelated)) => #f)
            (check (causal-cone-affected? deps '(arch)) => #t)
            (let ((repaired (derive-prototype-with-lens AnalysisReactiveSchema. 'arch "M2 Pro Unified Memory")))
              (check (.@ repaired verdict) => "M2 Pro Unified Memory / BPAT and wave latency")
              (check (.@ AnalysisReactiveSchema. verdict) => "Apple Silicon UMA / BPAT and wave latency"))))))

    (test-case "3. Open CLOS-MOP `SchemaFieldType.` extension (`DateIsoFieldType.`) + cycle rejection"
      (let* ((%ext-reg (.o (:: self [SchemaFieldTypeRegistry.]) date-iso: DateIsoFieldType.))
             (ext-cmp  (.o (:: self [JsonSchemaMconeCompiler.]) field-type-registry: %ext-reg))
             (schema  (write-json 'string
                        (walist
                          (list (cons "type" "object")
                                (cons "properties"
                                      (walist
                                        (list (cons "summary"  (walist (list (cons "type" "string"))))
                                              (cons "score"    (walist (list (cons "type" "integer"))))
                                              (cons "exact"    (walist (list (cons "type" "boolean"))))
                                              (cons "released" (walist (list (cons "type" "date-iso")))))))))))
             (dag     (cone-compile-spec ext-cmp schema))
             (flds    (.@ dag fields))
             (h0      (.@ (list-ref flds 0) hole-id))
             (h1      (.@ (list-ref flds 1) hole-id))
             (h2      (.@ (list-ref flds 2) hole-id))
             (h3      (.@ (list-ref flds 3) hole-id)))
        (let-values (((jstr pairs ok? next-st)
                      (cone-assemble-output
                        ext-cmp dag
                        (list (list h0 "Zero-copy SoA \\\"Q4\\\" layout\", trailing noise" '())
                              (list h1 "42, extra" '())
                              (list h2 "true}" '())
                              (list h3 "2026-12-14T01:38:00Z\", extra" '())))))
          (check ok? => #t)
          (check (cdr (assoc "summary" pairs)) => "Zero-copy SoA \"Q4\" layout")
          (check (cdr (assoc "score" pairs)) => 42)
          (check (cdr (assoc "exact" pairs)) => #t)
          (check (cdr (assoc "released" pairs)) => "2026-12-14")
          (check (.ref next-st h3) => "2026-12-14")
          (check (WAList? (read-json (open-input-string jstr))) => #t))
        ;; Cycle detection MUST fail closed!
        (let* ((cyc-schema (write-json 'string
                             (walist
                               (list (cons "type" "object")
                                     (cons "properties"
                                           (walist
                                             (list (cons "a" (walist (list (cons "type" "string") (cons "x-depends-on" '("b")))))
                                                   (cons "b" (walist (list (cons "type" "string") (cons "x-depends-on" '("a"))))))))))))
               (cyc-dag    (cone-compile-spec JsonSchemaMconeCompiler. cyc-schema)))
          (check (.@ cyc-dag valid?) => #f)
          (check (.@ cyc-dag error-reason) => 'cyclic-schema-dependency))))

    (test-case "4. Red-Team MOP Guard (`contract-and` + `epistemic-lifecycle`): prompt-injected mutant REJECTED!"
      (check (engine-contract-admissible? JsonSchemaMconeCompiler. '()) => #t)
      (check (engine-contract-admissible? PromptInjectedMutantCompiler. '()) => #f)
      (let ((res (engine-execute PromptInjectedMutantCompiler. "{\"type\":\"object\",\"properties\":{}}")))
        (check (lifecycle-result-admitted? res) => #f)
        (check (lifecycle-result-reason res) => 'guard-rejected))
      ;; `policy-append` accumulates capabilities base -> leaf across prototypes!
      (let ((caps (engine-capabilities EpistemicChatPooReactiveMconeSession.)))
        (check (and (memq 'zero-prompt-algebraic-schema-mcone caps)
                    (memq 'poo-slot-observation-auto-dag caps)
                    (memq 'epistemic-chat-reactive-slot-observed-mcone caps) #t) => #t))
      ;; 2-arg CLOS multi-dispatch `(StructuralConeCompiler., ServingRegimeBase.)`
      (let ((spec (engine-specialize JsonSchemaMconeCompiler. RecurrentBarrierServingRegime.)))
        (check (cdr (assq 'strategy spec)) => 'banked-gdn-8lane-mcone-with-causal-pcc))
      ;; Natural stream fork compiler (zero prompt rewrite!)
      (let ((nd (cone-compile-spec NaturalStreamForkCompiler. "Intro\n## Memory\nbody\n## Compute\nbody\n")))
        (check (.@ nd valid?) => #t)
        (check (length (.@ nd fields)) => 2)))

    (test-case "5. Per-row MoE Causal-Cone Zero-Drop Certification (Lean Theorem 40 + [RED-NEG 41])"
      (let* ((parents (s32vector -1 0 1 0))
             (drops1  (u32vector 0 0 200 0))
             (mask1   (moe-causal-cone-zero-drop-mask parents drops1 4))
             (drops2  (u32vector 0 1 0 0))
             (mask2   (moe-causal-cone-zero-drop-mask parents drops2 4)))
        (check (vector->list mask1) => '(#t #t #f #t))
        (check (vector->list mask2) => '(#t #f #f #t))))

    (test-case "6. Multiple-prototype POO composition onto `Temporal Causality` & `EpistemicChatMconeSession.`"
      (check (.@ MconeSubgoalEngine. zero-ulp-exact?) => #t)
      (check (procedure? (.@ MconeSubgoalEngine. make-world)) => #t)
      (check (procedure? (.@ MconeSubgoalEngine. verify-cert)) => #t)
      (check (procedure? (.@ MconeSubgoalEngine. cone-invalidates?)) => #t)
      (check (.@ EpistemicChatMconeSession. prompt-injected?) => #f)
      (check (procedure? (.@ EpistemicChatMconeSession. execute-schema-mcone-turn!)) => #t))))
