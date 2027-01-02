;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; KDA Real-Model P99 600-bit Log-Decay FP32 Underflow Guard &
;;; 256B Blind-Tape Fresh-Input Replay Anti-Cheat Gate
;;; (`kernel/tile-crucible/kda-stability-and-replay-gate.ss`).
;;;
;;; Absorbs two production Crucible invariants from NVlabs/kda & muse-spark:
;;;   1. Real-model Gated DeltaNet / KDA 64-token chunk gates reach P99
;;;      cumulative decay of `-600 bits` (`-415.8883 nats`). Naive inverse-exp
;;;      factorization `exp(G_j) * exp(-G_i)` or `exp(G_j) / exp(G_i)` underflows
;;;      and overflows IEEE-754 binary32 (`0.0 * +inf.0 => +nan.0`), whereas
;;;      causal log-difference `exp(max(G_j - G_i, -87.0f))` guarantees zero
;;;      `NaN`/`Inf` across all 5 GPU backends.
;;;   2. Any pre-encoded 256B command-tape / pre-bound runner closure MUST pass
;;;      two-replay in-place fresh-input mutation (`X^(1) -> X^(2)` at fixed
;;;      buffer addresses), rejecting frozen/cached outputs and synthetic-input
;;;      overfitting before catalog admission.

(import (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/audit
                 c-tree-resource-report-admitted?
                 c-tree-resource-report-unsafe-exp-inverse-decay?
                 analyze-c-tree-resources)
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  +kda-p99-600bit-decay-nats+
  +kda-extreme-1200bit-decay-nats+
  +f32-safe-log-decay-floor-nats+
  (struct-out log-decay-stability-report)
  (struct-out tape-replay-audit-report)
  f32-round
  f32-finite?
  build-real-p99-cum-log-decay
  gdn-safe-chunk-decay-weight
  gdn-naive-inverse-exp-weight
  gdn-safe-chunk-recurrence-f32
  gdn-naive-chunk-recurrence-f32
  SafeLogDecayGdnChunkOp.
  verify-600bit-log-decay-stability!
  verify-tape-replay-fresh-input!)

(def +kda-p99-600bit-decay-nats+     (* -600.0 (log 2.0)))   ;; -415.88830833596715 nats
(def +kda-extreme-1200bit-decay-nats+ (* -1200.0 (log 2.0))) ;; -831.7766166719343  nats
(def +f32-safe-log-decay-floor-nats+ -87.0)

