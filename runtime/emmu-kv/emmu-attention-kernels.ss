;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI EMMU Super-32 Attention, FP16/INT8/Q4/Mixed KV & Async FFN Kernels
;;; (`runtime/emmu-kv/emmu-attention-kernels.ss`, ADR-0191).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels)

(export
  emmu-super32-attn-range!
  emmu-strat-gdn-wy-range!
  emmu-super32-batched-attn-range!
  emmu-s32-fused-prune-batched-attn-range!
  emmu-s32-fp16-kv-2d-range!
  emmu-int8-quantize-slab!
  emmu-s32-int8-kv-2d-range!
  emmu-q4-quantize-slab!
  emmu-s32-mixed-kv-2d-range!
  emmu-migrate-block-tier!
  emmu-gdn-q8-quantize-state!
  emmu-gdn-q8-spec-tree-range!
  emmu-ffn-is-available
  emmu-ffn-init-pool!
  emmu-ffn-submit-async!
  emmu-ffn-await!
  emmu-s32-8q-mixed-kv-range!
  emmu-gdn-q8-batched-req-range!
  emmu-attn3-head-role-qp!)

;; --- IEEE-754 FP16 <-> F32 exact software conversion ---
(def (%f16->f32 (h : :fixnum))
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

(def (%u8->i8 (b : :fixnum))
  (if (fx>= b 128) (fx- b 256) b))

(def (%i8->u8 (v : :fixnum))
  (fxand (fxmax -127 (fxmin 127 v)) #xFF))

;; --- Super32 Attention & Quantized KV / GDN Tier Operations (pure Gambit) ---
(def (emmu-int8-quantize-slab! (src-f32 : :f32vector) (n-rows : :fixnum) (hd : :fixnum)
                                    (dst-u8 : :u8vector) (scales-f32 : :f32vector))
  (let r-lp ((r 0))
    (if (fx>= r n-rows) 1
        (let* ((base (fx* r hd))
               (mx (let lp ((j 0) (m 0.0))
                     (if (fx>= j hd) m
                         (let ((a (flabs (f32vector-ref src-f32 (fx+ base j)))))
                           (lp (fx+ j 1) (if (fl> a m) a m))))))
               (sc (if (fl> mx 0.0) (fl/ mx 127.0) 0.0))
               (inv (if (fl> sc 0.0) (fl/ 1.0 sc) 0.0)))
          (f32vector-set! scales-f32 r sc)
          (let j-lp ((j 0))
            (when (fx< j hd)
              (u8vector-set! dst-u8 (fx+ base j)
                             (%i8->u8 (inexact->exact (flround (fl* (f32vector-ref src-f32 (fx+ base j)) inv)))))
              (j-lp (fx+ j 1))))
          (r-lp (fx+ r 1))))))

(def (emmu-q4-quantize-slab! (src-f32 : :f32vector) (n-rows : :fixnum) (hd : :fixnum)
                                  (dst-u8 : :u8vector) (scales-f32 : :f32vector))
  (let ((half-hd (fxquotient hd 2)))
    (let r-lp ((r 0))
      (if (fx>= r n-rows) 1
          (let* ((base (fx* r hd))
                 (dbase (fx* r half-hd))
                 (mx (let lp ((j 0) (m 0.0))
                       (if (fx>= j hd) m
                           (let ((a (flabs (f32vector-ref src-f32 (fx+ base j)))))
                             (lp (fx+ j 1) (if (fl> a m) a m))))))
                 (sc (if (fl> mx 0.0) (fl/ mx 7.0) 0.0))
                 (inv (if (fl> sc 0.0) (fl/ 1.0 sc) 0.0)))
            (f32vector-set! scales-f32 r sc)
            (let j-lp ((j 0))
              (when (fx< j half-hd)
                (let* ((q0 (fx+ (fxmax -8 (fxmin 7 (inexact->exact (flround (fl* (f32vector-ref src-f32 (fx+ base (fx* j 2))) inv))))) 8))
                       (q1 (fx+ (fxmax -8 (fxmin 7 (inexact->exact (flround (fl* (f32vector-ref src-f32 (fx+ base (fx+ (fx* j 2) 1))) inv))))) 8)))
                  (u8vector-set! dst-u8 (fx+ dbase j) (fxior (fxand q0 15) (fxarithmetic-shift-left (fxand q1 15) 4))))
                (j-lp (fx+ j 1))))
            (r-lp (fx+ r 1)))))))

(def (emmu-gdn-q8-quantize-state! (src-f32 : :f32vector) (nh : :fixnum) (dv : :fixnum) (dk : :fixnum)
                                       (dst-u8 : :u8vector) (scales-f32 : :f32vector))
  (emmu-int8-quantize-slab! src-f32 (fx* nh dv) dk dst-u8 scales-f32))

;; Generic online softmax attention kernel over pure Scheme F32/FP16/INT8/Q4 KV blocks
(def (%super32-attn-core! (q-f32 : :f32vector) (k-get : :t) (v-get : :t)
                          (n-req : :fixnum) (nqh : :fixnum) (nkvh : :fixnum)
                          (h-lo : :fixnum) (h-hi : :fixnum) (n-blocks : :fixnum)
                          (bt : :fixnum) (hd : :fixnum) (scale : :flonum)
                          (block-allow? : :t) (out-f32 : :f32vector))
  (let ((gqa-ratio (fxmax 1 (fxquotient nqh (fxmax 1 nkvh))))
        (eval-blocks 0))
    (let r-lp ((req 0))
      (when (fx< req n-req)
        (let h-lp ((qh h-lo))
          (when (fx< qh h-hi)
            (let* ((kvh (fxquotient qh gqa-ratio))
                   (qoff (fx* (fx+ (fx* req nqh) qh) hd))
                   (acc (make-f32vector hd 0.0)))
              (let b-lp ((b 0) (m-val -inf.0) (l-sum 0.0))
                (if (fx>= b n-blocks)
                  (let ((inv (if (fl> l-sum 0.0) (fl/ 1.0 l-sum) 0.0)))
                    (let d-lp ((d 0))
                      (when (fx< d hd)
                        (f32vector-set! out-f32 (fx+ qoff d) (fl* (f32vector-ref acc d) inv))
                        (d-lp (fx+ d 1)))))
                  (if (and block-allow? (not (block-allow? req qh kvh b)))
                    (b-lp (fx+ b 1) m-val l-sum)
                    (begin
                      (set! eval-blocks (fx+ eval-blocks 1))
                      (let t-lp ((t 0) (mv m-val) (ls l-sum))
                        (if (fx>= t bt)
                          (b-lp (fx+ b 1) mv ls)
                          (let* ((score
                                  (let d-lp ((d 0) (dot 0.0))
                                    (if (fx>= d hd) (fl* dot scale)
                                        (d-lp (fx+ d 1)
                                              (fl+ dot (fl* (f32vector-ref q-f32 (fx+ qoff d))
                                                            (k-get kvh b t d)))))))
                                 (nm (if (fl> score mv) score mv))
                                 (alpha (if (fl= mv -inf.0) 0.0 (flexp (fl- mv nm))))
                                 (beta (flexp (fl- score nm))))
                            (let d-lp ((d 0))
                              (when (fx< d hd)
                                (f32vector-set! acc d (fl+ (fl* (f32vector-ref acc d) alpha)
                                                           (fl* beta (v-get kvh b t d))))
                                (d-lp (fx+ d 1))))
                            (t-lp (fx+ t 1) nm (fl+ (fl* ls alpha) beta))))))))))
            (h-lp (fx+ qh 1))))
        (r-lp (fx+ req 1))))
    eval-blocks))

(def (emmu-super32-attn-range! (q-f32 : :f32vector) (k-f32 : :f32vector) (v-f32 : :f32vector)
                               (nqh : :fixnum) (nkvh : :fixnum) (h-lo : :fixnum) (h-hi : :fixnum)
                               (n-blocks : :fixnum) (bt : :fixnum) (hd : :fixnum)
                               (kept-u32 : :u32vector) (n-kept : :fixnum) (scale : :flonum)
                               (out-f32 : :f32vector))
  ;; Strictly visit ONLY the `n-kept` physical block IDs in `kept-u32` (ZERO touches on pruned/NaN blocks!).
  (if (or (fx< n-kept 0) (fx< (u32vector-length kept-u32) n-kept))
    0
    (let ((blk-stride (fx* bt hd)))
      (%super32-attn-core!
       q-f32
       (lambda (kvh m t d)
         (let ((phys-b (u32vector-ref kept-u32 m)))
           (f32vector-ref k-f32 (fx+ (fx* (fx+ (fx* kvh n-blocks) phys-b) blk-stride) (fx+ (fx* t hd) d)))))
       (lambda (kvh m t d)
         (let ((phys-b (u32vector-ref kept-u32 m)))
           (f32vector-ref v-f32 (fx+ (fx* (fx+ (fx* kvh n-blocks) phys-b) blk-stride) (fx+ (fx* t hd) d)))))
       1 nqh nkvh h-lo h-hi n-kept bt hd scale #f out-f32)
      1)))

(def (%emmu-tier-req-bytes (tier : :fixnum))
  (cond ((fx= tier 2) 9216)
        ((fx= tier 3) 17408)
        ((fx= tier 4) 32768)
        (else 0)))

(def (emmu-strat-gdn-wy-range! tiers-u8 _packed-u8 _offs-u32 caps-u32 parent-s-f32
                               q-f32 k-f32 v-f32 al-f32 be-f32
                               (nh : :fixnum) (h-lo : :fixnum) (h-hi : :fixnum)
                               (chunk-c : :fixnum) (commit-len : :fixnum)
                               (dk : :fixnum) (dv : :fixnum)
                               delta-f32 out-f32)
  ;; Fail closed on truncated tier serialization capacity
  (let chk ((h h-lo))
    (cond
     ((fx>= h h-hi)
      ;; Read-only copy of heads [h-lo, h-hi) from parent-s-f32 (never mutate parent in place!)
      (let* ((head-elems (fx* dv dk))
             (s-buf (make-f32vector (fx* nh head-elems) 0.0)))
        (when (f32vector? parent-s-f32)
          (let cp-h ((hi h-lo))
            (when (fx< hi h-hi)
              (let ((tier (if (u8vector? tiers-u8) (u8vector-ref tiers-u8 hi) 0)))
                (unless (fx= tier 1) ;; FAST_ELIDED = zero initial state
                  (let ((base (fx* hi head-elems)))
                    (let cp-i ((i 0))
                      (when (fx< i head-elems)
                        (f32vector-set! s-buf (fx+ base i) (f32vector-ref parent-s-f32 (fx+ base i)))
                        (cp-i (fx+ i 1)))))))
              (cp-h (fx+ hi 1)))))
        (simd-gdn-wy-eval-heads-range! s-buf q-f32 k-f32 v-f32 al-f32 be-f32
                                       nh h-lo h-hi chunk-c dk dv delta-f32 out-f32)
        (when (and (fx> commit-len 0) (f32vector? delta-f32))
          (simd-gdn-wy-commit-heads-range! s-buf k-f32 delta-f32 al-f32
                                           nh h-lo h-hi chunk-c commit-len dk dv))
        1))
     ((and (u8vector? tiers-u8) (u32vector? caps-u32)
           (fx< (u32vector-ref caps-u32 h) (%emmu-tier-req-bytes (u8vector-ref tiers-u8 h))))
      0)
     (else (chk (fx+ h 1))))))

(def (emmu-super32-batched-attn-range! (q-f32 : :f32vector) (k-f32 : :f32vector) (v-f32 : :f32vector)
                                            (n-req : :fixnum) (nqh : :fixnum) (nkvh : :fixnum)
                                            (h-lo : :fixnum) (h-hi : :fixnum) (n-blocks : :fixnum)
                                            (bt : :fixnum) (hd : :fixnum) (wdom : :fixnum)
                                            (rdom-u32 : :t) (kept-u32 : :t) (nk : :fixnum)
                                            (vis-u8 : :t) (scale : :flonum) (out-f32 : :f32vector))
  ;; Strict tenant-domain & kept-block visibility guard: fail closed (return 0) on mismatch/zero domain!
  (if (or (fx<= wdom 0) (fx<= n-req 0) (fx<= nk 0)
          (not (u32vector? rdom-u32)) (fx< (u32vector-length rdom-u32) n-req)
          (not (u32vector? kept-u32)) (fx< (u32vector-length kept-u32) nk)
          (let bad ((r 0))
            (and (fx< r n-req)
                 (or (not (fx= (u32vector-ref rdom-u32 r) wdom))
                     (bad (fx+ r 1))))))
    0
    (let ((blk-stride (fx* bt hd))
          (gqa-ratio (fxmax 1 (fxquotient nqh (fxmax 1 nkvh)))))
      (let r-lp ((req 0))
        (when (fx< req n-req)
          (let h-lp ((qh h-lo))
            (when (fx< qh h-hi)
              (let* ((kvh (fxquotient qh gqa-ratio))
                     (qoff (fx* (fx+ (fx* req nqh) qh) hd))
                     (acc (make-f32vector hd 0.0)))
                (let m-lp ((m 0) (m-val -inf.0) (l-sum 0.0))
                  (if (fx>= m nk)
                    (let ((inv (if (fl> l-sum 0.0) (fl/ 1.0 l-sum) 0.0)))
                      (let d-lp ((d 0))
                        (when (fx< d hd)
                          (f32vector-set! out-f32 (fx+ qoff d) (fl* (f32vector-ref acc d) inv))
                          (d-lp (fx+ d 1)))))
                    (if (and (u8vector? vis-u8)
                             (fx= (u8vector-ref vis-u8 (fx+ (fx* req nk) m)) 0))
                      ;; Strictly skip hidden sibling blocks (0 touches on NaN-poisoned slabs!)
                      (m-lp (fx+ m 1) m-val l-sum)
                      (let* ((phys-b (u32vector-ref kept-u32 m))
                             (bbase (fx* (fx+ (fx* kvh n-blocks) phys-b) blk-stride)))
                        (let t-lp ((t 0) (mv m-val) (ls l-sum))
                          (if (fx>= t bt)
                            (m-lp (fx+ m 1) mv ls)
                            (let* ((tbase (fx+ bbase (fx* t hd)))
                                   (score
                                    (let d-lp ((d 0) (dot 0.0))
                                      (if (fx>= d hd) (fl* dot scale)
                                          (d-lp (fx+ d 1)
                                                (fl+ dot (fl* (f32vector-ref q-f32 (fx+ qoff d))
                                                              (f32vector-ref k-f32 (fx+ tbase d))))))))
                                   (nm (if (fl> score mv) score mv))
                                   (alpha (if (fl= mv -inf.0) 0.0 (flexp (fl- mv nm))))
                                   (beta (flexp (fl- score nm))))
                              (let d-lp ((d 0))
                                (when (fx< d hd)
                                  (f32vector-set! acc d (fl+ (fl* (f32vector-ref acc d) alpha)
                                                             (fl* beta (f32vector-ref v-f32 (fx+ tbase d)))))
                                  (d-lp (fx+ d 1))))
                              (t-lp (fx+ t 1) nm (fl+ (fl* ls alpha) beta))))))))))
              (h-lp (fx+ qh 1))))
          (r-lp (fx+ req 1))))
      1)))

(def (%emmu-rdom-valid? (wdom : :fixnum) (rdom : :t) (n-req : :fixnum))
  (and (fx> wdom 0)
       (or (not (u32vector? rdom))
           (and (fx>= (u32vector-length rdom) n-req)
                (let lp ((r 0))
                  (or (fx>= r n-req)
                      (and (fx= (u32vector-ref rdom r) wdom)
                           (lp (fx+ r 1)))))))))

(def (%emmu-anchor-tiers-valid? (btier : :t) (nkvh : :fixnum) (n-blocks : :fixnum)
                                (ns : :fixnum) (nl : :fixnum))
  (or (not (u8vector? btier))
      (let kh-lp ((kh 0))
        (or (fx>= kh nkvh)
            (and (let b-lp ((b 0))
                   (or (fx>= b n-blocks)
                       (let* ((bidx (fx+ (fx* kh n-blocks) b))
                              (anchor? (or (fx< b ns) (fx>= (fx+ b nl) n-blocks))))
                         (and (or (not anchor?)
                                  (fx= (u8vector-ref btier bidx) 0))
                              (b-lp (fx+ b 1))))))
                 (kh-lp (fx+ kh 1)))))))

(def (emmu-s32-fused-prune-batched-attn-range!
      q k v _kmin _kmax bdom _bseq n-req nqh nkvh h-lo h-hi n-blocks bt hd wdom rdom _ns _nl scale _thresh out-f32 out-stats)
  (if (not (%emmu-rdom-valid? wdom rdom n-req))
    0
    (let ((blk-stride (fx* bt hd)))
      (let ((evals (%super32-attn-core!
                    q
                    (lambda (kvh b t d) (f32vector-ref k (fx+ (fx* (fx+ (fx* kvh n-blocks) b) blk-stride) (fx+ (fx* t hd) d))))
                    (lambda (kvh b t d) (f32vector-ref v (fx+ (fx* (fx+ (fx* kvh n-blocks) b) blk-stride) (fx+ (fx* t hd) d))))
                    n-req nqh nkvh h-lo h-hi n-blocks bt hd scale
                    (lambda (req _qh kvh b)
                      (let ((bd (if (u32vector? bdom) (u32vector-ref bdom (fx+ (fx* kvh n-blocks) b)) wdom))
                            (rd (if (u32vector? rdom) (u32vector-ref rdom req) wdom)))
                        (or (fx= bd rd) (fx= bd 0))))
                    out-f32)))
        (when (and (u32vector? out-stats) (fx>= (u32vector-length out-stats) 1))
          (u32vector-set! out-stats 0 evals))
        1))))

(def (emmu-s32-fp16-kv-2d-range!
      q _kmin _kmax bdom _bseq k-u16 v-u16 n-req nqh nkvh p-lo p-hi n-blocks bt hd wdom rdom _ns _nl _thresh scale out-f32 out-stats)
  (if (not (%emmu-rdom-valid? wdom rdom n-req))
    0
    (let ((blk-stride (fx* bt hd))
          (h-lo (fx* p-lo 2))
          (h-hi (fxmin nqh (fx* p-hi 2))))
      (let ((evals (%super32-attn-core!
                    q
                    (lambda (kvh b t d) (%f16->f32 (u16vector-ref k-u16 (fx+ (fx* (fx+ (fx* kvh n-blocks) b) blk-stride) (fx+ (fx* t hd) d)))))
                    (lambda (kvh b t d) (%f16->f32 (u16vector-ref v-u16 (fx+ (fx* (fx+ (fx* kvh n-blocks) b) blk-stride) (fx+ (fx* t hd) d)))))
                    n-req nqh nkvh h-lo h-hi n-blocks bt hd scale
                    (lambda (req _qh kvh b)
                      (let ((bd (if (u32vector? bdom) (u32vector-ref bdom (fx+ (fx* kvh n-blocks) b)) wdom))
                            (rd (if (u32vector? rdom) (u32vector-ref rdom req) wdom)))
                        (or (fx= bd rd) (fx= bd 0))))
                    out-f32)))
        (when (and (u32vector? out-stats) (fx>= (u32vector-length out-stats) 1))
          (u32vector-set! out-stats 0 evals))
        1))))

(def (emmu-s32-int8-kv-2d-range!
      q _kmin _kmax bdom _bseq k8 ks v8 vs n-req nqh nkvh p-lo p-hi n-blocks bt hd wdom rdom _ns _nl _thresh scale out-f32 out-stats)
  (if (not (%emmu-rdom-valid? wdom rdom n-req))
    0
    (let ((h-lo (fx* p-lo 2))
          (h-hi (fxmin nqh (fx* p-hi 2))))
      (let ((evals (%super32-attn-core!
                    q
                    (lambda (kvh b t d)
                      (let* ((row (fx+ (fx* (fx+ (fx* kvh n-blocks) b) bt) t))
                             (q8 (%u8->i8 (u8vector-ref k8 (fx+ (fx* row hd) d)))))
                        (fl* (f32vector-ref ks row) (exact->inexact q8))))
                    (lambda (kvh b t d)
                      (let* ((row (fx+ (fx* (fx+ (fx* kvh n-blocks) b) bt) t))
                             (q8 (%u8->i8 (u8vector-ref v8 (fx+ (fx* row hd) d)))))
                        (fl* (f32vector-ref vs row) (exact->inexact q8))))
                    n-req nqh nkvh h-lo h-hi n-blocks bt hd scale
                    (lambda (req _qh kvh b)
                      (let ((bd (if (u32vector? bdom) (u32vector-ref bdom (fx+ (fx* kvh n-blocks) b)) wdom))
                            (rd (if (u32vector? rdom) (u32vector-ref rdom req) wdom)))
                        (or (fx= bd rd) (fx= bd 0))))
                    out-f32)))
        (when (and (u32vector? out-stats) (fx>= (u32vector-length out-stats) 1))
          (u32vector-set! out-stats 0 evals))
        1))))

(def (%read-q4-val (u8 : :u8vector) (scales : :f32vector) (row : :fixnum) (hd : :fixnum) (d : :fixnum))
  (let* ((byte (u8vector-ref u8 (fx+ (fx* row (fxquotient hd 2)) (fxquotient d 2))))
         (nib (if (fx= (fxand d 1) 0) (fxand byte 15) (fxarithmetic-shift-right byte 4))))
    (fl* (f32vector-ref scales row) (exact->inexact (fx- nib 8)))))

(def (%emmu-s32-mixed-kv-heads!
      q bdom btier k8 k8s v8 v8s k4 k4s v4 v4s
      n-req nqh nkvh h-lo h-hi n-blocks bt hd wdom rdom ns nl scale out-f32 out-stats)
  (if (not (and (%emmu-rdom-valid? wdom rdom n-req)
                (%emmu-anchor-tiers-valid? btier nkvh n-blocks ns nl)))
    0
    (let ((evals (%super32-attn-core!
                  q
                  (lambda (kvh b t d)
                    (let* ((bidx (fx+ (fx* kvh n-blocks) b))
                           (row (fx+ (fx* bidx bt) t))
                           (tier (if (u8vector? btier) (u8vector-ref btier bidx) 0)))
                      (if (fx>= tier 1)
                        (%read-q4-val k4 k4s row hd d)
                        (fl* (f32vector-ref k8s row) (exact->inexact (%u8->i8 (u8vector-ref k8 (fx+ (fx* row hd) d))))))))
                  (lambda (kvh b t d)
                    (let* ((bidx (fx+ (fx* kvh n-blocks) b))
                           (row (fx+ (fx* bidx bt) t))
                           (tier (if (u8vector? btier) (u8vector-ref btier bidx) 0)))
                      (if (fx>= tier 1)
                        (%read-q4-val v4 v4s row hd d)
                        (fl* (f32vector-ref v8s row) (exact->inexact (%u8->i8 (u8vector-ref v8 (fx+ (fx* row hd) d))))))))
                  n-req nqh nkvh h-lo h-hi n-blocks bt hd scale
                  (lambda (req _qh kvh b)
                    (let ((bd (if (u32vector? bdom) (u32vector-ref bdom (fx+ (fx* kvh n-blocks) b)) wdom))
                          (rd (if (u32vector? rdom) (u32vector-ref rdom req) wdom)))
                      (or (fx= bd rd) (fx= bd 0))))
                  out-f32)))
      (when (and (u32vector? out-stats) (fx>= (u32vector-length out-stats) 1))
        (u32vector-set! out-stats 0 evals))
      1)))

(def (emmu-s32-mixed-kv-2d-range!
      q _kmin _kmax bdom _bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
      n-req nqh nkvh p-lo p-hi n-blocks bt hd wdom rdom ns nl _thresh scale out-f32 out-stats)
  (%emmu-s32-mixed-kv-heads!
   q bdom btier k8 k8s v8 v8s k4 k4s v4 v4s
   n-req nqh nkvh (fx* p-lo 2) (fxmin nqh (fx* p-hi 2)) n-blocks bt hd wdom rdom ns nl scale out-f32 out-stats))

(def (emmu-s32-8q-mixed-kv-range!
      q _kmin _kmax bdom _bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
      n-req nqh nkvh h-lo h-hi n-blocks bt hd wdom rdom ns nl _thresh scale out-f32 out-stats)
  (%emmu-s32-mixed-kv-heads!
   q bdom btier k8 k8s v8 v8s k4 k4s v4 v4s
   n-req nqh nkvh h-lo h-hi n-blocks bt hd wdom rdom ns nl scale out-f32 out-stats))

(def (%promote-q4-block->q8! (q4 : :u8vector) (q4s : :f32vector)
                             (q8 : :u8vector) (q8s : :f32vector)
                             (row0 : :fixnum) (bt : :fixnum) (hd : :fixnum))
  (let ((half-hd (fxquotient hd 2)))
    (let t-lp ((t 0))
      (when (fx< t bt)
        (let* ((row   (fx+ row0 t))
               (s4    (f32vector-ref q4s row))
               (q4off (fx* row half-hd))
               (q8off (fx* row hd))
               (has-neg8?
                 (let ck ((j 0))
                   (if (fx>= j half-hd) #f
                       (let ((b (u8vector-ref q4 (fx+ q4off j))))
                         (if (or (fx= (fxand b 15) 0)
                                 (fx= (fxarithmetic-shift-right b 4) 0))
                           #t
                           (ck (fx+ j 1)))))))
               ;; Exact integer factor: [-7..7]*18 fits [-126..126], [-8..7]*15 fits [-120..105].
               (mult  (if has-neg8? 15 18))
               (s8    (fl/ s4 (exact->inexact mult))))
          (f32vector-set! q8s row s8)
          (let j-lp ((j 0))
            (when (fx< j half-hd)
              (let* ((b  (u8vector-ref q4 (fx+ q4off j)))
                     (q0 (fx- (fxand b 15) 8))
                     (q1 (fx- (fxarithmetic-shift-right b 4) 8))
                     (d0 (fx+ q8off (fx* j 2))))
                (u8vector-set! q8 d0       (%i8->u8 (fx* q0 mult)))
                (u8vector-set! q8 (fx+ d0 1) (%i8->u8 (fx* q1 mult)))
                (j-lp (fx+ j 1)))))
          (t-lp (fx+ t 1)))))))

(def (%offload-q8-block->q4! (q8 : :u8vector) (q8s : :f32vector)
                             (q4 : :u8vector) (q4s : :f32vector)
                             (tmp : :f32vector)
                             (row0 : :fixnum) (bt : :fixnum) (hd : :fixnum))
  (let ((half-hd (fxquotient hd 2)))
    (let deq ((t 0))
      (when (fx< t bt)
        (let ((row (fx+ row0 t))
              (sc  (f32vector-ref q8s (fx+ row0 t))))
          (let d ((j 0))
            (when (fx< j hd)
              (f32vector-set! tmp (fx+ (fx* t hd) j)
                              (fl* sc (exact->inexact (%u8->i8 (u8vector-ref q8 (fx+ (fx* row hd) j))))))
              (d (fx+ j 1)))))
        (deq (fx+ t 1))))
    (let ((q4-sub  (make-u8vector (fx* bt half-hd) 0))
          (q4s-sub (make-f32vector bt 0.0)))
      (emmu-q4-quantize-slab! tmp bt hd q4-sub q4s-sub)
      (subu8vector-move! q4-sub 0 (u8vector-length q4-sub) q4 (fx* row0 half-hd))
      (let cp ((t 0))
        (when (fx< t bt)
          (f32vector-set! q4s (fx+ row0 t) (f32vector-ref q4s-sub t))
          (cp (fx+ t 1)))))))

(def (emmu-migrate-block-tier!
      bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
      kvh blk n-kv-heads n-blocks bt hd wave-domain n-sink n-local target-tier)
  (cond
   ((or (fx< kvh 0) (fx>= kvh n-kv-heads)
        (fx< blk 0) (fx>= blk n-blocks)
        (fx<= bt 0) (fx<= hd 0) (not (fx= (fxand hd 1) 0))
        (not (or (fx= target-tier 0) (fx= target-tier 1))))
    0)
   ;; Fail-closed anchor immunity: sink & local blocks never offload to Q4_WARM.
   ((and (fx= target-tier 1)
         (or (fx< blk n-sink) (fx>= (fx+ blk n-local) n-blocks)))
    0)
   (else
    (let ((bidx (fx+ (fx* kvh n-blocks) blk)))
      (cond
       ;; Fail-closed tenant domain isolation.
       ((and (u32vector? bdom) (not (fx= (u32vector-ref bdom bidx) wave-domain)))
        0)
       ;; Fail-closed clean Seqlock precondition (even, aligned multiple of 4).
       ((and (u32vector? bseq) (not (fx= (fxand (u32vector-ref bseq bidx) 3) 0)))
        0)
       (else
        (let ((row0 (fx* bidx bt))
              (s0   (if (u32vector? bseq) (u32vector-ref bseq bidx) 0)))
          (when (u32vector? bseq)
            (u32vector-set! bseq bidx (fx+ s0 1)))
          (if (fx= target-tier 1)
            (let ((tmp (make-f32vector (fx* bt hd) 0.0)))
              (%offload-q8-block->q4! k8 k8s k4 k4s tmp row0 bt hd)
              (%offload-q8-block->q4! v8 v8s v4 v4s tmp row0 bt hd))
            (begin
              (%promote-q4-block->q8! k4 k4s k8 k8s row0 bt hd)
              (%promote-q4-block->q8! v4 v4s v8 v8s row0 bt hd)))
          (when (u8vector? btier)
            (u8vector-set! btier bidx target-tier))
          (when (u32vector? bseq)
            (u32vector-set! bseq bidx (fx+ s0 4)))
          1)))))))

(def (%emmu-gdn-q8-tree-eval-head!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
      h n-nodes dk dv accept-path commit-len out-f32)
  ;; Q8_0 state layout per head: [dv, dk] row-major (row = v-dim j, col = k-dim i)
  (let* ((s-elems (fx* dv dk))
         (row0    (fx* h dv))
         (s-root  (make-f32vector s-elems 0.0))
         (states  (make-vector n-nodes #f))
         (qbase   (fx* h (fx* n-nodes dk)))
         (vbase   (fx* h (fx* n-nodes dv)))
         (abase   (fx* h n-nodes)))
    (let r ((j 0))
      (when (fx< j dv)
        (let ((sc   (f32vector-ref sc-f32 (fx+ row0 j)))
              (soff (fx* (fx+ row0 j) dk))
              (doff (fx* j dk)))
          (let c ((i 0))
            (when (fx< i dk)
              (f32vector-set! s-root (fx+ doff i)
                              (fl* sc (exact->inexact (%u8->i8 (u8vector-ref s-u8 (fx+ soff i))))))
              (c (fx+ i 1)))))
        (r (fx+ j 1))))
    (let n-lp ((n 0))
      (when (fx< n n-nodes)
        (let* ((par  (if (and (u32vector? par-u32) (fx< n (u32vector-length par-u32)))
                       (u32vector-ref par-u32 n)
                       (if (fx= n 0) #xFFFFFFFF (fx- n 1))))
               (psrc (if (and (fx>= par 0) (fx< par n) (f32vector? (vector-ref states par)))
                       (vector-ref states par)
                       s-root))
               (scur (make-f32vector s-elems 0.0))
               (a    (f32vector-ref al-f32 (fx+ abase n)))
               (b    (f32vector-ref be-f32 (fx+ abase n)))
               (koff (fx+ qbase (fx* n dk)))
               (voff (fx+ vbase (fx* n dv))))
          (let j-lp ((j 0))
            (when (fx< j dv)
              (let ((joff (fx* j dk)))
                (let dk-lp ((i 0) (sk 0.0))
                  (if (fx>= i dk)
                    (let ((delta (fl* b (fl- (f32vector-ref v-f32 (fx+ voff j)) sk))))
                      (let u-lp ((i 0) (yq 0.0))
                        (if (fx>= i dk)
                          (f32vector-set! out-f32 (fx+ voff j) yq)
                          (let ((nv (fl+ (f32vector-ref scur (fx+ joff i))
                                         (fl* (f32vector-ref k-f32 (fx+ koff i)) delta))))
                            (f32vector-set! scur (fx+ joff i) nv)
                            (u-lp (fx+ i 1) (fl+ yq (fl* nv (f32vector-ref q-f32 (fx+ koff i)))))))))
                    (let ((sv (fl* a (f32vector-ref psrc (fx+ joff i)))))
                      (f32vector-set! scur (fx+ joff i) sv)
                      (dk-lp (fx+ i 1) (fl+ sk (fl* sv (f32vector-ref k-f32 (fx+ koff i)))))))))
              (j-lp (fx+ j 1))))
          (vector-set! states n scur)
          (n-lp (fx+ n 1)))))
    (when (and (fx> commit-len 0) (u32vector? accept-path))
      (let* ((last-node (u32vector-ref accept-path (fx- commit-len 1)))
             (s-fin     (vector-ref states last-node)))
        (let r ((j 0))
          (when (fx< j dv)
            (let* ((joff (fx* j dk))
                   (mx (let lp ((i 0) (m 0.0))
                         (if (fx>= i dk) m
                             (let ((av (flabs (f32vector-ref s-fin (fx+ joff i)))))
                               (lp (fx+ i 1) (if (fl> av m) av m))))))
                   (sc (if (fl> mx 0.0) (fl/ mx 127.0) 0.0))
                   (inv (if (fl> sc 0.0) (fl/ 1.0 sc) 0.0))
                   (dst-off (fx* (fx+ row0 j) dk)))
              (f32vector-set! sc-f32 (fx+ row0 j) sc)
              (let c ((i 0))
                (when (fx< i dk)
                  (u8vector-set! s-u8 (fx+ dst-off i)
                                 (%i8->u8 (inexact->exact (flround (fl* (f32vector-ref s-fin (fx+ joff i)) inv)))))
                  (c (fx+ i 1)))))
            (r (fx+ j 1))))))))

(def (emmu-gdn-q8-spec-tree-range!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32 _mask accept-path
      nh h-lo h-hi n-nodes commit-len dk dv wdom expected-domain out-f32)
  (if (or (fx<= wdom 0)
          (not (fx= wdom expected-domain))
          (fx< h-lo 0) (fx> h-hi nh)
          (fx< commit-len 0) (fx> commit-len n-nodes)
          (and (fx> commit-len 0)
               (or (not (u32vector? accept-path))
                   (fx< (u32vector-length accept-path) commit-len))))
    0
    (let h-lp ((h h-lo))
      (if (fx>= h h-hi)
        1
        (begin
          (%emmu-gdn-q8-tree-eval-head!
           s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
           h n-nodes dk dv accept-path commit-len out-f32)
          (h-lp (fx+ h 1)))))))

(def (emmu-gdn-q8-batched-req-range!
      s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32 _mask
      b-req nh i-lo i-hi chunk-k dk dv wdom rdom-u32 out-f32)
  (if (or (not (%emmu-rdom-valid? wdom rdom-u32 b-req))
          (fx< i-lo 0) (fx> i-hi (fx* b-req nh)))
    0
    (let h-lp ((h i-lo))
      (if (fx>= h i-hi)
        1
        (begin
          (%emmu-gdn-q8-tree-eval-head!
           s-u8 sc-f32 q-f32 k-f32 v-f32 al-f32 be-f32 par-u32
           h chunk-k dk dv #f 0 out-f32)
          (h-lp (fx+ h 1)))))))

;; --- Pure-Scheme Async FFN Pool (2-slot FSM, tenant-isolated Fused SiLU/GeGLU) ---
(def *emmu-ffn-pools* (make-hash-table))
(def *emmu-ffn-mu* (make-completion-fifo-gate 'emmu-ffn))

(def (emmu-ffn-is-available) 1)

(def (emmu-ffn-init-pool! (max-b : :fixnum) (max-m : :fixnum) (max-k : :fixnum)
                          (w-gate : :f32vector) (w-up : :f32vector))
  (let ((w-need (fx* max-m max-k)))
    (if (or (fx<= max-b 0) (fx<= max-m 0) (fx<= max-k 0)
            (fx< (f32vector-length w-gate) w-need)
            (fx< (f32vector-length w-up) w-need))
      0
      (call-with-completion-fifo-gate *emmu-ffn-mu*
        (lambda ()
          ;; Pool vector: #(max-b max-m max-k w-gate w-up slots-vec)
          ;; Each slot: #f (idle) or #(out-f32 b m domain) (inflight)
          (hash-put! *emmu-ffn-pools* 0
                     (vector max-b max-m max-k w-gate w-up (make-vector 2 #f)))
          1)))))

(def (%emmu-ffn-eval-glu (x-f32 : :f32vector) (wg : :f32vector) (wu : :f32vector)
                         (b : :fixnum) (m : :fixnum) (k : :fixnum) (act-kind : :fixnum))
  (let ((out (make-f32vector (fx* b m) 0.0)))
    (let blp ((bi 0))
      (when (fx< bi b)
        (let ((xb (fx* bi k))
              (ob (fx* bi m)))
          (let mlp ((mi 0))
            (when (fx< mi m)
              (let ((wm (fx* mi k)))
                (let klp ((ki 0) (g 0.0) (u 0.0))
                  (if (fx< ki k)
                    (let ((xv (f32vector-ref x-f32 (fx+ xb ki))))
                      (klp (fx+ ki 1)
                           (fl+ g (fl* xv (f32vector-ref wg (fx+ wm ki))))
                           (fl+ u (fl* xv (f32vector-ref wu (fx+ wm ki))))))
                    (let ((val
                           (if (fx= act-kind 0)
                             (fl* (fl/ g (fl+ 1.0 (flexp (fl- g)))) u)
                             (let* ((c  (fl* 0.7978845608
                                             (fl+ g (fl* 0.044715 (fl* g (fl* g g))))))
                                    (th (cond ((fl> c 20.0) 1.0)
                                              ((fl< c -20.0) -1.0)
                                              (else (let ((e2 (flexp (fl* 2.0 c))))
                                                      (fl/ (fl- e2 1.0) (fl+ e2 1.0)))))))
                               (fl* (fl* 0.5 (fl* g (fl+ 1.0 th))) u)))))
                      (f32vector-set! out (fx+ ob mi) val)))))
              (mlp (fx+ mi 1)))))
        (blp (fx+ bi 1))))
    out))

(def (emmu-ffn-submit-async! (slot : :fixnum) (x-f32 : :f32vector) (b : :fixnum)
                             (m : :fixnum) (k : :fixnum)
                             (act-kind : :fixnum) (weaver-domain : :fixnum)
                             (expected-domain : :fixnum))
  (call-with-completion-fifo-gate *emmu-ffn-mu*
    (lambda ()
      (let ((pool (hash-get *emmu-ffn-pools* 0)))
        (if (not pool)
          0
          (let ((max-b (vector-ref pool 0))
                (max-m (vector-ref pool 1))
                (max-k (vector-ref pool 2))
                (wg    (vector-ref pool 3))
                (wu    (vector-ref pool 4))
                (slots (vector-ref pool 5)))
            (if (or (fx< slot 0) (fx>= slot (vector-length slots))
                    (vector-ref slots slot)
                    (fx<= weaver-domain 0)
                    (not (fx= weaver-domain expected-domain))
                    (fx<= b 0) (fx> b max-b)
                    (fx<= m 0) (fx> m max-m)
                    (fx<= k 0) (fx> k max-k)
                    (not (or (fx= act-kind 0) (fx= act-kind 1)))
                    (fx< (f32vector-length x-f32) (fx* b k)))
              0
              (let ((out (%emmu-ffn-eval-glu x-f32 wg wu b m k act-kind)))
                (vector-set! slots slot (vector out b m expected-domain))
                1))))))))

(def (emmu-ffn-await! (slot : :fixnum) (y-f32 : :f32vector)
                      (b : :fixnum) (m : :fixnum) (expected-domain : :fixnum))
  (call-with-completion-fifo-gate *emmu-ffn-mu*
    (lambda ()
      (let ((pool (hash-get *emmu-ffn-pools* 0)))
        (if (not pool)
          0
          (let ((slots (vector-ref pool 5)))
            (if (or (fx< slot 0) (fx>= slot (vector-length slots)))
              0
              (let ((st (vector-ref slots slot)))
                (if (or (not (vector? st))
                        (fx<= expected-domain 0)
                        (not (fx= (vector-ref st 1) b))
                        (not (fx= (vector-ref st 2) m))
                        (not (fx= (vector-ref st 3) expected-domain))
                        (fx< (f32vector-length y-f32) (fx* b m)))
                  0
                  (let ((out (vector-ref st 0))
                        (n   (fx* b m)))
                    (let lp ((i 0))
                      (when (fx< i n)
                        (f32vector-set! y-f32 i (f32vector-ref out i))
                        (lp (fx+ i 1))))
                    (vector-set! slots slot #f)
                    1))))))))))

(def (emmu-attn3-head-role-qp!
      q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom
      cfg-u32 thresh ret-mask out-f32 out-stats3)
  (let* ((b (u32vector-ref cfg-u32 0))
         (nqh (u32vector-ref cfg-u32 1))
         (nkvh (u32vector-ref cfg-u32 2))
         (plo (u32vector-ref cfg-u32 3))
         (phi (u32vector-ref cfg-u32 4))
         (nb (u32vector-ref cfg-u32 5))
         (bt (u32vector-ref cfg-u32 6))
         (hd (u32vector-ref cfg-u32 7))
         (wdom (u32vector-ref cfg-u32 8))
         (ns (u32vector-ref cfg-u32 9))
         (nl (u32vector-ref cfg-u32 10))
         (scale (fl/ 1.0 (flsqrt (exact->inexact (fxmax 1 hd)))))
         (evals (make-u32vector 1 0)))
    (emmu-s32-mixed-kv-2d-range!
     q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s
     b nqh nkvh plo phi nb bt hd wdom rdom ns nl thresh scale out-f32 evals)
    (let* ((rh (let lp ((h 0) (c 0))
                 (if (fx>= h nqh) c
                     (lp (fx+ h 1) (if (not (zero? (bitwise-and ret-mask (arithmetic-shift 1 h)))) (fx+ c 1) c)))))
           (lh (fx- nqh rh)))
      (when (and (u32vector? out-stats3) (fx>= (u32vector-length out-stats3) 3))
        (u32vector-set! out-stats3 0 rh)
        (u32vector-set! out-stats3 1 lh)
        (u32vector-set! out-stats3 2 (u32vector-ref evals 0))))
    1))
