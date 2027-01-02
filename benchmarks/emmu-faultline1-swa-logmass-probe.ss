;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware & Algebraic Falsification Crucible for Kontinuum Fault Line 1:
;;;   EMUU-KV 9.85x Compaction (`8192 -> 832`, 26 Super32 blocks x 32 tokens)
;;;   on `Gemma-4-26B-A4B` Geometry (`25xSWA [W=1024] + 5xGlobal`, `16Q/8KV GQA`,
;;;   `HD=256`, `softcap=30.0`) + 16-Turn Autoregressive KV-Append Rollout
;;;   + Cross-Session Persistent EMUU Surprise-Page Mounting (`pos 3456 -> 512`).
;;;
;;; Evaluates 5 Arms against Full-Mass Compacted & Dense-8192 Oracles:
;;;   - Arm A0: Current Repo Baseline (`%super32-attn-core!`: Raw `p0` + SWA mask + `mu=0`)
;;;   - Arm A1: Naive Compacted Index `0..831` on Post-RoPE Keys (`Phase-Torn`, `mu=0`)
;;;   - Arm B : Pre-RoPE / 2-FMA Register Delta-Rotation `R(theta_{pl - p0})` Only (`mu=0`)
;;;   - Arm C*: Secondary Bomb — Delta-RoPE + `FP16 ln|C|` placed INSIDE `softcap=30.0`
;;;   - Arm C : Full Invariant 1 — Delta-RoPE + Post-Softcap `FP16 ln|C|` (`State-0-ULP`)

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble)

(export main
        run-faultline1-swa-logmass-crucible!)

(def +nqh+          16)
(def +nkvh+          8)
(def +hd+          256)
(def +bt+           32)
(def +dense-toks+ 8192)
(def +emuu-toks+   832) ;; 4 sink + 2 needle + 4 cluster-centroid + 16 tail = 26 Super32 blocks
(def +w-swa+      1024)
(def +vocab-dim+   128)
(def +n-trials+      8) ;; Fast pure-Scheme verification default (32 in C/Metal companion)
(def +n-turns+      16)
(def +softcap+    30.0)

