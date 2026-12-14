;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Barrier-Free Cross-Op Super-Stage Fusion Rewriter (`runtime/decode/superstage-fusion-rewriter.ss`).
;;;
;;; Grounded in Lean 4: `CrossOpSuperstageAndSparseSplitKSafety.lean`
;;; (`cs_module_layering_acyclic`, `cs_gdn_channel_partition_bijective`,
;;;  `cs_merge_norm_reg_slots_cover_all`, `[RED-NEG-CS-1..4]`, `0 sorry`, `0 axiom`):
;;;   - Pattern 1 `'gdn-conv-l2`: collapses adjacent `GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)`
;;;     into a single `16 B`-SRAM `mg_gdn_conv1d_silu_l2norm_b` dispatch across ALL `B >= 1`
;;;     (linear, M-Cone, Tree-WY `ro_flag=3`, prefill), skipping cleanly when `save-r != 0`
;;;     so speculative state snapshot blits execute verbatim!
;;;   - Pattern 2 `'rmsnorm-merge`: collapses adjacent `RMSNORM(1) + MERGE_NORM_SCALE(3)`
;;;     with conservative dead-scratch proof on `b_tmp` (`pvm-scratch-buf-dead-after?`) and
;;;     strict anti-aliasing into a single `128 B`-SRAM `mg_rmsnorm_merge_norm_scale_b`
;;;     dispatch across ALL `B >= 1` (literal `0-ULP` via `fma` anti-reassociation barrier).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        "unified-wave-compiler.ss"
        "persistent-megakernel-matcher.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out superstage-fusion-bank)
  superstage-fusion-bank-discover!
  superstage-fusion-bank-install-rewriter!
  superstage-fusion-bank-restore-rewriter!
  superstage-fusion-bank-reset-stats!
  superstage-fusion-bank-stats
  SuperstageFusionRewriter.)

(def +sf-op-rmsnorm+          1)
(def +sf-op-merge-norm-scale+ 3)
(def +sf-op-gdn-conv-silu+    17)
(def +sf-op-gdn-l2norm-qk+    18)

