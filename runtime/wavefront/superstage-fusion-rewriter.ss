;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Barrier-Free Cross-Op Super-Stage Fusion Rewriter
;;; (`runtime/wavefront/superstage-fusion-rewriter.ss`).
;;;
;;; Composes `superstage-fusion-plan.ss` (static O(N) discovery & bank struct)
;;; with tape emission for all 8 verified super-stage fusion patterns, including:
;;;   - Pattern 2b (`rmsnorm-merge-rmsnorm`): 3-op cross-layer boundary fusion (`ALL B >= 1`)
;;;   - Pattern 7  (`linear-pair-concat-b1`): zero-copy `B = 1` offset-aliased dual-linear
;;;     concat elimination across all quantizations (`0-ULP` exact).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO new CLI flags or env vars.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (prefix-in (only-in :tao3k/kontinuum/std/decoding/objects
                            superstage-fusion-batch-admissible?)
                   dec.)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 router-proj-amx-admissible?)
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "superstage-fusion-plan.ss")

(export
  (import: "superstage-fusion-plan.ss")
  superstage-fusion-bank-install-rewriter!
  superstage-fusion-bank-restore-rewriter!
  SuperstageFusionRewriter.)

;; Resolve exact `B = 1` linear projection dispatch descriptor matching
;; `graph-dispatch-encoder.ss` for any quantization `tt`. Returns
;; `(vector pid gx tg has-b-imm?)` or `#f`.
(def (%resolve-b1-linear-dispatch (tenc : graph-tape-encoder) (tt : :fixnum)
                                  (N : :fixnum) (K : :fixnum))
  (def ps    (graph-tape-encoder-policy-snap tenc))
  (def spec? (dispatch-policy-snapshot-use-spec-quant? ps))
  (def sxh?  (dispatch-policy-snapshot-use-sxhalf? ps))
  (def res   (graph-tape-encoder-resolve-pso-fn tenc))
  (def (pso slot nm)
    (let ((id (res slot nm -1 0 0 0 0)))
      (and (fixnum? id) (fx>= id 0) id)))
  (let* ((sp   (and spec? (spec-qmm-plan tt 1 sxh? N K)))
         (sp-p (and sp (pso 1 (plan-name sp)))))
    (cond
      (sp-p
       (vector sp-p (%sf-ceil-div N (plan-rpt sp)) (plan-tg sp) #t))
      ((and (fx= tt 0) (fx<= N 128) (pso 1 "mg_gemv_f32_fast"))
       => (lambda (pid) (vector pid N 128 #f)))
      (else
       (let ((pid (pso 0 (spec-gemv-b1-name tt)))
             (rpt (if (memv tt '(2 6 8 12 13 14)) 16 4)))
         (and pid (vector pid (%sf-ceil-div N rpt) 128 #f)))))))

(def (%emit-b1-linear-offset! emit-tg! desc (w-id : :fixnum) (src-id : :fixnum)
                              (dst-id : :fixnum) (dst-off : :fixnum)
                              (N : :fixnum) (K : :fixnum)) => :void
  (def pid  (:- (vector-ref desc 0) :fixnum))
  (def gx   (:- (vector-ref desc 1) :fixnum))
  (def tg   (:- (vector-ref desc 2) :fixnum))
  (def hb?  (vector-ref desc 3))
  (def bufs `((0 ,(%sf-h-weight w-id))
              (1 ,(%sf-h-scratch src-id))
              (2 ,(%sf-h-scratch dst-id) ,dst-off)))
  (def imms (if hb? `((3 ,N) (4 ,K) (5 1) (6 0)) `((3 ,N) (4 ,K) (5 0))))
  (emit-tg! pid gx 1 1 tg 1 1 bufs imms)
  (void))

;; Shared router projection + top-k selection emitter for Pattern 3 & 3b.
(def (%emit-router-proj-and-sel! (tenc : graph-tape-encoder) (bank : superstage-fusion-bank)
                                 emit-tg! (B : :fixnum) (H : :fixnum) (E : :fixnum) (K : :fixnum)
                                 (w0-r : :fixnum) (w2-r : :fixnum) (w3-r : :fixnum)
                                 (ids-b : :fixnum) (tw-b : :fixnum) (b3-r : :fixnum)
                                 rp) => :void
  (using (b bank :- superstage-fusion-bank)
    (def ak      (graph-tape-encoder-active-topk tenc))
    (def eff-k   (if (and (fx> ak 0) (fx< ak K)) ak K))
    (def log-off (bitwise-and (fx+ (fx* B H 4) 255) (bitwise-not 255)))
    (def mtmp    (%sf-rt-slot tenc 3))
    (def col     (graph-tape-encoder-patch-col tenc))
    (let ((bp (cond
                ((and (fx<= B 2) (fx>= b.p-router-proj-b1 0))
                 (let ((p (emit-tg! b.p-router-proj-b1 (%sf-ceil-div E 2) B 1 64 1 1
                                    `((0 ,mtmp 0) (1 ,(%sf-h-weight w0-r)) (2 ,(%sf-h-weight w3-r))
                                      (3 ,mtmp ,log-off) (4 ,(%sf-h-scratch b3-r)))
                                    `((5 . ,rp)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ p 12) 1))
                   p))
                ((and (router-proj-amx-admissible? B H) (fx>= b.p-router-proj-amx 0))
                 (let ((p (emit-tg! b.p-router-proj-amx (%sf-ceil-div E 32) (%sf-ceil-div B 32) 1 128 1 1
                                    `((0 ,mtmp 0) (1 ,(%sf-h-weight w0-r)) (2 ,(%sf-h-weight w3-r))
                                      (3 ,mtmp ,log-off) (4 ,(%sf-h-scratch b3-r)))
                                    `((5 . ,rp) (6 ,B)))))
                   (when col
                     (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 32)
                     (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                   p))
                (else
                 (let ((p (emit-tg! b.p-router-proj-b (%sf-ceil-div E 4) (%sf-ceil-div B 8) 1 128 1 1
                                    `((0 ,mtmp 0) (1 ,(%sf-h-weight w0-r)) (2 ,(%sf-h-weight w3-r))
                                      (3 ,mtmp ,log-off) (4 ,(%sf-h-scratch b3-r)))
                                    `((5 . ,rp) (6 ,B)))))
                   (when col
                     (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 8)
                     (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                   p)))))
      (when col
        (tape-patch-record-batch-align! col (fx+ bp 104) (fx* H 4) 256)))
    (let* ((rbuf  (graph-tape-encoder-moe-rho-buf-id tenc))
           (mass? (and (fx>= rbuf 0) (fx< eff-k K) (fx>= b.p-router-sel-mass 0)))
           (bs    (if mass?
                    (let ((rst (if (fx= (graph-tape-encoder-moe-router-seen tenc) 0) 1 0)))
                      (set! (graph-tape-encoder-moe-router-seen tenc)
                        (fx+ (graph-tape-encoder-moe-router-seen tenc) 1))
                      (emit-tg! b.p-router-sel-mass B 1 1 32 1 1
                                `((0 ,mtmp ,log-off) (1 ,(%sf-h-weight w2-r))
                                  (2 ,(%sf-h-scratch ids-b)) (3 ,(%sf-h-scratch tw-b))
                                  (4 ,(%sf-h-scratch rbuf)))
                                `((5 . ,rp) (6 ,eff-k) (7 ,rst))))
                    (emit-tg! b.p-router-sel-b B 1 1 32 1 1
                              `((0 ,mtmp ,log-off) (1 ,(%sf-h-weight w2-r))
                                (2 ,(%sf-h-scratch ids-b)) (3 ,(%sf-h-scratch tw-b)))
                              `((4 . ,rp) (5 ,eff-k))))))
      (when col
        (tape-patch-record-batch-mul! col (fx+ bs 8) 1)
        (tape-patch-record-batch-align! col (fx+ bs 92) (fx* H 4) 256))))
  (void))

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
          (list 'superstage-fusion
                b.plan-gdn-conv-l2 b.plan-gdn-cat-conv-l2
                b.plan-rmsnorm-merge b.plan-rmsnorm-merge-rms
                b.plan-router-dual b.plan-router-tri b.plan-hc-post-norm
                b.plan-residual-add-rms b.plan-rmsnorm-add-rms b.plan-linear-pair-cat
                rev (and prev (car prev)))
          (lambda (i op B emit-tg! rem)
            (let ((fp (and (fx>= i 0) (fx< i flen) (fx>= rem 2) (vector-ref fplan i))))
              (cond
                ;; Pattern 1b: Fused 3-op `BROADCAST_CONCAT(ord=2) + GDN_CONV_SILU + GDN_L2NORM_QK`
                ;; (`3` ops -> `1` dispatch, ALL `B >= 1`, gated `save-r == 0` so snapshot waves still
                ;; emit GDN state blits at `k0 == 17` and fall back cleanly to Pattern 1!).
                ((and fp (eq? (vector-ref fp 0) 'gdn-concat-conv-l2)
                      (fx>= rem 3) (fx>= b.p-gdn-cat-conv-l2 0)
                      (fx= (u32vector-ref (graph-tape-encoder-ws4 tenc) 0) 0))
                 (let* ((ws      (graph-tape-encoder-ws4 tenc))
                        (gdn-ro  (u32vector-ref ws 1))
                        (ro-flag (cond ((fx= gdn-ro 2) 3) ((fx= gdn-ro 1) 1) (else 0)))
                        (q-in    (vector-ref fp 1)) (g-in   (vector-ref fp 2))
                        (dst     (vector-ref fp 3)) (st     (vector-ref fp 4))
                        (w-conv  (vector-ref fp 5)) (n-ch   (vector-ref fp 6))
                        (n-gate  (vector-ref fp 7)) (stride (vector-ref fp 8))
                        (nk      (vector-ref fp 9)) (dk     (vector-ref fp 10))
                        (eps     (vector-ref fp 11))
                        (gx      (fxquotient stride dk))
                        (col     (graph-tape-encoder-patch-col tenc))
                        (b0      (emit-tg! b.p-gdn-cat-conv-l2 gx 1 1 dk 1 1
                                           `((0 ,(%sf-h-scratch q-in))
                                             (1 ,(%sf-h-scratch g-in))
                                             (2 ,(%sf-h-scratch dst))
                                             (3 ,(%sf-h-scratch st))
                                             (4 ,(%sf-h-weight w-conv))
                                             (5 ,(%sf-rt-slot tenc 1)))
                                           `((6 ,n-ch) (7 ,n-gate) (8 ,stride) (9 ,B)
                                             (10 ,ro-flag) (11 ,nk) (12 ,dk) (13 ,eps)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 188) 1))
                   (set! b.gdn-cat-conv-l2-hits (fx+ b.gdn-cat-conv-l2-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 2))
                   3))
                ;; Pattern 1: Fused `GDN_CONV_SILU + GDN_L2NORM_QK` (`2` ops -> `1` dispatch)
                ((and fp (eq? (vector-ref fp 0) 'gdn-conv-l2) (fx>= b.p-gdn-conv-l2 0))
                 (let* ((ws      (graph-tape-encoder-ws4 tenc))
                        (gdn-ro  (u32vector-ref ws 1))
                        (ro-flag (cond ((fx= gdn-ro 2) 3) ((fx= gdn-ro 1) 1) (else 0)))
                        (qkv     (vector-ref fp 1)) (st     (vector-ref fp 2))
                        (w-conv  (vector-ref fp 3)) (n-ch   (vector-ref fp 4))
                        (stride  (vector-ref fp 5)) (nk     (vector-ref fp 6))
                        (dk      (vector-ref fp 7)) (eps    (vector-ref fp 8))
                        (gx      (fxquotient n-ch dk))
                        (col     (graph-tape-encoder-patch-col tenc))
                        (b0      (emit-tg! b.p-gdn-conv-l2 gx 1 1 dk 1 1
                                           `((0 ,(%sf-h-scratch qkv)) (1 ,(%sf-h-scratch st))
                                             (2 ,(%sf-h-weight w-conv)) (3 ,(%sf-rt-slot tenc 1)))
                                           `((4 ,n-ch) (5 ,stride) (6 ,B) (7 ,ro-flag)
                                             (8 ,nk) (9 ,dk) (10 ,eps)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 184) 1))
                   (set! b.gdn-conv-l2-hits (fx+ b.gdn-conv-l2-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 2b: Fused 3-op `RMSNORM + MERGE_NORM_SCALE + RMSNORM` (`3` ops -> `1`, ALL `B >= 1`)
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-merge-rmsnorm)
                      (fx>= rem 3) (fx>= b.p-rmsnorm-merge-rms 0))
                 (let* ((yd    (vector-ref fp 1))  (src-m  (vector-ref fp 2))
                        (w-m   (vector-ref fp 3))  (w-post (vector-ref fp 4))
                        (w-ls  (vector-ref fp 5))  (x-dst  (vector-ref fp 6))
                        (w-nxt (vector-ref fp 7))  (y-nxt  (vector-ref fp 8))
                        (H     (vector-ref fp 9))  (eps-m  (vector-ref fp 10))
                        (eps-p (vector-ref fp 11)) (eps-n  (vector-ref fp 12))
                        (flags (vector-ref fp 13))
                        (col   (graph-tape-encoder-patch-col tenc))
                        (b0    (emit-tg! b.p-rmsnorm-merge-rms B 1 1 256 1 1
                                         `((0 ,(%sf-h-scratch yd))
                                           (1 ,(%sf-h-scratch src-m))
                                           (2 ,(%sf-h-weight w-m))
                                           (3 ,(%sf-h-weight w-post))
                                           (4 ,(%sf-h-weight w-ls))
                                           (5 ,(%sf-h-scratch x-dst))
                                           (6 ,(%sf-h-weight w-nxt))
                                           (7 ,(%sf-h-scratch y-nxt)))
                                         `((8 ,H) (9 ,eps-m) (10 ,eps-p) (11 ,eps-n) (12 ,flags)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-merge-rms-hits (fx+ b.rmsnorm-merge-rms-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 2))
                   3))
                ;; Pattern 2: Fused `RMSNORM + MERGE_NORM_SCALE` (`2` ops -> `1` dispatch)
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-merge)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= b.p-rmsnorm-merge 0))
                 (let* ((yd     (vector-ref fp 1)) (src-m  (vector-ref fp 2))
                        (w-m    (vector-ref fp 3)) (w-post (vector-ref fp 4))
                        (w-ls   (vector-ref fp 5)) (x-dst  (vector-ref fp 6))
                        (H      (vector-ref fp 7)) (eps-m  (vector-ref fp 8))
                        (eps-p  (vector-ref fp 9)) (has-ls (vector-ref fp 10))
                        (col    (graph-tape-encoder-patch-col tenc))
                        (b0     (emit-tg! b.p-rmsnorm-merge B 1 1 256 1 1
                                          `((0 ,(%sf-h-scratch yd)) (1 ,(%sf-h-scratch src-m))
                                            (2 ,(%sf-h-weight w-m)) (3 ,(%sf-h-weight w-post))
                                            (4 ,(%sf-h-weight w-ls)) (5 ,(%sf-h-scratch x-dst)))
                                          `((6 ,H) (7 ,eps-m) (8 ,eps-p) (9 ,has-ls)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-merge-hits (fx+ b.rmsnorm-merge-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 3b: Fused `ROUTER_TOPK + RMSNORM + RMSNORM` (`5` -> `3` dispatches)
                ((and fp (eq? (vector-ref fp 0) 'router-tri-norm)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= rem 3) (fx>= b.p-router-tri-norm 0))
                 (let* ((src-r  (vector-ref fp 1))  (ids-b  (vector-ref fp 2))
                        (tw-b   (vector-ref fp 3))  (b3-r   (vector-ref fp 4))
                        (w0-r   (vector-ref fp 5))  (w1-r   (vector-ref fp 6))
                        (w2-r   (vector-ref fp 7))  (w3-r   (vector-ref fp 8))
                        (dst-m1 (vector-ref fp 9))  (w-m1   (vector-ref fp 10))
                        (dst-m2 (vector-ref fp 11)) (w-m2   (vector-ref fp 12))
                        (H      (vector-ref fp 13)) (E      (vector-ref fp 14))
                        (K      (vector-ref fp 15)) (flags  (vector-ref fp 16))
                        (eps    (vector-ref fp 17))
                        (ak     (graph-tape-encoder-active-topk tenc))
                        (eff-k  (if (and (fx> ak 0) (fx< ak K)) ak K))
                        (rp     `(,H ,E ,K ,flags ,eps))
                        (mtmp   (%sf-rt-slot tenc 3))
                        (col    (graph-tape-encoder-patch-col tenc)))
                   (set! (graph-tape-encoder-last-E tenc) E)
                   (set! (graph-tape-encoder-last-k tenc) eff-k)
                   (set! (graph-tape-encoder-last-tw-buf tenc) tw-b)
                   (let ((bt (emit-tg! b.p-router-tri-norm B 1 1 256 1 1
                                       `((0 ,(%sf-h-scratch src-r)) (1 ,(%sf-h-weight w1-r))
                                         (2 ,(%sf-h-weight w-m1)) (3 ,(%sf-h-weight w-m2))
                                         (4 ,mtmp 0) (5 ,(%sf-h-scratch dst-m1))
                                         (6 ,(%sf-h-scratch dst-m2)))
                                       `((7 . ,rp)))))
                     (when col (tape-patch-record-batch-mul! col (fx+ bt 8) 1)))
                   (%emit-router-proj-and-sel! tenc b emit-tg! B H E K w0-r w2-r w3-r ids-b tw-b b3-r rp)
                   (set! b.router-tri-hits (fx+ b.router-tri-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 2))
                   3))
                ;; Pattern 3: Fused `ROUTER_TOPK + RMSNORM` (`4` -> `3` dispatches)
                ((and fp (eq? (vector-ref fp 0) 'router-dual-norm)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= b.p-router-dual-norm 0))
                 (let* ((src-r  (vector-ref fp 1))  (ids-b  (vector-ref fp 2))
                        (tw-b   (vector-ref fp 3))  (b3-r   (vector-ref fp 4))
                        (w0-r   (vector-ref fp 5))  (w1-r   (vector-ref fp 6))
                        (w2-r   (vector-ref fp 7))  (w3-r   (vector-ref fp 8))
                        (dst-m  (vector-ref fp 9))  (w-moe  (vector-ref fp 10))
                        (H      (vector-ref fp 11)) (E      (vector-ref fp 12))
                        (K      (vector-ref fp 13)) (flags  (vector-ref fp 14))
                        (eps    (vector-ref fp 15))
                        (ak     (graph-tape-encoder-active-topk tenc))
                        (eff-k  (if (and (fx> ak 0) (fx< ak K)) ak K))
                        (rp     `(,H ,E ,K ,flags ,eps))
                        (mtmp   (%sf-rt-slot tenc 3))
                        (col    (graph-tape-encoder-patch-col tenc)))
                   (set! (graph-tape-encoder-last-E tenc) E)
                   (set! (graph-tape-encoder-last-k tenc) eff-k)
                   (set! (graph-tape-encoder-last-tw-buf tenc) tw-b)
                   (let ((bd (emit-tg! b.p-router-dual-norm B 1 1 256 1 1
                                       `((0 ,(%sf-h-scratch src-r)) (1 ,(%sf-h-weight w1-r))
                                         (2 ,(%sf-h-weight w-moe)) (3 ,mtmp 0)
                                         (4 ,(%sf-h-scratch dst-m)))
                                       `((5 . ,rp)))))
                     (when col (tape-patch-record-batch-mul! col (fx+ bd 8) 1)))
                   (%emit-router-proj-and-sel! tenc b emit-tg! B H E K w0-r w2-r w3-r ids-b tw-b b3-r rp)
                   (set! b.router-dual-hits (fx+ b.router-dual-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 4: Fused `HC_POST_INJECT + HC_GROUP_RMSNORM` (`2` ops -> `1`)
                ((and fp (eq? (vector-ref fp 0) 'hc-post-norm) (fx>= b.p-hc-post-norm 0))
                 (let* ((h4-b  (vector-ref fp 1)) (y-b   (vector-ref fp 2))
                        (a-b   (vector-ref fp 3)) (w-n   (vector-ref fp 4))
                        (hh-b  (vector-ref fp 5)) (H0    (vector-ref fp 6))
                        (ns0   (vector-ref fp 7)) (eps-n (vector-ref fp 8))
                        (col   (graph-tape-encoder-patch-col tenc))
                        (b0    (emit-tg! b.p-hc-post-norm ns0 B 1 256 1 1
                                         `((0 ,(%sf-h-scratch h4-b)) (1 ,(%sf-h-scratch y-b))
                                           (2 ,(%sf-h-scratch a-b)) (3 ,(%sf-h-weight w-n))
                                           (4 ,(%sf-h-scratch hh-b)))
                                         `((5 ,H0) (6 ,ns0) (7 ,eps-n)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 12) 1))
                   (set! b.hc-post-norm-hits (fx+ b.hc-post-norm-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 5: Fused `RESIDUAL_ADD + RMSNORM` (`2` ops -> `1`, ALL `B >= 1`)
                ((and fp (eq? (vector-ref fp 0) 'residual-add-rmsnorm) (fx>= b.p-residual-add-rms 0))
                 (let* ((dst0  (vector-ref fp 1)) (src0  (vector-ref fp 2))
                        (w1    (vector-ref fp 3)) (y1    (vector-ref fp 4))
                        (H0    (vector-ref fp 5)) (sc0   (vector-ref fp 6))
                        (eps1  (vector-ref fp 7)) (has-w (vector-ref fp 8))
                        (wh    (if (fx= has-w 1) (%sf-h-weight w1) (%sf-h-scratch dst0)))
                        (col   (graph-tape-encoder-patch-col tenc))
                        (b0    (emit-tg! b.p-residual-add-rms B 1 1 256 1 1
                                         `((0 ,(%sf-h-scratch dst0)) (1 ,(%sf-h-scratch src0))
                                           (2 ,wh) (3 ,(%sf-h-scratch y1)))
                                         `((4 ,H0) (5 ,sc0) (6 ,eps1) (7 ,has-w)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.residual-add-rms-hits (fx+ b.residual-add-rms-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 6: Fused `RMSNORM_ADD + RMSNORM` (`2` ops -> `1`, ALL `B >= 1`)
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-add-rmsnorm) (fx>= b.p-rmsnorm-add-rms 0))
                 (let* ((src0   (vector-ref fp 1)) (w0     (vector-ref fp 2))
                        (dst0   (vector-ref fp 3)) (w1     (vector-ref fp 4))
                        (y1     (vector-ref fp 5)) (H0     (vector-ref fp 6))
                        (eps0   (vector-ref fp 7)) (eps1   (vector-ref fp 8))
                        (has-w2 (vector-ref fp 9))
                        (wh2    (if (fx= has-w2 1) (%sf-h-weight w1) (%sf-h-scratch dst0)))
                        (col    (graph-tape-encoder-patch-col tenc))
                        (b0     (emit-tg! b.p-rmsnorm-add-rms B 1 1 256 1 1
                                          `((0 ,(%sf-h-scratch src0)) (1 ,(%sf-h-weight w0))
                                            (2 ,(%sf-h-scratch dst0)) (3 ,wh2)
                                            (4 ,(%sf-h-scratch y1)))
                                          `((5 ,H0) (6 ,eps0) (7 ,eps1) (8 ,has-w2)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-add-rms-hits (fx+ b.rmsnorm-add-rms-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 7: Zero-copy `LINEAR + LINEAR + BROADCAST_CONCAT(ord=2)` (`3` -> `2`, `B = 1`, `0-ULP`)
                ((and fp (eq? (vector-ref fp 0) 'linear-pair-concat-b1)
                      (fx= B 1) (fx>= rem 3))
                 (let* ((src0 (vector-ref fp 1)) (dst  (vector-ref fp 2))
                        (w0   (vector-ref fp 3)) (t0   (vector-ref fp 4)) (n0 (vector-ref fp 5))
                        (w1   (vector-ref fp 6)) (t1   (vector-ref fp 7)) (n1 (vector-ref fp 8))
                        (K0   (vector-ref fp 9))
                        (d0   (%resolve-b1-linear-dispatch tenc t0 n0 K0))
                        (d1   (and d0 (%resolve-b1-linear-dispatch tenc t1 n1 K0))))
                   (if (and d0 d1)
                     (begin
                       (%emit-b1-linear-offset! emit-tg! d0 w0 src0 dst 0 n0 K0)
                       (%emit-b1-linear-offset! emit-tg! d1 w1 src0 dst (fx* n0 4) n1 K0)
                       (set! b.linear-pair-cat-hits (fx+ b.linear-pair-cat-hits 1))
                       (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                       3)
                     (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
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

(.def (SuperstageFusionRewriter. self [AlgorithmEngineBase.])
  feature-name:        'barrier-free-cross-op-superstage-fusion
  implementation-name: 'zero-ulp-gdn-conv-l2-and-rmsnorm-merge-superstage-rewriter
  zero-ulp-exact?:     #t
  discover!:           superstage-fusion-bank-discover!
  install!:            superstage-fusion-bank-install-rewriter!
  restore!:            superstage-fusion-bank-restore-rewriter!
  reset-stats!:        superstage-fusion-bank-reset-stats!
  stats:               superstage-fusion-bank-stats)
