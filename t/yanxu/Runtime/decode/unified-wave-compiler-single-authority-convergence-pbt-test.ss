;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Unified Wave Compiler Convergence Verification Suite.
;;;
;;; Verifies via `Std.Testing` (`define-algorithm-spec` + `define-algorithm-test-suite`),
;;; exhaustive bit-exact 256B POD tape parity across all batch sizes and opcodes,
;;; `O-const` complexity laws, microbenchmarks, and six-actor concurrency stress:
;;;   1. Dyadic batch-equivalence lattice & tile-grid invariance (`1..64 -> 7 classes`).
;;;   2. Parametric `(pos0, B)` tape template patching bit-exact parity vs fresh encode.
;;;   3. Hoisted profile physics snapshot & monotonic `q4_0` `B=5..8` AMX selection.
;;;   4. Fused inline recurrent snapshot (`save-rec = 1`) eliminating standalone snap CB.
;;;   5. Full-capacity 64-token prefill chunk planner wave conservation & reduction.
;;;   6. Wait-free single-authority shared encoder binding, revision fence & exact-once close.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/decode/unified-wave-compiler
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/interface
        :tao3k/kontinuum/runtime/decode/features/unified-wave-compiler/types
        :tao3k/kontinuum/runtime/decode/features/unified-wave-compiler/objects
        :tao3k/kontinuum/runtime/decode/features/unified-wave-compiler/interface
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/objects)

(export UnifiedWaveCompilerSpec.
        unified-wave-compiler-pbt-test
        unified-wave-compiler-convergence-unit-test)

