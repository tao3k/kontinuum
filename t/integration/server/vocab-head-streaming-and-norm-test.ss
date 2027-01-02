;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration test for ADR-0093:
;;;   Stateless Fused `RMSNorm -> Q8_0` & Zero-Logit-DRAM Streaming /
;;;   Sparse-Candidate ARM64 `I8MM` `Q6_K` Vocab-Head + Gerbil-Scheme
;;;   Dynamic Vocab-Wave Compiler.

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export vocab-head-streaming-and-norm-test)

(def (%lcg-next (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%fill-synth-f32! (v : :f32vector) (seed : :fixnum) (scale : :flonum)) => :void
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< i n)
        (let* ((s2 (%lcg-next s))
               (u  (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0)))
          (f32vector-set! v i (fl* u scale))
          (lp (fx+ i 1) s2))))))

(def (%fill-synth-q6k! (w : :u8vector) (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :void
  (let* ((nsb (fxquotient K 256))
         (tot (fx* M nsb)))
    (let lp ((sb 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< sb tot)
        (let ((base (fx* sb 210)))
          (let blp ((j 0 :- :fixnum) (sj s :- :fixnum))
            (if (fx< j 192)
              (let ((sj2 (%lcg-next sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (let slp ((k 0 :- :fixnum) (sk sj :- :fixnum))
                (if (fx< k 16)
                  (let* ((sk2 (%lcg-next sk))
                         (sv  (fx- (fxand (fxarithmetic-shift-right sk2 8) 31) 16)))
                    (u8vector-set! w (fx+ base (fx+ 192 k)) (fxand sv 255))
                    (slp (fx+ k 1) sk2))
                  (begin
                    ;; f16 d = 0.0625 (#x2C00)
                    (u8vector-set! w (fx+ base 208) #x00)
                    (u8vector-set! w (fx+ base 209) #x2C)
                    (lp (fx+ sb 1) sk)))))))))))

(def (%ref-rmsnorm-f32! (x : :f32vector) (wn : :f32vector) (B : :fixnum) (K : :fixnum)
                        (eps : :flonum) (out : :f32vector)) => :void
  (let blp ((b 0 :- :fixnum))
    (when (fx< b B)
      (let* ((base (fx* b K))
             (ss   (let slp ((i 0 :- :fixnum) (acc 0.0 :- :flonum)) => :flonum
                     (if (fx< i K)
                       (let ((v (f32vector-ref x (fx+ base i))))
                         (slp (fx+ i 1) (fl+ acc (fl* v v))))
                       acc)))
             (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact K)) eps)))))
        (let olp ((i 0 :- :fixnum))
          (when (fx< i K)
            (f32vector-set! out (fx+ base i)
              (fl* (fl* (f32vector-ref x (fx+ base i)) inv)
                   (f32vector-ref wn i)))
            (olp (fx+ i 1))))
        (blp (fx+ b 1))))))

(def (%u8vec-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond
            ((fx>= i n) #t)
            ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

(def (%u32vec-equal? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((n (u32vector-length a)))
    (and (fx= n (u32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond
            ((fx>= i n) #t)
            ((= (u32vector-ref a i) (u32vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

(def (%f32vec-bit-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond
            ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

(def vocab-head-streaming-and-norm-test
  (test-suite "ADR-0093 fused RMSNorm->Q8_0 & streaming/sparse I8MM vocab-head"

    (test-case "C substrate capability bits & policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-rmsnorm-q8-fused?) => #t)
        (check (substrate-has-stream-sparse-lmhead?) => #t)))

    (test-case "Gerbil-Scheme dynamic vocab-wave strategy selection (Qwen4 & Gemma-4)"
      (let ((p-qwen-sparse (spec-batch-compile-vocab-wave-plan 16 151665 2048 16 256 0.0))
            (p-qwen-stream (spec-batch-compile-vocab-wave-plan 16 151665 2048 16 0   0.0))
            (p-gem4-stream (spec-batch-compile-vocab-wave-plan 64 262144 3840 16 0   30.0))
            (p-gem4-sparse (spec-batch-compile-vocab-wave-plan 64 262144 3840 16 1024 30.0)))
        (check (vocab-wave-plan-strategy p-qwen-sparse) => 'sparse-candidate)
        (check (vocab-wave-plan-strategy p-qwen-stream) => 'streaming-full-topk)
        (check (vocab-wave-plan-strategy p-gem4-stream) => 'streaming-full-topk)
        (check (vocab-wave-plan-strategy p-gem4-sparse) => 'sparse-candidate)
        (check (> (vocab-wave-plan-dram-saved-bytes p-gem4-stream) 67000000) => #t)
        (check (vocab-wave-plan-norm-saved-bytes p-qwen-stream) => (* 16 2048 8))))

    (test-case "Fused RMSNorm->Q8_0 matches two-step reference & 1W == 8W bit-exact"
      (let* ((B 16) (K 512) (eps 1.0e-6)
             (x    (make-f32vector (fx* B K) 0.0))
             (wn   (make-f32vector K 0.0))
             (xb   (make-f32vector (fx* B K) 0.0))
             (need (:- (simd-q8-prepack-bytes B K) :fixnum))
             (ref-u8 (make-u8vector need 0))
             (f1-u8  (make-u8vector need 0))
             (f8-u8  (make-u8vector need 0))
             (pool   (create-worker-slab-pool 8)))
        (%fill-synth-f32! x  101 1.5)
        (%fill-synth-f32! wn 202 1.2)
        (%ref-rmsnorm-f32! x wn B K eps xb)
        (check (simd-q8-prepack-acts! xb B K 0 ref-u8) => 1)
        (execute-rmsnorm-to-q8-fanout! x wn B K eps f1-u8 pool 1)
        (execute-rmsnorm-to-q8-fanout! x wn B K eps f8-u8 pool 8)
        ;; 1W == 8W bit-exact on fused pack
        (check (%u8vec-equal? f1-u8 f8-u8) => #t)
        ;; Verify fused Q8 produces identical downstream Q6_K logits (within tiny FP32 sum_sq rounding)
        (let* ((M 32)
               (w-q6k (make-u8vector (fx* M (fx* (fxquotient K 256) 210)) 0))
               (o-ref (make-f32vector (fx* B M) 0.0))
               (o-fus (make-f32vector (fx* B M) 0.0)))
          (%fill-synth-q6k! w-q6k M K 303)
          (check (simd-gemm-q6k-prepacked-range! ref-u8 B w-q6k M K 0 M +i8mm-mode-smmla+ #f o-ref) => 1)
          (check (simd-gemm-q6k-prepacked-range! f8-u8  B w-q6k M K 0 M +i8mm-mode-smmla+ #f o-fus) => 1)
          (let ((max-diff
                 (let lp ((i 0 :- :fixnum) (md 0.0 :- :flonum)) => :flonum
                   (if (fx>= i (fx* B M)) md
                     (lp (fx+ i 1) (flmax md (flabs (fl- (f32vector-ref o-ref i) (f32vector-ref o-fus i)))))))))
            (check (fl< max-diff 1.0e-3) => #t)))))

    (test-case "Streaming Q6_K Top-K: SCALAR == SMMLA == 1W == 8W (0-ULP, with & without Gemma-4 softcap)"
      (let* ((B 12) (V 515) (K 512) (k-top 16)
             (x      (make-f32vector (fx* B K) 0.0))
             (wn     (make-f32vector K 0.0))
             (need   (:- (simd-q8-prepack-bytes B K) :fixnum))
             (pre-u8 (make-u8vector need 0))
             (w-q6k  (make-u8vector (fx* V (fx* (fxquotient K 256) 210)) 0))
             (pool   (create-worker-slab-pool 8))
             (p1-raw (compile-vocab-wave-plan B V K k-top 0 0.0 1))
             (p8-raw (compile-vocab-wave-plan B V K k-top 0 0.0 8))
             (p1-cap (compile-vocab-wave-plan B V K k-top 0 30.0 1))
             (p8-cap (compile-vocab-wave-plan B V K k-top 0 30.0 8))
             (ids-sc (make-u32vector (fx* B k-top) 0))
             (sc-sc  (make-f32vector (fx* B k-top) 0.0))
             (ids-1  (make-u32vector (fx* B k-top) 0))
             (sc-1   (make-f32vector (fx* B k-top) 0.0))
             (ids-8  (make-u32vector (fx* B k-top) 0))
             (sc-8   (make-f32vector (fx* B k-top) 0.0))
             (idc-1  (make-u32vector (fx* B k-top) 0))
             (scc-1  (make-f32vector (fx* B k-top) 0.0))
             (idc-8  (make-u32vector (fx* B k-top) 0))
             (scc-8  (make-f32vector (fx* B k-top) 0.0)))
        (%fill-synth-f32! x  404 1.3)
        (%fill-synth-f32! wn 505 1.1)
        (%fill-synth-q6k! w-q6k V K 606)
        (execute-rmsnorm-to-q8-fanout! x wn B K 1.0e-6 pre-u8 pool 8)
        ;; Without softcap: SCALAR == SMMLA 1W == SMMLA 8W
        (execute-vocab-stream-topk-fanout! p1-raw pre-u8 w-q6k ids-sc sc-sc pool +i8mm-mode-scalar+)
        (execute-vocab-stream-topk-fanout! p1-raw pre-u8 w-q6k ids-1  sc-1  pool +i8mm-mode-smmla+)
        (execute-vocab-stream-topk-fanout! p8-raw pre-u8 w-q6k ids-8  sc-8  pool +i8mm-mode-smmla+)
        (check (%u32vec-equal? ids-sc ids-1) => #t)
        (check (%f32vec-bit-equal? sc-sc sc-1) => #t)
        (check (%u32vec-equal? ids-1 ids-8) => #t)
        (check (%f32vec-bit-equal? sc-1 sc-8) => #t)
        ;; With Gemma-4 softcap=30.0: exact same Top-K IDs (monotone invariance) & 1W == 8W 0-ULP!
        (execute-vocab-stream-topk-fanout! p1-cap pre-u8 w-q6k idc-1 scc-1 pool +i8mm-mode-smmla+)
        (execute-vocab-stream-topk-fanout! p8-cap pre-u8 w-q6k idc-8 scc-8 pool +i8mm-mode-smmla+)
        (check (%u32vec-equal? ids-8 idc-1) => #t)
        (check (%u32vec-equal? idc-1 idc-8) => #t)
        (check (%f32vec-bit-equal? scc-1 scc-8) => #t)))

    (test-case "Sparse-candidate Q6_K indexed-row I8MM matches dense slice 0-ULP (1W == 8W)"
      (let* ((B 12) (V 512) (K 512) (C 37)
             (x      (make-f32vector (fx* B K) 0.0))
             (wn     (make-f32vector K 0.0))
             (need   (:- (simd-q8-prepack-bytes B K) :fixnum))
             (pre-u8 (make-u8vector need 0))
             (w-q6k  (make-u8vector (fx* V (fx* (fxquotient K 256) 210)) 0))
             (cands  (make-u32vector C 0))
             (dense  (make-f32vector (fx* B V) 0.0))
             (sp-1   (make-f32vector (fx* B C) 0.0))
             (sp-8   (make-f32vector (fx* B C) 0.0))
             (pool   (create-worker-slab-pool 8))
             (p1     (compile-vocab-wave-plan B V K 16 C 0.0 1))
             (p8     (compile-vocab-wave-plan B V K 16 C 0.0 8)))
        (%fill-synth-f32! x  707 1.4)
        (%fill-synth-f32! wn 808 0.9)
        (%fill-synth-q6k! w-q6k V K 909)
        (let clp ((c 0 :- :fixnum))
          (when (fx< c C)
            (u32vector-set! cands c (fx+ (fx* c 13) 5))
            (clp (fx+ c 1))))
        (execute-rmsnorm-to-q8-fanout! x wn B K 1.0e-6 pre-u8 pool 8)
        (check (simd-gemm-q6k-prepacked-range! pre-u8 B w-q6k V K 0 V +i8mm-mode-smmla+ #f dense) => 1)
        (execute-vocab-sparse-rows-fanout! p1 pre-u8 w-q6k cands sp-1 pool +i8mm-mode-smmla+)
        (execute-vocab-sparse-rows-fanout! p8 pre-u8 w-q6k cands sp-8 pool +i8mm-mode-smmla+)
        (check (%f32vec-bit-equal? sp-1 sp-8) => #t)
        ;; Every `(b, c)` matches `dense[b, cand_ids[c]]` literally 0-ULP!
        (let blp ((b 0 :- :fixnum))
          (when (fx< b B)
            (let clp ((c 0 :- :fixnum))
              (when (fx< c C)
                (let ((cid (u32vector-ref cands c)))
                  (check (fl= (f32vector-ref sp-8 (fx+ (fx* b C) c))
                              (f32vector-ref dense (fx+ (fx* b V) cid)))
                         => #t))
                (clp (fx+ c 1))))
            (blp (fx+ b 1))))))))