(def (%h-scratch (bid : :fixnum)) => :fixnum
  (if (and (fx>= bid 0) (fx< bid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-scratch+ bid)
    +gpu-buf-none+))

(def (%h-weight (wid : :fixnum)) => :fixnum
  (if (and (fx>= wid 0) (fx< wid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-weight+ wid)
    +gpu-buf-none+))

(def (%valid-w? (w : :fixnum)) => :boolean
  (and (fx>= w 0) (fx< w #x0FFFFFFF)))

(def (%rt-slot1 (tenc : graph-tape-encoder)) => :fixnum
  (let* ((fn (graph-tape-encoder-runtime-bufs-fn tenc))
         (rb (and fn (fn))))
    (if (and rb (vector? rb) (fx> (vector-length rb) 1))
      (%h-scratch (vector-ref rb 1))
      +gpu-buf-none+)))

(defstruct superstage-fusion-bank
  ((p-gdn-conv-l2       : :fixnum)
   (p-rmsnorm-merge     : :fixnum)
   (fusion-plan         : :vector)
   (plan-gdn-conv-l2    : :fixnum)
   (plan-rmsnorm-merge  : :fixnum)
   (gdn-conv-l2-hits    : :fixnum)
   (rmsnorm-merge-hits  : :fixnum)
   (dispatches-saved    : :fixnum)
   (revision            : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#superstage-fusion-bank)

(def (%resolve-slot1 (tenc : graph-tape-encoder) (name : :string)) => :fixnum
  (let ((id ((graph-tape-encoder-resolve-pso-fn tenc) 1 name -1 0 0 0 0)))
    (if (and (fixnum? id) (fx>= id 0)) id -1)))

;; Static O(N) graph scan verifying Lean 4 admissibility predicates
;; (`cs_gdn_channel_partition_bijective`, `[RED-NEG-CS-1..4]`).
(def (superstage-fusion-bank-discover! (tenc : graph-tape-encoder)) => superstage-fusion-bank
  (let* ((nops    (graph-tape-encoder-n-ops tenc))
         (read-fn (graph-tape-encoder-read-op-fn tenc))
         (p-gdn   (%resolve-slot1 tenc "mg_gdn_conv1d_silu_l2norm_b"))
         (p-mrg   (%resolve-slot1 tenc "mg_rmsnorm_merge_norm_scale_b"))
         (ops     (make-vector nops #f))
         (plan    (make-vector nops #f))
         (n-gdn   0)
         (n-mrg   0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
        (read-fn i v)
        (vector-set! ops i v)))
    (let ((read-op (lambda (idx) (vector-ref ops idx))))
      (let lp ((i 0))
        (when (fx< (fx+ i 1) nops)
          (let* ((o0 (vector-ref ops i))
                 (o1 (vector-ref ops (fx+ i 1)))
                 (k0 (u32vector-ref o0 0))
                 (k1 (u32vector-ref o1 0)))
            (cond
              ;; Pattern 1: `GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)` -> `mg_gdn_conv1d_silu_l2norm_b`
              ((and (fx>= p-gdn 0)
                    (fx= k0 +sf-op-gdn-conv-silu+)
                    (fx= k1 +sf-op-gdn-l2norm-qk+))
               (let* ((qkv0 (u32vector-ref o0 1))
                      (st0  (u32vector-ref o0 2))
                      (w0   (u32vector-ref o0 9))
                      (n-ch (u32vector-ref o0 25))
                      (s0   (u32vector-ref o0 37))
                      (qkv1 (u32vector-ref o1 1))
                      (nk   (u32vector-ref o1 25))
                      (dk   (u32vector-ref o1 26))
                      (s1   (u32vector-ref o1 37))
                      (eps1 (u32vector-ref o1 33)))
                 (if (and (pvm-valid-buf? qkv0) (pvm-valid-buf? st0) (%valid-w? w0)
                          (fx= qkv1 qkv0) (fx= s1 s0) (fx> s0 0) (fx= (fxmodulo s0 4) 0)
                          (fx= dk 128) (fx> n-ch 0) (fx= (fxmodulo n-ch 128) 0)
                          (fx> nk 0) (fx<= (fx* 2 nk dk) n-ch))
                   (begin
                     (vector-set! plan i
                       (vector 'gdn-conv-l2 qkv0 st0 w0 n-ch (fxquotient s0 4) nk dk eps1))
                     (set! n-gdn (fx+ n-gdn 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 2: `RMSNORM(1) + MERGE_NORM_SCALE(3)` -> `mg_rmsnorm_merge_norm_scale_b`
              ((and (fx>= p-mrg 0)
                    (fx= k0 +sf-op-rmsnorm+)
                    (fx= k1 +sf-op-merge-norm-scale+))
               (let* ((src-m  (u32vector-ref o0 1))
                      (b-tmp  (u32vector-ref o0 2))
                      (w-m    (u32vector-ref o0 9))
                      (H0     (u32vector-ref o0 25))
                      (eps-m  (u32vector-ref o0 33))
                      (yd     (u32vector-ref o1 1))
                      (ym-in  (u32vector-ref o1 2))
                      (x-dst  (u32vector-ref o1 3))
                      (w-post (u32vector-ref o1 9))
                      (w-ls   (u32vector-ref o1 10))
                      (H1     (u32vector-ref o1 25))
                      (eps-p  (u32vector-ref o1 33))
                      (has-ls (if (%valid-w? w-ls) 1 0)))
                 (if (and (pvm-valid-buf? src-m) (pvm-valid-buf? b-tmp)
                          (pvm-valid-buf? yd) (pvm-valid-buf? x-dst)
                          (%valid-w? w-m) (%valid-w? w-post)
                          (fx= ym-in b-tmp) (fx= H1 H0)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                          (not (fx= src-m b-tmp)) (not (fx= src-m x-dst))
                          (not (fx= b-tmp yd)) (not (fx= b-tmp x-dst))
                          (not (fx= yd x-dst))
                          (pvm-scratch-buf-dead-after? read-op b-tmp (fx+ i 2) nops))
                   (begin
                     (vector-set! plan i
                       (vector 'rmsnorm-merge yd src-m w-m w-post
                               (if (fx= has-ls 1) w-ls w-post)
                               x-dst H0 eps-m eps-p has-ls))
                     (set! n-mrg (fx+ n-mrg 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              (else (lp (fx+ i 1))))))))
    (make-superstage-fusion-bank p-gdn p-mrg plan n-gdn n-mrg 0 0 0 0)))

(def (superstage-fusion-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : superstage-fusion-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- superstage-fusion-bank)
      (let ((rev   (fx+ b.revision 1))
            (fplan b.fusion-plan)
            (flen  (vector-length b.fusion-plan)))
        (set! b.revision rev)
        (graph-tape-set-op-rewriter!
          tenc
          (list 'superstage-fusion b.plan-gdn-conv-l2 b.plan-rmsnorm-merge rev (and prev (car prev)))
          (lambda (i op B emit-tg! rem)
            (let ((fp (and (fx>= i 0) (fx< i flen) (fx>= rem 2) (vector-ref fplan i))))
              (cond
                ;; Pattern 1: Fused `GDN_CONV_SILU + GDN_L2NORM_QK` (`2` ops -> `1` dispatch)
                ((and fp (eq? (vector-ref fp 0) 'gdn-conv-l2) (fx>= b.p-gdn-conv-l2 0))
                 (let* ((ws     (graph-tape-encoder-ws4 tenc))
                        (save-r (u32vector-ref ws 0))
                        (gdn-ro (u32vector-ref ws 1)))
                   ;; Skip cleanly when `save-r != 0` so speculative snapshot blits run verbatim!
                   (if (not (fx= save-r 0))
                     (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                     (let* ((ro-flag (cond ((fx= gdn-ro 2) 3) ((fx= gdn-ro 1) 1) (else 0)))
                            (qkv     (vector-ref fp 1))
                            (st      (vector-ref fp 2))
                            (w-conv  (vector-ref fp 3))
                            (n-ch    (vector-ref fp 4))
                            (stride  (vector-ref fp 5))
                            (nk      (vector-ref fp 6))
                            (dk      (vector-ref fp 7))
                            (eps     (vector-ref fp 8))
                            (gx      (fxquotient n-ch dk))
                            (col     (graph-tape-encoder-patch-col tenc))
                            (b0      (emit-tg! b.p-gdn-conv-l2 gx 1 1 dk 1 1
                                               `((0 ,(%h-scratch qkv))
                                                 (1 ,(%h-scratch st))
                                                 (2 ,(%h-weight w-conv))
                                                 (3 ,(%rt-slot1 tenc)))
                                               `((4 ,n-ch) (5 ,stride) (6 ,B) (7 ,ro-flag)
                                                 (8 ,nk) (9 ,dk) (10 ,eps)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ b0 184) 1))
                       (set! b.gdn-conv-l2-hits (fx+ b.gdn-conv-l2-hits 1))
                       (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                       2))))
                ;; Pattern 2: Fused `RMSNORM + MERGE_NORM_SCALE` (`2` ops -> `1` dispatch)
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-merge) (fx>= b.p-rmsnorm-merge 0))
                 (let* ((yd     (vector-ref fp 1))
                        (src-m  (vector-ref fp 2))
                        (w-m    (vector-ref fp 3))
                        (w-post (vector-ref fp 4))
                        (w-ls   (vector-ref fp 5))
                        (x-dst  (vector-ref fp 6))
                        (H      (vector-ref fp 7))
                        (eps-m  (vector-ref fp 8))
                        (eps-p  (vector-ref fp 9))
                        (has-ls (vector-ref fp 10))
                        (col    (graph-tape-encoder-patch-col tenc))
                        (b0     (emit-tg! b.p-rmsnorm-merge B 1 1 256 1 1
                                          `((0 ,(%h-scratch yd))
                                            (1 ,(%h-scratch src-m))
                                            (2 ,(%h-weight w-m))
                                            (3 ,(%h-weight w-post))
                                            (4 ,(%h-weight w-ls))
                                            (5 ,(%h-scratch x-dst)))
                                          `((6 ,H) (7 ,eps-m) (8 ,eps-p) (9 ,has-ls)))))
                   (when col
                     (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-merge-hits (fx+ b.rmsnorm-merge-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                (prev-fn (prev-fn i op B emit-tg! rem))
                (else 0)))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (superstage-fusion-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (superstage-fusion-bank-reset-stats! (bank : superstage-fusion-bank)) => :void
  (using (b bank :- superstage-fusion-bank)
    (set! b.gdn-conv-l2-hits 0)
    (set! b.rmsnorm-merge-hits 0)
    (set! b.dispatches-saved 0))
  (void))

(def (superstage-fusion-bank-stats (bank : superstage-fusion-bank)) => :list
  (using (b bank :- superstage-fusion-bank)
    `((plan-gdn-conv-l2   . ,b.plan-gdn-conv-l2)
      (plan-rmsnorm-merge . ,b.plan-rmsnorm-merge)
      (gdn-conv-l2-hits   . ,b.gdn-conv-l2-hits)
      (rmsnorm-merge-hits . ,b.rmsnorm-merge-hits)
      (dispatches-saved   . ,b.dispatches-saved))))

(.def (SuperstageFusionRewriter. self [AlgorithmEngineBase.])
  feature-name:        'barrier-free-cross-op-superstage-fusion
  implementation-name: 'zero-ulp-gdn-conv-l2-and-rmsnorm-merge-superstage-rewriter
  zero-ulp-exact?:     #t
  discover!:           superstage-fusion-bank-discover!
  install!:            superstage-fusion-bank-install-rewriter!
  restore!:            superstage-fusion-bank-restore-rewriter!
  reset-stats!:        superstage-fusion-bank-reset-stats!
  stats:               superstage-fusion-bank-stats)
