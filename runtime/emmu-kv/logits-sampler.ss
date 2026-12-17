;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0194 (Wave-11): Zero-FFI Pure-Scheme Deterministic Multi-Mode Sampler
;;; & Calibrated Logprobs Engine (`runtime/emmu-kv/logits-sampler.ss`).
;;;
;;; Completely replaces `csrc/core/sampler.c`, `csrc/include/kont_sampler.h`,
;;; and `csrc/include/kont_sampler_neon_exp.h` with exact IEEE-754 FP64
;;; deterministic sampling:
;;;   - Temperature scaling, top-k, nucleus top-p, log-space min-p
;;;   - Exact repetition, presence & frequency penalties over history token IDs
;;;   - Sparse logit-bias (clamped [-100.0, 100.0], last-write-wins, <= 64)
;;;   - Exact u64 bitset mask iteration (emmu-bitset or raw u64vector)
;;;   - Explicit `top_n < 0` zero-waste logprobs gate (`top_n = 0` chosen-only,
;;;     `top_n > 0` chosen + top-N descending with ascending token-ID tiebreak)
;;;   - Exact SplitMix64 PRNG (`sampler-uniform` from `dtype-cluster-sampler.ss`)
;;; ZERO `csrc/ffi*` imports!

(import (only-in :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
                 sampler-uniform)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset
                 vocab-bitset?
                 vocab-bitset-words
                 vocab-bitset-vocab-size))

(export +sampler-max-top-logprobs+
        +sampler-max-logit-bias+
        +sampler-bias-limit+
        sampler-need-logprobs?
        sampler-effective-top-n
        sampler-bias-clamp
        sampler-fp-params-coherent?
        sampler-logprob-valid?
        sample-logits-ex-f32)

(def +sampler-max-top-logprobs+ 20)
(def +sampler-max-logit-bias+   64)
(def +sampler-bias-limit+       100.0)

(def (sampler-need-logprobs? (tn : :fixnum)) => :boolean
  (fx>= tn 0))

(def (sampler-effective-top-n (tn : :fixnum)) => :fixnum
  (cond
    ((fx<= tn 0) 0)
    ((fx> tn +sampler-max-top-logprobs+) +sampler-max-top-logprobs+)
    (else tn)))

