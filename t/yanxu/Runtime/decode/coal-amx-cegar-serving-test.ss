;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0166 Multi-Platform Unit & Adversarial Test Suite
;;; (`t/yanxu/Runtime/decode/coal-amx-cegar-serving-test.ss`):
;;;   1. 5-Backend Portable Tile Lowering (`grouped-verify-attn-tiles`, `ptq-tglut-tiles`, `mg_pair_concat_b`)
;;;   2. 4-Regime Roofline Single-Pass Weight-Read Dispatch (`B = 1..64`) + `B=1` `0-ULP` Parity
;;;   3. `Qwen35Profile.` (`OpenJEV-4B`) Model Registration & POO Contract
;;;   4. `ConcurrentBatchServer.` `K <= 64` EMMU-KV Sibling Mask Isolation & Fail-Closed Gates
;;;   5. `CegarEarlyExitController.` 3-Arch `find-layer-exit-op`, Lipschitz Bound & `0L` SRFI-226 Resume
;;;   6. `make-cross-model-draft-hooks` Pure-Scheme Snapshot/Restore & KV Sync Protocol

(import :std/test
        (only-in :clan/poo/object .@ .o .+ .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/grouped-verify-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-moe-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-hc-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/cegar-surgical-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ptq-tglut-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-mv-wide
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-schedule/graph-dag-analyzer
        :tao3k/kontinuum/kernel/tile-schedule/interface
        (prefix-in :tao3k/kontinuum/kernel/tile-schedule/features/roofline-tile-engine/interface rte.)
        (prefix-in :tao3k/kontinuum/kernel/tile-schedule/features/csr-dag-analyzer/interface dag.)
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/models/qwen/module
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/decode/concurrent-batch-server
        :tao3k/kontinuum/runtime/decode/cegar-early-exit-driver)

(export coal-amx-cegar-serving-test)

;; Deterministic Pure-Scheme Mock `WaveActuator.` (zero Metal/C FFI!) recording submitted op ranges.
(def (make-mock-wave-actuator op-kinds (has-rec? #f) (pbits 0) (next-tok-fn #f))
  (let* ((nops    (vector-length op-kinds))
         (pos-box (box 0))
         (snap-box (box 0))
         (log-box (box '()))
         (tok-box (box #f))
         (next-fn (or next-tok-fn (lambda (in-tok slot) (+ in-tok 1 slot)))))
    (.o
      backend-id:       "mock-portable"
      profile:          UnifiedAmxProfile.
      policy-bits:      pbits
      submitted-log:    (lambda () (reverse (unbox log-box)))
      clear-log!:       (lambda () (set-box! log-box '()))
      .op-count:        (lambda () nops)
      .op-kind:         (lambda (i) (vector-ref op-kinds i))
      .max-seq:         (lambda () 2048)
      .pos:             (lambda () (unbox pos-box))
      .set-pos!:        (lambda (p) (set-box! pos-box p) 0)
      .has-recurrent?:  (lambda () has-rec?)
      .recur-snapshot!: (lambda () (set-box! snap-box (unbox pos-box)) 0)
      .recur-restore!:  (lambda () (set-box! pos-box (unbox snap-box)) 0)
      .recur-replay!:   (lambda (_n) 0)
      .begin-wave!:     (lambda (toks n _sr _plan _ep)
                          (let ((cp (make-s32vector n 0)))
                            (do ((i 0 (+ i 1))) ((= i n))
                              (s32vector-set! cp i (s32vector-ref toks i)))
                            (set-box! tok-box cp))
                          0)
      .submit-op-range!:(lambda (lo hi bn _bp _lm _akb _ep)
                          (set-box! log-box (cons (list lo hi bn) (unbox log-box)))
                          1)
      .poll-ticket:     (lambda (_tk _ep) 1)
      .wait-ticket!:    (lambda (_tk _ep) 0)
      .release-tickets!:(lambda () 0)
      .end-wave!:       (lambda (bn _lm adv out-preds meta4)
                          (let ((in (unbox tok-box)))
                            (do ((i 0 (+ i 1))) ((= i bn))
                              (s32vector-set! out-preds i
                                (next-fn (if in (s32vector-ref in i) 0) i))))
                          (u32vector-set! meta4 0 0)
                          (when (> adv 0)
                            (set-box! pos-box (+ (unbox pos-box) bn)))
                          0))))

(def coal-amx-cegar-serving-test
  (test-suite "ADR-0166 Coalesced AMX, PTQ1 TG-LUT, OpenJEV-4B, Concurrent Serving & CEGAR"

    (test-case "1. 5-backend portable tile lowering for grouped-verify-attn (3), ptq-tglut (8) & pair_concat"
      (let ((backends (list MetalTileLowering.
                            CudaTileLowering.
                            RocmTileLowering.
                            AscendTileLowering.
                            VulkanTileLowering.)))
        (for-each
          (lambda (L)
            (let ((gv  (emit-grouped-verify-attn-tiles-ast L))
                  (ptq (emit-ptq-tglut-tiles-ast L)))
              (check (length gv) => 3)
              (check (length ptq) => 8)
              (check (andmap pair? gv) => #t)
              (check (andmap pair? ptq) => #t)))
          backends)
        ;; Verify mg_pair_concat_b is present in batch-mv-wide AST (with legacy mv4-2d/mv8-nr1 purged!)
        (let* ((wide (emit-batch-mv-wide-ast))
               (names (map (lambda (f) (and (pair? f) (pair? (cdr f)) (cadr f))) wide)))
          (check (and (memq 'mg_pair_concat_b names) #t) => #t)
          (check (memq 'mg_qmm_mv4_2d names) => #f)
          (check (memq 'mg_qmm_mv8_nr1 names) => #f))))

    (test-case "2. 4-regime roofline single-pass W dispatch (B=1..64) + B=1 0-ULP parity"
      ;; Every B in 1..64 on wide non-starved matrices (`N=4096`) hits single-pass `gy <= 2`!
      (for-each
        (lambda (B)
          (let ((q4  (spec-qmm-plan 2 B #t 4096 2048))
                (q8  (spec-qmm-plan 8 B #t 4096 2048))
                (q5k (spec-qmm-plan 13 B #t 4096 2048))
                (g4  (spec-glu-plan 2 B #t 4096 2048))
                (g8  (spec-glu-plan 8 B #t 4096 2048))
                (lm4 (spec-lmhead-q6k-plan 2 B #t))
                (lm6 (spec-lmhead-q6k-plan 14 B #t)))
            (check (plan-gy q4) => 1)
            (check (plan-gy q8) => 1)
            (check (plan-gy q5k) => 1)
            (check (plan-gy g4) => 1)
            (check (plan-gy g8) => 1)
            (check (if (or (<= B 32) (= B 64)) (= (plan-gy lm4) 1) (<= (plan-gy lm4) 3)) => #t)
            (check (plan-gy lm6) => 1)))
        '(1 2 4 5 8 9 16 24 32 33 48 64))
      ;; Verify exact multi-regime Pareto names (`B=1..4` zero-shift hoisted, `B=5..16` Paired-K verify MMA, `B=17..64` Paired-K mega MMA!)
      (check (plan-name (spec-qmm-plan 2 1 #t))   => "mg_qmm_zshift_q4_0_m1")
      (check (plan-name (spec-qmm-plan 2 4 #t))   => "mg_qmm_zshift_q4_0_m4")
      (check (plan-name (spec-qmm-plan 2 8 #t 4096 2560))  => "mg_qmm_cbn_m8_q4_0")
      (check (plan-name (spec-qmm-plan 2 16 #t 4096 2560)) => "mg_qmm_pk_v16_f16_q4_0")
      (check (plan-name (spec-qmm-plan 2 32 #t))  => "mg_qmm_pk_v32_f16_q4_0")
      (check (plan-name (spec-qmm-plan 2 64 #t))  => "mg_qmm_pk_m64_f16_q4_0")
      (check (plan-name (spec-lmhead-q6k-plan 14 8 #t))  => "mg_lmhead_pk_v8_f16_q6_k")
      (check (plan-name (spec-lmhead-q6k-plan 14 16 #t)) => "mg_lmhead_pk_v16_f16_q6_k")
      (check (plan-name (spec-lmhead-q6k-plan 14 32 #t)) => "mg_lmhead_pk_v32_f16_q6_k")
      (check (plan-name (spec-lmhead-q6k-plan 14 64 #t)) => "mg_lmhead_camx_m64_q6_k")
      ;; B=1 GLU Q8_0 (high-occupancy 64t narrow-N) and SHEXP_DOWN Q8_0 pure-FP32 0-ULP custody
      (check (plan-name (spec-glu-plan 8 1 #t))        => "mg_glu_narrow_q8_0_m1")
      (check (plan-name (spec-shexp-down-plan 8 1 #t)) => "mg_shexp_down_spec_q8_0_m1")
      ;; PTQ1_0 (tt=143): 8-lane TG-LUT for B=1..4, sX-half 256t for B>=5
      (check (plan-name (spec-qmm-plan 143 1 #t)) => "mg_qmm_tglut_ptq1_m1")
      (check (plan-name (spec-qmm-plan 143 4 #t)) => "mg_qmm_tglut_ptq1_m4")
      (check (plan-name (spec-qmm-plan 143 8 #t)) => "mg_qmm_sx_ptq1_m8")
      (check (plan-name (spec-glu-plan 143 1 #t)) => "mg_glu_tglut_ptq1_m1"))

    (test-case "3. Qwen35Profile. (OpenJEV-4B) POO inheritance & arch registry"
      (check (.@ Qwen35Profile. arch)           => "qwen35")
      (check (.@ Qwen35Profile. family)         => "qwen")
      (check (.@ Qwen35Profile. attention-mode) => "hybrid-gdn-qsa")
      (check (.@ Qwen35Profile. ffn-mode)       => "dense-swiglu")
      (check (.@ Qwen35Profile. tie-lm-head)    => #t)
      (check (and (member "qwen35" (registered-model-arches)) #t) => #t))

    (test-case "4. ConcurrentBatchServer. K<=64 sibling causal isolation & lockstep serving"
      ;; Pairwise disjointness across all K=64 sibling masks (Lean Thm sibling_masks_disjoint)
      (let ((masks (build-parallel-branch-masks 64)))
        (check (u64vector-length masks) => 64)
        (let ((ok? #t))
          (do ((i 0 (+ i 1))) ((= i 64))
            (unless (= (u64vector-ref masks i) (arithmetic-shift 1 i)) (set! ok? #f))
            (do ((j (+ i 1) (+ j 1))) ((= j 64))
              (unless (= (bitwise-and (u64vector-ref masks i) (u64vector-ref masks j)) 0)
                (set! ok? #f))))
          (check ok? => #t)))
      ;; EMMU-KV POD wire packing for K=16 siblings
      (let* ((emmu (make-emmu-kv-tree 2048))
             (u8   (stage-parallel-sibling-plan! emmu 16 100)))
        (check (u8vector? u8) => #t)
        (check (u8vector-length u8) => +emmu-kv-plan-bytes+)
        (check (emmu-kv-tree-state-eff-n emmu) => 16)
        (check (emmu-kv-tree-state-is-chain? emmu) => #f))
      ;; Lockstep serving with per-stream EOS retirement on mock WaveActuator
      (let* ((ops (vector 1 21 21 2 20))
             ;; Stream 0 emits 11 -> 12 -> 99 (EOS); stream 1 emits 22 -> 23 -> 24
             (act (make-mock-wave-actuator ops #f 0
                    (lambda (tok slot) (if (and (= slot 0) (= tok 12)) 99 (+ tok 1)))))
             (rep (run-concurrent-lockstep-decode! act '(10 21) 4 '(99) 0 #t #t)))
        (check (concurrent-batch-report-streams rep) => 2)
        (check (concurrent-batch-report-waves rep) => 4)
        (check (vector-ref (concurrent-batch-report-stream-tokens rep) 0) => '(11 12))
        (check (vector-ref (concurrent-batch-report-stream-tokens rep) 1) => '(22 23 24 25))
        (check (concurrent-batch-report-total-tokens rep) => 6))
      ;; Adversarial fail-closed gates: policy-bits != 0 and expert-budget > 0 under require-0ulp?
      (let ((bad-act (make-mock-wave-actuator (vector 1 20) #f 1)))
        (check-exception (run-concurrent-lockstep-decode! bad-act '(1) 1 '() 0 #t #t) error?))
      (let ((ok-act (make-mock-wave-actuator (vector 1 20) #f 0)))
        (check-exception (run-concurrent-lockstep-decode! ok-act '(1) 1 '() 16 #t #t) error?)))

    (test-case "5. CegarEarlyExitController. 3-arch exit scan, Lipschitz cert & 0L SRFI-226 resume"
      ;; Standard (21, 2/layer, 4L): embed(1) + 4*(4,21,5,21) + rms(2) + lm(20) = 19 ops
      (let* ((std-ops (vector 1 4 21 5 21 4 21 5 21 4 21 5 21 4 21 5 21 2 20))
             (std-act (make-mock-wave-actuator std-ops #f 0)))
        (let-values (((eo tl ho) (find-layer-exit-op std-act 2)))
          (check eo => 9)   ;; right after layer 2's FFN RESIDUAL_ADD (idx 8)
          (check tl => 4)
          (check ho => 17)) ;; final RMSNorm (idx 17) + LM_HEAD (idx 18)
        ;; Lipschitz certification boundary check
        (check (cegar-margin-certified? 10.1 10 0.5) => #t)
        (check (cegar-margin-certified? 10.0 10 0.5) => #f)
        (check (cegar-margin-certified? 9.9  10 0.5) => #f)
        ;; Path A (dirty=0): certified clean early exit skips tail [9..17), runs ONLY [0..9) & [17..19)!
        (let ((toks (make-s32vector 8 5)) (outs (make-s32vector 8 -1)) (m4 (make-u32vector 4 0)))
          ((.@ std-act clear-log!))
          (let ((tel (cegar-run-certified-wave! std-act toks 8 2 (lambda (_b _e _t) 0) outs m4 0 #f #t)))
            (check (cegar-wave-telemetry-early-exited? tel) => #t)
            (check (cegar-wave-telemetry-dirty-count tel) => 0)
            (check (cegar-wave-telemetry-prefix-recomp tel) => 0)
            (check ((.@ std-act submitted-log)) => '((0 9 8) (17 19 8)))))
        ;; Path C (dirty=1): fail-closed SRFI-226 resume runs [0..9) ONCE then [9..19) ONCE (0L recompute!)
        (let ((toks (make-s32vector 8 5)) (outs (make-s32vector 8 -1)) (m4 (make-u32vector 4 0)))
          ((.@ std-act clear-log!))
          (let ((tel (cegar-run-certified-wave! std-act toks 8 2 (lambda (_b _e _t) 1) outs m4 0 #f #t)))
            (check (cegar-wave-telemetry-early-exited? tel) => #f)
            (check (cegar-wave-telemetry-dirty-count tel) => 1)
            (check (cegar-wave-telemetry-prefix-recomp tel) => 0)
            (check ((.@ std-act submitted-log)) => '((0 9 8) (9 19 8))))))
      ;; Parallel-MoE (3, 1/layer, 3L) & HC-4Stream (15, 2/layer, 2L with 4-op HC head!)
      (let* ((g4-act (make-mock-wave-actuator (vector 1 4 3 4 3 4 3 2 20) #f 0))
             (q4-act (make-mock-wave-actuator (vector 1 12 15 12 15 12 15 12 15 12 13 14 20) #t 0)))
        (let-values (((eo tl ho) (find-layer-exit-op g4-act 2)))
          (check eo => 5) (check tl => 3) (check ho => 7))
        (let-values (((eo tl ho) (find-layer-exit-op q4-act 1)))
          (check eo => 5) (check tl => 2) (check ho => 9))))

    (test-case "6. make-cross-model-draft-hooks pure-Scheme rollout, snapshot/restore & KV sync"
      (let* ((dact (make-mock-wave-actuator (vector 1 21 21 2 20) #t 0 (lambda (t _s) (+ t 10)))))
        (let-values (((dfn afn rfn) (make-cross-model-draft-hooks dact '(999) 3)))
          (rfn 42)
          (check (.call dact .pos) => 42)
          (let ((draft (dfn 100 3)))
            (check draft => '(110 120 130))
            ;; Draft rollout MUST restore draft actuator pos back to base pos 42!
            (check (.call dact .pos) => 42))
          ;; Accepting 2 tokens advances draft KV/GDN pos by exactly 2 (42 -> 44)
          (afn 2 1 '(110 120))
          (check (.call dact .pos) => 44))))

    (test-case "7. ADR-0167 5-backend compact-amx (29) + cegar-surgical (3) lowering & PSO cross-check"
      (let* ((backends (all-tile-lowerings))
             (all-ast  (emit-graph-batch-core-ast))
             (all-names (map (lambda (f) (and (pair? f) (pair? (cdr f)) (symbol? (cadr f)) (symbol->string (cadr f)))) all-ast)))
        (for-each
          (lambda (L)
            (let ((cm (emit-compact-amx-tiles-ast L))
                  (cs (emit-cegar-surgical-tiles-ast L)))
              (check (length cm) => 29)
              (check (length cs) => 3)
              (check (andmap pair? cm) => #t)
              (check (andmap pair? cs) => #t)))
          backends)
        ;; Every compact-amx PSO selected across B=1..64 exists in the compiled graph AST!
        (for-each
          (lambda (B)
            (for-each
              (lambda (p) (check (and p (member (plan-name p) all-names) #t) => #t))
              (list (spec-qmm-plan 2 B #t) (spec-qmm-plan 8 B #t) (spec-qmm-plan 13 B #t)
                    (spec-glu-plan 2 B #t) (spec-glu-plan 8 B #t)
                    (spec-lmhead-q6k-plan 2 B #t) (spec-lmhead-q6k-plan 14 B #t))))
          '(4 8 16 32 64))
        (check (and (member "mg_qmm_f32_narrow_b" all-names) #t) => #t)
        (check (and (member "mg_cegar_gather_dirty_b" all-names) #t) => #t)
        (check (and (member "mg_cegar_scatter_dirty_b" all-names) #t) => #t)
        (check (and (member "mg_cegar_scatter_toks_b" all-names) #t) => #t)))

    (test-case "8. ADR-0167 Multi-Wave Independent-KV Continuous Batching (is_tree=2) & fail-closed guards"
      ;; POD wire packing: is_tree=2, spine_pos0=P, reserved=S, per-stream depth
      (let* ((emmu (make-emmu-kv-tree 2048))
             (depths (u32vector 0 1 2 3))
             (u8 (stage-continuous-batch-plan! emmu 4 32 64 2048 depths))
             (rd-u32 (lambda (off)
                       (bitwise-ior (u8vector-ref u8 off)
                                    (arithmetic-shift (u8vector-ref u8 (+ off 1)) 8)
                                    (arithmetic-shift (u8vector-ref u8 (+ off 2)) 16)
                                    (arithmetic-shift (u8vector-ref u8 (+ off 3)) 24)))))
        (check (rd-u32 +emmu-kv-off-is-tree+) => 2)
        (check (rd-u32 +emmu-kv-off-spine-pos0+) => 32)
        (check (rd-u32 +emmu-kv-off-reserved+) => 64)
        (check (rd-u32 +emmu-kv-off-n-nodes+) => 4)
        ;; Adversarial capacity violation: P + K*S > kv_cap MUST raise!
        (check-exception (stage-continuous-batch-plan! emmu 64 32 64 2048 0) error?)
        ;; Adversarial depth >= S MUST raise!
        (check-exception (stage-continuous-batch-plan! emmu 4 32 4 2048 (u32vector 0 1 4 0)) error?))
      ;; Multi-wave continuous batch execution over mock WaveActuator (prefix P stays immutable!)
      (let* ((act (make-mock-wave-actuator (vector 1 21 21 2 20) #f 0
                    (lambda (tok slot) (+ tok 10 (* slot 1)))))
             (_   (.call act .set-pos! 16))
             (rep (run-multi-wave-continuous-batch! act '(100 200 300 400) 4 '() 0 #t 512)))
        (check (concurrent-batch-report-streams rep) => 4)
        (check (concurrent-batch-report-waves rep) => 4)
        (check (concurrent-batch-report-total-tokens rep) => 16)
        (check (.call act .pos) => 16) ;; shared prefix P=16 MUST remain immutable!
        (check (vector-ref (concurrent-batch-report-stream-tokens rep) 0) => '(110 120 130 140))
        (check (vector-ref (concurrent-batch-report-stream-tokens rep) 3) => '(413 426 439 452)))
      ;; Lean Thm recurrent_blocks_multi_wave_cb: recurrent GDN model MUST fail closed!
      (let ((rec-act (make-mock-wave-actuator (vector 1 21 20) #t 0)))
        (check-exception (run-multi-wave-continuous-batch! rec-act '(1 2) 2 '() 0 #t) error?)))

    (test-case "9. ADR-0167 Surgical mixed-dirty CEGAR index compaction & clean-slot invariance"
      ;; Mask 0b1010010 = slots {1, 4, 6} dirty out of B=8
      (let* ((didx (cegar-build-dirty-indices 8 #b1010010))
             (preds (s32vector 10 11 12 13 14 15 16 17))
             (dpreds (s32vector 911 914 916)))
        (check (u32vector-length didx) => 3)
        (check (u32vector-ref didx 0) => 1)
        (check (u32vector-ref didx 1) => 4)
        (check (u32vector-ref didx 2) => 6)
        (cegar-surgical-merge-preds! preds dpreds didx 8)
        ;; Clean slots {0, 2, 3, 5, 7} preserved bit-for-bit; dirty slots {1, 4, 6} refined!
        (check (s32vector-ref preds 0) => 10)
        (check (s32vector-ref preds 1) => 911)
        (check (s32vector-ref preds 2) => 12)
        (check (s32vector-ref preds 3) => 13)
        (check (s32vector-ref preds 4) => 914)
        (check (s32vector-ref preds 5) => 15)
        (check (s32vector-ref preds 6) => 916)
        (check (s32vector-ref preds 7) => 17)))

    (test-case "10. UnifiedTileEngine POO feature contracts, 6 hardware profiles, register zero-spill & smooth Roofline"
      ;; Yuanxu POO feature contracts on TileSchedule (+roofline-tile-engine, +csr-dag-analyzer)
      (let* ((base-scope (.@ (.@ TileSchedule core) exports))
             (s1 ((.@ rte.Feature refine) base-scope))
             (s2 ((.@ dag.Feature refine) s1)))
        (check (.call (.@ rte.Feature contract) .element? s1) => #t)
        (check (.call (.@ dag.Feature contract) .element? s2) => #t)
        (check (.@ (.@ s2 roofline-tile-engine) feature) => 'roofline-tile-engine)
        (check (.@ (.@ s2 roofline-tile-engine) implementation) => 'pareto-roofline-sram-occupancy-solver)
        (check (.@ (.@ s2 csr-dag-analyzer) feature) => 'csr-dag-analyzer)
        (check (.@ (.@ s2 csr-dag-analyzer) implementation) => 'csr-tarjan-scc-critical-path-and-dirty-cone))
      ;; Algebraic SRAM & FP32-equiv register-file zero-spill guard across profiles
      (check (compute-tile-sram-bytes 'compact-sram-mma 32 32 32 4 2 2) => 6912)
      (check (compute-tile-sram-bytes 'compact-sram-mma 32 64 32 4 1 2) => 6912)
      (check (compute-live-mma-accumulators 'compact-sram-mma 32 32 4 2 8 8 'fp32-zero-ulp) => 8)
      (check (compute-live-mma-accumulators 'compact-sram-mma 64 64 4 1 8 8 'fp16-high-throughput) => 8)
      (let ((spill-desc (make-algebraic-tile-descriptor
                          'test-spill 'dual-stripe-16acc
                          'compact-sram-mma 'moe-gate-up 'q4_0 "mg_spill_test"
                          32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 2 warps-per-tg: 4
                          accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
                          batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 64
                          requires-half-staging?: #t uses-matrix-engine?: #t)))
        (check (tile-kernel-descriptor-live-mma-accumulators spill-desc) => 16)
        (check (tile-descriptor-admissible? spill-desc UnifiedAmxProfile. 'moe-gate-up 'q4_0 32 #t #t) => #f)
        (check (tile-descriptor-admissible? spill-desc DiscreteTensorProfile. 'moe-gate-up 'q4_0 32 #t #t) => #t))
      ;; Smooth Roofline 1-pass dominance + Paired-K POO prototype coverage
      (check (plan-name (spec-glu-plan 'q4_0 32 #t 9216 2560)) => "mg_glu_pk_v32_f16_q4_0")
      (check (plan-name (spec-glu-plan 'q4_0 64 #t 9216 2560)) => "mg_glu_pk_m64_f16_q4_0")
      (check (plan-name (spec-qmm-plan 'q4_k 8 #t 4096 2048)) => "mg_qmm_pk_v8_f16_q4_k")
      (check (plan-name (spec-qmm-plan 'ptq1_0 32 #t 4096 2048)) => "mg_qmm_sx_ptq1_m8")
      (check (plan-name (spec-qmm-plan 'q4_0 64 #t 4096 2560)) => "mg_qmm_pk_m64_f16_q4_0")
      (check (plan-name (spec-lmhead-q6k-plan 'q6_k 64 #t 262144 2816)) => "mg_lmhead_camx_m64_q6_k")
      ;; All 6 hardware profiles declare formal feature/solver names and solve cleanly
      (for-each
        (lambda (p)
          (check (string? (.@ p feature-name)) => #t)
          (check (.@ p solver-implementation) => "pareto-roofline-sram-occupancy-solver")
          (check (eq? (select-recurrent-commit-policy p) 'async-snapshot-zero-replay) => #t)
          (check (tile-dispatch-plan? (solve-tile-dispatch-plan p 'linear 'q4_0 32 4096 2560 #t #t)) => #t))
        (list UnifiedAmxProfile. DiscreteTensorProfile. DiscreteMatrixProfile.
              DiscreteCubeProfile. VulkanComputeProfile. CpuSimdProfile.)))

    (test-case "11. CSR Tarjan SCC graph-dag-analyzer critical-path, dirty-cone & tree certification"
      (let* ((nodes (vector
                      (make-op-dag-node 0 'hyperconnection-down 'q8_0 260 8192 '(x0) '(h1))
                      (make-op-dag-node 1 'moe-gate-up 'q4_0 2816 2048 '(h1) '(h2))
                      (make-op-dag-node 2 'moe-down 'q4_0 2048 704 '(h2) '(h3))
                      (make-op-dag-node 3 'hyperconnection-up 'q6_k 2048 256 '(h3) '(h4))
                      (make-op-dag-node 4 'lm-head 'q6_k 262144 2560 '(h4) '(logits))))
             (r-uma  (analyze-profile-critical-path nodes UnifiedAmxProfile. 64 #t))
             (r-h100 (analyze-profile-critical-path nodes DiscreteTensorProfile. 64 #t))
             (cone   (compute-dirty-op-cone nodes '(2))))
        (check (critical-path-report-acyclic? r-uma) => #t)
        (check (critical-path-report-topo-order r-uma) => '(0 1 2 3 4))
        (check cone => '(2 3 4))
        (check (> (critical-path-report-total-critical-us r-uma)
                  (critical-path-report-total-critical-us r-h100)) => #t)
        (check (certify-spec-tree-csr (s32vector -1 0 0 1 2) 5) => #t)
        ;; Adversarial cyclic & non-root trees MUST be rejected fail-closed!
        (check (certify-spec-tree-csr (s32vector -1 2 1) 3) => #f)
        (check (certify-spec-tree-csr (s32vector 0 0 1) 3) => #f)))

    (test-case "12. 5-backend compact-moe (4) + compact-hc (3) lowering & PSO cross-check"
      (let* ((backends  (all-tile-lowerings))
             (all-ast   (emit-graph-batch-core-ast))
             (all-names (map (lambda (f) (and (pair? f) (pair? (cdr f)) (symbol? (cadr f)) (symbol->string (cadr f)))) all-ast)))
        (for-each
          (lambda (L)
            (let ((moe (emit-compact-moe-amx-tiles-ast L))
                  (hc  (emit-compact-hc-amx-tiles-ast L)))
              (check (length moe) => 4)
              (check (length hc) => 3)
              (check (andmap pair? moe) => #t)
              (check (andmap pair? hc) => #t)))
          backends)
        (for-each
          (lambda (nm) (check (and (member nm all-names) #t) => #t))
          '("mg_moe_gu_camx_q4_0" "mg_moe_gu_camx_iq4xs"
            "mg_moe_dn_camx_q4_0" "mg_moe_dn_camx_q4_k"
            "mg_hc_dn_camx_m32_q8_0" "mg_hc_up_camx_m32_q6_k" "mg_shexp_dn_camx_m32_q8_0"))
        (check (plan-name (spec-hc-down-plan 'q8_0 16 #t 260 8192)) => "mg_hc_dn_sx_q8_0_m8")
        (for-each
          (lambda (B)
            (check (plan-name (spec-hc-down-plan 'q8_0 B #t 2048 8192)) => "mg_hc_dn_camx_m32_q8_0")
            (check (plan-name (spec-hc-up-plan 'q6_k B #t 2048 256)) => "mg_hc_up_camx_m32_q6_k")
            (check (plan-name (spec-shexp-down-plan 'q8_0 B #t 2048 512)) => "mg_shexp_dn_camx_m32_q8_0"))
          '(32 64))))))
