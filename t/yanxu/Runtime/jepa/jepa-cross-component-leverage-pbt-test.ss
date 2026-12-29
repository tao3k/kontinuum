;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Component Unidirectional Leverage Crucibles over `Runtime.Jepa`:
;;;   1. `Runtime.InferenceEngine -> Runtime.Jepa`: Live 6-Layer `HybridSsm`
;;;      (`Attention + Right-Affine SSM + Sparse MoE + 0-ULP VocabQuotient`)
;;;      shallow-probe `[0..1)` + Single-Flight heavy trunk `[1..6)` coalescing (`O(K) -> O(U)`).
;;;   2. `Runtime.EpistemicCollapse (:gerbil-parser) -> Runtime.Jepa`: Live online
;;;      `LALR(1)` POO grammar synthesis (`GerbilParserJepaSynthesizerPort.`), `< 20 ns`
;;;      `LeanPoo.FFI` 4D Strict Pareto promotion, and 6-turn `L0` self-acceleration.
;;;   3. `Runtime.Edvm -> Runtime.Jepa`: Bidirectional `DRed` retraction & dynamic
;;;      `IntentMoeResidencyProto.` reasoning-expert unload on duplex preemption.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/selective-discharge
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/interface
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/interface)

(export jepa-cross-component-leverage-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

(def (%perturb-f32vec (base : :f32vector) (eps : :flonum) (seed : :fixnum)) => :f32vector
  (let* ((n   (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        out
        (let* ((s1 (%lcg-next s))
               (c  (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 128.0) 1.0)))
          (f32vector-set! out i (fl+ (f32vector-ref base i) (fl* eps c)))
          (lp (fx+ i 1) s1))))))

(def jepa-cross-component-leverage-pbt-test
  (test-suite "Cross-Component Unidirectional Leverage over Independent Runtime.Jepa Framework"

    (test-case "Section 1: InferenceEngine -> Runtime.Jepa Live 6-Layer HybridSsm Quotient Coalescing (0-ULP)"
      (reset-jepa-framework-metrics!)
      (let* ((hdim  16)
             (vsz   64)
             (nl    6)
             (m     (model-create-hybrid-ssm
                      nl hdim 4 2 1
                      2 4 4 4 "SGSGSG"
                      4 2 32 16 vsz 8 20261227))
             (_vq   (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7) 8))
             (emb   (model-prop m 'tok-embed))
             ;; Install two canonical semantic concept clusters across 8 lexically distinct first tokens:
             (_syn  (begin
                      (for-each
                        (lambda (tid)
                          (let lp ((i 0))
                            (when (fx< i hdim)
                              (f32vector-set! emb (fx+ (fx* tid hdim) i)
                                              (f32vector-ref emb (fx+ (fx* 10 hdim) i)))
                              (lp (fx+ i 1)))))
                        '(11 12 13))
                      (for-each
                        (lambda (tid)
                          (let lp ((i 0))
                            (when (fx< i hdim)
                              (f32vector-set! emb (fx+ (fx* tid hdim) i)
                                              (f32vector-ref emb (fx+ (fx* 30 hdim) i)))
                              (lp (fx+ i 1)))))
                        '(31 32 33))))
             (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (jrt   (create-jepa-world-runtime hdim 4))
             (tids  '(10 30 11 31 12 32 13 33))
             (ref-winners
               (map (lambda (tid)
                      (let ((s (emmu-seq-create arena 8)))
                        (forward-row-step! m s 0 2 #f #f 0 nl #f)
                        (let-values (((w _lg _fnv) (forward-row-step! m s 1 tid #f #f 0 nl #f)))
                          w)))
                    tids))
             (rows
               (let lp ((xs tids) (idx 0) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let ((s (emmu-seq-create arena 8)))
                     (forward-row-step! m s 0 2 #f #f 0 nl #f)
                     (lp (cdr xs)
                         (fx+ idx 1)
                         (cons (list (string->symbol (string-append "hyb-br-" (number->string idx)))
                                     s 1 (car xs) #f
                                     (if (fx< (car xs) 20) #b0101 #b1010)
                                     8192)
                               acc))))))
             (rcpt (forward-jepa-coalesced-continuations! jrt m rows 1)))
        (check (jepa-staged-quotient-receipt-raw-branches rcpt) => 8)
        (check (jepa-staged-quotient-receipt-quotient-trunk-waves rcpt) => 2)
        (check (jepa-staged-quotient-receipt-coalesced-followers rcpt) => 6)
        (check (jepa-staged-quotient-receipt-naive-layer-executions rcpt) => 48)
        (check (jepa-staged-quotient-receipt-actual-layer-executions rcpt) => 18)
        (check (fl> (jepa-staged-quotient-receipt-layer-compute-gain rcpt) 2.5) => #t)
        (check (map cdr (jepa-staged-quotient-receipt-branch-winners rcpt)) => ref-winners)))

    (test-case "Section 2: EpistemicCollapse (:gerbil-parser) -> Runtime.Jepa 6-Turn Grammar Synthesis & L0 Graduation"
      (reset-jepa-framework-metrics!)
      (reset-adaptive-kv-grammar-bank!)
      (let* ((cap     (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
             (c3-h    (leanpoo-make-c3-graph
                        '(("ContractProtocolMixin")
                          ("ShannonSourceChannelContractMixin" "ContractProtocolMixin")
                          ("ThermodynamicContinuumMixin" "ContractProtocolMixin")
                          ("ConceptManifoldContractMixin" "ContractProtocolMixin")
                          ("JointEmbeddingWorldContractMixin"
                           "ShannonSourceChannelContractMixin"
                           "ThermodynamicContinuumMixin"
                           "ConceptManifoldContractMixin")
                          ("JepaWorldFrameworkProto" "JointEmbeddingWorldContractMixin"))))
             (jrt     (create-jepa-world-runtime 32 4))
             (reg     (create-grammar-catalog-registry))
             (sport   (make-gerbil-parser-jepa-synthesizer-port reg))
             (anchor  (let ((v (make-f32vector 32 0.0)))
                        (let lp ((i 0))
                          (when (fx< i 32)
                            (f32vector-set! v i (fl+ 0.25 (fl* 0.02 (fixnum->flonum i))))
                            (lp (fx+ i 1))))
                        v)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((grad (create-jepa-turn-graduator
                           jrt
                           synthesizer-port: sport
                           c3-graph: c3-h
                           target-class: "JepaWorldFrameworkProto"
                           obl-table: obl-tbl
                           full-cert-mask: #b11111))
                   (neural-calls (box 0))
                   (mk-thunk
                     (lambda (payload-json)
                       (lambda ()
                         (set-box! neural-calls (fx+ (unbox neural-calls) 1))
                         payload-json)))
                   (r1 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor anchor
                         (mk-thunk "{\"action\":\"click\",\"target\":\"grid_cell\",\"row\":1,\"col\":2}")))
                   (r2 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor (%perturb-f32vec anchor 0.004 101)
                         (mk-thunk "{\"action\":\"click\",\"target\":\"grid_cell\",\"row\":3,\"col\":4}")))
                   (r3 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor (%perturb-f32vec anchor 0.003 202)
                         (mk-thunk "{\"action\":\"click\",\"target\":\"grid_cell\",\"row\":5,\"col\":1}")))
                   (r4 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor (%perturb-f32vec anchor 0.003 303)
                         (mk-thunk "{\"action\":\"click\",\"target\":\"grid_cell\",\"row\":6,\"col\":2}")))
                   (r5 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor (%perturb-f32vec anchor 0.002 404)
                         (mk-thunk "{\"action\":\"click\",\"target\":\"grid_cell\",\"row\":7,\"col\":3}")))
                   (r6 (jepa-execute-graduating-turn!
                         grad "desktop-grid-actuation" anchor anchor
                         (mk-thunk "{\"action\":\"escalate_confirm\",\"reason\":\"budget_cliff\"}")
                         ascent-constraint-flipped?: #t)))
              (check (jepa-turn-graduation-receipt-turn-mode r1) => 'exact-maxwell-demon-seed)
              (check (jepa-turn-graduation-receipt-grammar-synthesized? r1) => #f)
              (check (jepa-turn-graduation-receipt-gpu-wakes r1) => 1)

              (check (jepa-turn-graduation-receipt-turn-mode r2) => 'coalesced-zero-lmhead)
              (check (jepa-turn-graduation-receipt-grammar-synthesized? r2) => #t)
              (check (jepa-turn-graduation-receipt-hard-forced? r2) => #f)
              (check (jepa-turn-graduation-receipt-pareto-committed? r2) => #t)
              (check (jepa-turn-graduation-receipt-graduated-l0? r2) => #t)

              (check (jepa-turn-graduation-receipt-turn-mode r3) => 'graduated-l0-morphism-hit)
              (check (jepa-turn-graduation-receipt-gpu-wakes r3) => 0)
              (check (jepa-turn-graduation-receipt-physical-dram-bytes r3) => 0)
              (check (jepa-turn-graduation-receipt-gpu-wakes r4) => 0)
              (check (jepa-turn-graduation-receipt-gpu-wakes r5) => 0)

              (check (fx< (jepa-turn-graduation-receipt-physical-dram-bytes r3)
                          (jepa-turn-graduation-receipt-physical-dram-bytes r2)) => #t)
              (check (fx< (jepa-turn-graduation-receipt-physical-dram-bytes r2)
                          (jepa-turn-graduation-receipt-physical-dram-bytes r1)) => #t)
              (check (fx< (jepa-turn-graduation-receipt-physical-dram-bytes r1)
                          (jepa-turn-graduation-receipt-stateless-dram-bytes r1)) => #t)

              (check (jepa-turn-graduation-receipt-turn-mode r6) => 'fail-closed-maxwell-demon-exact)
              (check (jepa-turn-graduation-receipt-fail-closed-fallback? r6) => #t)
              (check (unbox neural-calls) => 3))))))

    (test-case "Section 3: Runtime.Edvm -> Runtime.Jepa Preemptive DRed Retraction & Dynamic MoE Expert Unload"
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (def jepa-exports (.@ (.@ Jepa core) exports))
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (element? JepaScopeType jepa-exports) => #t)
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (obl4  (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             (peng  (create-jepa-ascent-provenance-engine))
             (jrt   (create-jepa-world-runtime 16 4 provenance-engine: peng))
             (arena (emmu-arena-create 16 1024))
             (seq   (emmu-seq-create arena 4))
             (mf    (attach-edvm-manifold! seq (create-edvm-seq-manifold 32 4 proof-obl-table: obl4)))
             (mbank (create-intent-moe-bank 2 16 base-core-cap: 2 cap-per-layer: 8)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (edvm-manifold-set-moe-residency-bank! mf mbank)
            (check (edvm-manifold-bind-jepa-runtime! mf jrt) => #t)
            ;; Clause 42 enters reasoning phase loading dynamic cold experts '(11 12);
            ;; Clause 43 represents objective screen memory loading '(13).
            (edvm-manifold-enter-reasoning-phase! mf 42 0 'speculative-plan '(11 12))
            (edvm-manifold-enter-reasoning-phase! mf 43 0 'visual-observation '(13))
            (jepa-ascent-record-fact! peng 901 'authenticated-user-intent)
            (jepa-ascent-bind-clause-fact! peng 42 901)
            (jepa-ascent-record-fact! peng 902 'trusted-system-state)
            (jepa-ascent-bind-clause-fact! peng 43 902)
            ;; User interrupts voice intent Fact 901 mid-hydration!
            (let* ((src (make-f32vector 64 1.0))
                   (dst (make-f32vector 64 0.0))
                   (pr  (jepa-duplex-preempt-and-rollback!
                          jrt src dst 0 0
                          (lambda () (void))
                          superseded-fact-id: 901)))
              (check (jepa-preemption-receipt-slo-satisfied? pr) => #t)
              (check (edvm-manifold-clause-retracted? mf 42) => #t)
              (check (edvm-manifold-clause-retracted? mf 43) => #f))))))

    (test-case "Section 4: Runtime.Edvm (cfms-serve-jepa-quotient-neural-batch!) -> Runtime.Jepa Paraphrased Batch Coalescing"
      (reset-compositional-serving-metrics!)
      (let* ((hdim  16)
             (vsz   64)
             (nl    4)
             (m     (model-create-hybrid-ssm
                      nl hdim 4 2 1
                      2 4 4 4 "SSSG"
                      4 2 32 16 vsz 8 20261229))
             (_vq   (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7) 8))
             (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (jrt   (create-jepa-world-runtime hdim 4))
             (z-c1  (make-f32vector hdim 0.6))
             (z-c2  (let ((v (make-f32vector hdim -0.6)))
                      (f32vector-set! v 0 1.4)
                      v))
             ;; Reference neural evaluation for the two canonical clusters + L0 cached row
             (run-ref
               (lambda (tok want-lg?)
                 (let ((sq (emmu-seq-create arena 8)))
                   (forward-row-step! m sq 0 2 #f #f 0 nl #f)
                   (let-values (((w lg _f) (forward-row-step! m sq 1 tok #f want-lg? 0 nl #f)))
                     (values w lg)))))
             (ref1  (let-values (((w _l) (run-ref 12 #f))) w))
             (ref2  (let-values (((w _l) (run-ref 28 #t))) w))
             (mk-step
               (lambda (tok)
                 (lambda (want-lg?)
                   (let ((sq (emmu-seq-create arena 8)))
                     (forward-row-step! m sq 0 2 #f #f 0 nl #f)
                     (let-values (((w lg _f) (forward-row-step! m sq 1 tok #f want-lg? 0 nl #f)))
                       (values w lg (if want-lg? 4096 512) 1024))))))
             ;; Notice: 6 live paraphrased agents have 6 DISTINCT syntactic `spine-digest`s (101..106)
             ;; plus 1 exact `L0` Morphism TLB hit (spine 999, dred-epoch 2).
             ;; Stale L0 entry at dred-epoch 1 MUST NOT match live dred-epoch 2!
             (stale-l0 (make-cfms-l0-entry (make-cfms-row-identity 101 1 1 0 77 0 #f) 9999))
             (valid-l0 (make-cfms-l0-entry (make-cfms-row-identity 999 1 2 0 77 0 #f) 42))
             (jepa-rows
               (list
                 (make-cfms-jepa-batch-row 'ag-l0 (make-cfms-row-identity 999 1 2 0 77 0 #f)
                                           z-c1 #f (mk-step 12) nl 4096 1024)
                 (make-cfms-jepa-batch-row 'ag-p1 (make-cfms-row-identity 101 1 2 0 77 0 #f)
                                           z-c1 #f (mk-step 12) nl 4096 1024)
                 (make-cfms-jepa-batch-row 'ag-p2 (make-cfms-row-identity 102 1 2 0 77 0 #f)
                                           (%perturb-f32vec z-c1 0.004 11) #f (mk-step 12) nl 4096 1024)
                 (make-cfms-jepa-batch-row 'ag-p3 (make-cfms-row-identity 103 1 2 0 77 0 #f)
                                           (%perturb-f32vec z-c1 0.004 22) #f (mk-step 12) nl 4096 1024)
                 (make-cfms-jepa-batch-row 'ag-q1 (make-cfms-row-identity 104 1 2 0 77 0 #f)
                                           z-c2 #f (mk-step 28) nl 4096 1024)
                 ;; Follower `ag-q2` requests `want-logits? = #t` -> leader is automatically promoted!
                 (make-cfms-jepa-batch-row 'ag-q2 (make-cfms-row-identity 105 1 2 0 77 0 #t)
                                           (%perturb-f32vec z-c2 0.004 33) #f (mk-step 28) nl 4096 1024)
                 (make-cfms-jepa-batch-row 'ag-q3 (make-cfms-row-identity 106 1 2 0 77 0 #f)
                                           (%perturb-f32vec z-c2 0.004 44) #f (mk-step 28) nl 4096 1024)))
             (syn-rows
               (map (lambda (jr)
                      (make-cfms-batch-row
                        (cfms-jepa-batch-row-agent-id jr)
                        (cfms-jepa-batch-row-identity jr)
                        (cfms-jepa-batch-row-step-thunk jr)
                        (cfms-jepa-batch-row-num-layers jr)
                        (cfms-jepa-batch-row-full-lm-bytes jr)
                        (cfms-jepa-batch-row-dense-kv-bytes jr)))
                    jepa-rows))
             (mq-cfg   (make-micro-quantum-config 4000 5 1200 8000))
             (hsrc     (make-f32vector 64 0.5))
             (hdst     (make-f32vector 64 0.0))
             (syn-rcpt (cfms-serve-neural-batch!
                         syn-rows (list stale-l0 valid-l0) (linear-dma-pool-create 8)
                         mq-cfg hsrc hdst 6000))
             (jep-rcpt (cfms-serve-jepa-quotient-neural-batch!
                         jrt jepa-rows (list stale-l0 valid-l0) (linear-dma-pool-create 8)
                         mq-cfg hsrc hdst 6000))
             (outs     (cfms-batch-receipt-outcomes jep-rcpt)))
        ;; Syntactic `spine-digest` baseline cannot coalesce the 6 paraphrased requests (6 leader waves!),
        ;; whereas `cfms-serve-jepa-quotient-neural-batch!` collapses them to 2 leader waves (3.0x)!
        (check (cfms-batch-receipt-unique-leader-waves syn-rcpt) => 6)
        (check (cfms-batch-receipt-l0-hits jep-rcpt) => 1)
        (check (cfms-batch-receipt-unique-leader-waves jep-rcpt) => 2)
        (check (cfms-batch-receipt-coalesced-followers jep-rcpt) => 4)
        (check (cfms-batch-receipt-composed-layer-evals jep-rcpt) => 8)
        (check (cfms-batch-receipt-composed-layer-evals syn-rcpt) => 24)
        (check (cfms-batch-receipt-preempt-copied-bytes jep-rcpt) => 0)
        (check (cfms-batch-receipt-linear-dma-double-frees jep-rcpt) => 0)
        (check (map cfms-row-outcome-token outs)
               => (list 42 ref1 ref1 ref1 ref2 ref2 ref2))
        ;; Verify `ag-q2` (`want-logits? = #t`, index 5) received non-false logits via leader coverage promotion!
        (check (and (cfms-row-outcome-logits (list-ref outs 5)) #t) => #t)))))
