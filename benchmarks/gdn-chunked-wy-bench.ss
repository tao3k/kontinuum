;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack Gerbil-Scheme Actor-Fanout 8W AOT Benchmark for ADR-0094:
;;;   Chunked-WY Gated DeltaNet (GDN) & Zero-Rollback Speculative Prefix Commit
;;;   on `Qwen4-35B-A3B` (`32` heads, `d_k = d_v = 128`, `2 MiB/layer` state).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%bench-gdn-layer (label : :string) (nh : :fixnum) (T : :fixnum) (clen : :fixnum)
                       (dk : :fixnum) (dv : :fixnum) (iters : :fixnum)) => :void
  (let* ((s1   (make-f32vector (fx* nh (fx* dk dv)) 0.05))
         (s8   (make-f32vector (fx* nh (fx* dk dv)) 0.05))
         (q    (make-f32vector (fx* nh (fx* T dk)) 0.08))
         (k    (make-f32vector (fx* nh (fx* T dk)) 0.07))
         (v    (make-f32vector (fx* nh (fx* T dv)) 0.12))
         (al   (make-f32vector (fx* nh T) 0.92))
         (be   (make-f32vector (fx* nh T) 0.28))
         (d1   (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o1   (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (d8   (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (o8   (make-f32vector (fx* nh (fx* T dv)) 0.0))
         (pool (create-worker-slab-pool 8))
         (p1   (compile-gdn-chunk-wave-plan nh T dk dv #f 1))
         (p8   (compile-gdn-chunk-wave-plan nh T dk dv #f 8)))
    ;; 1W == 8W literal 0-ULP parity check & cache warmup
    (execute-gdn-wy-fused-fanout! p1 s1 q k v al be d1 o1 pool clen)
    (execute-gdn-wy-fused-fanout! p8 s8 q k v al be d8 o8 pool clen)
    (unless (and (%f32-eq? s1 s8) (%f32-eq? o1 o8))
      (error "ADR-0094 bench: 1W vs 8W mismatch" label))
    (execute-gdn-wy-fused-fanout! p8 s8 q k v al be d8 o8 pool clen)

    (let* ((t0 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-gdn-wy-fused-fanout! p1 s1 q k v al be d1 o1 pool clen)
                   (lp (fx+ i 1)))))
           (u1 (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
           (t1 (%now-us))
           (_  (let lp ((i 0 :- :fixnum))
                 (when (fx< i iters)
                   (execute-gdn-wy-fused-fanout! p8 s8 q k v al be d8 o8 pool clen)
                   (lp (fx+ i 1)))))
           (u8 (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
           (flops  (fl* (exact->inexact nh)
                        (fl* 2.0 (fl* (exact->inexact (fx+ (fx* 2 T) clen))
                                      (exact->inexact (fx* dk dv))))))
           (gflops (fl/ flops (fl* u8 1.0e3)))
           (fanout-x  (fl/ u1 u8))
           (toks-30l (fl/ (fl* (exact->inexact T) 1.0e6) (fl* u8 30.0))))
      (displayln label " (H=" nh " T=" T " commit=" clen " 128x128):"
                 " wy_1W=" (fl/ (flround (fl* u1 10.0)) 10.0) " us"
                 " | wy_8W=" (fl/ (flround (fl* u8 10.0)) 10.0) " us"
                 " (" (fl/ (flround (fl* gflops 10.0)) 10.0) " GFLOP/s, "
                 (fl/ (flround (fl* fanout-x 100.0)) 100.0) "x fan-out,"
                 " 30L_equiv=" (fl/ (flround (fl* toks-30l 10.0)) 10.0) " tok/s)"
                 " | 1W_EQ_8W_0ULP_OK"))))

(def (main . _args)
  (displayln "=== ADR-0094 Gerbil-Scheme Actor-Fanout 8W Chunked-WY GDN Benchmark (Qwen4-35B-A3B) ===")
  (%bench-gdn-layer "Qwen4_32H_SpecT8_a8"    32  8  8 128 128 20)
  (%bench-gdn-layer "Qwen4_32H_SpecT16_a5"   32 16  5 128 128 15)
  (%bench-gdn-layer "Qwen4_32H_SpecT16_a0"   32 16  0 128 128 15)
  (%bench-gdn-layer "Qwen4_32H_PrefT16"      32 16 16 128 128 15)
  (%bench-gdn-layer "Qwen4_4Seq_128H_PrefT16" 128 16 16 128 128 10)
  (%bench-gdn-layer "Qwen4_4Seq_128H_SpecT16_a5" 128 16 5 128 128 10)
  (displayln "ALL_ADR0094_BENCH_AND_PARITY_OK"))
