;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XL Adversarial Verification Suite (`REQ-PATC-1..7`):
;;;   1. 60-bit Interned Slot-Shape Slab, row polymorphism (`...`), 1-cycle `fxand` Bloom pre-filter
;;;   2. Split-Merkle 4-State Footprint Decay (`SEALED_LIVE`, `SUSPECT_DRIFT`, `STALE_REPLAYABLE`,
;;;      `DELTA_WITNESS`) & Dual-Decay Epistemic Physics (`StateEvidenceProto.` vs `ProtocolPrototype.`)
;;;   3. Dual-Surface Homoiconic JSON `dsl/proto-causal-rule-v1` bijection, hot combinator mounting,
;;;      and automatic defeater-driven rule dormancy
;;;   4. Adversarial 4-Gate Meta-Compiler attacks (`sensor/*` spoofing, cyclic negation,
;;;      missing/unbounded Lyapunov witness, historical Lineage false pruning)
;;;   5. Probationary Rule Quarantine, anti-self-endorsement, independent `rank-3` graduation,
;;;      and 0-byte GC on refutation / idle expiry
;;;   6. Implicit User Terminal Protocol Distillation & Sealed POO/CLOS-MOP Contracts.

(import :std/test
        :std/format
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        "../../../reasoning/evidence/proto-slot-slab.ss"
        "../../../reasoning/evidence/proto-ascent-dsl.ss"
        "../../../reasoning/lineage/causal-lineage-projection.ss")

(export proto-ascent-tc-dynamic-dsl-test)

