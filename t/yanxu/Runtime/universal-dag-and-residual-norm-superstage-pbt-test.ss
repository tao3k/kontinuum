;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 & Pure-PBT Verification Suite for Universal
;;; Profitability-Gated Concurrent-DAG Tape Compilation, 23-Opcode Hazard
;;; Algebra, and Layer-Boundary Cross-Op Super-Stage Fusion
;;; (`mg_residual_add_rmsnorm_b` & `mg_rmsnorm_add_rmsnorm_b`).

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le u8-ref-u32-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-tape-concurrent? dag-nodes-conflict? dag-remap-batch-quads
                 dag-compile-segmented-concurrent-template!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
                 crucible-seed-f32-vec)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack)

(export universal-dag-and-residual-norm-superstage-pbt-test)

(def +eps-bits+   #x358637BD) ;; 1e-6f
(def +one-bits+   #x3F800000) ;; 1.0f
(def +half-bits+  #x3F000000) ;; 0.5f

(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))

(def (%read-f32 prog bid n)
  (def out (make-f32vector n 0.0))
  (gpu-prog-read-f32! prog bid 0 out n)
  out)

(def (%write-f32! prog bid v)
  (gpu-prog-write-f32! prog bid 0 v (f32vector-length v)))

(def (%max-abs-err a b)
  (def n (f32vector-length a))
  (let lp ((i 0) (m 0.0))
    (if (fx>= i n)
      m
      (let ((d (abs (- (f32vector-ref a i) (f32vector-ref b i)))))
        (lp (fx+ i 1) (if (> d m) d m))))))

(def (%submit-and-wait! prog tape nd)
  (def tk (gpu-prog-submit-tape! prog tape nd))
  (gpu-prog-wait-ticket! prog tk)
  (gpu-prog-release-tickets! prog))

(def (%median-us samples)
  (def (ins x xs)
    (if (or (null? xs) (<= x (car xs))) (cons x xs) (cons (car xs) (ins x (cdr xs)))))
  (def sorted (let lp ((xs samples) (acc '())) (if (null? xs) acc (lp (cdr xs) (ins (car xs) acc)))))
  (list-ref sorted (quotient (length sorted) 2)))

(def (%mk-op kind b0 b1 b2 b3 w0 w1 dt0 u0 u1 u2 (u3 0) (f0 +eps-bits+) (s0 0))
  (def v (make-u32vector +gpu-op-meta-u32s+ 0))
  (u32vector-set! v 0 kind)
  (u32vector-set! v 1 b0)
  (u32vector-set! v 2 b1)
  (u32vector-set! v 3 b2)
  (u32vector-set! v 4 b3)
  (u32vector-set! v 5 +gpu-buf-none+)
  (u32vector-set! v 6 +gpu-buf-none+)
  (u32vector-set! v 9 w0)
  (u32vector-set! v 10 w1)
  (u32vector-set! v 11 +gpu-buf-none+)
  (u32vector-set! v 12 +gpu-buf-none+)
  (u32vector-set! v 17 dt0)
  (u32vector-set! v 25 u0)
  (u32vector-set! v 26 u1)
  (u32vector-set! v 27 u2)
  (u32vector-set! v 28 u3)
  (u32vector-set! v 33 f0)
  (u32vector-set! v 37 s0)
  v)

(def (%mk-mock-encoder ops-vec pso-ht submitted-box)
  (def n (vector-length ops-vec))
  (new-graph-tape-encoder
    n
    (lambda (i dst)
      (def src (vector-ref ops-vec i))
      (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
        (u32vector-set! dst k (u32vector-ref src k))))
    (lambda (_slot name . _rest)
      (or (hash-get pso-ht name) 10))
    (lambda (tape nd _flags)
      (def cp (make-u8vector (fx* nd +gpu-disp-bytes+) 0))
      (subu8vector-move! tape 0 (fx* nd +gpu-disp-bytes+) cp 0)
      (set-box! submitted-box (cons cp nd))
      0)
    (lambda (ws)
      (do ((i 0 (fx+ i 1))) ((fx>= i 4)) (u32vector-set! ws i 0)))
    DispatchPolicy.
    (lambda () (vector 90 91 92 93 94 95 96 97 98))))

(def universal-dag-and-residual-norm-superstage-pbt-test
  (test-suite "Universal Concurrent-DAG Compiler & Residual/Norm Super-Stage Fusion"

    ;; ========================================================================
    ;; G1: Universal Concurrent-DAG Adoption, Complete 23-Op Hazard Algebra,
    ;;     and Fail-Closed Serial-Chain Rejection
    ;; ========================================================================
    (test-case "G1: Hybrid-GDN + GQA + Par-MoE concurrent-DAG barrier reduction & serial-chain guard"
      ;; 1A. Hybrid-GDN + GQA multi-layer graph:
      ;;     Layer 0 (GDN): RMSNORM -> 4-way parallel (qkv ∥ gate ∥ beta ∥ alpha) ->
      ;;       2-way parallel (concat1 ∥ concat2) -> GDN_CONV -> GDN_L2 -> GDN_REC ->
      ;;       ssm_out -> RESIDUAL_ADD -> RMSNORM -> GLU -> DOWN -> RESIDUAL_ADD -> RMSNORM
      ;;     Layer 1 (GQA): 3-way parallel (Q ∥ K ∥ V) -> QKV_PREP -> GQA -> out ->
      ;;       RMSNORM_ADD -> RMSNORM
      (let* ((ops (vector
                    ;; Layer 0 (GDN)
                    (%mk-op 1  1 2 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)        ;; 0: RMSNORM b1->b2
                    (%mk-op 4  2 3 +gpu-buf-none+ +gpu-buf-none+ 11 +gpu-buf-none+ 2 4096 2048 0)     ;; 1: qkv  b2->b3
                    (%mk-op 4  2 4 +gpu-buf-none+ +gpu-buf-none+ 12 +gpu-buf-none+ 2 2048 2048 0)     ;; 2: gate b2->b4
                    (%mk-op 4  2 5 +gpu-buf-none+ +gpu-buf-none+ 13 +gpu-buf-none+ 0 32   2048 0)     ;; 3: beta b2->b5
                    (%mk-op 4  2 6 +gpu-buf-none+ +gpu-buf-none+ 14 +gpu-buf-none+ 0 32   2048 0)     ;; 4: alph b2->b6
                    (%mk-op 22 3 4 7              +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 4096 2048 2) ;; 5: concat1 b3,b4->b7
                    (%mk-op 22 5 6 8              +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 32   32   2) ;; 6: concat2 b5,b6->b8
                    (%mk-op 17 7 20 +gpu-buf-none+ +gpu-buf-none+ 15 +gpu-buf-none+ 0 4096 0 0 0 +eps-bits+ 16) ;; 7: GDN_CONV
                    (%mk-op 18 7 +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 16 128 0 0 +eps-bits+ 16) ;; 8: GDN_L2
                    (%mk-op 19 7 8 21 9           16 17 0 16 16 128 1)                                ;; 9: GDN_REC
                    (%mk-op 4  9 10 +gpu-buf-none+ +gpu-buf-none+ 18 +gpu-buf-none+ 2 2048 2048 0)    ;; 10: ssm_out b9->b10
                    (%mk-op 21 1 10 +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 2048 0 0 0 +one-bits+) ;; 11: RESIDUAL_ADD b1+=b10
                    (%mk-op 1  1 2 +gpu-buf-none+ +gpu-buf-none+ 19 +gpu-buf-none+ 0 2048 0 0)        ;; 12: RMSNORM b1->b2
                    ;; Layer 1 (GQA + QKV parallel)
                    (%mk-op 4  2 11 +gpu-buf-none+ +gpu-buf-none+ 20 +gpu-buf-none+ 2 2048 2048 0)    ;; 13: Q b2->b11
                    (%mk-op 4  2 12 +gpu-buf-none+ +gpu-buf-none+ 21 +gpu-buf-none+ 2 512  2048 0)    ;; 14: K b2->b12
                    (%mk-op 4  2 13 +gpu-buf-none+ +gpu-buf-none+ 22 +gpu-buf-none+ 2 512  2048 0)    ;; 15: V b2->b13
                    (%mk-op 6  11 12 13 22        23 24 0 16 4 128 128)                               ;; 16: QKV_PREP
                    (%mk-op 7  11 22 23 14        +gpu-buf-none+ +gpu-buf-none+ 0 16 4 128 0)         ;; 17: GQA_ATTN
                    (%mk-op 4  14 10 +gpu-buf-none+ +gpu-buf-none+ 25 +gpu-buf-none+ 2 2048 2048 0)   ;; 18: attn_out b14->b10
                    (%mk-op 2  10 1 +gpu-buf-none+ +gpu-buf-none+ 26 +gpu-buf-none+ 0 2048 0 0)       ;; 19: RMSNORM_ADD b10->b1
                    (%mk-op 1  1 2 +gpu-buf-none+ +gpu-buf-none+ 27 +gpu-buf-none+ 0 2048 0 0)))      ;; 20: RMSNORM b1->b2
             (pso-ht (hash ("mg_residual_add_rmsnorm_b" 201)
                           ("mg_rmsnorm_add_rmsnorm_b"  202)
                           ("mg_gdn_conv1d_silu_l2norm_b" 203)))
             (sub    (box #f))
             (enc    (%mk-mock-encoder ops pso-ht sub))
             (stk    (create-c4-rewriter-stack))
             (bank   (c4-rewriter-stack-attach-superstage! stk enc)))
        ;; Verify C4 stack auto-attached superstage bank with all 3 new/existing patterns
        (check (superstage-fusion-bank? bank) => #t)
        (check (superstage-fusion-bank-plan-gdn-conv-l2 bank) => 1)
        (check (superstage-fusion-bank-plan-residual-add-rms bank) => 1)
        (check (superstage-fusion-bank-plan-rmsnorm-add-rms bank) => 1)
        ;; Submit via `graph-tape-submit-range-raw!` -> MUST compile to Concurrent-DAG!
        (graph-tape-submit-range-raw! enc 0 (vector-length ops) 4 12 0 0)
        (let* ((res   (unbox sub))
               (tape  (car res))
               (nd    (cdr res))
               (stats (graph-tape-dag-stats enc))
               (saved (cdr (assq 'barriers-saved stats)))
               (emit  (cdr (assq 'barriers-emitted stats))))
          (check (dag-tape-concurrent? tape nd) => #t)
          (check (cdr (assq 'conc-adopted stats)) => 1)
          (check (>= saved 6) => #t) ;; 3 (qkv/gate/beta/alpha) + 1 (concat1∥concat2) + 2 (Q∥K∥V) = 6+ saved!
          (check (> (* saved 100) (* (+ emit saved 1) 30)) => #t)
          ;; Second call with changed `pos0=77, B=3` hits cached concurrent template!
          (graph-tape-submit-range-raw! enc 0 (vector-length ops) 3 77 0 0)
          (let ((st2 (graph-tape-dag-stats enc)))
            (check (cdr (assq 'conc-hits st2)) => 1)
            (check (cdr (assq 'conc-compiles st2)) => 1)))
        ;; 1B. Pure serial chain MUST be rejected fail-closed (`conc? = #f`, 0 barriers!)
        (let* ((ser-ops (vector
                          (%mk-op 1 1 2 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)
                          (%mk-op 4 2 1 +gpu-buf-none+ +gpu-buf-none+ 11 +gpu-buf-none+ 2 2048 2048 0)
                          (%mk-op 1 1 2 +gpu-buf-none+ +gpu-buf-none+ 12 +gpu-buf-none+ 0 2048 0 0)
                          (%mk-op 4 2 1 +gpu-buf-none+ +gpu-buf-none+ 13 +gpu-buf-none+ 2 2048 2048 0)))
               (ser-sub (box #f))
               (ser-enc (%mk-mock-encoder ser-ops (make-hash-table) ser-sub)))
          (graph-tape-submit-range-raw! ser-enc 0 4 4 0 0 0)
          (let* ((res   (unbox ser-sub))
                 (stats (graph-tape-dag-stats ser-enc)))
            (check (dag-tape-concurrent? (car res) (cdr res)) => #f)
            (check (cdr (assq 'serial-fallbacks stats)) => 1)
            (check (cdr (assq 'barriers-emitted stats)) => 0)))
        ;; 1C. Exact 23-opcode non-conflict check: `GLU_LINEAR(5)` ∥ direct AND indirect `MOE_GU(9)`!
        (let* ((par-direct (vector
                             (%mk-op 5 1 2 +gpu-buf-none+ +gpu-buf-none+ 10 11 2 1024 2048 0)
                             (%mk-op 9 1 3 4 +gpu-buf-none+ 12 #xFFFFFFFF 2 2048 512 8)))
               (par-indir  (vector
                             (%mk-op 5 1 2 +gpu-buf-none+ +gpu-buf-none+ 10 11 2 1024 2048 0)
                             (%mk-op 9 1 3 4 +gpu-buf-none+ 12 13 2 2048 512 8)))
               (enc-d (%mk-mock-encoder par-direct (make-hash-table) (box #f)))
               (enc-i (%mk-mock-encoder par-indir  (make-hash-table) (box #f))))
          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc-d 0 2 1 0 #f 0)))
            (def nodes (graph-tape-dag-lookup tu8))
            (check (fx= nd 2) => #t)
            (check (dag-nodes-conflict? (vector-ref nodes 0) (vector-ref nodes 1)) => #f))
          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc-i 0 2 1 0 #f 0)))
            (def nodes (graph-tape-dag-lookup tu8))
            (check (fx= nd 3) => #t)
            (check (dag-nodes-conflict? (vector-ref nodes 0) (vector-ref nodes 1)) => #f)
            (check (dag-nodes-conflict? (vector-ref nodes 0) (vector-ref nodes 2)) => #f)))))

    ;; ========================================================================
    ;; G2: Exact Patch Bijection (`p0`, `p1`, `bt-quads`) Under Reordering
    ;; ========================================================================
    (test-case "G2: Exact pos0 & dyadic batch-quad patch bijection across concurrent reordering"
      (let* ((ops (vector
                    (%mk-op 1 1 2 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)
                    (%mk-op 4 2 3 +gpu-buf-none+ +gpu-buf-none+ 11 +gpu-buf-none+ 2 2048 2048 0)
                    (%mk-op 4 2 4 +gpu-buf-none+ +gpu-buf-none+ 12 +gpu-buf-none+ 2 512  2048 0)
                    (%mk-op 4 2 5 +gpu-buf-none+ +gpu-buf-none+ 13 +gpu-buf-none+ 2 512  2048 0)
                    (%mk-op 6 3 4 5 20 14 15 0 16 4 128 128)))
             (sub-c (box #f))
             (sub-s (box #f))
             (enc-c (%mk-mock-encoder ops (make-hash-table) sub-c))
             (enc-s (%mk-mock-encoder ops (make-hash-table) sub-s)))
        ;; Warm at B=4, pos0=5 then test dyadic patching at B=3, pos0=123
        (graph-tape-submit-range-raw! enc-c 0 5 4 5 0 0)
        (graph-tape-submit-range-raw! enc-c 0 5 3 123 0 0)
        (parameterize ((*graph-tape-enable-concurrent-dag* #f))
          (graph-tape-submit-range-raw! enc-s 0 5 4 5 0 0)
          (graph-tape-submit-range-raw! enc-s 0 5 3 123 0 0))
        (let* ((ct (car (unbox sub-c))) (cnd (cdr (unbox sub-c)))
               (st (car (unbox sub-s))) (snd (cdr (unbox sub-s)))
               ;; Extract QKV_PREP (last compute record) pos0 immediate at +192 and grid.y (B) at +12
               (c-last (fxarithmetic-shift-left (fx- cnd 1) 8))
               (s-last (fxarithmetic-shift-left (fx- snd 1) 8)))
          (check (dag-tape-concurrent? ct cnd) => #t)
          (check (u8-ref-u32-le ct (fx+ c-last 192)) => 123)
          (check (u8-ref-u32-le ct (fx+ c-last 192)) => (u8-ref-u32-le st (fx+ s-last 192)))
          (check (u8-ref-u32-le ct (fx+ c-last 12))  => 3)
          (check (u8-ref-u32-le ct (fx+ c-last 12))  => (u8-ref-u32-le st (fx+ s-last 12))))))

    ;; ========================================================================
    ;; G3: Super-Stage Anti-Aliasing Guards + Live Metal 3 Parity
    ;; ========================================================================
    (test-case "G3: Anti-aliasing guards & live Metal 3 parity for mg_residual_add_rmsnorm_b and mg_rmsnorm_add_rmsnorm_b"
      ;; 3A. Negative anti-aliasing guards
      (let* ((pso-ht (hash ("mg_residual_add_rmsnorm_b" 201) ("mg_rmsnorm_add_rmsnorm_b" 202)))
             (mk-bank (lambda (ops) (superstage-fusion-bank-discover! (%mk-mock-encoder ops pso-ht (box #f)))))
             ;; Reject src == dst
             (bad1 (vector (%mk-op 21 1 1 +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 2048 0 0 0 +one-bits+)
                           (%mk-op 1  1 2 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)))
             ;; Reject y == dst
             (bad2 (vector (%mk-op 21 1 2 +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ +gpu-buf-none+ 0 2048 0 0 0 +one-bits+)
                           (%mk-op 1  1 1 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)))
             ;; Reject H % 4 != 0
             (bad3 (vector (%mk-op 2  2 1 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2050 0 0)
                           (%mk-op 1  1 3 +gpu-buf-none+ +gpu-buf-none+ 11 +gpu-buf-none+ 0 2050 0 0)))
             ;; Reject src1 != dst0
             (bad4 (vector (%mk-op 2  2 1 +gpu-buf-none+ +gpu-buf-none+ 10 +gpu-buf-none+ 0 2048 0 0)
                           (%mk-op 1  4 3 +gpu-buf-none+ +gpu-buf-none+ 11 +gpu-buf-none+ 0 2048 0 0))))
        (check (superstage-fusion-bank-plan-residual-add-rms (mk-bank bad1)) => 0)
        (check (superstage-fusion-bank-plan-residual-add-rms (mk-bank bad2)) => 0)
        (check (superstage-fusion-bank-plan-rmsnorm-add-rms  (mk-bank bad3)) => 0)
        (check (superstage-fusion-bank-plan-rmsnorm-add-rms  (mk-bank bad4)) => 0))

      ;; 3B. Live Metal 3 numerical parity across register-resident (<= 4096) & streaming (5120)
      (let* ((prog (gpu-prog-create #f 256))
             (msl0 (compose-graph-base-msl-library))
             (msl1 (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (>= (gpu-prog-load-library! prog 0 msl0 1) 0) => #t)
            (check (>= (gpu-prog-load-library! prog 1 msl1 1) 0) => #t)
            (let* ((p-radd    (gpu-prog-resolve-pso! prog 0 "mg_residual_add" -1 0 0 0 0))
                   (p-rms     (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                   (p-rnadd   (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_add_b" -1 0 0 0 0))
                   (p-res-rms (gpu-prog-resolve-pso! prog 1 "mg_residual_add_rmsnorm_b" -1 0 0 0 0))
                   (p-rn-rms  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_add_rmsnorm_b" -1 0 0 0 0)))
              (check (and (>= p-radd 0) (>= p-rms 0) (>= p-rnadd 0) (>= p-res-rms 0) (>= p-rn-rms 0)) => #t)
              ;; Test `mg_residual_add_rmsnorm_b` vs `mg_residual_add` + `mg_rmsnorm_b`
              (for-each
                (lambda (cfg)
                  (let* ((H     (car cfg))
                         (B     (cadr cfg))
                         (has-w (caddr cfg))
                         (sc-b  (cadddr cfg))
                         (n-el  (* B H))
                         (sbox  (make-atomic-box (+ 4100 H (* B 31) has-w)))
                         (dst0  (crucible-seed-f32-vec n-el 0.85 sbox))
                         (src0  (crucible-seed-f32-vec n-el 0.65 sbox))
                         (w0    (crucible-seed-f32-vec H 1.10 sbox))
                         (b-d1  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-d2  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-src (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-w   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                         (b-y1  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-y2  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (t-ref (make-u8vector (* 2 +dev-disp-bytes+) 0))
                         (t-fus (make-u8vector +dev-disp-bytes+ 0)))
                    (%write-f32! prog b-d1 dst0)
                    (%write-f32! prog b-d2 dst0)
                    (%write-f32! prog b-src src0)
                    (%write-f32! prog b-w w0)
                    (pack-gpu-dispatch-256b!
                      t-ref 0 +dev-disp-threads+ p-radd n-el 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-src)))
                      `((2 ,(u32s->u8v-le (list n-el))) (3 ,(u32s->u8v-le (list sc-b)))))
                    (pack-gpu-dispatch-256b!
                      t-ref 1 +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-y1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+)))
                        (5 ,(u32s->u8v-le (list has-w)))))
                    (%submit-and-wait! prog t-ref 2)
                    (pack-gpu-dispatch-256b!
                      t-fus 0 +dev-disp-tg+ p-res-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d2)) (1 ,(%h-dev b-src)) (2 ,(%h-dev b-w)) (3 ,(%h-dev b-y2)))
                      `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list sc-b)))
                        (6 ,(u32s->u8v-le (list +eps-bits+))) (7 ,(u32s->u8v-le (list has-w)))))
                    (%submit-and-wait! prog t-fus 1)
                    (let* ((d1 (%read-f32 prog b-d1 n-el)) (d2 (%read-f32 prog b-d2 n-el))
                           (y1 (%read-f32 prog b-y1 n-el)) (y2 (%read-f32 prog b-y2 n-el)))
                      (check (<= (%max-abs-err d1 d2) 1e-6) => #t)
                      (check (<= (%max-abs-err y1 y2) 1e-6) => #t))
                    (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                              (list b-d1 b-d2 b-src b-w b-y1 b-y2))))
                `((2048 1 1 ,+one-bits+)
                  (2816 4 1 ,+half-bits+)
                  (4096 1 0 ,+one-bits+)
                  (5120 32 1 ,+one-bits+)))

              ;; Test `mg_rmsnorm_add_rmsnorm_b` vs `mg_rmsnorm_add_b` + `mg_rmsnorm_b`
              (for-each
                (lambda (cfg)
                  (let* ((H      (car cfg))
                         (B      (cadr cfg))
                         (has-w2 (caddr cfg))
                         (n-el   (* B H))
                         (sbox   (make-atomic-box (+ 5200 H (* B 19) has-w2)))
                         (dst0   (crucible-seed-f32-vec n-el 0.70 sbox))
                         (src0   (crucible-seed-f32-vec n-el 0.90 sbox))
                         (w1     (crucible-seed-f32-vec H 1.05 sbox))
                         (w2     (crucible-seed-f32-vec H 0.92 sbox))
                         (b-d1   (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-d2   (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-src  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-w1   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                         (b-w2   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                         (b-y1   (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (b-y2   (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                         (t-ref  (make-u8vector (* 2 +dev-disp-bytes+) 0))
                         (t-fus  (make-u8vector +dev-disp-bytes+ 0)))
                    (%write-f32! prog b-d1 dst0)
                    (%write-f32! prog b-d2 dst0)
                    (%write-f32! prog b-src src0)
                    (%write-f32! prog b-w1 w1)
                    (%write-f32! prog b-w2 w2)
                    (pack-gpu-dispatch-256b!
                      t-ref 0 +dev-disp-tg+ p-rnadd B 1 1 256 1 1
                      `((0 ,(%h-dev b-src)) (1 ,(%h-dev b-w1)) (2 ,(%h-dev b-d1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+)))))
                    (pack-gpu-dispatch-256b!
                      t-ref 1 +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-w2)) (2 ,(%h-dev b-y1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+)))
                        (5 ,(u32s->u8v-le (list has-w2)))))
                    (%submit-and-wait! prog t-ref 2)
                    (pack-gpu-dispatch-256b!
                      t-fus 0 +dev-disp-tg+ p-rn-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-src)) (1 ,(%h-dev b-w1)) (2 ,(%h-dev b-d2))
                        (3 ,(%h-dev b-w2)) (4 ,(%h-dev b-y2)))
                      `((5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list +eps-bits+)))
                        (7 ,(u32s->u8v-le (list +eps-bits+))) (8 ,(u32s->u8v-le (list has-w2)))))
                    (%submit-and-wait! prog t-fus 1)
                    (let* ((d1 (%read-f32 prog b-d1 n-el)) (d2 (%read-f32 prog b-d2 n-el))
                           (y1 (%read-f32 prog b-y1 n-el)) (y2 (%read-f32 prog b-y2 n-el)))
                      (check (<= (%max-abs-err d1 d2) 1e-6) => #t)
                      (check (<= (%max-abs-err y1 y2) 1e-6) => #t))
                    (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                              (list b-d1 b-d2 b-src b-w1 b-w2 b-y1 b-y2))))
                '((2048 1 1)
                  (2816 4 1)
                  (4096 1 0)
                  (5120 32 1)))

              ;; ==============================================================
              ;; G4: Live Metal 3 32-Layer Architectural Benchmark
              ;;     Serial Unfused (128 dispatches, 127 serial barriers) vs
              ;;     Fused Layer-Boundary Superstage (64 dispatches, 63 barriers)
              ;; ==============================================================
              (let* ((L 32) (H 2816) (B 1) (n-el (* B H))
                     (sbox (make-atomic-box 7777))
                     (b-d1 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-d2 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-s  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-w1 (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                     (b-w2 (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                     (b-y1 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-y2 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-h1 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-h2 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (t-ser (make-u8vector (* L 4 +dev-disp-bytes+) 0))
                     (t-fus (make-u8vector (* L 2 +dev-disp-bytes+) 0)))
                (%write-f32! prog b-d1 (crucible-seed-f32-vec n-el 0.25 sbox))
                (%write-f32! prog b-d2 (%read-f32 prog b-d1 n-el))
                (%write-f32! prog b-s  (crucible-seed-f32-vec n-el 0.05 sbox))
                (%write-f32! prog b-w1 (crucible-seed-f32-vec H 1.0 sbox))
                (%write-f32! prog b-w2 (crucible-seed-f32-vec H 1.0 sbox))
                (do ((l 0 (fx+ l 1))) ((fx>= l L))
                  (let ((rs (fx* l 4)) (rf (fx* l 2)))
                    ;; Serial unfused: RESIDUAL_ADD + RMSNORM + RMSNORM_ADD + RMSNORM (4 dispatches/layer)
                    (pack-gpu-dispatch-256b! t-ser rs +dev-disp-threads+ p-radd n-el 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-s)))
                      `((2 ,(u32s->u8v-le (list n-el))) (3 ,(u32s->u8v-le (list +one-bits+)))))
                    (pack-gpu-dispatch-256b! t-ser (fx+ rs 1) +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-w1)) (2 ,(%h-dev b-h1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+))) (5 ,(u32s->u8v-le (list 1)))))
                    (pack-gpu-dispatch-256b! t-ser (fx+ rs 2) +dev-disp-tg+ p-rnadd B 1 1 256 1 1
                      `((0 ,(%h-dev b-h1)) (1 ,(%h-dev b-w1)) (2 ,(%h-dev b-d1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+)))))
                    (pack-gpu-dispatch-256b! t-ser (fx+ rs 3) +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d1)) (1 ,(%h-dev b-w2)) (2 ,(%h-dev b-y1)))
                      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+))) (5 ,(u32s->u8v-le (list 1)))))
                    ;; Fused superstage: RESIDUAL_ADD_RMSNORM + RMSNORM_ADD_RMSNORM (2 dispatches/layer)
                    (pack-gpu-dispatch-256b! t-fus rf +dev-disp-tg+ p-res-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-d2)) (1 ,(%h-dev b-s)) (2 ,(%h-dev b-w1)) (3 ,(%h-dev b-h2)))
                      `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list +one-bits+)))
                        (6 ,(u32s->u8v-le (list +eps-bits+))) (7 ,(u32s->u8v-le (list 1)))))
                    (pack-gpu-dispatch-256b! t-fus (fx+ rf 1) +dev-disp-tg+ p-rn-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-h2)) (1 ,(%h-dev b-w1)) (2 ,(%h-dev b-d2))
                        (3 ,(%h-dev b-w2)) (4 ,(%h-dev b-y2)))
                      `((5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list +eps-bits+)))
                        (7 ,(u32s->u8v-le (list +eps-bits+))) (8 ,(u32s->u8v-le (list 1)))))))
                ;; Warmup + parity check + 11 timed iterations
                (%submit-and-wait! prog t-ser (* L 4))
                (%submit-and-wait! prog t-fus (* L 2))
                (check (<= (%max-abs-err (%read-f32 prog b-y1 n-el) (%read-f32 prog b-y2 n-el)) 1e-5) => #t)
                (let* ((iters 11)
                       (ser-us (let lp ((k 0) (acc '()))
                                 (if (fx>= k iters) acc
                                   (let ((t0 (host-clock-now-s)))
                                     (%submit-and-wait! prog t-ser (* L 4))
                                     (lp (fx+ k 1) (cons (* 1e6 (- (host-clock-now-s) t0)) acc))))))
                       (fus-us (let lp ((k 0) (acc '()))
                                 (if (fx>= k iters) acc
                                   (let ((t0 (host-clock-now-s)))
                                     (%submit-and-wait! prog t-fus (* L 2))
                                     (lp (fx+ k 1) (cons (* 1e6 (- (host-clock-now-s) t0)) acc))))))
                       (m-ser  (%median-us ser-us))
                       (m-fus  (%median-us fus-us))
                       (ratio  (/ m-ser (max 1.0 m-fus))))
                  (displayln "[ARCH-DAG-SUPERSTAGE-BENCH] 32L-boundary H=2816 B=1: serial-unfused(128d)="
                             (round m-ser) "us fused-superstage(64d)=" (round m-fus)
                             "us speedup=" (/ (round (* ratio 100.0)) 100.0) "x")
                  (check (> ratio 1.15) => #t))
                (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                          (list b-d1 b-d2 b-s b-w1 b-w2 b-y1 b-y2 b-h1 b-h2)))

              ;; ==============================================================
              ;; G4B: Live Metal 3 32-Layer Concurrent-DAG Benchmark
              ;;      32 layers x 4-way independent ops (128 dispatches):
              ;;      Serial Encoder (127 barriers) vs Concurrent-DAG (31 barriers, -76% barriers!)
              ;; ==============================================================
              (let* ((L 32) (H 2816) (B 1) (n-el (* B H))
                     (sbox (make-atomic-box 8888))
                     (b-x  (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-w  (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                     (b-o0 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-o1 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-o2 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-o3 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-s0 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-s1 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-s2 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (b-s3 (gpu-prog-alloc-raw-buf! prog (* n-el 4) 0))
                     (raw-nd (* L 4))
                     (t-raw (make-u8vector (* raw-nd +dev-disp-bytes+) 0))
                     (nodes (make-vector raw-nd #f)))
                (%write-f32! prog b-x (crucible-seed-f32-vec n-el 0.80 sbox))
                (%write-f32! prog b-w (crucible-seed-f32-vec H 1.05 sbox))
                (do ((l 0 (fx+ l 1))) ((fx>= l L))
                  (let ((outs (vector b-o0 b-o1 b-o2 b-o3)))
                    (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                      (let ((r (fx+ (fx* l 4) k))
                            (ob (vector-ref outs k)))
                        (pack-gpu-dispatch-256b! t-raw r +dev-disp-tg+ p-rms B 1 1 256 1 1
                          `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-w)) (2 ,(%h-dev ob)))
                          `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list +eps-bits+)))
                            (5 ,(u32s->u8v-le (list 1)))))
                        (vector-set! nodes r
                          (make-dag-node
                            (list (make-dag-access (%h-dev b-x) 'all))
                            (list (make-dag-access (%h-dev ob) 'all))
                            #f))))))
                (let-values (((t-conc cnd _p0 _p1 _bt nbars nsav conc?)
                              (dag-compile-segmented-concurrent-template!
                                t-raw nodes (make-u32vector 0 0) (make-u32vector 0 0) (make-u32vector 0 0) 10 #f)))
                  (check conc? => #t)
                  (check nbars => 31)
                  (check nsav  => 96)
                  ;; Verify numerical parity between serial and concurrent-DAG outputs
                  (%submit-and-wait! prog t-raw raw-nd)
                  (let ((ref0 (%read-f32 prog b-o0 n-el))
                        (ref3 (%read-f32 prog b-o3 n-el)))
                    (%submit-and-wait! prog t-conc cnd)
                    (check (f32-bit-equal? ref0 (%read-f32 prog b-o0 n-el)) => #t)
                    (check (f32-bit-equal? ref3 (%read-f32 prog b-o3 n-el)) => #t))
                  (let* ((iters 11)
                         (ser-us (let lp ((k 0) (acc '()))
                                   (if (fx>= k iters) acc
                                     (let ((t0 (host-clock-now-s)))
                                       (%submit-and-wait! prog t-raw raw-nd)
                                       (lp (fx+ k 1) (cons (* 1e6 (- (host-clock-now-s) t0)) acc))))))
                         (cnc-us (let lp ((k 0) (acc '()))
                                   (if (fx>= k iters) acc
                                     (let ((t0 (host-clock-now-s)))
                                       (%submit-and-wait! prog t-conc cnd)
                                       (lp (fx+ k 1) (cons (* 1e6 (- (host-clock-now-s) t0)) acc))))))
                         (m-ser  (%median-us ser-us))
                         (m-cnc  (%median-us cnc-us))
                         (ratio  (/ m-ser (max 1.0 m-cnc))))
                    (displayln "[ARCH-DAG-SUPERSTAGE-BENCH] 32L-4way-DAG H=2816 B=1: serial(127bar)="
                               (round m-ser) "us concurrent-dag(" nbars "bar,saved=" nsav ")="
                               (round m-cnc) "us speedup=" (/ (round (* ratio 100.0)) 100.0) "x")
                    (check (> ratio 1.10) => #t)))
                (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                          (list b-x b-w b-o0 b-o1 b-o2 b-o3 b-s0 b-s1 b-s2 b-s3)))))
          (finally (gpu-prog-close! prog)))))))