;; Fail-closed FP64 bias clamp: NaN / +/-Inf are rejected (#f) so non-finite
;; biases can never bypass IEEE-754 bounds checks and poison surviving logits.
(def (sampler-bias-clamp bv0)
  (if (and (flonum? bv0) (flfinite? bv0))
    (cond
      ((fl< bv0 (fl- +sampler-bias-limit+)) (fl- +sampler-bias-limit+))
      ((fl> bv0 +sampler-bias-limit+)       +sampler-bias-limit+)
      (else bv0))
    #f))

;; Validate the 6-element sampling parameter vector:
;;   [0] temperature >= 0.0 (finite)
;;   [1] top-p       finite (<=0 or >1 normalized to 1.0)
;;   [2] min-p       finite (clamped to [0.0, 1.0])
;;   [3] rep-pen     finite and >= 0.0
;;   [4] pres-pen    finite
;;   [5] freq-pen    finite
(def (sampler-fp-params-coherent? fp) => :boolean
  (if (and (f64vector? fp) (fx>= (f64vector-length fp) 6))
    (let ((temp (f64vector-ref fp 0))
          (tp   (f64vector-ref fp 1))
          (mp   (f64vector-ref fp 2))
          (rp   (f64vector-ref fp 3))
          (pp   (f64vector-ref fp 4))
          (frp  (f64vector-ref fp 5)))
      (if (and (flfinite? temp) (fl>= temp 0.0)
               (flfinite? tp)
               (flfinite? mp)
               (flfinite? rp) (fl>= rp 0.0)
               (flfinite? pp)
               (flfinite? frp))
        #t
        #f))
    #f))

;; Calibrated log-probability invariant: finite and <= 0.0.
(def (sampler-logprob-valid? lp) => :boolean
  (if (and (flonum? lp) (flfinite? lp) (fl<= lp 0.0))
    #t
    #f))

(def (%merge-sorted-cands a b)
  (let lp ((xs a) (ys b) (acc '()))
    (cond
      ((null? xs) (append (reverse acc) ys))
      ((null? ys) (append (reverse acc) xs))
      (else
       (let* ((p  (car xs)) (q  (car ys))
              (va (car p))  (vb (car q)))
         (if (or (fl> va vb) (and (fl= va vb) (fx< (cdr p) (cdr q))))
           (lp (cdr xs) ys (cons p acc))
           (lp xs (cdr ys) (cons q acc))))))))

(def (%sort-cands lst)
  (if (or (null? lst) (null? (cdr lst)))
    lst
    (let split ((slow lst) (fast (cdr lst)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (%merge-sorted-cands (%sort-cands (reverse (cons (car slow) left)))
                             (%sort-cands (cdr slow)))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

(def (%apply-rep-pen (lv : :flonum) (pen : :flonum)) => :flonum
  (if (fl<= pen 1.0)
    lv
    (if (fl> lv 0.0) (fl/ lv pen) (fl* lv pen))))

(def (%adjust-logit (raw : :flonum) (tid : :fixnum)
                    bias-ht hist-ht
                    (rep-pen : :flonum) (freq-pen : :flonum) (pres-pen : :flonum)) => :flonum
  (let* ((lv (if bias-ht
               (let ((bv (hash-ref bias-ht tid #f)))
                 (if bv (fl+ raw bv) raw))
               raw))
         (cnt (if hist-ht (hash-ref hist-ht tid 0) 0)))
    (if (fx> cnt 0)
      (let* ((lv1 (if (fl> rep-pen 1.0) (%apply-rep-pen lv rep-pen) lv))
             (lv2 (if (fl= freq-pen 0.0) lv1 (fl- lv1 (fl* freq-pen (exact->inexact cnt)))))
             (lv3 (if (fl= pres-pen 0.0) lv2 (fl- lv2 pres-pen))))
        lv3)
      lv)))

(def (%build-bias-table bids bvals (blen : :fixnum) (V : :fixnum))
  (if (or (not bids) (not bvals) (fx<= blen 0))
    #f
    (let* ((n-in (fxmin blen (fxmin +sampler-max-logit-bias+
                                    (fxmin (s32vector-length bids)
                                           (f64vector-length bvals)))))
           (ht   (make-hash-table-eq)))
      (let lp ((i 0) (any? #f))
        (if (fx>= i n-in)
          (and any? ht)
          (let ((tid (s32vector-ref bids i)))
            (if (and (fx>= tid 0) (fx< tid V))
              (let ((bv (sampler-bias-clamp (f64vector-ref bvals i))))
                (if bv
                  (begin
                    ;; Last-write-wins for duplicate finite bias token IDs
                    (hash-put! ht tid bv)
                    (lp (fx+ i 1) #t))
                  (lp (fx+ i 1) any?)))
              (lp (fx+ i 1) any?))))))))

(def (%build-hist-table h (hl : :fixnum) (V : :fixnum)
                        (rep-pen : :flonum) (pres-pen : :flonum) (freq-pen : :flonum))
  (if (or (not h) (fx<= hl 0)
          (and (fl<= rep-pen 1.0) (fl= pres-pen 0.0) (fl= freq-pen 0.0)))
    #f
    (let ((n  (fxmin hl (s32vector-length h)))
          (ht (make-hash-table-eq)))
      (let lp ((i 0) (any? #f))
        (if (fx>= i n)
          (and any? ht)
          (let ((tid (s32vector-ref h i)))
            (if (and (fx>= tid 0) (fx< tid V))
              (begin
                (hash-put! ht tid (fx+ (hash-ref ht tid 0) 1))
                (lp (fx+ i 1) #t))
              (lp (fx+ i 1) any?))))))))

;; Zero-CAS thread-local top-K insertion with O(1) tail fast-reject.
;; `cnt-vec` is a local 1-slot s32vector avoiding per-token atomic CAS overhead.
(def (%topk-insert! top-vals top-ids cnt-vec (cap : :fixnum) (val : :flonum) (id : :fixnum))
  (when (fx> cap 0)
    (let ((n (s32vector-ref cnt-vec 0)))
      (if (fx< n cap)
        (let ((cur-n (fx+ n 1)))
          (s32vector-set! cnt-vec 0 cur-n)
          (let lp ((pos n))
            (if (fx<= pos 0)
              (begin
                (f64vector-set! top-vals 0 val)
                (s32vector-set! top-ids  0 id))
              (let* ((pi  (fx- pos 1))
                     (pv  (f64vector-ref top-vals pi))
                     (pid (s32vector-ref top-ids  pi)))
                (if (or (fl> val pv)
                        (and (fl= val pv) (fx< id pid)))
                  (begin
                    (f64vector-set! top-vals pos pv)
                    (s32vector-set! top-ids  pos pid)
                    (lp pi))
                  (begin
                    (f64vector-set! top-vals pos val)
                    (s32vector-set! top-ids  pos id)))))))
        ;; Fast-reject path: skip insertion loop in O(1) when below tail threshold.
        (let* ((last-i (fx- cap 1))
               (lv     (f64vector-ref top-vals last-i)))
          (when (or (fl> val lv)
                    (and (fl= val lv) (fx< id (s32vector-ref top-ids last-i))))
            (let lp ((pos last-i))
              (if (fx<= pos 0)
                (begin
                  (f64vector-set! top-vals 0 val)
                  (s32vector-set! top-ids  0 id))
                (let* ((pi  (fx- pos 1))
                       (pv  (f64vector-ref top-vals pi))
                       (pid (s32vector-ref top-ids  pi)))
                  (if (or (fl> val pv)
                          (and (fl= val pv) (fx< id pid)))
                    (begin
                      (f64vector-set! top-vals pos pv)
                      (s32vector-set! top-ids  pos pid)
                      (lp pi))
                    (begin
                      (f64vector-set! top-vals pos val)
                      (s32vector-set! top-ids  pos id))))))))))))

;; Resolve optional bitset mask -> `(values u64vec n-words)` or `(values #f 0)`.
(def (%extract-mask-words mask)
  (cond
    ((not mask) (values #f 0))
    ((vocab-bitset? mask)
     (let ((w (vocab-bitset-words mask)))
       (values w (u64vector-length w))))
    ((u64vector? mask)
     (values mask (u64vector-length mask)))
    ((and (pair? mask) (u64vector? (car mask)))
     (let ((w (car mask)))
       (values w (u64vector-length w))))
    (else (values #f 0))))

;; Iterate every set bit `v < V` in `u64vector` `mw` in strictly ascending order.
(def (%for-each-masked-token mw (nw : :fixnum) (V : :fixnum) proc)
  (let wlp ((w 0))
    (when (fx< w nw)
      (let ((bits (u64vector-ref mw w))
            (base (fxarithmetic-shift-left w 6)))
        (when (and (not (= bits 0)) (fx< base V))
          ;; Split 64-bit word into two 32-bit fixnum halves for zero-bignum bit scanning
          (let ((lo (bitwise-and bits #xFFFFFFFF))
                (hi (bitwise-and (arithmetic-shift bits -32) #xFFFFFFFF)))
            (let blp ((m lo))
              (when (not (fx= m 0))
                (let* ((tz (fxfirst-set-bit m))
                       (v  (fx+ base tz)))
                  (when (fx< v V) (proc v))
                  (blp (fxand m (fx- m 1))))))
            (let ((base-hi (fx+ base 32)))
              (when (fx< base-hi V)
                (let hlp ((m hi))
                  (when (not (fx= m 0))
                    (let* ((tz (fxfirst-set-bit m))
                           (v  (fx+ base-hi tz)))
                      (when (fx< v V) (proc v))
                      (hlp (fxand m (fx- m 1)))))))))))
      (wlp (fx+ w 1)))))

;; Bit-exact pure-Scheme replacement for `c-kont-sample-logits-ex-f32`.
;; Arguments match the exact calling convention across server & tests:
;;   `(lg V mask h hl fp tk sd st tn bids bvals blen mf ti tl)`
(def (sample-logits-ex-f32 lg (V : :fixnum) mask h (hl : :fixnum) fp
                           (tk : :fixnum) sd (st : :fixnum) (tn : :fixnum)
                           bids bvals (blen : :fixnum) mf ti tl) => :fixnum
  (when (and (f64vector? mf) (fx>= (f64vector-length mf) 2))
    (f64vector-set! mf 0 0.0)
    (f64vector-set! mf 1 0.0))
  (if (or (not (f32vector? lg)) (fx<= V 0) (not (sampler-fp-params-coherent? fp))
          (fx< (f32vector-length lg) V))
    -1
    (let* ((temperature (f64vector-ref fp 0))
           (top-p0      (f64vector-ref fp 1))
           (min-p0      (f64vector-ref fp 2))
           (rep-pen     (f64vector-ref fp 3))
           (pres-pen    (f64vector-ref fp 4))
           (freq-pen    (f64vector-ref fp 5))
           (need-lp?    (sampler-need-logprobs? tn))
           (eff-tn      (sampler-effective-top-n tn))
           (stoch?      (fl> temperature 0.0))
           (inv-temp    (if stoch? (fl/ 1.0 temperature) 1.0))
           (top-p       (if (or (fl<= top-p0 0.0) (fl> top-p0 1.0)) 1.0 top-p0))
           (min-p       (cond ((fl< min-p0 0.0) 0.0) ((fl> min-p0 1.0) 1.0) (else min-p0)))
           (bias-ht     (%build-bias-table bids bvals blen V))
           (hist-ht     (%build-hist-table h hl V rep-pen pres-pen freq-pen))
           (has-delta?  (or bias-ht hist-ht))
           (top-vals    (if (fx> eff-tn 0) (make-f64vector eff-tn 0.0) #f))
           (top-ids     (if (fx> eff-tn 0) (make-s32vector eff-tn 0) #f))
           (top-cnt-vec (make-s32vector 1 0))
           (max-adj     -1.7976931348623157e308)
           (best-tok    -1)
           (allowed-cnt 0))
      (let-values (((mw nw) (%extract-mask-words mask)))
        ;; Pass 1: exact max adjusted logit, greedy winner & top-N candidates
        (if (not mw)
          (if (and (not has-delta?) (fx= eff-tn 0))
            ;; Fast path: untouched dense logits without top-N tracking
            (let lp ((v 0) (mx max-adj) (bt -1) (ac 0))
              (if (fx>= v V)
                (begin (set! max-adj mx) (set! best-tok bt) (set! allowed-cnt ac))
                (let ((lv (f32vector-ref lg v)))
                  (if (flfinite? lv)
                    (if (or (fx< bt 0) (fl> lv mx))
                      (lp (fx+ v 1) lv v (fx+ ac 1))
                      (lp (fx+ v 1) mx bt (fx+ ac 1)))
                    (lp (fx+ v 1) mx bt ac)))))
            (let lp ((v 0))
              (when (fx< v V)
                (let* ((raw (f32vector-ref lg v))
                       (lv  (if has-delta?
                              (%adjust-logit raw v bias-ht hist-ht rep-pen freq-pen pres-pen)
                              raw)))
                  (when (flfinite? lv)
                    (set! allowed-cnt (fx+ allowed-cnt 1))
                    (when (or (fx< best-tok 0) (fl> lv max-adj))
                      (set! max-adj lv)
                      (set! best-tok v))
                    (when (fx> eff-tn 0)
                      (%topk-insert! top-vals top-ids top-cnt-vec eff-tn lv v))))
                (lp (fx+ v 1)))))
          (%for-each-masked-token mw nw V
            (lambda (v)
              (let* ((raw (f32vector-ref lg v))
                     (lv  (if has-delta?
                            (%adjust-logit raw v bias-ht hist-ht rep-pen freq-pen pres-pen)
                            raw)))
                (when (flfinite? lv)
                  (set! allowed-cnt (fx+ allowed-cnt 1))
                  (when (or (fx< best-tok 0) (fl> lv max-adj))
                    (set! max-adj lv)
                    (set! best-tok v))
                  (when (fx> eff-tn 0)
                    (%topk-insert! top-vals top-ids top-cnt-vec eff-tn lv v)))))))

        (if (or (fx= allowed-cnt 0) (fx< best-tok 0))
          -1
          (let ((lse-raw 0.0)
                (chosen-tok best-tok)
                (chosen-adj max-adj))
            ;; Pass 2: exact calibrated log-sum-exp (ONLY when top_n >= 0!)
            ;; Bit-exact IEEE-754 FP64 tail skip: exp(-52) = 2.6e-23 < eps_f64.
            (when need-lp?
              (let ((sum-exp 0.0)
                    (tail-cut (fl- max-adj 52.0)))
                (if (not mw)
                  (if (not has-delta?)
                    (let lp ((v 0) (se 0.0))
                      (if (fx>= v V)
                        (set! sum-exp se)
                        (let ((lv (f32vector-ref lg v)))
                          (if (and (flfinite? lv) (fl>= lv tail-cut))
                            (lp (fx+ v 1) (fl+ se (flexp (fl- lv max-adj))))
                            (lp (fx+ v 1) se)))))
                    (let lp ((v 0) (se 0.0))
                      (if (fx>= v V)
                        (set! sum-exp se)
                        (let ((lv (%adjust-logit (f32vector-ref lg v) v bias-ht hist-ht
                                                 rep-pen freq-pen pres-pen)))
                          (if (and (flfinite? lv) (fl>= lv tail-cut))
                            (lp (fx+ v 1) (fl+ se (flexp (fl- lv max-adj))))
                            (lp (fx+ v 1) se))))))
                  (%for-each-masked-token mw nw V
                    (lambda (v)
                      (let ((lv (if has-delta?
                                  (%adjust-logit (f32vector-ref lg v) v bias-ht hist-ht
                                                 rep-pen freq-pen pres-pen)
                                  (f32vector-ref lg v))))
                        (when (and (flfinite? lv) (fl>= lv tail-cut))
                          (set! sum-exp (fl+ sum-exp (flexp (fl- lv max-adj)))))))))
                (set! lse-raw (fl+ max-adj (fllog (if (fl> sum-exp 0.0) sum-exp 1.0))))))

            ;; Pass 3: stochastic top-k / min-p / top-p sampling
            ;; Hoist threshold to raw-logit space so rejected tokens skip `fl* inv-temp`.
            (when (and stoch? (fx> allowed-cnt 1))
              (let* ((max-scaled (fl* max-adj inv-temp))
                     (base-th    (fl- max-scaled 24.0))
                     (thresh     (if (fl> min-p 0.0)
                                   (let ((mp-th (if (fl>= min-p 1.0)
                                                  max-scaled
                                                  (fl+ max-scaled (fllog min-p)))))
                                     (if (fl> mp-th base-th) mp-th base-th))
                                   base-th))
                     (raw-thresh (fl- (fl* thresh temperature) 1e-12))
                     (cands      '()))
                (if (not mw)
                  (let lp ((v 0))
                    (when (fx< v V)
                      (let* ((raw (f32vector-ref lg v))
                             (lv  (if has-delta?
                                    (%adjust-logit raw v bias-ht hist-ht rep-pen freq-pen pres-pen)
                                    raw)))
                        (when (and (flfinite? lv) (fl>= lv raw-thresh))
                          (let ((sv (fl* lv inv-temp)))
                            (when (fl>= sv thresh)
                              (set! cands (cons (cons sv v) cands))))))
                      (lp (fx+ v 1))))
                  (%for-each-masked-token mw nw V
                    (lambda (v)
                      (let* ((raw (f32vector-ref lg v))
                             (lv  (if has-delta?
                                    (%adjust-logit raw v bias-ht hist-ht rep-pen freq-pen pres-pen)
                                    raw)))
                        (when (and (flfinite? lv) (fl>= lv raw-thresh))
                          (let ((sv (fl* lv inv-temp)))
                            (when (fl>= sv thresh)
                              (set! cands (cons (cons sv v) cands)))))))))
                (when (pair? cands)
                  (let* ((sorted (%sort-cands cands))
                         (vec    (list->vector sorted))
                         (nc     (vector-length vec))
                         (keep0  (if (and (fx> tk 0) (fx< tk nc)) tk nc))
                         (probs  (make-f64vector keep0 0.0))
                         (sum-p  0.0))
                    (let lp ((i 0))
                      (when (fx< i keep0)
                        (let ((p (flexp (fl- (car (vector-ref vec i)) max-scaled))))
                          (f64vector-set! probs i p)
                          (set! sum-p (fl+ sum-p p)))
                        (lp (fx+ i 1))))
                    (when (fl> sum-p 0.0)
                      (let ((keep keep0))
                        (when (fl< top-p 1.0)
                          (let lp ((i 0) (cum 0.0))
                            (when (fx< i keep0)
                              (let ((c2 (fl+ cum (fl/ (f64vector-ref probs i) sum-p))))
                                (if (fl>= c2 top-p)
                                  (set! keep (fx+ i 1))
                                  (lp (fx+ i 1) c2)))))
                          (when (fx<= keep 0) (set! keep 1))
                          (let lp ((i 0) (sp 0.0))
                            (if (fx>= i keep)
                              (set! sum-p sp)
                              (lp (fx+ i 1) (fl+ sp (f64vector-ref probs i))))))
                        (let* ((u    (fl* (sampler-uniform sd st) sum-p))
                               (pick (let lp ((i 0) (acc 0.0))
                                       (if (fx>= i keep)
                                         (fx- keep 1)
                                         (let ((a2 (fl+ acc (f64vector-ref probs i))))
                                           (if (fl< u a2) i (lp (fx+ i 1) a2)))))))
                          (set! chosen-tok (cdr (vector-ref vec pick)))
                          (set! chosen-adj
                            (if has-delta?
                              (%adjust-logit (f32vector-ref lg chosen-tok) chosen-tok
                                             bias-ht hist-ht rep-pen freq-pen pres-pen)
                              (f32vector-ref lg chosen-tok))))))))))

            ;; Write calibrated outputs
            (let ((tc (s32vector-ref top-cnt-vec 0)))
              (when (and need-lp? (f64vector? mf) (fx>= (f64vector-length mf) 2))
                (let ((lp (fl- chosen-adj lse-raw)))
                  (f64vector-set! mf 0 (if (fl> lp 0.0) 0.0 lp))
                  (f64vector-set! mf 1 (exact->inexact tc))))
              (when (and (fx> eff-tn 0) (s32vector? ti) (f64vector? tl))
                (let ((lim (fxmin tc (fxmin (s32vector-length ti) (f64vector-length tl)))))
                  (let lp ((i 0))
                    (when (fx< i lim)
                      (s32vector-set! ti i (s32vector-ref top-ids i))
                      (let ((lpv (fl- (f64vector-ref top-vals i) lse-raw)))
                        (f64vector-set! tl i (if (fl> lpv 0.0) 0.0 lpv)))
                      (lp (fx+ i 1)))))))
            (:- chosen-tok :fixnum)))))))