;; Helper: construct a 40-word op descriptor matching `device-program.ss` layout
(def (%mk-op kind bufs weights wtypes uparams fparams strides)
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! v 0 kind)
    (do ((i 0 (fx+ i 1))) ((fx= i 8))
      (u32vector-set! v (fx+ 1 i) #xFFFFFFFF)
      (u32vector-set! v (fx+ 9 i) #xFFFFFFFF))
    (let lp ((xs bufs) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 1 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs weights) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 9 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs wtypes) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 17 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs uparams) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 25 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs fparams) (i 0))
      (when (and (pair? xs) (fx< i 4))
        (u32vector-set! v (fx+ 33 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs strides) (i 0))
      (when (and (pair? xs) (fx< i 3))
        (u32vector-set! v (fx+ 37 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    v))

;; Synthetic dense + GDN + GQA + HC + PLE + LM_HEAD graph covering all non-MoE ops
(def %dense-gdn-ops
  (vector
    (%mk-op 0  '(0) '(0) '(2) '(2560 1) '(0) '(10240))
    (%mk-op 1  '(0 1) '(1) '(0) '(2560) '(1) '(10240))
    (%mk-op 2  '(1 2) '(2) '(0) '(2560) '(1) '(10240))
    (%mk-op 3  '(1 2 3) '(2 3) '(0 0) '(2560) '(1) '(10240))
    (%mk-op 4  '(1 2) '(4) '(2) '(9216 2560 0 1) '(0) '(10240))
    (%mk-op 4  '(1 2) '(5) '(8) '(2560 2560 1 1) '(0) '(10240))
    (%mk-op 4  '(1 2) '(6) '(0) '(32 2560 0 1) '(0) '(10240))
    (%mk-op 4  '(1 2) '(7) '(143) '(2560 2560 0 1) '(0) '(10240))
    (%mk-op 4  '(1 2) '(8) '(2) '(2560 2560 0 4) '(0) '(10240))
    (%mk-op 5  '(1 2) '(9 10) '(2 2) '(9216 2560 1) '(0) '(10240))
    (%mk-op 6  '(0 1 2 3 4) '(11 12 13) '(0 0 0) '(16 4 128 64 2048 0) '(1 2) '(10240))
    (%mk-op 7  '(0 1 2 3) '() '() '(16 4 128 2048 0) '(3) '(10240))
    (%mk-op 12 '(0 1) '(14) '(0) '(2560 4) '(1) '(10240))
    (%mk-op 13 '(0 1 2) '(15) '(8) '(256 2560 4) '(1) '(10240))
    (%mk-op 14 '(0 1 2) '(16) '(14) '(2560 256 4) '(0) '(10240))
    (%mk-op 15 '(0 1 2) '() '() '(2560 4) '(0) '(10240))
    (%mk-op 16 '(0 1 2 3) '(17 18 19 20) '(0 0 0 0) '(2560 32 4) '(1) '(4096 2048 2048))
    (%mk-op 17 '(0 1) '(21) '(0) '(8192) '(0) '(32768))
    (%mk-op 18 '(0) '() '() '(16 128) '(1) '(32768))
    (%mk-op 19 '(0 1 2 3) '(22 23 24) '(0 0 0) '(16 32 128 1) '(1) '(32768 128))
    (%mk-op 21 '(0 1) '() '() '(2560) '(1) '(10240))
    (%mk-op 22 '(0 1 2) '() '() '(1280 1280 2) '(0) '(10240))
    (%mk-op 22 '(0 1 2) '() '() '(2560 4 0) '(0) '(10240))
    (%mk-op 20 '(0 1 2 3 4 5) '(25) '(2) '(248320 2560) '(1) '(10240))))

;; Synthetic MoE graph covering ROUTER_TOPK, MOE_GU, MOE_DOWN_ACC, SHEXP_DOWN_ADD
(def %moe-ops
  (vector
    (%mk-op 8  '(0 1 2 3) '(0 1 2 3) '(0 0 0 0) '(2048 256 8 1) '(1) '(8192))
    (%mk-op 9  '(0 1 2) '(4 5) '(23 23) '(2048 512 8 1) '(0) '(8192))
    (%mk-op 10 '(0 1 2 3) '(6) '(12) '(2048 512 8) '(0) '(8192))
    (%mk-op 11 '(0 1 2) '(7) '(8) '(2048 512) '(0) '(8192))))

(def %shared-mock-pso-tbl (make-hash-table))
(def %shared-mock-next-id (box 10))
(def (%mock-resolve-pso lib fn sk ht tt hb b64)
  (let* ((k (list lib fn sk ht tt hb b64))
         (h (hash-get %shared-mock-pso-tbl k)))
    (or h (let ((id (unbox %shared-mock-next-id)))
            (set-box! %shared-mock-next-id (fx+ id 1))
            (hash-put! %shared-mock-pso-tbl k id)
            id))))

(def (%make-mock-encoder ops-vec save-rec-box gdn-ro-box)
  (let ((rt-bufs (vector 100 101 102 103
                         (vector 200) (vector 201)
                         (vector 202 203 204)
                         (list (vector 300 301 #f) (vector 302 303 #t)))))
    (new-graph-tape-encoder
      (vector-length ops-vec)
      (lambda (idx out)
        (let ((src (vector-ref ops-vec idx)))
          (do ((i 0 (fx+ i 1))) ((fx= i +gpu-op-meta-u32s+))
            (u32vector-set! out i (u32vector-ref src i)))
          0))
      %mock-resolve-pso
      (lambda (_tape _nd _mark) 0)
      (lambda (ws4)
        (u32vector-set! ws4 0 (unbox save-rec-box))
        (u32vector-set! ws4 1 (unbox gdn-ro-box))
        (u32vector-set! ws4 2 1)
        (u32vector-set! ws4 3 1)
        0)
      DispatchPolicy.
      (lambda () rt-bufs))))

;; Pre-warmed hot template for `O-const` microbenchmark
(def %bench-sr (box 0))
(def %bench-ro (box 0))
(def %bench-enc (%make-mock-encoder %dense-gdn-ops %bench-sr %bench-ro))
(graph-tape-compile-or-patch-range! %bench-enc 0 (vector-length %dense-gdn-ops) 8 10 #t 0)

(.def (UnifiedWaveCompilerBenchEngine. @ [AlgorithmEngineBase.])
  feature-name: 'unified-wave-compiler
  execute: (lambda (_input)
             (let-values (((u nd _sr)
                           (graph-tape-compile-or-patch-range!
                             %bench-enc 0 (vector-length %dense-gdn-ops) 6 42 #t 0)))
               (and (u8vector? u) (fx> nd 0)))))

(define-algorithm-spec UnifiedWaveCompilerSpec. [AlgorithmVerificationSpec.]
  (engine: UnifiedWaveCompilerBenchEngine.)
  (feature: 'unified-wave-compiler)

  (properties
    (property "dyadic-batch-lattice-partition-idempotence-and-grid-invariance"
      (spec)
      (trials: 64)
      (seed: 1041)
      ((b (gen-fixnum-range 1 64)))
      (let* ((c   (dyadic-batch-class b))
             (lo  (dyadic-class-lower c))
             (idx (dyadic-class-index c)))
        (and (dyadic-class? c)
             (fx= (dyadic-batch-class c) c)
             (fx>= b lo)
             (fx<= b c)
             (fx>= idx 0)
             (fx< idx +uwc-dyadic-class-count+)
             (fx= (uwc-ceil-div b c) 1)
             (or (fx= c 1)
                 (fx= (uwc-ceil-div b (fxquotient c 2)) 2)))))

    (property "full-capacity-prefill-chunk-conservation-and-wave-dominance"
      (spec)
      (trials: 64)
      (seed: 1042)
      ((n (gen-fixnum-range 0 512)))
      (let* ((p64 (plan-prefill-chunks n 64))
             (p32 (plan-prefill-chunks n 32))
             (sum (let lp ((xs p64) (acc 0)) (if (null? xs) acc (lp (cdr xs) (fx+ acc (car xs))))))
             (all-ok? (let lp ((xs p64))
                        (or (null? xs)
                            (and (fx>= (car xs) 1) (fx<= (car xs) 64) (lp (cdr xs)))))))
        (and (fx= sum n)
             all-ok?
             (fx= (length p64) (prefill-wave-count n 64))
             (fx<= (length p64) (length p32)))))

    (property "parametric-template-patch-bit-exact-across-random-pos-and-batch"
      (spec)
      (trials: 48)
      (seed: 1043)
      ((b1   (gen-fixnum-range 1 64))
       (b2   (gen-fixnum-range 1 64))
       (pos1 (gen-fixnum-range 0 1024))
       (pos2 (gen-fixnum-range 0 1024)))
      (let* ((sr-b (box 0)) (ro-b (box 0))
             (ec (%make-mock-encoder %dense-gdn-ops sr-b ro-b))
             (ef (%make-mock-encoder %dense-gdn-ops sr-b ro-b))
             (nops (vector-length %dense-gdn-ops)))
        (graph-tape-compile-or-patch-range! ec 0 nops b1 pos1 #t 0)
        (let-values (((u-cached nd-c _s)
                      (graph-tape-compile-or-patch-range! ec 0 nops b2 pos2 #t 0)))
          (let* ((nd-f (graph-tape-encode-range! ef 0 nops b2 pos2 #t 0))
                 (nb   (fx* nd-f +gpu-disp-bytes+))
                 (u-fresh (make-u8vector nb 0)))
            (subu8vector-move! (graph-tape-encoder-tape-u8 ef) 0 nb u-fresh 0)
            (and (fx= nd-c nd-f)
                 (fx= (u8vector-length u-cached) nb)
                 (equal? u-cached u-fresh))))))

    (property "shared-encoder-cell-single-authority-and-revision-fence"
      (spec)
      (trials: 48)
      (seed: 1044)
      ((b1 (gen-fixnum-range 1 64))
       (b2 (gen-fixnum-range 1 64)))
      (let* ((cell (create-shared-encoder-cell 'pbt-cell))
             (e1   (shared-encoder-cell-get-or-bind! cell (lambda () 'enc-alpha)))
             (e2   (shared-encoder-cell-get-or-bind! cell (lambda () 'enc-beta)))
             (c1   (shared-encoder-cell-record-compile! cell b1))
             (c2   (shared-encoder-cell-record-compile! cell b2))
             (r1   (shared-encoder-cell-invalidate-policy! cell))
             (t1   (shared-encoder-cell-telemetry cell))
             (cl1  (shared-encoder-cell-close! cell))
             (cl2  (shared-encoder-cell-close! cell))
             (e3   (shared-encoder-cell-get-or-bind! cell (lambda () 'enc-gamma))))
        (and (eq? e1 'enc-alpha)
             (eq? e2 'enc-alpha)
             (fx>= c1 1) (fx<= c1 7)
             (fx>= c2 c1) (fx<= c2 7)
             (fx= r1 1)
             (fx= (cdr (assq 'compiled-classes t1)) 0)
             (fx= (cdr (assq 'bind-creates t1)) 1)
             (eq? cl1 #t)
             (eq? cl2 #f)
             (eq? e3 #f)))))

  (complexity
    (law "parametric-template-patch-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (let-values (((u nd _sr)
                      (graph-tape-compile-or-patch-range!
                        %bench-enc 0 (vector-length %dense-gdn-ops) 6 42 #t 0)))
          (and (u8vector? u) (fx> nd 0))))))

  (benchmarks
    (benchmark "parametric-template-in-place-patch"
      (spec)
      (iters: 20000)
      (warmup: 1000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (graph-tape-compile-or-patch-range!
          %bench-enc 0 (vector-length %dense-gdn-ops) 6 100 #t 0)))))

(define-algorithm-test-suite unified-wave-compiler-pbt-test
  "Single-Authority Unified Wave Compiler Convergence"
  UnifiedWaveCompilerSpec.)

(def (%spawn-and-join thunks)
  (let ((ts (map spawn thunks)))
    (map thread-join! ts)))

(def (%all-ok? xs)
  (let lp ((r xs))
    (or (null? r) (and (car r) (lp (cdr r))))))

(def unified-wave-compiler-convergence-unit-test
  (test-suite "Single-Authority Unified Wave Compiler Convergence"

    (test-case "1. Yuanxu Feature (decode +unified-wave-compiler) contract & authority binding"
      (check (element? DecodeUnifiedWaveCompilerContract UnifiedWaveCompilerCoordinator.) => #t)
      (check (element? AlgorithmContract UnifiedWaveCompilerCoordinator.) => #t)
      (check (and (memq 'unified-wave-compiler (.@ DecodeEngine features)) #t) => #t)
      (check (eq? (.@ Feature refine) EnableDecodeUnifiedWaveCompiler) => #t)
      (check (eq? (.@ Feature contract) DecodeUnifiedWaveCompilerFeatureContract) => #t)
      (let* ((base (.o registered-decode-strategies: (lambda () '())
                       resolve-decode-strategy: (lambda (_s) #f)
                       entropy-governed-wave-width: (lambda (_a _b _c _d) 1)
                       run-decode-lossless-parity-check: (lambda (_s) #f)))
             (refined (EnableDecodeUnifiedWaveCompiler base))
             (exports (.@ refined unified-wave-compiler)))
        (check (element? DecodeUnifiedWaveCompilerFeatureContract refined) => #t)
        (check (element? DecodeEngineScopeType refined) => #t)
        (check (.@ exports feature) => 'decode-unified-wave-compiler)
        (check (.@ exports implementation) => 'single-authority-parametric-tape-compiler)
        (check (cdr (assq 'max-dyadic-classes ((.@ exports summary)))) => 7)
        (check (cdr (assq 'prefill-chunk-cap ((.@ exports summary)))) => 64)))

    (test-case "2. Exhaustive bit-exact 256B POD tape parity across ALL B=1..64 (dense+GDN+HC+PLE & MoE)"
      ;; Dense + GDN + GQA + HC + PLE + LM_HEAD: ALL 64 batch sizes in <= 7 cached templates!
      (for-each
        (lambda (sr-mode)
          (let* ((sr-b (box sr-mode)) (ro-b (box 0))
                 (ec (%make-mock-encoder %dense-gdn-ops sr-b ro-b))
                 (ef (%make-mock-encoder %dense-gdn-ops sr-b ro-b))
                 (nops (vector-length %dense-gdn-ops)))
            (do ((b 64 (fx- b 1))) ((fx< b 1))
              (let ((pos (fx* b 7)))
                (let-values (((uc ndc _s) (graph-tape-compile-or-patch-range! ec 0 nops b pos #t 0)))
                  (let* ((ndf (graph-tape-encode-range! ef 0 nops b pos #t 0))
                         (nb  (fx* ndf +gpu-disp-bytes+))
                         (uf  (make-u8vector nb 0)))
                    (subu8vector-move! (graph-tape-encoder-tape-u8 ef) 0 nb uf 0)
                    (check ndc => ndf)
                    (check (equal? uc uf) => #t)))))
            (let ((st (graph-tape-cache-stats ec)))
              (check (fx<= (.@ st cached-tapes) 7) => #t)
              (check (fx>= (.@ st hits) 57) => #t))))
        '(0 1))
      ;; MoE graph (`ROUTER_TOPK`, `MOE_GU`, `MOE_DOWN_ACC`, `SHEXP_DOWN_ADD`): B=1..64 bit-exact!
      (let* ((sr-b (box 0)) (ro-b (box 0))
             (ec (%make-mock-encoder %moe-ops sr-b ro-b))
             (ef (%make-mock-encoder %moe-ops sr-b ro-b))
             (nops (vector-length %moe-ops)))
        (do ((b 64 (fx- b 1))) ((fx< b 1))
          (let-values (((uc ndc _s) (graph-tape-compile-or-patch-range! ec 0 nops b (fx* b 3) #f 0)))
            (let* ((ndf (graph-tape-encode-range! ef 0 nops b (fx* b 3) #f 0))
                   (nb  (fx* ndf +gpu-disp-bytes+))
                   (uf  (make-u8vector nb 0)))
              (subu8vector-move! (graph-tape-encoder-tape-u8 ef) 0 nb uf 0)
              (check ndc => ndf)
              (check (equal? uc uf) => #t))))
        ;; 7 dyadic classes + 1 exact B=3 split for MoE narrow router = <= 8 templates
        (check (fx<= (.@ (graph-tape-cache-stats ec) cached-tapes) 8) => #t)))

    (test-case "3. Hoisted profile physics snapshot exactness & uniform q4_0 B=5..8 AMX selection"
      (let ((snap (snapshot-profile-physics UnifiedAmxProfile.)))
        (check (profile-physics-snapshot? snap) => #t)
        (for-each
          (lambda (d)
            (check (= (tile-descriptor-predict-us d UnifiedAmxProfile. 8 2560 9216)
                      (tile-descriptor-predict-us d snap 8 2560 9216)) => #t))
          +unified-tile-descriptors+))
      (flush-graph-dispatch-spec-cache!)
      (for-each
        (lambda (b)
          (check (plan-name (spec-qmm-plan 'q4_0 b #t 2560 9216)) => "mg_qmm_cbn_m8_q4_0")
          (check (plan-name (spec-qmm-plan 'q4_0 b #t 9216 2560)) => "mg_qmm_cbn_m8_q4_0"))
        '(5 6 7 8))
      (for-each
        (lambda (b)
          (check (plan-name (spec-qmm-plan 'q4_0 b #t 2560 9216)) => "mg_qmm_pk_v32_f16_q4_0"))
        '(17 23 32))
      (for-each
        (lambda (b)
          (check (plan-name (spec-qmm-plan 'q4_0 b #t 2560 9216)) => "mg_qmm_pk_m64_f16_q4_0"))
        '(33 44 56 64)))

    (test-case "4. Fused inline recurrent snapshot eliminates standalone snap CB on save-rec=1"
      ;; Verify encoder emits inline snapshot blits at op 0 when save-rec=1
      (let* ((sr0 (box 0)) (ro0 (box 0))
             (e0 (%make-mock-encoder %dense-gdn-ops sr0 ro0))
             (nd0 (graph-tape-encode-range! e0 0 (vector-length %dense-gdn-ops) 4 0 #t 0))
             (sr1 (box 1)) (ro1 (box 0))
             (e1 (%make-mock-encoder %dense-gdn-ops sr1 ro1))
             (nd1 (graph-tape-encode-range! e1 0 (vector-length %dense-gdn-ops) 4 0 #t 0)))
        ;; save-rec=1 emits 2 inline snap blits + 3 PLE input blits + 2 GDN input blits = +7 dispatches
        (check (fx= (fx- nd1 nd0) 7) => #t))
      ;; Verify tree verify skips standalone recur-snap-fn when inline-snap? = #t
      (let* ((st    (.call EmmuKvLinearChain. .make-state 256))
             (toks  (s32vector 10 20 30 40))
             (pars  (s32vector -1 0 1 2))
             (out   (make-s32vector 4 0))
             (meta4 (make-u32vector 4 0))
             (pos-b (box 12))
             (snaps (box 0))
             (fused (box 0)))
        ;; Full accept: 0 standalone snapshots, 0 replay!
        (let-values (((na nf)
                      (.call EmmuKvLinearChain. .verify-on-actuator!
                        st toks pars #f 4 0 0.0 1 out meta4
                        (lambda (_tk n _lm _akb _pl preds m4)
                          (s32vector-set! preds 0 20) (s32vector-set! preds 1 30)
                          (s32vector-set! preds 2 40) (s32vector-set! preds 3 50)
                          (u32vector-set! m4 0 0) (set-box! pos-b (fx+ (unbox pos-b) n)) 0)
                        (lambda (_pl) 0)
                        (lambda (np) (set-box! pos-b np))
                        (lambda () (unbox pos-b))
                        (lambda () #t)
                        (lambda () (set-box! snaps (fx+ (unbox snaps) 1)) 0)
                        (lambda () 0)
                        (lambda (_n) 0)
                        (lambda (_t _tp _sd) (values 20 0))
                        #t
                        (lambda (n) (set-box! fused (fx+ (unbox fused) n)) 0)
                        #t #t)))
          (check na => 4) (check nf => 0)
          (check (unbox pos-b) => 16)
          (check (unbox snaps) => 0)
          (check (unbox fused) => 0))
        ;; Partial accept: 0 standalone snapshots, 1 fused restore+replay(2)!
        (let-values (((na nf)
                      (.call EmmuKvLinearChain. .verify-on-actuator!
                        st toks pars #f 4 0 0.0 1 out meta4
                        (lambda (_tk n _lm _akb _pl preds m4)
                          (s32vector-set! preds 0 20) (s32vector-set! preds 1 99)
                          (s32vector-set! preds 2 40) (s32vector-set! preds 3 50)
                          (u32vector-set! m4 0 0) (set-box! pos-b (fx+ (unbox pos-b) n)) 0)
                        (lambda (_pl) 0)
                        (lambda (np) (set-box! pos-b np))
                        (lambda () (unbox pos-b))
                        (lambda () #t)
                        (lambda () (set-box! snaps (fx+ (unbox snaps) 1)) 0)
                        (lambda () 0)
                        (lambda (_n) 0)
                        (lambda (_t _tp _sd) (values 20 0))
                        #t
                        (lambda (n) (set-box! fused (fx+ (unbox fused) n)) 0)
                        #t #t)))
          (check na => 2) (check nf => 0)
          (check (unbox pos-b) => 18)
          (check (unbox snaps) => 0)
          (check (unbox fused) => 2))))

    (test-case "5. Full-capacity 64-token prefill wave reduction (17 -> 10 across 5 turns)"
      (check (plan-prefill-chunks 151 64) => '(64 64 23))
      (check (plan-prefill-chunks 79 64)  => '(64 15))
      (check (plan-prefill-chunks 56 64)  => '(56))
      (check (plan-prefill-chunks 44 64)  => '(44))
      (check (plan-prefill-chunks 135 64) => '(64 64 7))
      (let ((w64 (apply + (map (lambda (n) (prefill-wave-count n 64)) '(151 79 56 44 135))))
            (w32 (apply + (map (lambda (n) (prefill-wave-count n 32)) '(151 79 56 44 135)))))
        (check w64 => 10)
        (check w32 => 17)))

    (test-case "6. 6-Actor concurrent stress over shared-encoder-cell binding, invalidation & close"
      (let* ((cell    (create-shared-encoder-cell 'stress-shared-cell))
             (creates (make-atomic-fxbox 0))
             (res     (%spawn-and-join
                        (list
                          ;; Actors 1..3: concurrent get-or-bind! + record-compile!
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 500) (not ok?)) ok?
                                (let* ((e (shared-encoder-cell-get-or-bind!
                                            cell (lambda ()
                                                   (atomic-fxbox-fetch-add! creates 1 (memory-order relaxed))
                                                   'canonical-encoder)))
                                       (c (shared-encoder-cell-record-compile! cell (fx+ 1 (fxmodulo i 64)))))
                                  (lp (fx+ i 1) (and (eq? e 'canonical-encoder) (fx<= c 7)))))))
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 500) (not ok?)) ok?
                                (let* ((e (shared-encoder-cell-get-or-bind!
                                            cell (lambda ()
                                                   (atomic-fxbox-fetch-add! creates 1 (memory-order relaxed))
                                                   'canonical-encoder)))
                                       (c (shared-encoder-cell-record-compile! cell (fx+ 1 (fxmodulo (fx* i 7) 64)))))
                                  (lp (fx+ i 1) (and (eq? e 'canonical-encoder) (fx<= c 7)))))))
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 500) (not ok?)) ok?
                                (let* ((e (shared-encoder-cell-get-or-bind!
                                            cell (lambda ()
                                                   (atomic-fxbox-fetch-add! creates 1 (memory-order relaxed))
                                                   'canonical-encoder)))
                                       (tel (shared-encoder-cell-telemetry cell)))
                                  (lp (fx+ i 1) (and (eq? e 'canonical-encoder)
                                                     (fx<= (cdr (assq 'compiled-classes tel)) 7)))))))
                          ;; Actors 4..5: concurrent policy & library invalidations
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 80) (not ok?)) ok?
                                (let ((r (shared-encoder-cell-invalidate-policy! cell)))
                                  (lp (fx+ i 1) (fx>= r 1))))))
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 80) (not ok?)) ok?
                                (let ((r (shared-encoder-cell-invalidate-library! cell)))
                                  (lp (fx+ i 1) (fx>= r 1))))))
                          ;; Actor 6: telemetry observer verifying invariant
                          (lambda ()
                            (let lp ((i 0) (ok? #t))
                              (if (or (fx>= i 400) (not ok?)) ok?
                                (let ((tel (shared-encoder-cell-telemetry cell)))
                                  (lp (fx+ i 1)
                                      (and (fx<= (cdr (assq 'compiled-classes tel)) 7)
                                           (fx<= (cdr (assq 'bind-creates tel)) 1)))))))))))
        (check (%all-ok? res) => #t)
        (check (atomic-fxbox-ref creates (memory-order acquire)) => 1)
        ;; Exact-once concurrent close race across 6 actors
        (let* ((close-wins (make-atomic-fxbox 0))
               (c-res (%spawn-and-join
                        (map (lambda (_)
                               (lambda ()
                                 (when (shared-encoder-cell-close! cell)
                                   (atomic-fxbox-fetch-add! close-wins 1 (memory-order relaxed)))
                                 (shared-encoder-cell-closed? cell)))
                             '(1 2 3 4 5 6)))))
          (check (%all-ok? c-res) => #t)
          (check (atomic-fxbox-ref close-wins (memory-order acquire)) => 1)
          (check (shared-encoder-cell-get-or-bind! cell (lambda () 'late)) => #f))))))
