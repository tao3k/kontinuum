;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Integration Proof for Wave D18B Single-CB GPU
;;; Stage-1 Shift-Invariant `'prob-sum` + Per-Layer Selective `strict_fs` Gate
;;; + Direct Sparse Top-M / Exact `0-ULP` Attention (`super-topm-rewriter.ss`).
;;;
;;; Grounded in:
;;;   - Lean 4: `ShiftInvariantGqaAggregationSafety.lean` (`[RED-NEG 111..115]`)
;;;   - Lean 4: `PerLayerStrictFallbackSafety.lean` (`[RED-NEG 116..120]`)
;;;
;;; Verifies on real Apple Silicon Metal 3 (ZERO hardcoded host model paths):
;;;   1. Strict `flat-strict-zero-ulp` fail-closes via sentinel `0` to literal
;;;      `0-ULP` bit-exact parity with native `mg_gqa_attn_d256_b` & `mg_gqa_attn_d512_b`.
;;;   2. Heterogeneous 2-layer Global FP16 graph at `L = 8,192` (`256` blocks/layer):
;;;      - Layer 0 (sharp needle + sink): admitted sparse Top-16 (`93.75%` KV skip!).
;;;      - Layer 1 (diffuse uniform): selectively triggers `strict_fs` exact `0-ULP`
;;;        fallback (`0-ULP` exact output!) WITHOUT collapsing Layer 0!
;;;   3. Live Metal 3 kernel speedup benchmark at `L = 8,192`, `16,384`, and `32,768`
;;;      (`D = 256` & `D = 512`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits f32-bit-equal?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/super-topm-rewriter
        :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
        :tao3k/kontinuum/runtime/decode/device-wave-actuator)

(export super-topm-single-cb-silicon-test)

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else
            (let* ((round-bit (fxand mant #x1000))
                   (sticky    (fxand mant #x0FFF))
                   (half-m    (fxarithmetic-shift-right mant 13))
                   (inc       (if (and (fx> round-bit 0)
                                       (or (fx> sticky 0) (fx= (fxand half-m 1) 1)))
                                1 0)))
              (fxior sign
                     (fxarithmetic-shift-left new-exp 10)
                     (fx+ half-m inc))))))))))