(def proto-ascent-tc-dynamic-dsl-test
  (test-suite "Ceiling XL: Proto-Ascent-TC Dynamic Prototype DSL & Split-Merkle Footprint Engine"

    (test-case "1. 60-bit Interned Slot-Shape Slab, Row Polymorphism & Bloom Pre-Filter (REQ-PATC-1)"
      (let ((slab (create-proto-slot-slab 64)))
        ;; Populate 50 noise entities without `observed.branch_misses_bp`
        (let lp ((i 0))
          (when (fx< i 50)
            (proto-slab-upsert-entity!
              slab (format "noise_%a" i) 'evidence/cli-benchmark-v1 'state-evidence 3 100 9500
              (list (cons 'target_symbol 'other-fn)
                    (cons 'latency_ns (fx+ 200 i))))
            (lp (fx+ i 1))))
        ;; Target entity
        (let ((ev-eid (proto-slab-upsert-entity!
                        slab "ev_bench_fwht_042" 'evidence/cli-benchmark-v1 'state-evidence 3 108 9800
                        (list (cons 'target_symbol 'fwht-d256-cascade)
                              (cons 'latency_ns 153)
                              (cons 'zero_gc 0)))))
          ;; Query before dynamic extension
          (let ((m1 (proto-slab-row-match-entities slab 'evidence/cli-benchmark-v1 '(target_symbol latency_ns) 3)))
            (check (and (member ev-eid m1) #t) => #t))
          ;; Agent dynamically discovers and appends NEW slots at runtime (0 schema migration!)
          (proto-slab-set-slot! slab ev-eid 'reg_spills 0)
          (proto-slab-set-slot! slab ev-eid 'observed.branch_misses_bp 640)
          ;; Old query STILL matches (`row_polymorphism_slot_extension_preserves_match`, 0 false negatives!)
          (let ((m2 (proto-slab-row-match-entities slab 'evidence/cli-benchmark-v1 '(target_symbol latency_ns) 3)))
            (check (and (member ev-eid m2) #t) => #t))
          ;; New query on `observed.branch_misses_bp` rejects all 50 noise entities via 1-cycle Bloom pre-filter!
          (let* ((m3 (proto-slab-row-match-entities slab 'evidence/cli-benchmark-v1 '(target_symbol observed.branch_misses_bp) 3))
                 (tel (proto-slab-telemetry slab)))
            (check m3 => (list ev-eid))
            (check (>= (hash-ref tel "bloom_rejected") 50) => #t)
            (check (proto-slab-get-slot slab ev-eid 'reg_spills) => 0)
            (check (proto-slab-get-slot slab ev-eid 'observed.branch_misses_bp) => 640)))))

    (test-case "2. Split-Merkle 4-State Footprint Decay, Dual-Decay Physics & DELTA_WITNESS (REQ-PATC-2, 3, 7)"
      (let* ((slab (create-proto-slot-slab 64))
             (sess (create-causal-lineage-session 10 20))
             ;; Distill user terminal benchmark command into a `ProtocolPrototype.`
             (proto-eid
              (proto-distill-terminal-command!
                slab "proto:fwht-bench"
                '("gerbil" "test" "benchmarks/fwht-bench.ss")
                400
                '((latency_ns . "/p50_ns") (reg_spills . "/metal_spills"))
                0 108))
             ;; Two `StateEvidenceProto.` entities on different files
             (fwht-eid
              (proto-slab-upsert-entity!
                slab "ev_fwht_108" 'evidence/cli-benchmark-v1 'state-evidence 3 108 9800
                (list (cons 'target_symbol 'fwht-d256)
                      (cons 'latency_ns 153))
                (list (footprint-entry "kernel/tile-pipeline/fwht.ss" 1001 2001 1))))
             (vec-eid
              (proto-slab-upsert-entity!
                slab "ev_vec_108" 'evidence/cli-benchmark-v1 'state-evidence 3 108 9800
                (list (cons 'target_symbol 'vec-dot)
                      (cons 'latency_ns 145))
                (list (footprint-entry "kernel/math/vec.ss" 3001 4001 1)))))
        ;; Step 2a: Orthogonal edit on `ui/panel.ss` -> BOTH stay `SEALED_LIVE`, 0 defeaters!
        (let ((r1 (proto-evaluate-workspace-footprints!
                    slab (list (workspace-file-sensor "ui/panel.ss" 7777 8888 1 109)))))
          (check (hash-ref r1 "sealed_live") => 2)
          (check (hash-ref r1 "defeaters_emitted") => 0)
          (check (proto-slab-entity-footprint-state slab fwht-eid) => +FP-SEALED-LIVE+)
          (check (proto-slab-entity-rank slab fwht-eid) => 3))
        ;; Step 2b: Body drift on `fwht.ss` (H_spine intact, H_dirty changed) + Spine break on `vec.ss`
        (let ((r2 (proto-evaluate-workspace-footprints!
                    slab (list (workspace-file-sensor "kernel/tile-pipeline/fwht.ss" 1001 2002 1 110)
                               (workspace-file-sensor "kernel/math/vec.ss" 9999 4002 1 110)))))
          (check (hash-ref r2 "suspect_drift") => 1)
          (check (hash-ref r2 "stale_replayable") => 1)
          (check (hash-ref r2 "defeaters_emitted") => 2)
          ;; `fwht` -> SUSPECT_DRIFT (rank 0, credence <= 7499)
          (check (proto-slab-entity-footprint-state slab fwht-eid) => +FP-SUSPECT-DRIFT+)
          (check (proto-slab-entity-rank slab fwht-eid) => 0)
          (check (<= (proto-slab-entity-credence-bp slab fwht-eid) 7499) => #t)
          ;; `vec` -> STALE_REPLAYABLE (rank 0, credence 0)
          (check (proto-slab-entity-footprint-state slab vec-eid) => +FP-STALE-REPLAYABLE+)
          (check (proto-slab-entity-rank slab vec-eid) => 0)
          (check (proto-slab-entity-credence-bp slab vec-eid) => 0)
          ;; Dual-Decay Law (`Lean 4 Thm 8`): `ProtocolPrototype.` did NOT decay!
          (check (proto-slab-entity-footprint-state slab proto-eid) => +FP-SEALED-LIVE+)
          (check (proto-slab-entity-credence-bp slab proto-eid) => 9000))
        ;; Step 2c: Zero-LLM CLI Re-Probe on `vec.ss` passes (145ns -> 140ns) -> Re-Sealed!
        (let ((out-vec
               (causal-lineage-reconcile-footprint!
                 sess slab vec-eid proto-eid 'latency_ns 'lower-is-better "kernel/math/vec.ss"
                 (lambda ()
                   (values 0 140 (list (footprint-entry "kernel/math/vec.ss" 9999 4002 1)))))))
          (check (reprobe-outcome-status out-vec) => 're-sealed)
          (check (reprobe-outcome-llm-tokens-used out-vec) => 0)
          (check (proto-slab-entity-footprint-state slab vec-eid) => +FP-SEALED-LIVE+)
          (check (proto-slab-entity-rank slab vec-eid) => 3)
          ;; Protocol Prototype credence rose monotonically: 9000 -> 9150 (`Lean 4 Thm 9`)
          (check (reprobe-outcome-proto-credence-bp out-vec) => 9150))
        ;; Step 2d: Zero-LLM CLI Re-Probe on `fwht.ss` detects regression (153ns -> 310ns) -> DELTA_WITNESS!
        (let* ((out-fwht
                (causal-lineage-reconcile-footprint!
                  sess slab fwht-eid proto-eid 'latency_ns 'lower-is-better "kernel/tile-pipeline/fwht.ss"
                  (lambda ()
                    (values 0 310 (list (footprint-entry "kernel/tile-pipeline/fwht.ss" 1001 2002 1))))))
               (dw (reprobe-outcome-delta-witness out-fwht))
               (lsum (causal-lineage-session-summary sess)))
          (check (reprobe-outcome-status out-fwht) => 'delta-witness)
          (check (reprobe-outcome-llm-tokens-used out-fwht) => 0)
          (check (proto-slab-entity-active? slab fwht-eid) => #f)
          (check (delta-witness-record? dw) => #t)
          (check (delta-witness-record-culprit-path dw) => "kernel/tile-pipeline/fwht.ss")
          (check (delta-witness-record-gradient-bp dw) => -10261)
          (check (reprobe-outcome-proto-credence-bp out-fwht) => 9250)
          (check (hash-ref lsum "dead_reads") => 0)
          (check (hash-ref lsum "ascent_dag_valid") => #t))))

    (test-case "3. Dual-Surface Homoiconic JSON DSL, Hot Mounting & Automatic Dormancy (REQ-PATC-4)"
      (let* ((slab (create-proto-slot-slab 64))
             (reg  (create-proto-rule-registry))
             ;; Evidence with dynamically added `observed.branch_misses_bp = 620`
             (ev-eid
              (proto-slab-upsert-entity!
                slab "ev_perf_001" 'evidence/cli-benchmark-v1 'state-evidence 3 108 9800
                (list (cons 'target_symbol 'hot-dispatch-loop)
                      (cons 'observed.branch_misses_bp 620))))
             ;; Two candidate code-transform actions
             (_a1
              (proto-slab-upsert-entity!
                slab "act-vtable-dispatch" 'action/code-transform 'state-evidence 3 108 10000
                (list (cons 'id 'act-vtable-dispatch)
                      (cons 'target_symbol 'hot-dispatch-loop)
                      (cons 'ast_traits '(introduces-dynamic-dispatch heap-free)))))
             (_a2
              (proto-slab-upsert-entity!
                slab "act-static-inline" 'action/code-transform 'state-evidence 3 108 10000
                (list (cons 'id 'act-static-inline)
                      (cons 'target_symbol 'hot-dispatch-loop)
                      (cons 'ast_traits '(monomorphic-inline heap-free)))))
             ;; Exact LLM-authored JSON rule (`dsl/proto-causal-rule-v1`)
             (json-rule
              (hash ("$proto" "dsl/proto-causal-rule-v1")
                    ("rule_id" "agent-learned/prune-vtable-on-high-branch-miss")
                    ("author" "marlin-abductive-optimizer")
                    ("when_all"
                     (list
                       (hash ("match_proto" "evidence/cli-benchmark-v1")
                             ("bind" (hash ("target_symbol" "?sym")
                                           ("observed.branch_misses_bp" "?bm")
                                           ("$id" "?ev")))
                             ("guard" '(">=" "?bm" 500))
                             ("min_rank" 3))
                       (hash ("not_exists" "derived/open-defeater")
                             ("where" (hash ("target_ev" "?ev"))))
                       (hash ("match_proto" "action/code-transform")
                             ("bind" (hash ("id" "?act")
                                           ("target_symbol" "?sym")
                                           ("ast_traits" "?traits")))
                             ("guard" '("member?" introduces-dynamic-dispatch "?traits")))))
                    ("then_emit"
                     (hash ("target_relation" "dusa/choice-ban")
                           ("action_none_of" "?act")
                           ("unsat_witness_reason" "Empirical branch-miss ceiling exceeded in rank-3 perf evidence")))
                    ("lyapunov_termination_witness" "monotone-action-set-shrinkage")))
             ;; Round-trip bijection check (`Lean 4 Thm 10`)
             (ir1 (json-hash->proto-rule json-rule))
             (rt-json (proto-rule->json-hash ir1))
             (ir2 (json-hash->proto-rule rt-json))
             ;; Admit with golden snapshot ensuring `act-static-inline` is NEVER pruned
             (verdict (proto-registry-admit-json-rule!
                        reg json-rule (list (cons slab '(act-static-inline))))))
        (check (proto-causal-rule-rule-id ir1) => (proto-causal-rule-rule-id ir2))
        (check (proto-causal-rule-lyapunov-witness ir1) => (proto-causal-rule-lyapunov-witness ir2))
        (check (proto-rule-admission-verdict-admitted? verdict) => #t)
        (check (proto-rule-admission-verdict-gate-failed verdict) => #f)
        ;; Evaluate -> prunes `act-vtable-dispatch`, spares `act-static-inline`!
        (let ((res1 (proto-ascent-evaluate! reg slab #t)))
          (check (map car (proto-ascent-eval-result-banned-actions res1)) => '(act-vtable-dispatch)))
        ;; Now attach an open defeater for `ev_perf_001` -> rule AUTOMATICALLY goes dormant!
        (proto-slab-upsert-entity!
          slab "defeater:ev_perf_001" 'derived/open-defeater 'derived 3 109 10000
          (list (cons 'target_ev "ev_perf_001")
                (cons 'severity 'soft-body-drift)))
        (let ((res2 (proto-ascent-evaluate! reg slab #t)))
          (check (proto-ascent-eval-result-banned-actions res2) => '()))))

    (test-case "4. Adversarial 4-Gate Meta-Compiler Barrier (REQ-PATC-5)"
      (let* ((slab (create-proto-slot-slab 32))
             (reg  (create-proto-rule-registry)))
        (proto-slab-upsert-entity!
          slab "act-golden-safe" 'action/code-transform 'state-evidence 3 10 10000
          (list (cons 'id 'act-golden-safe)))
        ;; Gate 1 Attack: LLM attempts to forge `sensor/workspace-file` (`rank-3` head)
        (let ((v1 (proto-registry-admit-rule!
                    reg
                    (proto-causal-rule
                      "attack/forge-sensor" "rogue-llm"
                      (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0))
                      (proto-rule-head 'sensor/workspace-file '?a 0 "forged-sensor")
                      'stratified-defeater-derivation))))
          (check (proto-rule-admission-verdict-admitted? v1) => #f)
          (check (proto-rule-admission-verdict-gate-failed v1) => 'gate1-sensor-head))
        ;; Gate 2 Attack: Self-negating unstratified cycle (`derived/open-defeater` negates itself)
        (let ((v2 (proto-registry-admit-rule!
                    reg
                    (proto-causal-rule
                      "attack/cyclic-neg" "rogue-llm"
                      (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0)
                            (proto-rule-clause 'not-exists 'derived/open-defeater '((target_ev . ?a)) #f 0))
                      (proto-rule-head 'derived/open-defeater '?a 0 "paradox")
                      'stratified-defeater-derivation))))
          (check (proto-rule-admission-verdict-admitted? v2) => #f)
          (check (proto-rule-admission-verdict-gate-failed v2) => 'gate2-unstratified))
        ;; Gate 3 Attack: Missing Lyapunov witness OR unbounded weight delta > 5000
        (let ((v3a (proto-registry-admit-rule!
                     reg
                     (proto-causal-rule
                       "attack/no-lyapunov" "rogue-llm"
                       (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0))
                       (proto-rule-head 'dusa/choice-ban '?a 0 "unbounded")
                       'none)))
              (v3b (proto-registry-admit-rule!
                     reg
                     (proto-causal-rule
                       "attack/huge-weight" "rogue-llm"
                       (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0))
                       (proto-rule-head 'temporal/weight-delta '?a 99999 "reward-hack")
                       'bounded-weight-adjustment))))
          (check (proto-rule-admission-verdict-admitted? v3a) => #f)
          (check (proto-rule-admission-verdict-gate-failed v3a) => 'gate3-lyapunov)
          (check (proto-rule-admission-verdict-admitted? v3b) => #f)
          (check (proto-rule-admission-verdict-gate-failed v3b) => 'gate3-lyapunov))
        ;; Gate 4 Attack: Rule falsely prunes a golden legal action from historical Lineage snapshot!
        (let ((v4 (proto-registry-admit-rule!
                    reg
                    (proto-causal-rule
                      "attack/poison-prune" "rogue-llm"
                      (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0))
                      (proto-rule-head 'dusa/choice-ban '?a 0 "poison")
                      'monotone-action-set-shrinkage)
                    (list (cons slab '(act-golden-safe))))))
          (check (proto-rule-admission-verdict-admitted? v4) => #f)
          (check (proto-rule-admission-verdict-gate-failed v4) => 'gate4-lineage-regression))))

    (test-case "5. Probationary Quarantine, Anti-Self-Endorsement, Graduation & 0-Byte GC (REQ-PATC-6)"
      (let ((reg (create-proto-rule-registry)))
        (def (mk-rule id)
          (proto-causal-rule
            id "llm-proposer-1"
            (list (proto-rule-clause 'match-proto 'action/code-transform '((id . ?a)) #f 0))
            (proto-rule-head 'temporal/weight-delta '?a 500 "learned-hint")
            'bounded-weight-adjustment))
        (proto-registry-admit-rule! reg (mk-rule "r-grad"))
        (proto-registry-admit-rule! reg (mk-rule "r-refute"))
        (proto-registry-admit-rule! reg (mk-rule "r-idle"))
        ;; All 3 start quarantined
        (check (proto-rule-entry-lifecycle (proto-registry-get-entry reg "r-grad")) => 'quarantined)
        ;; Self-endorsement blocked (`proposer == endorser`, `Lean 4 Thm 14`)!
        (check (proto-registry-confirm-rank3! reg "r-grad" "llm-proposer-1" 0) => #f)
        (check (proto-rule-entry-lifecycle (proto-registry-get-entry reg "r-grad")) => 'quarantined)
        ;; Independent rank-3 CLI endorser graduates `r-grad`
        (check (proto-registry-confirm-rank3! reg "r-grad" "rank3-cli-harness" 0) => #t)
        (check (proto-rule-entry-lifecycle (proto-registry-get-entry reg "r-grad")) => 'active-persistent)
        ;; Refuting `r-refute` immediately excises to `0` active bytes (`Lean 4 Thm 15`)
        (check (proto-registry-refute-rule! reg "r-refute") => #t)
        (let ((er (proto-registry-get-entry reg "r-refute")))
          (check (proto-rule-entry-lifecycle er) => 'excised-zero-byte)
          (check (proto-rule-entry-active-bytes er) => 0)
          (check (proto-rule-entry-combinator er) => #f))
        ;; Idle expiry after 3 epochs excises `r-idle` to `0` active bytes, sparing graduated `r-grad`!
        (proto-registry-gc-epoch! reg 3)
        (proto-registry-gc-epoch! reg 3)
        (check (proto-registry-gc-epoch! reg 3) => 1)
        (let ((ei (proto-registry-get-entry reg "r-idle"))
              (eg (proto-registry-get-entry reg "r-grad"))
              (tel (proto-registry-telemetry reg)))
          (check (proto-rule-entry-lifecycle ei) => 'excised-zero-byte)
          (check (proto-rule-entry-active-bytes ei) => 0)
          (check (proto-rule-entry-lifecycle eg) => 'active-persistent)
          (check (hash-ref tel "active_persistent") => 1)
          (check (hash-ref tel "excised_zero_byte") => 2)
          (check (hash-ref tel "total_active_bytes") => 256))))

    (test-case "6. User Terminal Protocol Distillation & Sealed POO/CLOS-MOP Contracts (REQ-PATC-7)"
      (let ((slab (create-proto-slot-slab 32)))
        ;; Failed command (exit=1) MUST NOT distill
        (check (proto-distill-terminal-command!
                 slab "proto:bad" '("false") 100 '() 1 1) => #f)
        ;; Repeated verified user commands accrue credence monotonically
        (let* ((p1 (proto-distill-terminal-command!
                     slab "proto:user-test" '("gerbil" "test" "-v" "3" "t/core.ss") 350 '() 0 1))
               (c1 (proto-slab-entity-credence-bp slab p1))
               (p2 (proto-distill-terminal-command!
                     slab "proto:user-test" '("gerbil" "test" "-v" "3" "t/core.ss") 350 '() 0 2))
               (c2 (proto-slab-entity-credence-bp slab p2)))
          (check p1 => p2)
          (check c1 => 9000)
          (check c2 => 9200)
          (check (proto-slab-get-slot slab p2 'verified_runs) => 2))
        ;; Sealed POO contract checks
        (let ((d-slab (derive-proto-slot-slab-engine (.o engine-id: 'custom-slab-engine)))
              (d-dsl  (derive-proto-ascent-dsl-engine (.o engine-id: 'custom-dsl-engine))))
          (check (.@ d-slab engine-id) => 'custom-slab-engine)
          (check (.@ d-dsl engine-id) => 'custom-dsl-engine)
          (check (element? ProtoSlotSlabContract d-slab) => #t)
          (check (element? ProtoAscentDSLContract d-dsl) => #t))
        (check-exception (derive-proto-slot-slab-engine (.o zero-ffi?: #f)) true)
        (check-exception (derive-proto-ascent-dsl-engine (.o zero-ffi?: #f)) true)
        ;; Verify interned symbol lookup bounds & JSON guard operator parsing (`<=`)
        (let* ((sid (proto-slab-intern-symbol! slab 'probe_metric))
               (j-le (hash ("$proto" "dsl/proto-causal-rule-v1")
                           ("rule_id" "probe/le-guard")
                           ("author" "tester")
                           ("when_all"
                            (list (hash ("match_proto" "evidence/cli-benchmark-v1")
                                        ("bindings" (hash ("latency_ns" "?v")))
                                        ("guard" (list "<=" "?v" 500))
                                        ("min_rank" 1))))
                           ("then_emit"
                            (hash ("target_relation" "temporal/weight-delta")
                                  ("target_var" "?v")
                                  ("weight_delta" 100)
                                  ("reason" "le-guard-check")))
                           ("lyapunov_witness" "finite-domain-decrease")))
               (parsed (json-hash->proto-rule j-le))
               (g (proto-rule-clause-guard (car (proto-causal-rule-when-all parsed)))))
          (check (proto-slab-symbol-name slab sid) => 'probe_metric)
          (check (proto-slab-symbol-name slab -1) => #f)
          (check (car g) => '<=)
          (check (cadr g) => '?v))
        ;; Verify dynamic slab entity growth (> min cap 16) preserves header words & workspace evaluation tracks max sensor epoch
        (let ((gslab (create-proto-slot-slab 16)))
          (let ((e0 (proto-slab-upsert-entity! gslab "grow-0" 'evidence/test 'state-evidence 2 42 8800 '((k . 0)))))
            (let glp ((i 1))
              (when (fx< i 20)
                (proto-slab-upsert-entity! gslab (format "grow-%a" i) 'evidence/test 'state-evidence 2 (fx+ 42 i) 8800 (list (cons 'k i)))
                (glp (fx+ i 1))))
            (check (proto-slab-entity-active? gslab e0) => #t)
            (check (proto-slab-entity-epoch gslab e0) => 42)
            (check (proto-slab-entity-rank gslab e0) => 2))
          (proto-slab-upsert-entity!
            gslab "ep-check" 'evidence/test 'state-evidence 2 1 9000 '((k . 9))
            (list (footprint-entry "src/a.ss" 1001 2001 1)))
          (let* ((s1 (workspace-file-sensor "src/a.ss" 1001 2002 1 5))
                 (s2 (workspace-file-sensor "src/b.ss" 3001 4001 1 12))
                 (ev (proto-evaluate-workspace-footprints! gslab (list s1 s2)))
                 (last-eid (fx- (proto-slot-slab-next-eid gslab) 1)))
            (check (fx> (hash-get ev "suspect_drift") 0) => #t)
            (check (proto-slab-entity-ext-id gslab last-eid) => "defeater:ep-check:12")
            (check (proto-slab-entity-epoch gslab last-eid) => 12)))
        (displayln "PROTO_ASCENT_TC_DYNAMIC_DSL_6_OF_6_OK")))))