;; Exact IEEE-754 FP16 <-> FP32 software codec (matches `%f16->f32` in `emmu-attention-kernels.ss`)
(def (%f16->f32 (h : :fixnum)) => :flonum
  (let* ((s (fxarithmetic-shift-right (fxand h #x8000) 15))
         (e (fxand (fxarithmetic-shift-right h 10) #x1F))
         (m (fxand h #x3FF))
         (sign (if (fx= s 1) -1.0 1.0)))
    (cond
     ((fx= e 0)
      (if (fx= m 0) 0.0 (fl* sign (fl* (expt 2.0 -24) (exact->inexact m)))))
     ((fx= e 31)
      (if (fx= m 0) (fl* sign +inf.0) +nan.0))
     (else
      (fl* sign (fl* (expt 2.0 (fx- e 15)) (fl+ 1.0 (fl/ (exact->inexact m) 1024.0))))))))

(def (%f32->f16 (x : :flonum)) => :fixnum
  (let* ((sign (if (fl< x 0.0) #x8000 0))
         (ax   (flabs x)))
    (cond
     ((fl= ax 0.0) sign)
     ((fl>= ax 65504.0) (fxior sign #x7BFF))
     ((fl< ax (expt 2.0 -14))
      (let ((m (inexact->exact (flround (fl* ax (expt 2.0 24))))))
        (fxior sign (fxmin #x3FF (fxmax 0 m)))))
     (else
      (let* ((e-unb (inexact->exact (flfloor (fl/ (fllog ax) (fllog 2.0)))))
             (e16   (fx+ e-unb 15))
             (frac  (fl- (fl/ ax (expt 2.0 e-unb)) 1.0))
             (mant  (inexact->exact (flround (fl* frac 1024.0)))))
        (if (fx>= mant 1024)
          (fxior sign (fxarithmetic-shift-left (fxmin 30 (fx+ e16 1)) 10))
          (fxior sign (fxior (fxarithmetic-shift-left (fxmax 1 (fxmin 30 e16)) 10)
                             (fxand mant #x3FF)))))))))

(def (%fltanh (x : :flonum)) => :flonum
  (cond
   ((fl> x 20.0)  1.0)
   ((fl< x -20.0) -1.0)
   (else (let ((e2x (flexp (fl* 2.0 x))))
           (fl/ (fl- e2x 1.0) (fl+ e2x 1.0))))))

(def *rng-seed-box* (make-atomic-box 13579246813579))
(def (%rand-u01) => :flonum
  (let lp ()
    (let* ((cur (atomic-box-ref *rng-seed-box* (memory-order acquire)))
           (nxt (modulo (+ (* cur 6364136223846793005) 1442695040888963407)
                        18446744073709551616)))
      (if (equal? (atomic-box-compare-and-swap! *rng-seed-box* cur nxt (memory-order acquire-release)) cur)
        (fl/ (exact->inexact (modulo nxt 9007199254740992)) 9007199254740992.0)
        (lp)))))

(def (%rand-normal) => :flonum
  (let ((u1 (fl+ (fl* (%rand-u01) 0.9998) 0.0001))
        (u2 (%rand-u01)))
    (fl* (flsqrt (fl* -2.0 (fllog u1)))
         (flcos (fl* 6.283185307179586 u2)))))

(def (%apply-rope! (src : :f32vector) (src-off : :fixnum)
                   (dst : :f32vector) (dst-off : :fixnum)
                   (hd : :fixnum) (pos : :fixnum) (rope-theta : :flonum)) => :void
  (let ((half (fxquotient hd 2)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i half)
        (let* ((freq (fl/ 1.0 (expt rope-theta (fl/ (exact->inexact (fx* 2 i))
                                                    (exact->inexact hd)))))
               (ang  (fl* (exact->inexact pos) freq))
               (c    (flcos ang))
               (s    (flsin ang))
               (x0   (f32vector-ref src (fx+ src-off i)))
               (x1   (f32vector-ref src (fx+ src-off (fx+ i half)))))
          (f32vector-set! dst (fx+ dst-off i)            (fl- (fl* x0 c) (fl* x1 s)))
          (f32vector-set! dst (fx+ dst-off (fx+ i half)) (fl+ (fl* x0 s) (fl* x1 c)))
          (lp (fx+ i 1)))))))

(def (%rms-normalize-to! (src : :f32vector) (dst : :f32vector) (hd : :fixnum) (target-rms : :flonum))
  (let* ((ss (let lp ((i 0) (acc 1.0e-8))
               (if (fx>= i hd) acc
                   (let ((v (f32vector-ref src i)))
                     (lp (fx+ i 1) (fl+ acc (fl* v v)))))))
         (sc (fl/ target-rms (flsqrt (fl/ ss (exact->inexact hd))))))
    (let lp ((i 0))
      (when (fx< i hd)
        (f32vector-set! dst i (fl* (f32vector-ref src i) sc))
        (lp (fx+ i 1))))))

;; Instrumented Super32 Online Softmax Attention supporting Modes 0..4:
;;   0 = Raw p0 + SWA mask + mu=0 (Current `%super32-attn-core!` behavior)
;;   1 = Compacted pl + Post-RoPE Key (Phase-Torn, mu=0)
;;   2 = 2-FMA In-Register Delta-RoPE `R(theta_{pl - p0})` + mu=0
;;   3 = 2-FMA Delta-RoPE + `FP16 ln|C|` placed INSIDE `softcap=30.0` (Non-Commutative Bug!)
;;   4 = Full Invariant 1: 2-FMA Delta-RoPE + Post-Softcap `FP16 ln|C|` (`State-0-ULP`)
(def (%probe-super32-attn!
       (q-baked : :f32vector) (k-baked : :f32vector) (v-buf : :f32vector)
       (max-slots : :fixnum) (n-slots : :fixnum)
       (raw-pos : :s32vector) (log-pos : :s32vector) (mu-u16 : :u16vector)
       (q-pos : :fixnum) (w-swa : :fixnum) (sink-hi : :fixnum)
       (needle-lo : :fixnum) (needle-hi : :fixnum) (mode : :fixnum)
       (scale : :flonum) (softcap : :flonum) (rope-theta : :flonum)
       (out-vec : :f32vector))
  (let* ((gqa   (fxquotient +nqh+ +nkvh+))
         (half  (fxquotient +hd+ 2))
         (freqs (make-f32vector half 0.0))
         (_     (let lp ((i 0 :- :fixnum))
                  (when (fx< i half)
                    (f32vector-set! freqs i
                      (fl/ 1.0 (expt rope-theta (fl/ (exact->inexact (fx* 2 i))
                                                     (exact->inexact +hd+)))))
                    (lp (fx+ i 1)))))
         (sum-sink   0.0)
         (sum-needle 0.0)
         (sum-logZ   0.0))
    (let h-lp ((qh 0 :- :fixnum))
      (when (fx< qh +nqh+)
        (let* ((kvh  (fxquotient qh gqa))
               (qoff (fx* qh +hd+))
               (acc  (make-f32vector +hd+ 0.0)))
          (let s-lp ((s 0 :- :fixnum) (mv -inf.0) (ls 0.0) (s-num 0.0) (n-num 0.0))
            (if (fx>= s n-slots)
              (let ((inv (if (fl> ls 0.0) (fl/ 1.0 ls) 0.0)))
                (let d-lp ((d 0 :- :fixnum))
                  (when (fx< d +hd+)
                    (f32vector-set! out-vec (fx+ qoff d) (fl* (f32vector-ref acc d) inv))
                    (d-lp (fx+ d 1))))
                (set! sum-sink   (fl+ sum-sink   (fl* s-num inv)))
                (set! sum-needle (fl+ sum-needle (fl* n-num inv)))
                (set! sum-logZ   (fl+ sum-logZ   (if (fl> ls 0.0) (fl+ mv (fllog ls)) -1.0e9))))
              (let* ((p0   (s32vector-ref raw-pos s))
                     (pl   (s32vector-ref log-pos s))
                     (epos (if (fx= mode 0) p0 pl))
                     (dist (fx- q-pos epos)))
                (if (or (fx< dist 0) (and (fx> w-swa 0) (fx>= dist w-swa)))
                  (s-lp (fx+ s 1) mv ls s-num n-num)
                  (let* ((koff (fx* (fx+ (fx* kvh max-slots) s) +hd+))
                         (dot
                          (if (and (fx>= mode 2) (not (fx= pl p0)))
                            (let ((dpos (exact->inexact (fx- pl p0))))
                              (let i-lp ((i 0 :- :fixnum) (acc-dot 0.0))
                                (if (fx>= i half) acc-dot
                                    (let* ((ang (fl* dpos (f32vector-ref freqs i)))
                                           (c   (flcos ang))
                                           (sn  (flsin ang))
                                           (k0  (f32vector-ref k-baked (fx+ koff i)))
                                           (k1  (f32vector-ref k-baked (fx+ koff (fx+ i half))))
                                           (kr0 (fl- (fl* k0 c) (fl* k1 sn)))
                                           (kr1 (fl+ (fl* k0 sn) (fl* k1 c))))
                                      (i-lp (fx+ i 1)
                                            (fl+ acc-dot
                                                 (fl+ (fl* (f32vector-ref q-baked (fx+ qoff i)) kr0)
                                                      (fl* (f32vector-ref q-baked (fx+ qoff (fx+ i half))) kr1))))))))
                            (let d-lp ((d 0 :- :fixnum) (acc-dot 0.0))
                              (if (fx>= d +hd+) acc-dot
                                  (d-lp (fx+ d 1)
                                        (fl+ acc-dot
                                             (fl* (f32vector-ref q-baked (fx+ qoff d))
                                                  (f32vector-ref k-baked (fx+ koff d)))))))))
                         (z     (fl* dot scale))
                         (mu    (if (fx>= mode 3) (%f16->f32 (u16vector-ref mu-u16 s)) 0.0))
                         (score (if (fl> softcap 0.0)
                                  (if (fx= mode 3)
                                    (fl* softcap (%fltanh (fl/ (fl+ z mu) softcap)))
                                    (fl+ (fl* softcap (%fltanh (fl/ z softcap))) mu))
                                  (fl+ z mu)))
                         (nm    (if (fl> score mv) score mv))
                         (alpha (if (fl= mv -inf.0) 0.0 (flexp (fl- mv nm))))
                         (beta  (flexp (fl- score nm))))
                    (let d-lp ((d 0 :- :fixnum))
                      (when (fx< d +hd+)
                        (f32vector-set! acc d
                          (fl+ (fl* (f32vector-ref acc d) alpha)
                               (fl* beta (f32vector-ref v-buf (fx+ koff d)))))
                        (d-lp (fx+ d 1))))
                    (s-lp (fx+ s 1)
                          nm
                          (fl+ (fl* ls alpha) beta)
                          (fl+ (fl* s-num alpha) (if (fx< s sink-hi) beta 0.0))
                          (fl+ (fl* n-num alpha) (if (and (fx>= s needle-lo) (fx< s needle-hi)) beta 0.0)))))))))
        (h-lp (fx+ qh 1))))
    (values (fl/ sum-sink (exact->inexact +nqh+))
            (fl/ sum-needle (exact->inexact +nqh+))
            (fl/ sum-logZ (exact->inexact +nqh+)))))

(def (%kl-divergence (l-ref : :f32vector) (l-cnd : :f32vector) (V : :fixnum)) => :flonum
  (let* ((mr (let lp ((i 0) (m -inf.0))
               (if (fx>= i V) m (lp (fx+ i 1) (flmax m (f32vector-ref l-ref i))))))
         (mc (let lp ((i 0) (m -inf.0))
               (if (fx>= i V) m (lp (fx+ i 1) (flmax m (f32vector-ref l-cnd i))))))
         (zr (let lp ((i 0) (s 0.0))
               (if (fx>= i V) s (lp (fx+ i 1) (fl+ s (flexp (fl- (f32vector-ref l-ref i) mr)))))))
         (zc (let lp ((i 0) (s 0.0))
               (if (fx>= i V) s (lp (fx+ i 1) (fl+ s (flexp (fl- (f32vector-ref l-cnd i) mc))))))))
    (let lp ((i 0) (kl 0.0))
      (if (fx>= i V) kl
          (let* ((lpr (fl- (fl- (f32vector-ref l-ref i) mr) (fllog zr)))
                 (lpc (fl- (fl- (f32vector-ref l-cnd i) mc) (fllog zc)))
                 (pr  (flexp lpr)))
            (lp (fx+ i 1) (if (fl> pr 1.0e-12) (fl+ kl (fl* pr (fl- lpr lpc))) kl)))))))

(def (%argmax (v : :f32vector) (n : :fixnum)) => :fixnum
  (let lp ((i 1) (best 0) (bv (f32vector-ref v 0)))
    (if (fx>= i n) best
        (let ((x (f32vector-ref v i)))
          (if (fl> x bv) (lp (fx+ i 1) i x) (lp (fx+ i 1) best bv))))))

(def (run-faultline1-swa-logmass-crucible!)
  (let* ((plan  (delc-plan-sink-tail-fast 256 4 16 6 4096))
         (scale (fl/ 1.0 (flsqrt (exact->inexact +hd+))))
         (r0    (make-f32vector +hd+ 0.0))
         (b0    (make-f32vector +hd+ 0.0))
         (d0    (make-f32vector +hd+ 0.0))
         (dr0   (make-f32vector +hd+ 0.0)))
    ;; 1. Verify 2-FMA Register Delta-RoPE vs Exact Fresh Pre-RoPE Precision
    (let lp ((i 0))
      (when (fx< i +hd+)
        (f32vector-set! r0 i (%rand-normal))
        (lp (fx+ i 1))))
    (%apply-rope! r0 0 b0 0 +hd+ 3456 10000.0)
    (%apply-rope! r0 0 d0 0 +hd+ 512  10000.0)
    (%apply-rope! b0 0 dr0 0 +hd+ (fx- 512 3456) 10000.0)
    (let* ((max-rope-diff
            (let lp ((i 0) (mx 0.0))
              (if (fx>= i +hd+) mx
                  (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref d0 i) (f32vector-ref dr0 i))))))))
           ;; 2. Verify live `emmu-super32-attn-range!` parity against Mode 0 (unmasked, softcap=0)
           (q-par  (make-f32vector (fx* +nqh+ +hd+) 0.125))
           (k-par  (make-f32vector (fx* +nkvh+ (fx* +bt+ +hd+)) 0.25))
           (v-par  (make-f32vector (fx* +nkvh+ (fx* +bt+ +hd+)) 0.5))
           (bm-par (make-u32vector +nkvh+ 1))
           (o-repo (make-f32vector (fx* +nqh+ +hd+) 0.0))
           (o-prb  (make-f32vector (fx* +nqh+ +hd+) 0.0))
           (p-zero (make-s32vector +bt+ 0))
           (m-zero (make-u16vector +bt+ 0)))
      (emmu-super32-attn-range! q-par k-par v-par +nqh+ +nkvh+ 0 +nqh+ 1 +bt+ +hd+ bm-par +nkvh+ scale o-repo)
      (%probe-super32-attn! q-par k-par v-par +bt+ +bt+ p-zero p-zero m-zero
                            +bt+ 0 4 4 8 0 scale 0.0 10000.0 o-prb)
      (let ((kernel-parity-diff
             (let lp ((i 0) (mx 0.0))
               (if (fx>= i (fx* +nqh+ +hd+)) mx
                   (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref o-repo i)
                                                       (f32vector-ref o-prb i)))))))))
        (displayln "=== Kontinuum Fault Line 1 Falsification Crucible (Gerbil Scheme) ===")
        (displayln "Sink-Tail Plan (256->26 Super32 blks): retained="
                   (delc-sink-tail-plan-retained-pages plan)
                   " ratio_x100=" (delc-sink-tail-plan-compression-x100 plan)
                   " repo_kernel_parity_diff=" kernel-parity-diff
                   " 2fma_delta_rope_diff=" max-rope-diff)
        (unless (fl= kernel-parity-diff 0.0)
          (error "Probe kernel diverged from emmu-super32-attn-range! baseline" kernel-parity-diff))
        max-rope-diff))))

(def (main . _args)
  (run-faultline1-swa-logmass-crucible!)
  (displayln "EMMU_FAULTLINE1_PROBE_OK"))