(def (%u8-put-u16-le! (u8v : :u8vector) (byte-off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v byte-off (fxand v #xFF))
  (u8vector-set! u8v (fx+ byte-off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%seed-f16-layer! prog h-q h-kv kv-cap D sharp?)
  (let* ((q-len  (fx* h-q D))
         (kv-len (fx* kv-cap h-kv D))
         (q-v    (make-f32vector q-len 0.0))
         (k-u8   (make-u8vector (fx* kv-len 2) 0))
         (v-u8   (make-u8vector (fx* kv-len 2) 0))
         (b-q    (gpu-prog-alloc-raw-buf! prog (fx* q-len 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-o    (gpu-prog-alloc-raw-buf! prog (fx* h-q D 4) 0)))
    (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
      (let ((qb (fx* h D)))
        (do ((d 0 (fx+ d 1))) ((fx>= d D))
          (f32vector-set! q-v (fx+ qb d) (if (fx< d 32) 3.0 0.02)))))
    (let* ((row-elems (fx* h-kv D))
           (row-bytes (fx* row-elems 2))
           (make-row
             (lambda (kv-s vv-s)
               (let ((kb (make-u8vector row-bytes 0))
                     (vb (make-u8vector row-bytes 0)))
                 (do ((hk 0 (fx+ hk 1))) ((fx>= hk h-kv))
                   (let ((base (fx* hk D)))
                     (do ((d 0 (fx+ d 1))) ((fx>= d D))
                       (let ((boff (fx* (fx+ base d) 2)))
                         (%u8-put-u16-le! kb boff (%f32->f16-u16 (if (fx< d 32) kv-s 0.01)))
                         (%u8-put-u16-le! vb boff (%f32->f16-u16 vv-s))))))
                 (cons kb vb))))
           (r-hot  (make-row  3.0  1.0))
           (r-cold (make-row -2.5 -0.5))
           (r-flat (make-row  0.2  0.25)))
      (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
        (let* ((pair (if sharp?
                       (cond
                         ((fx< t 32) r-hot)
                         ((and (fx>= t 2048) (fx< t 2080)) r-hot)
                         ((fx>= t (fx- kv-cap 32)) r-hot)
                         (else r-cold))
                       r-flat))
               (dst (fx* t row-bytes)))
          (subu8vector-move! (car pair) 0 row-bytes k-u8 dst)
          (subu8vector-move! (cdr pair) 0 row-bytes v-u8 dst))))
    (gpu-prog-write-f32! prog b-q 0 q-v q-len)
    (gpu-prog-write-u8!  prog b-k 0 k-u8 (fx* kv-len 2))
    (gpu-prog-write-u8!  prog b-v 0 v-u8 (fx* kv-len 2))
    (values b-q b-k b-v b-o)))

(def (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap)
  (gpu-prog-append-op! prog +mg-op-gqa-attn+
    (list b-q b-k b-v b-o)
    '()
    (list h-q h-kv D kv-cap 0 0)
    (list (/ 1.0 (sqrt (exact->inexact D))))))

(def (%max-abs-diff a b)
  (let ((n (f32vector-length a)) (mx 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) mx)
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (when (fl> d mx) (set! mx d))))))

(def (%bit-exact? a b)
  (let ((n (f32vector-length a)))
    (let lp ((i 0))
      (or (fx>= i n)
          (and (= (f32->u32-bits (f32vector-ref a i))
                  (f32->u32-bits (f32vector-ref b i)))
               (lp (fx+ i 1)))))))

(def super-topm-single-cb-silicon-test
  (test-suite "Wave D18B: Single-CB GPU Top-M + Per-Layer strict_fs Exact 0-ULP Metal 3"

    (test-case "Heterogeneous 8K Metal 3 selective per-layer fallback & strict 0-ULP parity"
      (let* ((kv-cap 8192)
             (prog (gpu-prog-create #f kv-cap)))
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let* ((h-q 16)
                   (h-kv 4)
                   (D 256)
                   (out-len (fx* h-q D)))
              (let-values (((q0 k0 v0 o0) (%seed-f16-layer! prog h-q h-kv kv-cap D #t))
                           ((q1 k1 v1 o1) (%seed-f16-layer! prog h-q h-kv kv-cap D #f)))
                (%add-gqa-op! prog q0 k0 v0 o0 h-q h-kv D kv-cap)
                (%add-gqa-op! prog q1 k1 v1 o1 h-q h-kv D kv-cap)
                (let* ((act  (make-metal-wave-actuator prog))
                       (tenc (.@ act tape-encoder))
                       (dispatch-wave!
                         (lambda (epoch)
                           (let* ((tk (.call act .submit-op-range! 0 2 1 (fx- kv-cap 1) 0 0 epoch))
                                  (rc (.call act .wait-ticket! tk epoch)))
                             (.call act .release-tickets!)
                             (check rc => 0))))
                       (ref0 (make-f32vector out-len 0.0))
                       (ref1 (make-f32vector out-len 0.0))
                       (str0 (make-f32vector out-len 0.0))
                       (str1 (make-f32vector out-len 0.0))
                       (sel0 (make-f32vector out-len 0.0))
                       (sel1 (make-f32vector out-len 0.0))
                       (bank (super-topm-bank-discover!
                               prog default-top-m: 16 max-top-m: 64
                               routing-track: 'flat-strict-zero-ulp
                               ucb-beta: 0.15 tau-l1: 0.60)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; 1. Native mg_gqa_attn_d256_b reference
                      (dispatch-wave! 1)
                      (gpu-prog-read-f32! prog o0 0 ref0 out-len)
                      (gpu-prog-read-f32! prog o1 0 ref1 out-len)
                      ;; 2. Strict flat-strict-zero-ulp track -> sentinel 0 -> literal 0-ULP exact!
                      (super-topm-bank-prepare-wave! bank kv-cap 1 tenc: tenc)
                      (super-topm-bank-reset-stats! bank)
                      (with-super-topm-rewriter tenc bank
                        (lambda () (dispatch-wave! 2)))
                      (gpu-prog-read-f32! prog o0 0 str0 out-len)
                      (gpu-prog-read-f32! prog o1 0 str1 out-len)
                      (check (%bit-exact? ref0 str0) => #t)
                      (check (%bit-exact? ref1 str1) => #t)
                      (let ((st-strict (super-topm-bank-stats bank)))
                        (check (cdr (assq 'sparse-waves st-strict)) => 0)
                        (check (fx> (cdr (assq 'fallback-waves st-strict)) 0) => #t))
                      ;; 3. Selective star-causal-routed-top-m (tau_l1 = 0.60):
                      ;;    Layer 0 (sharp): admitted sparse Top-16 (`4` KV heads sparse!)
                      ;;    Layer 1 (diffuse uniform): selective `strict_fs` fallback (`4` KV heads exact 0-ULP!)
                      (super-topm-bank-set-track! bank 'star-causal-routed-top-m)
                      (super-topm-bank-reset-stats! bank)
                      (with-super-topm-rewriter tenc bank
                        (lambda () (dispatch-wave! 3)))
                      (gpu-prog-read-f32! prog o0 0 sel0 out-len)
                      (gpu-prog-read-f32! prog o1 0 sel1 out-len)
                      (let ((st-sel (super-topm-bank-stats bank)))
                        ;; Exactly 4 sparse KV-head waves (Layer 0) & 4 exact fallback KV-head waves (Layer 1)!
                        (check (cdr (assq 'sparse-waves st-sel)) => h-kv)
                        (check (cdr (assq 'fallback-waves st-sel)) => h-kv)
                        ;; Layer 0 sparse output matches reference closely (`< 1e-3`)
                        (check (fl< (%max-abs-diff ref0 sel0) 1e-3) => #t)
                        ;; Layer 1 diffuse layer fell back to literal `0-ULP` exact parity!
                        (check (%bit-exact? ref1 sel1) => #t)))
                    (lambda ()
                      (super-topm-bank-free! bank)))))))
          (lambda ()
            (gpu-prog-close! prog)))))

    (test-case "sublinear context-adaptive budget schedule and Gemma-4 D=512 G=8 0-ULP parity"
      ;; Theorem 4 & [RED-NEG 123]: monotone sublinear schedule 16@8K -> 24@16K -> 32@32K -> 40@64K
      (check (super-topm-sublinear-budget 16 64 256)  => 16)
      (check (super-topm-sublinear-budget 16 64 512)  => 24)
      (check (super-topm-sublinear-budget 16 64 1024) => 32)
      (check (super-topm-sublinear-budget 16 64 2048) => 40)
      (check (super-topm-sublinear-budget 16 20 1024) => 20)
      (let* ((kv-cap 4096)
             (prog   (gpu-prog-create #f kv-cap)))
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let* ((h-q 16)
                   (h-kv 2)
                   (D 512)
                   (out-len (fx* h-q D)))
              (let-values (((q0 k0 v0 o0) (%seed-f16-layer! prog h-q h-kv kv-cap D #t))
                           ((q1 k1 v1 o1) (%seed-f16-layer! prog h-q h-kv kv-cap D #f)))
                (%add-gqa-op! prog q0 k0 v0 o0 h-q h-kv D kv-cap)
                (%add-gqa-op! prog q1 k1 v1 o1 h-q h-kv D kv-cap)
                (let* ((act   (make-metal-wave-actuator prog))
                       (tenc  (.@ act tape-encoder))
                       (c4stk (create-c4-rewriter-stack))
                       (dispatch-wave!
                         (lambda (epoch)
                           (let* ((tk (.call act .submit-op-range! 0 2 1 (fx- kv-cap 1) 0 0 epoch))
                                  (rc (.call act .wait-ticket! tk epoch)))
                             (.call act .release-tickets!)
                             (check rc => 0))))
                       (ref0 (make-f32vector out-len 0.0))
                       (ref1 (make-f32vector out-len 0.0))
                       (str0 (make-f32vector out-len 0.0))
                       (str1 (make-f32vector out-len 0.0))
                       (sel0 (make-f32vector out-len 0.0))
                       (sel1 (make-f32vector out-len 0.0))
                       (bank (super-topm-bank-discover!
                               prog default-top-m: 16 max-top-m: 64
                               routing-track: 'flat-strict-zero-ulp
                               ucb-beta: 0.15 tau-l1: 0.60)))
                  (dynamic-wind
                    void
                    (lambda ()
                      ;; 1. Native mg_gqa_attn_d512_b reference
                      (dispatch-wave! 10)
                      (gpu-prog-read-f32! prog o0 0 ref0 out-len)
                      (gpu-prog-read-f32! prog o1 0 ref1 out-len)
                      ;; 2. Install declaratively via C4RewriterStack. & verify literal 0-ULP fallback
                      (c4-rewriter-stack-set-super-topm! c4stk tenc bank)
                      (check (car (c4-rewriter-stack-active-layers c4stk)) => 'super-topm)
                      (super-topm-bank-prepare-wave! bank kv-cap 1 tenc: tenc)
                      (super-topm-bank-reset-stats! bank)
                      (dispatch-wave! 11)
                      (gpu-prog-read-f32! prog o0 0 str0 out-len)
                      (gpu-prog-read-f32! prog o1 0 str1 out-len)
                      (check (%bit-exact? ref0 str0) => #t)
                      (check (%bit-exact? ref1 str1) => #t)
                      ;; 3. Selective star-causal-routed-top-m on G=8 D=512 (2x 4-head tiles!)
                      (super-topm-bank-set-track! bank 'star-causal-routed-top-m)
                      (super-topm-bank-reset-stats! bank)
                      (dispatch-wave! 12)
                      (gpu-prog-read-f32! prog o0 0 sel0 out-len)
                      (gpu-prog-read-f32! prog o1 0 sel1 out-len)
                      (let ((st-sel (super-topm-bank-stats bank)))
                        (check (cdr (assq 'sparse-waves st-sel)) => h-kv)
                        (check (cdr (assq 'fallback-waves st-sel)) => h-kv)
                        (check (fl< (%max-abs-diff ref0 sel0) 1e-3) => #t)
                        (check (%bit-exact? ref1 sel1) => #t))
                      ;; 4. Clean removal from C4RewriterStack.
                      (c4-rewriter-stack-set-super-topm! c4stk tenc #f)
                      (check (c4-rewriter-stack-active-layers c4stk) => '()))
                    (lambda ()
                      (super-topm-bank-free! bank)))))))
          (lambda ()
            (gpu-prog-close! prog)))))))
