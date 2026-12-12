;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Gerbil-Scheme Actor-Fanout 8W AOT Benchmark for ADR-0093:
;;;   Fused `RMSNorm -> Q8_0`, Zero-Logit-DRAM Streaming `Q6_K` Top-K (with
;;;   monotone Gemma-4 softcap epilogue), and Sparse-Candidate Indexed-Row
;;;   `Q6_K` Vocab-Head on `Qwen4-35B-A3B` (`H=2048`) & `Gemma-4-26B` (`H=3840`).

(import
 :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime 
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%init-f32! (v : :f32vector) (seed : :fixnum)) => :void
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< i n)
        (let ((s2 (%lcg s)))
          (f32vector-set! v i (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0))
          (lp (fx+ i 1) s2))))))

(def (%init-q6k! (w : :u8vector) (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :void
  (let* ((nsb (fxquotient K 256))
         (tot (fx* M nsb)))
    (let lp ((sb 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< sb tot)
        (let ((base (fx* sb 210)))
          (u8vector-set! w (fx+ base 0) (fxand s 255))
          (u8vector-set! w (fx+ base 192) 7)
          (u8vector-set! w (fx+ base 208) #x00)
          (u8vector-set! w (fx+ base 209) #x2C)
          (lp (fx+ sb 1) (%lcg s)))))))

(def (%u32-eq? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((n (u32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((= (u32vector-ref a i) (u32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%bench-case (label : :string) (B : :fixnum) (V : :fixnum) (K : :fixnum)
                  (C : :fixnum) (k-top : :fixnum) (softcap : :flonum) (iters : :fixnum)) => :void
  (let* ((x      (make-f32vector (fx* B K) 0.0))
         (wn     (make-f32vector K 0.0))
         (need   (:- (simd-q8-prepack-bytes B K) :fixnum))
         (pre-u8 (make-u8vector need 0))
         (w-q6k  (make-u8vector (fx* V (fx* (fxquotient K 256) 210)) 0))
         (cands  (make-u32vector C 0))
         (ids-1  (make-u32vector (fx* B k-top) 0))
         (sc-1   (make-f32vector (fx* B k-top) 0.0))
         (ids-8  (make-u32vector (fx* B k-top) 0))
         (sc-8   (make-f32vector (fx* B k-top) 0.0))
         (sp-8   (make-f32vector (fx* B C) 0.0))
         (pool   (create-worker-slab-pool 8))
         (p1     (compile-vocab-wave-plan B V K k-top 0 softcap 1))
         (p8     (compile-vocab-wave-plan B V K k-top 0 softcap 8))
         (ps8    (compile-vocab-wave-plan B V K k-top C softcap 8)))
    (%init-f32! x 11)
    (%init-f32! wn 22)
    (%init-q6k! w-q6k V K 33)
    (let clp ((c 0 :- :fixnum))
      (when (fx< c C)
        (u32vector-set! cands c (fxquotient (fx* c V) C))
        (clp (fx+ c 1))))

    ;; 1. Fused RMSNorm -> Q8_0 (8W)
    (execute-rmsnorm-to-q8-fanout! x wn B K 1.0e-6 pre-u8 pool 8)
    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i (fx* iters 5))
                   (execute-rmsnorm-to-q8-fanout! x wn B K 1.0e-6 pre-u8 pool 8)
                   (lp (fx+ i 1)))))
           (norm-us (fl/ (fl- (%now-us) t0) (exact->inexact (fx* iters 5)))))

      ;; 2. Zero-Logit-DRAM Streaming Q6_K Top-K (1W vs 8W, 0-ULP parity)
      (execute-vocab-stream-topk-fanout! p1 pre-u8 w-q6k ids-1 sc-1 pool +i8mm-mode-smmla+)
      (execute-vocab-stream-topk-fanout! p8 pre-u8 w-q6k ids-8 sc-8 pool +i8mm-mode-smmla+)
      (unless (and (%u32-eq? ids-1 ids-8) (%f32-eq? sc-1 sc-8))
        (error "ADR-0093 benchmark: 1W vs 8W streaming Top-K mismatch" label))

      (let* ((t1 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-vocab-stream-topk-fanout! p1 pre-u8 w-q6k ids-1 sc-1 pool +i8mm-mode-smmla+)
                     (lp (fx+ i 1)))))
             (s1-us (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i iters)
                     (execute-vocab-stream-topk-fanout! p8 pre-u8 w-q6k ids-8 sc-8 pool +i8mm-mode-smmla+)
                     (lp (fx+ i 1)))))
             (s8-us (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             ;; 3. Sparse-Candidate Q6_K Indexed-Row (8W)
             (_     (execute-vocab-sparse-rows-fanout! ps8 pre-u8 w-q6k cands sp-8 pool +i8mm-mode-smmla+))
             (t3 (%now-us))
             (_  (let lp ((i 0 :- :fixnum))
                   (when (fx< i (fx* iters 5))
                     (execute-vocab-sparse-rows-fanout! ps8 pre-u8 w-q6k cands sp-8 pool +i8mm-mode-smmla+)
                     (lp (fx+ i 1)))))
             (sp8-us (fl/ (fl- (%now-us) t3) (exact->inexact (fx* iters 5))))
             (gops   (fl/ (fl* 2.0 (exact->inexact B) (exact->inexact V) (exact->inexact K))
                          (fl* s8-us 1.0e3)))
             (fanout-x  (fl/ s1-us s8-us))
             (sp-x   (fl/ s8-us sp8-us)))
        (displayln label " (B=" B " V=" V " K=" K " C=" C " cap=" softcap "):"
                   " norm_q8_8W=" (fl/ (flround (fl* norm-us 10.0)) 10.0) " us"
                   " | stream_1W=" (fl/ (flround (fl* s1-us 10.0)) 10.0) " us"
                   " | stream_8W=" (fl/ (flround (fl* s8-us 10.0)) 10.0) " us"
                   " (" (fl/ (flround (fl* gops 10.0)) 10.0) " GOP/s, "
                   (fl/ (flround (fl* fanout-x 100.0)) 100.0) "x fan-out)"
                   " | sparse_8W=" (fl/ (flround (fl* sp8-us 10.0)) 10.0) " us"
                   " (" (fl/ (flround (fl* sp-x 10.0)) 10.0) "x vs stream)"
                   " | 1W_EQ_8W_0ULP_OK")))))

(def (main . _args)
  (displayln "=== ADR-0093 Gerbil-Scheme Actor-Fanout 8W Fused-Norm & Vocab-Head Benchmark ===")
  (%bench-case "Qwen4_35B_VocabSlice"  16 16384 2048 256  16  0.0 5)
  (%bench-case "Gemma4_26B_VocabSlice" 16 16384 3840 1024 16 30.0 3)
  (displayln "ALL_ADR0093_BENCH_AND_PARITY_OK"))