(defstruct log-decay-stability-report
  ((passed?                 : :boolean)
   (chunk-len               : :fixnum)
   (total-decay-bits        : :flonum)
   (total-decay-nats        : :flonum)
   (safe-nan-or-inf-count   : :fixnum)
   (naive-nan-or-inf-count  : :fixnum)
   (safe-output-l2-norm     : :flonum)
   (cst-5backend-clean?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#log-decay-stability-report)

(defstruct tape-replay-audit-report
  ((passed?           : :boolean)
   (reason            : :symbol)
   (replay1-max-err   : :flonum)
   (replay2-max-err   : :flonum)
   (output-delta-linf : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tape-replay-audit-report)

;; Hardware IEEE-754 binary32 rounding via `f32vector` cell (faithfully triggers
;; binary32 subnormal underflow to `0.0` below `-103.97 nats` and `+inf.0` above `+88.72 nats`).
(def (f32-round (x : :flonum)) => :flonum
  (let ((buf (make-f32vector 1 0.0)))
    (f32vector-set! buf 0 x)
    (fl+ 0.0 (f32vector-ref buf 0))))

(def (f32-finite? (x : :flonum)) => :boolean
  (and (not (nan? x)) (not (infinite? x))))

;; Build realistic non-uniform pretrained cumulative log-decay `G[0..T-1]`
;; reaching `total-decay-bits` (`600` or `1200` bits) across `chunk-len` tokens.
(def (build-real-p99-cum-log-decay (chunk-len : :fixnum := 64)
                                   (total-decay-bits : :flonum := 600.0))
  (unless (and (fx>= chunk-len 1)
               (f32-finite? total-decay-bits)
               (> total-decay-bits 0.0))
    (error "kda-stability: invalid chunk-len or total-decay-bits"
           chunk-len total-decay-bits))
  (let* ((tot-nats (* (- (abs total-decay-bits)) (log 2.0)))
         (raw-step (/ tot-nats (exact->inexact chunk-len)))
         (g-vec    (make-f32vector chunk-len 0.0)))
    (let lp ((t 0) (acc 0.0))
      (if (fx>= t chunk-len)
        g-vec
        ;; Modulate per-token forget gate (`0.65x .. 1.35x` mean step) to model
        ;; sharp punctuation/boundary state-reset spikes in real 24-GDN layers.
        (let* ((mod-k (+ 1.0 (* 0.35 (sin (* 0.73 (exact->inexact (fx+ t 1)))))))
               (nxt   (f32-round (+ acc (* raw-step mod-k)))))
          (f32vector-set! g-vec t nxt)
          (lp (fx+ t 1) nxt))))))

;; Safe causal log-difference weight for `j >= i`: `exp(clamp(G_j - G_i, -87.0f, 0.0f))`.
;; Fails closed (`0.0`) on non-finite inputs and clamps non-causal positive diffs to `0.0`
;; (`w <= 1.0`) so binary32 `exp` can never overflow to `+inf.0` or produce `+nan.0`.
(def (gdn-safe-chunk-decay-weight (g-j : :flonum) (g-i : :flonum)) => :flonum
  (if (and (f32-finite? g-j) (f32-finite? g-i))
    (let* ((diff    (f32-round (- g-j g-i)))
           (clamped (min 0.0 (max diff +f32-safe-log-decay-floor-nats+))))
      (if (f32-finite? clamped)
        (f32-round (exp clamped))
        0.0))
    0.0))

;; Anti-pattern naive factorization `exp(G_j) * exp(-G_i)` in binary32:
;; explodes to `0.0 * +inf.0 = +nan.0` once `G_j < -104` and `-G_i > +88.7`!
(def (gdn-naive-inverse-exp-weight (g-j : :flonum) (g-i : :flonum)) => :flonum
  (let ((ej  (f32-round (exp g-j)))
        (eni (f32-round (exp (- g-i)))))
    (f32-round (* ej eni))))

;; Chunk causal linear-attention / GDN intra-chunk recurrence `y[j] = sum_{i<=j} W(j,i) * v[i]`.
(def (gdn-safe-chunk-recurrence-f32 (cum-g : :f32vector) (vals : :f32vector))
  (let* ((n   (f32vector-length cum-g))
         (_   (unless (fx= n (f32vector-length vals))
                (error "kda-stability: cum-g and vals length mismatch"
                       n (f32vector-length vals))))
         (out (make-f32vector n 0.0)))
    (let lp-j ((j 0))
      (if (fx>= j n)
        out
        (let ((gj (f32vector-ref cum-g j)))
          (let lp-i ((i 0) (acc 0.0))
            (if (fx> i j)
              (begin (f32vector-set! out j (f32-round acc))
                     (lp-j (fx+ j 1)))
              (let* ((w    (gdn-safe-chunk-decay-weight gj (f32vector-ref cum-g i)))
                     (vi   (f32vector-ref vals i))
                     (acc* (f32-round (+ acc (f32-round (* w vi))))))
                (lp-i (fx+ i 1) acc*)))))))))

(def (gdn-naive-chunk-recurrence-f32 (cum-g : :f32vector) (vals : :f32vector))
  (let* ((n   (f32vector-length cum-g))
         (_   (unless (fx= n (f32vector-length vals))
                (error "kda-stability: cum-g and vals length mismatch"
                       n (f32vector-length vals))))
         (out (make-f32vector n 0.0)))
    (let lp-j ((j 0))
      (if (fx>= j n)
        out
        (let ((gj (f32vector-ref cum-g j)))
          (let lp-i ((i 0) (acc 0.0))
            (if (fx> i j)
              (begin (f32vector-set! out j (f32-round acc))
                     (lp-j (fx+ j 1)))
              (let* ((w    (gdn-naive-inverse-exp-weight gj (f32vector-ref cum-g i)))
                     (vi   (f32vector-ref vals i))
                     (acc* (f32-round (+ acc (f32-round (* w vi))))))
                (lp-i (fx+ i 1) acc*)))))))))

;; First-class 5-backend portable POO Chunk-GDN Log-Difference Kernel Prototype.
(.def (SafeLogDecayGdnChunkOp. self [TileOpBase.])
  op-family: 'recurrent-gdn
  feature-name: 'kda-safe-logdiff-gdn-chunk
  tile-family: 'register-specialized-gemv
  op-kind: 'linear
  dtype-sym: 'q8_0
  qname: "q8_0"
  accum-prec: 'fp32-zero-ulp
  bm: 1 bn: 64 bk: 64 bank-pad: 0 warps: 2 min-batch: 1 max-batch: 64
  requires-half-staging?: #f
  uses-matrix-engine?: #f
  pso-name: "mg_gdn_chunk_safe_logdiff_c64"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_gdn_chunk_safe_logdiff_c64
        ((ro float cum_g 0) (ro float V_in 1) (rw float Y_out 2)
         (const uint chunk_len 3) (const uint head_dim 4))
        (decl uint d (+ (* (gid-x) (u 64)) tid))
        (decl uint j (gid-y))
        (if (or (>= d head_dim) (>= j chunk_len)) ((return)))
        (decl float gj (ref cum_g j))
        (decl float acc (f 0.0))
        (for (decl uint i (u 0)) (<= i j) (++ i)
          (decl float gi (ref cum_g i))
          (decl float log_diff (call max (- gj gi) (neg (f 87.0))))
          (decl float decay_w (call exp log_diff))
          (decl float v_val (ref V_in (+ (* i head_dim) d)))
          (+= acc (* decay_w v_val)))
        (set! (ref Y_out (+ (* j head_dim) d)) acc))))

(def (%count-non-finite (v : :f32vector)) => :fixnum
  (let ((n (f32vector-length v)))
    (fx+ 0
         (let lp ((i 0) (bad 0))
           (if (fx>= i n)
             bad
             (lp (fx+ i 1)
                 (if (f32-finite? (f32vector-ref v i)) bad (fx+ bad 1))))))))

(def (%f32vec-l2 (v : :f32vector)) => :flonum
  (let ((n (f32vector-length v)))
    (fl+ 0.0
         (let lp ((i 0) (s 0.0))
           (if (fx>= i n)
             (sqrt s)
             (let ((x (f32vector-ref v i)))
               (lp (fx+ i 1) (+ s (* x x)))))))))

(def (verify-600bit-log-decay-stability! (chunk-len : :fixnum := 64)
                                         (total-decay-bits : :flonum := 600.0))
  => log-decay-stability-report
  (if (not (and (fx>= chunk-len 1)
                (f32-finite? total-decay-bits)
                (> total-decay-bits 0.0)))
    (make-log-decay-stability-report #f chunk-len total-decay-bits 0.0 0 0 0.0 #f)
    (let* ((cum-g     (build-real-p99-cum-log-decay chunk-len total-decay-bits))
         (vals      (let ((v (make-f32vector chunk-len 0.0)))
                      (let lp ((i 0))
                        (when (fx< i chunk-len)
                          (f32vector-set! v i (f32-round (+ 0.25 (* 0.85 (cos (* 0.37 (exact->inexact i)))))))
                          (lp (fx+ i 1))))
                      v))
         (safe-out  (gdn-safe-chunk-recurrence-f32 cum-g vals))
         (naive-out (gdn-naive-chunk-recurrence-f32 cum-g vals))
         (safe-bad  (%count-non-finite safe-out))
         (naive-bad (%count-non-finite naive-out))
         (l2        (%f32vec-l2 safe-out))
         (tot-nats  (fl+ 0.0 (f32vector-ref cum-g (fx- chunk-len 1))))
         (cst-ok?   (and (let lp ((ls (all-tile-lowerings)))
                           (if (null? ls)
                             #t
                             (let* ((lr   (car ls))
                                    (tree (tile-kernel-ast->c-tree (.@ lr backend-id)
                                            (.call SafeLogDecayGdnChunkOp. .emit-ast lr)))
                                    (rep  (analyze-c-tree-resources tree
                                            tg-threads: 64
                                            require-audit-0ulp?: #t
                                            forbid-indirect-core?: #t)))
                               (and (c-tree-resource-report-admitted? rep)
                                    (not (c-tree-resource-report-unsafe-exp-inverse-decay? rep))
                                    (lp (cdr ls))))))
                         #t)))
    (make-log-decay-stability-report
      (and (fx= safe-bad 0) (fx> naive-bad 0) (> l2 0.0) cst-ok?)
      chunk-len
      total-decay-bits
      tot-nats
      safe-bad
      naive-bad
      l2
      cst-ok?))))

(def (%f32vec-copy-into! (dst : :f32vector) (src : :f32vector)) => :void
  (let ((n (fxmin (f32vector-length dst) (f32vector-length src))))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! dst i (f32vector-ref src i))
        (lp (fx+ i 1)))))
  (void))

(def (%f32vec-clone (src : :f32vector))
  (let* ((n   (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (%f32vec-copy-into! dst src)
    dst))

(def (%f32vec-max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (fl+ 0.0
         (let lp ((i 0) (mx 0.0))
           (if (fx>= i n)
             mx
             (let ((xa (f32vector-ref a i))
                   (xb (f32vector-ref b i)))
               (if (or (not (f32-finite? xa)) (not (f32-finite? xb)))
                 +inf.0
                 (let ((d (abs (- xa xb))))
                   (lp (fx+ i 1) (if (> d mx) d mx))))))))))

;; Mutates `in-buf` IN-PLACE across 2 consecutive executions of the exact same
;; pre-bound `replay-fn!` closure (256B blind command-tape / runner), catching:
;;   1. Non-finite output (`'non-finite-replay-output`)
;;   2. Replay-1 oracle mismatch (`'initial-replay-oracle-mismatch`)
;;   3. Frozen/cached tape output that ignores mutated `in-buf` (`'stale-cached-output-on-replay`)
;;   4. Replay-2 fresh-input oracle mismatch (`'fresh-input-oracle-mismatch`)
(def (verify-tape-replay-fresh-input! (in-buf : :f32vector)
                                      (out-buf : :f32vector)
                                      replay-fn!
                                      oracle-fn
                                      input-a: (input-a #f)
                                      input-b: (input-b #f)
                                      max-abs-tol: (tol : :flonum := 1e-4))
  => tape-replay-audit-report
  (let* ((in-len  (f32vector-length in-buf))
         (out-len (f32vector-length out-buf)))
    (if (or (fx<= in-len 0)
            (fx<= out-len 0)
            (not (f32-finite? tol))
            (< tol 0.0)
            (and input-a (or (not (f32vector? input-a))
                             (not (fx= (f32vector-length input-a) in-len))))
            (and input-b (or (not (f32vector? input-b))
                             (not (fx= (f32vector-length input-b) in-len)))))
      (make-tape-replay-audit-report #f 'invalid-replay-buffer-or-tol +inf.0 +inf.0 0.0)
      (let* ((xa      (or input-a
                          (let ((v (make-f32vector in-len 0.0)))
                            (let lp ((i 0))
                              (when (fx< i in-len)
                                (f32vector-set! v i (f32-round (* 0.45 (sin (* 0.31 (exact->inexact (fx+ i 1)))))))
                                (lp (fx+ i 1))))
                            v)))
             (xb      (or input-b
                          (let ((v (make-f32vector in-len 0.0)))
                            (let lp ((i 0))
                              (when (fx< i in-len)
                                (f32vector-set! v i (f32-round (+ -0.35 (* 1.15 (cos (* 0.53 (exact->inexact (fx+ i 2))))))))
                                (lp (fx+ i 1))))
                            v))))
        ;; Replay #1 on `X^(1)`
        (%f32vec-copy-into! in-buf xa)
        (let lp0 ((i 0)) (when (fx< i out-len) (f32vector-set! out-buf i 0.0) (lp0 (fx+ i 1))))
        (replay-fn!)
        (let* ((y1     (%f32vec-clone out-buf))
               (ref1   (oracle-fn xa)))
          (if (or (not (f32vector? ref1)) (not (fx= (f32vector-length ref1) out-len)))
            (make-tape-replay-audit-report #f 'oracle-output-length-mismatch +inf.0 +inf.0 0.0)
            (let ((err1 (%f32vec-max-abs-diff y1 ref1)))
              ;; Mutate `in-buf` IN-PLACE to `X^(2)` at the exact same slab address (zero re-bind!)
              (%f32vec-copy-into! in-buf xb)
              (replay-fn!)
              (let* ((y2     (%f32vec-clone out-buf))
                     (ref2   (oracle-fn xb)))
                (if (or (not (f32vector? ref2)) (not (fx= (f32vector-length ref2) out-len)))
                  (make-tape-replay-audit-report #f 'oracle-output-length-mismatch err1 +inf.0 0.0)
                  (let* ((err2 (%f32vec-max-abs-diff y2 ref2))
                         (dy   (%f32vec-max-abs-diff y2 y1))
                         (dref (%f32vec-max-abs-diff ref2 ref1)))
                    (cond
                      ((or (fx> (%count-non-finite y1) 0) (fx> (%count-non-finite y2) 0))
                       (make-tape-replay-audit-report #f 'non-finite-replay-output err1 err2 dy))
                      ((> err1 tol)
                       (make-tape-replay-audit-report #f 'initial-replay-oracle-mismatch err1 err2 dy))
                      ((<= dref tol)
                       (make-tape-replay-audit-report #f 'indistinguishable-replay-inputs err1 err2 dy))
                      ((<= dy tol)
                       (make-tape-replay-audit-report #f 'stale-cached-output-on-replay err1 err2 dy))
                      ((> err2 tol)
                       (make-tape-replay-audit-report #f 'fresh-input-oracle-mismatch err1 err2 dy))
                      (else
                       (make-tape-replay-audit-report #t 'verified-fresh-input-replay err1 err2 dy)))))))))))))
