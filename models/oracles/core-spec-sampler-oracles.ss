;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Executable Reference Oracles for Prefix Hashing, Speculative
;;; N-Gram/Tree Verification, Split-K Flash-Decoding, Byte-DFA Bitset
;;; Intersection & Deterministic Multi-Mode Sampling
;;; (`models/oracles/core-spec-sampler-oracles.ss`).
;;;
;;; Extracted from `models/oracles/core-oracles.ss` and re-exported verbatim so
;;; every file remains well below the 1,000-line ceiling with zero caller changes.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +fnv64-prime+ +u64-mask+ +sm64-gamma+ splitmix64-mix))

(export oracle-prefix-block-hashes
        oracle-spec-propose-ngram
        oracle-spec-propose-tree-branches
        oracle-spec-verify-greedy
        oracle-spec-keep-blocks
        oracle-splitk-gqa-combine
        oracle-dfa-bitset-intersect-popcount
        oracle-splitmix64-mix
        oracle-sampler-uniform
        oracle-sampler-choice-seed
        oracle-sample-logits-ex)

;; Exact 64-bit chained FNV-1a prefix-block Merkle hash oracle matching
;; `kont_prefix_block_hashes_s32` (`csrc/core/scheduler.c`) bit-for-bit.
(def (oracle-prefix-block-hashes (toks : :vector) (tpb : :fixnum) (scope-salt : :integer))
  => :vector
  (when (fx<= tpb 0)
    (error "oracle-prefix-block-hashes requires tpb > 0" tpb))
  (let* ((n-toks (vector-length toks))
         (n-blks (fxquotient n-toks tpb))
         (out (make-vector n-blks 0))
         (salt (bitwise-and scope-salt +u64-mask+)))
    (let blp ((b 0) (h (bitwise-xor +fnv64-offset+ salt)))
      (when (fx< b n-blks)
        (let* ((h1 (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+))
               (base (fx* b tpb))
               (h2 (let ilp ((i 0) (acc h1))
                     (if (fx= i tpb)
                       acc
                       (let ((raw-tok (vector-ref toks (fx+ base i))))
                         (unless (exact-integer? raw-tok)
                           (error "oracle-prefix-block-hashes requires exact integer tokens" raw-tok))
                         (let ((tv (bitwise-and raw-tok #xffffffff)))
                           (ilp (fx+ i 1)
                                (bitwise-and (* (bitwise-xor acc tv) +fnv64-prime+) +u64-mask+))))))))
          (vector-set! out b h2)
          (blp (fx+ b 1) h2))))
    out))

;;; =========================================================================
;;; 3. Speculative N-Gram, Tree Branch Proposer & Greedy Verification Oracles
;;;    Exact bit-for-bit mirror of `csrc/core/speculative.c:29-195`.
;;; =========================================================================

(def (%slice-equal? (v : :vector) (a : :fixnum) (b : :fixnum) (len : :fixnum)) => :boolean
  (let lp ((k 0))
    (cond
     ((fx= k len) #t)
     ((not (fx= (vector-ref v (fx+ a k)) (vector-ref v (fx+ b k)))) #f)
     (else (lp (fx+ k 1))))))

;; Exact reference specification of `kont_spec_propose_ngram` (`csrc/core/speculative.c`).
;; Returns a vector of proposed draft token IDs (length in `0 .. max-w`).
(def (oracle-spec-propose-ngram (history : :vector)
                                (max-w : :fixnum)
                                (min-ngram : :fixnum))
  => :vector
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx< hist-len 4))
      '#()
      (let* ((min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '#()
          (let n-lp ((n max-n))
            (if (fx< n min-n)
              '#()
              (let ((pat-start (fx- hist-len n))
                    (limit (fx- hist-len n)))
                (let pos-lp ((pos (fx- limit 1)))
                  (if (fx< pos 0)
                    (n-lp (fx- n 1))
                    (if (and (fx= (vector-ref history pos)
                                  (vector-ref history pat-start))
                             (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                  (vector-ref history (fx+ pat-start (fx- n 1))))
                             (%slice-equal? history pos pat-start n))
                      (let* ((start (fx+ pos n))
                             (avail (fx- hist-len start)))
                        (if (fx= avail 0)
                          (pos-lp (fx- pos 1))
                          (let* ((take (if (fx< avail max-w) avail max-w))
                                 (out (make-vector take 0)))
                            (let cp ((k 0))
                              (when (fx< k take)
                                (vector-set! out k (vector-ref history (fx+ start k)))
                                (cp (fx+ k 1))))
                            out)))
                      (pos-lp (fx- pos 1)))))))))))))

;; Exact reference specification of `kont_spec_propose_tree_branches`:
;; returns a list of candidate branch vectors (at most `min(max-branches, 4)`)
;; whose leading tokens are pairwise distinct (Quint Spec #8 `invUniqueOracleWinner`).
(def (oracle-spec-propose-tree-branches (history : :vector)
                                        (max-w : :fixnum)
                                        (min-ngram : :fixnum)
                                        (max-branches : :fixnum))
  => :list
  (let ((hist-len (vector-length history)))
    (if (or (fx<= max-w 0) (fx<= max-branches 0) (fx< hist-len 4))
      '()
      (let* ((cap (if (fx> max-branches 4) 4 max-branches))
             (min-n (if (fx< min-ngram 2) 2 min-ngram))
             (max-n (if (fx> hist-len 7) 6 (fx- hist-len 2))))
        (if (fx< max-n min-n)
          '()
          (let ((seen '())
                (branches '())
                (found 0))
            (let n-lp ((n max-n))
              (when (and (fx>= n min-n) (fx< found cap))
                (let ((pat-start (fx- hist-len n))
                      (limit (fx- hist-len n)))
                  (let pos-lp ((pos (fx- limit 1)))
                    (when (and (fx>= pos 0) (fx< found cap))
                      (when (and (fx= (vector-ref history pos)
                                      (vector-ref history pat-start))
                                 (fx= (vector-ref history (fx+ pos (fx- n 1)))
                                      (vector-ref history (fx+ pat-start (fx- n 1))))
                                 (%slice-equal? history pos pat-start n))
                        (let* ((start (fx+ pos n))
                               (avail (fx- hist-len start)))
                          (when (fx> avail 0)
                            (let ((lead (vector-ref history start)))
                              (unless (memv lead seen)
                                (let* ((take (if (fx< avail max-w) avail max-w))
                                       (br (make-vector take 0)))
                                  (let cp ((k 0))
                                    (when (fx< k take)
                                      (vector-set! br k (vector-ref history (fx+ start k)))
                                      (cp (fx+ k 1))))
                                  (set! seen (cons lead seen))
                                  (set! branches (cons br branches))
                                  (set! found (fx+ found 1))))))))
                      (pos-lp (fx- pos 1)))))
                (n-lp (fx- n 1))))
            (reverse branches)))))))

;; Exact greedy 0-ULP speculative verification loop (Lean Theorem 18):
;; `oracle-tokens` has length `draft-len + 1`. Always accepts `1 .. draft-len + 1`.
(def (oracle-spec-verify-greedy (drafts : :vector) (oracle-tokens : :vector)) => :vector
  (let ((dlen (vector-length drafts)))
    (when (not (fx= (vector-length oracle-tokens) (fx+ dlen 1)))
      (error "oracle-spec-verify-greedy length mismatch" dlen (vector-length oracle-tokens)))
    (let ((acc '()))
      (let lp ((i 0))
        (let ((yi (vector-ref oracle-tokens i)))
          (set! acc (cons yi acc))
          (if (or (fx= i dlen) (not (fx= yi (vector-ref drafts i))))
            (list->vector (reverse acc))
            (lp (fx+ i 1))))))))

;; Exact COW prefix block retention formula (`csrc/core/speculative.c:192-193`):
;; `keep_blks = ceil((cur_pos + accepted) / tpb)`.
(def (oracle-spec-keep-blocks (cur-pos : :fixnum) (accepted : :fixnum) (tpb : :fixnum))
  => :fixnum
  (when (or (fx< cur-pos 0) (fx< accepted 1) (fx<= tpb 0))
    (error "oracle-spec-keep-blocks invalid args" cur-pos accepted tpb))
  (fxquotient (fx+ (fx+ cur-pos accepted) (fx- tpb 1)) tpb))

;;; =========================================================================
;;; 4. Split-K Flash-Decoding Online-Softmax & Byte-DFA Bitset Oracles
;;; =========================================================================

;; Pure-Scheme reference oracle for 2-pass Split-K Flash-Decoding GQA:
;; partitions `scores` (length T) and `values` (vector of T vectors of dim D)
;; into `n-splits` disjoint contiguous chunks, runs exact online-softmax per
;; split, and combines in canonical index order `0 .. n-splits - 1`.
;; Mathematically identical to single-pass softmax-weighted average.
(def (oracle-splitk-gqa-combine (scores : :vector)
                                (values-mat : :vector)
                                (n-splits : :fixnum))
  => :vector
  (let ((T (vector-length scores)))
    (when (or (fx<= T 0) (fx<= n-splits 0) (not (fx= (vector-length values-mat) T)))
      (error "oracle-splitk-gqa-combine invalid geometry" T (vector-length values-mat) n-splits))
    (let ((row0 (vector-ref values-mat 0)))
      (unless (and (vector? row0) (fx> (vector-length row0) 0))
        (error "oracle-splitk-gqa-combine requires non-empty value rows" row0))
      (let* ((S n-splits)
             (D (vector-length row0)))
        (let vlp ((t 0))
          (when (fx< t T)
            (let ((sc-raw (vector-ref scores t))
                  (row-t (vector-ref values-mat t)))
              (unless (and (real? sc-raw) (finite? (exact->inexact sc-raw)))
                (error "oracle-splitk-gqa-combine non-finite score" t sc-raw))
              (unless (and (vector? row-t) (fx= (vector-length row-t) D))
                (error "oracle-splitk-gqa-combine jagged value row" t D))
              (let dlp ((d 0))
                (when (fx< d D)
                  (let ((vd (vector-ref row-t d)))
                    (unless (and (real? vd) (finite? (exact->inexact vd)))
                      (error "oracle-splitk-gqa-combine non-finite value" t d vd)))
                  (dlp (fx+ d 1)))))
            (vlp (fx+ t 1))))
        (let* ((chunk (fxquotient (fx+ T (fx- S 1)) S))
               (ms (make-vector S -1.0e38))
               (ls (make-vector S 0.0))
               (os (make-vector S #f)))
      ;; Pass 1: independent online-softmax per disjoint split `[t0, t1)`.
      (let slp ((s 0))
        (when (fx< s S)
          (let* ((t0 (fx* s chunk))
                 (t1 (fxmin T (fx+ t0 chunk)))
                 (acc (make-vector D 0.0)))
            (vector-set! os s acc)
            (when (fx< t0 t1)
              (let tlp ((t t0) (m-cur -1.0e38) (l-cur 0.0))
                (if (fx= t t1)
                  (begin
                    (vector-set! ms s m-cur)
                    (vector-set! ls s l-cur))
                  (let* ((sc (exact->inexact (vector-ref scores t)))
                         (m-new (if (fx= t t0) sc (if (> sc m-cur) sc m-cur)))
                         (alpha (if (fx= t t0) 0.0 (exp (- m-cur m-new))))
                         (pv (exp (- sc m-new)))
                         (vt (vector-ref values-mat t)))
                    (let dlp ((d 0))
                      (when (fx< d D)
                        (vector-set! acc d (+ (* (vector-ref acc d) alpha)
                                              (* pv (exact->inexact (vector-ref vt d)))))
                        (dlp (fx+ d 1))))
                    (tlp (fx+ t 1) m-new (+ (* l-cur alpha) pv)))))))
          (slp (fx+ s 1))))
      ;; Pass 2: canonical order `s = 0 .. S-1` log-sum-exp combine.
      (let* ((g-max (let mlp ((s 0) (gm -1.0e38))
                      (if (fx= s S)
                        gm
                        (let ((ls-s (vector-ref ls s))
                              (ms-s (vector-ref ms s)))
                          (mlp (fx+ s 1) (if (and (> ls-s 0.0) (> ms-s gm)) ms-s gm))))))
             (g-sum (let llp ((s 0) (gs 0.0))
                      (if (fx= s S)
                        gs
                        (let ((ls-s (vector-ref ls s)))
                          (llp (fx+ s 1)
                               (if (> ls-s 0.0)
                                 (+ gs (* ls-s (exp (- (vector-ref ms s) g-max))))
                                 gs))))))
             (inv-l (if (> g-sum 0.0) (/ 1.0 g-sum) 0.0))
             (out (make-vector D 0.0)))
        (let dlp ((d 0))
          (when (fx< d D)
            (let ((sum-d
                   (let clp ((s 0) (acc 0.0))
                     (if (fx= s S)
                       acc
                       (let ((ls-s (vector-ref ls s)))
                         (clp (fx+ s 1)
                              (if (> ls-s 0.0)
                                (+ acc (* (vector-ref (vector-ref os s) d)
                                          (exp (- (vector-ref ms s) g-max))))
                                acc)))))))
              (vector-set! out d (* sum-d inv-l)))
            (dlp (fx+ d 1))))
        out))))))

;; Pure-Scheme reference oracle for fail-closed vocab bitset intersection
;; `(allow ∩ ~ban)` over `[0, vocab-size)`. Out-of-bounds indices are ignored
;; fail-closed (never wrap or corrupt adjacent words); returns exact popcount.
(def (oracle-dfa-bitset-intersect-popcount (vocab-size : :fixnum)
                                           (allow-list : :list)
                                           (ban-list : :list))
  => :fixnum
  (if (fx<= vocab-size 0)
    0
    (let ((bits (make-u8vector vocab-size 0)))
      (for-each (lambda (tok)
                  (when (and (fixnum? tok) (fx>= tok 0) (fx< tok vocab-size))
                    (u8vector-set! bits tok 1)))
                allow-list)
      (for-each (lambda (tok)
                  (when (and (fixnum? tok) (fx>= tok 0) (fx< tok vocab-size))
                    (u8vector-set! bits tok 0)))
                ban-list)
      (let lp ((i 0) (cnt 0))
        (if (fx= i vocab-size)
          cnt
          (lp (fx+ i 1) (fx+ cnt (u8vector-ref bits i))))))))

;;; =========================================================================
;;; 6. Deterministic Multi-Mode Sampler Reference Oracles (Matches `sampler.c`)
;;; =========================================================================

(def +oracle-u64-mask+ +u64-mask+)

;; Exact 64-bit unsigned SplitMix64 mixer matching `csrc/core/sampler.c`.
(def (oracle-splitmix64-mix (z-in : :integer)) => :integer
  (:- (splitmix64-mix (bitwise-and (+ z-in +sm64-gamma+) +oracle-u64-mask+)) :integer))

;; Exact 53-bit IEEE-754 uniform double in `[0, 1)` keyed solely by `(seed, step)`.
(def (oracle-sampler-uniform (seed : :integer) (step : :integer)) => :flonum
  (let* ((s64 (bitwise-and seed +oracle-u64-mask+))
         (st64 (bitwise-and (* (bitwise-and step #xffffffff) +sm64-gamma+)
                            +oracle-u64-mask+))
         (z (oracle-splitmix64-mix
              (bitwise-xor (bitwise-xor s64 st64) #x517cc1b727220a95))))
    (* (exact->inexact (arithmetic-shift z -11))
       (/ 1.0 9007199254740992.0))))

;; Exact bijective multi-choice sub-seed matching `kont_sampler_choice_seed`.
(def (oracle-sampler-choice-seed (base-seed : :integer) (choice-idx : :integer)) => :integer
  (let ((b64 (bitwise-and base-seed +oracle-u64-mask+))
        (c32 (bitwise-and choice-idx #xffffffff)))
    (if (= c32 0)
      b64
      (let* ((raw (oracle-splitmix64-mix
                    (bitwise-and (* c32 +sm64-gamma+) +oracle-u64-mask+)))
             (salt (if (= raw 0) 1 raw)))
        (bitwise-xor b64 salt)))))

;; Simple deterministic merge-sort for `(cons score tok-id)` descending by score,
;; ascending by `tok-id` (exact match to `cmp_cand_desc` in `csrc/core/sampler.c`).
(def (%oracle-cand-better? a b) => :boolean
  (let ((va (car a)) (vb (car b)))
    (cond ((> va vb) #t)
          ((< va vb) #f)
          (else (fx< (cdr a) (cdr b))))))

(def (%oracle-sort-cands (xs : :list)) => :list
  (letrec ((merge (lambda (a b)
                    (cond ((null? a) b)
                          ((null? b) a)
                          ((%oracle-cand-better? (car a) (car b))
                           (cons (car a) (merge (cdr a) b)))
                          (else
                           (cons (car b) (merge a (cdr b)))))))
           (msort (lambda (lst n)
                    (cond ((fx<= n 1) lst)
                          (else
                           (let* ((h (fxquotient n 2))
                                  (left (let lp ((k h) (p lst) (acc '()))
                                          (if (fx= k 0) (reverse acc)
                                            (lp (fx- k 1) (cdr p) (cons (car p) acc)))))
                                  (right (let lp ((k h) (p lst))
                                           (if (fx= k 0) p (lp (fx- k 1) (cdr p))))))
                             (merge (msort left h) (msort right (fx- n h)))))))))
    (msort xs (length xs))))

;; Pure-Scheme reference oracle matching `kont_sample_logits_ex` in `csrc/core/sampler.c`:
;;   - `logits`: vector or f32vector of raw logits (`length = V`)
;;   - `allowed-mask`: `#f` (all allowed) or `u8vector` of length `V` (`1` = allowed)
;;   - `hist-list`: list of previously generated token IDs (multiplicity preserved)
;;   - `bias-alist`: list of `(cons tok-id bias)` (clamped `[-100, 100]`, last-write-wins)
;;   - returns `(vector chosen-tok chosen-logprob top-ids-vec top-lps-vec)`.
(def (oracle-sample-logits-ex logits
                              allowed-mask
                              (hist-list : :list)
                              (bias-alist : :list)
                              (temperature : :real)
                              (top-p : :real)
                              (min-p : :real)
                              (top-k : :fixnum)
                              (rep-pen : :real)
                              (pres-pen : :real)
                              (freq-pen : :real)
                              (seed : :integer)
                              (step : :fixnum)
                              (top-n : :fixnum)
                              (need-logprobs? : :boolean))
  => :vector
  (unless (or (f32vector? logits) (vector? logits))
    (error "oracle-sample-logits-ex requires vector or f32vector logits" logits))
  (let* ((V (if (f32vector? logits) (f32vector-length logits) (vector-length logits)))
         (get-logit (if (f32vector? logits)
                      (lambda (i) (exact->inexact (f32vector-ref logits i)))
                      (lambda (i) (exact->inexact (vector-ref logits i)))))
         (temp (exact->inexact temperature))
         (tp-raw (exact->inexact top-p))
         (mp-raw (exact->inexact min-p))
         (rp (exact->inexact rep-pen))
         (pp (exact->inexact pres-pen))
         (fp (exact->inexact freq-pen)))
    (when (and allowed-mask
               (not (and (u8vector? allowed-mask) (fx>= (u8vector-length allowed-mask) V))))
      (error "oracle-sample-logits-ex invalid allowed-mask" V))
    (unless (and (finite? temp) (>= temp 0.0)
                 (finite? tp-raw) (finite? mp-raw)
                 (finite? rp) (> rp 0.0)
                 (finite? pp) (finite? fp))
      (error "oracle-sample-logits-ex invalid sampling hyperparameters" temp tp-raw mp-raw rp pp fp))
    (let* ((do-stoch? (> temp 0.0))
           (inv-temp (if do-stoch? (/ 1.0 temp) 1.0))
           (eff-top-p (if (or (<= tp-raw 0.0) (> tp-raw 1.0)) 1.0 tp-raw))
           (eff-min-p (cond ((< mp-raw 0.0) 0.0) ((> mp-raw 1.0) 1.0) (else mp-raw)))
           (eff-top-n (cond ((fx< top-n 0) 0) ((fx> top-n 20) 20) (else top-n)))
           (want-lp? (or need-logprobs? (fx> eff-top-n 0)))
           (bias-ht (make-hash-table))
           (hist-ht (make-hash-table)))
    (for-each
      (lambda (e)
        (when (and (pair? e) (fixnum? (car e)) (real? (cdr e)))
          (let ((tid (car e)) (bv (exact->inexact (cdr e))))
            (when (and (fx>= tid 0) (fx< tid V) (finite? bv))
              (let ((cb (cond ((< bv -100.0) -100.0) ((> bv 100.0) 100.0) (else bv))))
                (hash-put! bias-ht tid cb))))))
      bias-alist)
    (when (or (> rp 1.0) (not (= pp 0.0)) (not (= fp 0.0)))
      (for-each
        (lambda (tid)
          (when (fixnum? tid)
            (hash-put! hist-ht tid (fx+ (or (hash-get hist-ht tid) 0) 1))))
        hist-list))
    (let* ((adjust
            (lambda (v)
              (let* ((lv0 (get-logit v))
                     (bv (hash-get bias-ht v))
                     (lv1 (if bv (+ lv0 bv) lv0))
                     (cnt (hash-get hist-ht v)))
                (if (and cnt (fx> cnt 0))
                  (let* ((lv2 (if (> rp 1.0)
                                (if (> lv1 0.0) (/ lv1 rp) (* lv1 rp))
                                lv1))
                         (lv3 (if (not (= fp 0.0)) (- lv2 (* fp (exact->inexact cnt))) lv2)))
                    (if (not (= pp 0.0)) (- lv3 pp) lv3))
                  lv1))))
           (allowed?
            (lambda (v)
              (or (not allowed-mask) (not (fx= (u8vector-ref allowed-mask v) 0)))))
           ;; Pass 1: max adjusted logit, greedy winner, and top-N candidates.
           (max-adj 0.0)
           (best-tok -1)
           (allowed-cnt 0)
           (all-cands '()))
      (let lp ((v 0))
        (when (fx< v V)
          (when (allowed? v)
            (let ((lv (adjust v)))
              (when (finite? lv)
                (set! allowed-cnt (fx+ allowed-cnt 1))
                (when (or (fx< best-tok 0) (> lv max-adj))
                  (set! max-adj lv)
                  (set! best-tok v))
                (when (fx> eff-top-n 0)
                  (set! all-cands (cons (cons lv v) all-cands))))))
          (lp (fx+ v 1))))
      (if (or (fx= allowed-cnt 0) (fx< best-tok 0))
        (vector -1 0.0 '#() '#())
        (let* ((lse-raw
                (if (not want-lp?)
                  0.0
                  (let lp ((v 0) (se 0.0))
                    (if (fx= v V)
                      (+ max-adj (log (if (> se 0.0) se 1.0)))
                      (if (allowed? v)
                        (let ((lv (adjust v)))
                          (lp (fx+ v 1) (if (finite? lv) (+ se (exp (- lv max-adj))) se)))
                        (lp (fx+ v 1) se))))))
               (chosen-tok best-tok)
               (chosen-adj max-adj))
          ;; Pass 3: stochastic min_p + top_k + top_p + SplitMix64 sampling.
          (when (and do-stoch? (fx> allowed-cnt 1))
            (let* ((max-scaled (* max-adj inv-temp))
                   (thresh0 (- max-scaled 24.0))
                   (thresh (if (> eff-min-p 0.0)
                             (let ((mp-t (if (>= eff-min-p 1.0)
                                           max-scaled
                                           (+ max-scaled (log eff-min-p)))))
                               (if (> mp-t thresh0) mp-t thresh0))
                             thresh0))
                   (raw-sc
                    (let lp ((v 0) (acc '()))
                      (if (fx= v V)
                        acc
                        (if (allowed? v)
                          (let ((lv (adjust v)))
                            (if (finite? lv)
                              (let ((sv (* lv inv-temp)))
                                (lp (fx+ v 1) (if (>= sv thresh) (cons (cons sv v) acc) acc)))
                              (lp (fx+ v 1) acc)))
                          (lp (fx+ v 1) acc))))))
              (when (pair? raw-sc)
                (let* ((sorted (%oracle-sort-cands raw-sc))
                       (n-all (length sorted))
                       (keep0 (if (and (fx> top-k 0) (fx< top-k n-all)) top-k n-all))
                       (cvec (make-vector keep0 #f))
                       (pvec (make-f64vector keep0 0.0))
                       (sum-p 0.0))
                  (let lp ((i 0) (xs sorted))
                    (when (fx< i keep0)
                      (let* ((c (car xs))
                             (pv (exp (- (car c) max-scaled))))
                        (vector-set! cvec i (cdr c))
                        (f64vector-set! pvec i pv)
                        (set! sum-p (+ sum-p pv))
                        (lp (fx+ i 1) (cdr xs)))))
                  (when (> sum-p 0.0)
                    (let ((keep keep0))
                      (when (< eff-top-p 1.0)
                        (let lp ((i 0) (cum 0.0))
                          (when (fx< i keep)
                            (let ((ncum (+ cum (/ (f64vector-ref pvec i) sum-p))))
                              (if (>= ncum eff-top-p)
                                (set! keep (fx+ i 1))
                                (lp (fx+ i 1) ncum)))))
                        (set! sum-p 0.0)
                        (let lp ((i 0))
                          (when (fx< i keep)
                            (set! sum-p (+ sum-p (f64vector-ref pvec i)))
                            (lp (fx+ i 1)))))
                      (let* ((u (* (oracle-sampler-uniform seed step) sum-p))
                             (pick (let lp ((i 0) (acc 0.0))
                                     (if (fx>= i (fx- keep 1))
                                       (fx- keep 1)
                                       (let ((nacc (+ acc (f64vector-ref pvec i))))
                                         (if (< u nacc) i (lp (fx+ i 1) nacc)))))))
                        (set! chosen-tok (vector-ref cvec pick))
                        (set! chosen-adj (adjust chosen-tok)))))))))
          (let* ((clp (if want-lp?
                        (let ((d (- chosen-adj lse-raw))) (if (> d 0.0) 0.0 d))
                        0.0))
                 (top-sorted (if (fx> eff-top-n 0) (%oracle-sort-cands all-cands) '()))
                 (tcnt (fxmin eff-top-n (length top-sorted)))
                 (tids (make-vector tcnt 0))
                 (tlps (make-vector tcnt 0.0)))
            (let lp ((i 0) (xs top-sorted))
              (when (fx< i tcnt)
                (let* ((c (car xs))
                       (d (- (car c) lse-raw)))
                  (vector-set! tids i (cdr c))
                  (vector-set! tlps i (if (> d 0.0) 0.0 d))
                  (lp (fx+ i 1) (cdr xs)))))
            (vector chosen-tok clp tids tlps))))))))
