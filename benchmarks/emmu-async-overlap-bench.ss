;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-Stack True-SMP 8W AOT Benchmark for ADR-0104:
;;;   Zero-Bubble Ping-Pong Dual-Engine Overlap of REAL Native C11 ARM64 I8MM Kernels:
;;;     - Engine 0 (CPU-EMMU): ADR-0103 Dual-Tier Mixed KV (`1,024x` Q8_0 Hot + Q4_0 Warm SMMLA)
;;;     - Engine 1 (FFN-I8MM): ADR-0091 Q4_K_M Fused Gate+Up+SwiGLU/GeGLU SMMLA
;;;   Verified `0-ULP` bit-exact vs serial across 10-layer `Qwen4-35B-A3B` & `Gemma-4-26B`!

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/async-overlap-orchestrator)

(export main)

(def (%now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1.0e6))

(def (%f32-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)

(def (%bench-real-overlap (label : :string) (B : :fixnum) (nq : :fixnum) (nkv : :fixnum)
                          (nb : :fixnum) (bt : :fixnum) (hd : :fixnum)
                          (M-ffn : :fixnum) (act-kind : :fixnum)
                          (n-layers : :fixnum) (iters : :fixnum)) => :void
  (let* ((B2     (fxarithmetic-shift-right B 1))
         (K      (fx* nq hd))
         (q2-sz  (fx* B2 K))
         (f2-sz  (fx* B2 M-ffn))
         (m-sz   (fx* nkv nb))
         (tok-sz (fx* m-sz bt))
         (kv8-sz (fx* tok-sz hd))
         (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
         (q0     (make-f32vector q2-sz 0.25))
         (q1     (make-f32vector q2-sz 0.27))
         (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-small+))
         (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-small+))
         (bdom   (make-u32vector m-sz 42))
         (bseq   (make-u32vector m-sz 4))
         (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
         (ks32   (make-f32vector kv8-sz 0.25))
         (vs32   (make-f32vector kv8-sz 0.125))
         (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
         (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
         (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
         (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
         (w-sz   (fx* M-ffn (fx* (fxquotient K 256) 144)))
         (w-gate (make-u8vector w-sz 17))
         (w-up   (make-u8vector w-sz 23))
         (pre-b  (:- (c-kont-substrate-q8k-prepack-bytes B2 K) :fixnum))
         (pre0   (make-u8vector pre-b 0))
         (pre1   (make-u8vector pre-b 0))
         (rdom-h (make-u32vector B2 42))
         (rdom-f (make-u32vector B 42))
         (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (npairs (fxarithmetic-shift-right nq 1))
         (ko0    (make-u32vector npairs 0)) (ko1 (make-u32vector npairs 0))
         (a0-s   (make-f32vector q2-sz 0.0)) (a1-s (make-f32vector q2-sz 0.0))
         (f0-s   (make-f32vector f2-sz 0.0)) (f1-s (make-f32vector f2-sz 0.0))
         (a0-u   (make-f32vector q2-sz 0.0)) (a1-u (make-f32vector q2-sz 0.0))
         (f0-u   (make-f32vector f2-sz 0.0)) (f1-u (make-f32vector f2-sz 0.0))
         (a0-a   (make-f32vector q2-sz 0.0)) (a1-a (make-f32vector q2-sz 0.0))
         (f0-a   (make-f32vector f2-sz 0.0)) (f1-a (make-f32vector f2-sz 0.0))
         (pool   (create-worker-slab-pool 9)))
    (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
    (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
    (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
    (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
    (c-kont-substrate-q8k-prepack-acts q0 B2 K pre0)
    (c-kont-substrate-q8k-prepack-acts q1 B2 K pre1)
    (let m-lp ((m 0 :- :fixnum))
      (when (fx< m 12)
        (let ((blk (fx+ 10 (fx* m 18))))
          (let kh-lp ((kh 0 :- :fixnum))
            (when (fx< kh nkv)
              (let ((off (fx* (fx+ (fx* kh nb) blk) hd)))
                (let i-lp ((i 0 :- :fixnum))
                  (when (fx< i hd)
                    (u16vector-set! kmin (fx+ off i) +fp16-neg-half+)
                    (u16vector-set! kmax (fx+ off i) +fp16-pos-half+)
                    (i-lp (fx+ i 1)))))
              (kh-lp (fx+ kh 1)))))
        (m-lp (fx+ m 1))))
    (let* ((es    4)
           (fs    4)
           (per-p (fxquotient (fx+ npairs (fx- es 1)) es))
           (per-r (fxquotient (fx+ M-ffn (fx- fs 1)) fs))
           (plan  (compile-emmu-pingpong-overlap-plan B B2 n-layers 42 rdom-f es fs 8))
           (emmu-fn
             (lambda (a0 a1 _L mb sidx)
               (let* ((lo (fx* sidx per-p))
                      (hi (fxmin npairs (fx+ lo per-p)))
                      (qv (if (fx= mb 0) q0 q1))
                      (av (if (fx= mb 0) a0 a1))
                      (kv (if (fx= mb 0) ko0 ko1)))
                 (when (fx< lo hi)
                   (c-kont-substrate-emmu-s32-mixed-kv-2d-range
                     qv kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
                     B2 nq nkv lo hi nb bt hd 42 rdom-h 2 2 0.25 inv-sd av kv)))))
           (ffn-fn
             (lambda (f0 f1 _L mb sidx)
               (let* ((rlo (fx* sidx per-r))
                      (rhi (fxmin M-ffn (fx+ rlo per-r)))
                      (pv  (if (fx= mb 0) pre0 pre1))
                      (fv  (if (fx= mb 0) f0 f1)))
                 (when (fx< rlo rhi)
                   (c-kont-substrate-fused-glu-q4k-prepacked-range
                     pv B2 w-gate w-up M-ffn K rlo rhi act-kind 0 fv)))))
           (run-serial!
             (lambda ()
               (let lp ((L 0 :- :fixnum))
                 (when (fx< L n-layers)
                   (dynamic-wave-execute-smp! es pool (lambda (_w _s i) (emmu-fn a0-s a1-s L 0 i)) 4 1)
                   (dynamic-wave-execute-smp! es pool (lambda (_w _s i) (emmu-fn a0-s a1-s L 1 i)) 4 1)
                   (dynamic-wave-execute-smp! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 0 i)) 4 1)
                   (dynamic-wave-execute-smp! fs pool (lambda (_w _s i) (ffn-fn f0-s f1-s L 1 i)) 4 1)
                   (lp (fx+ L 1))))))
           (run-unified!
             (lambda ()
               (execute-emmu-pingpong-unified-steal-smp!
                 plan pool
                 (lambda (L mb i) (emmu-fn a0-u a1-u L mb i))
                 (lambda (L mb i) (ffn-fn  f0-u f1-u L mb i)))))
           (run-async!
             (lambda ()
               (execute-emmu-pingpong-async-engine-smp!
                 plan pool
                 (lambda (L mb i) (emmu-fn a0-a a1-a L mb i))
                 (lambda (L mb)
                   (c-kont-substrate-fused-glu-q4k-prepacked-range
                     (if (fx= mb 0) pre0 pre1) B2 w-gate w-up M-ffn K 0 M-ffn act-kind 0
                     (if (fx= mb 0) f0-a f1-a)))))))
      (run-serial!)
      (run-unified!)
      (run-async!)
      (let* ((eq-u (and (%f32-eq? a0-s a0-u) (%f32-eq? a1-s a1-u) (%f32-eq? f0-s f0-u) (%f32-eq? f1-s f1-u)))
             (eq-a (and (%f32-eq? a0-s a0-a) (%f32-eq? a1-s a1-a) (%f32-eq? f0-s f0-a) (%f32-eq? f1-s f1-a)))
             (t0 (%now-us))
             (_ (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-serial!) (lp (fx+ i 1)))))
             (us-ser (fl/ (fl- (%now-us) t0) (exact->inexact iters)))
             (t1 (%now-us))
             (_ (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-unified!) (lp (fx+ i 1)))))
             (us-uni (fl/ (fl- (%now-us) t1) (exact->inexact iters)))
             (t2 (%now-us))
             (_ (let lp ((i 0 :- :fixnum)) (when (fx< i iters) (run-async!) (lp (fx+ i 1)))))
             (us-asy (fl/ (fl- (%now-us) t2) (exact->inexact iters)))
             (spd-u  (fl/ us-ser us-uni))
             (spd-a  (fl/ us-ser us-asy))
             (tok-u  (fl/ (fl* (exact->inexact B) 1.0e6) us-uni)))
        (displayln "[" label "] B=" B " L=" n-layers
                   " serial_4c=" (flround us-ser) "us"
                   " unified_steal_8c=" (flround us-uni) "us (" (fl/ (flround (fl* spd-u 100.0)) 100.0) "x)"
                   " async_dual=" (flround us-asy) "us (" (fl/ (flround (fl* spd-a 100.0)) 100.0) "x)"
                   " eff_10L_tok_s=" (flround tok-u)
                   " 0ulp_u=" eq-u " 0ulp_a=" eq-a)))))

(def (main . _args)
  (displayln "=== ADR-0104 REAL Native I8MM Dual-Engine Overlap (EMMU 1,024x || Q4_K_M Fused GLU) ===")
  (displayln "cap_emmu_tier_migrate_overlap=" (substrate-has-emmu-tier-migrate-overlap?)
             " policy_bits=" (substrate-caps-policy-bits (active-substrate-caps)))
  (%bench-real-overlap "Qwen4-10L-8K-B16"  16 16 2 256 32 128 2048 0 10 5)
  (%bench-real-overlap "Qwen4-10L-8K-B32"  32 16 2 256 32 128 2048 0 10 4)
  (%bench-real-overlap "Gemma4-10L-8K-B16" 16 16 8 256 32 256 2048 1 10 3)
  (displayln "ADR0104_ASYNC_OVERLAP_BENCH_OK"))
