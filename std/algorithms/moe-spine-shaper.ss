;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Spine-First Narrow-Fork MoE Speculative Tree Shaper (`U <= 8` Distinct
;;; Expert Union Cap) and Online ROI Depth Controller
;;; (`std/algorithms/moe-spine-shaper.ss`).
;;;
;;; Formal Feature Name:        `moe-spine-shaper`
;;; Formal Implementation Name: `spine-first-narrow-fork-moe-union-shaper`

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +moe-spine-default-union-budget+
  +moe-spine-default-max-fork+
  +moe-spine-max-nodes+
  (struct-out moe-spine-shaper)
  create-moe-spine-shaper
  moe-spine-clamp-union-budget
  moe-spine-count-distinct-experts
  moe-spine-shape-tree!
  moe-spine-record-wave-roi!
  moe-spine-beats-b1?
  moe-spine-telemetry
  MoeSpineShaperBase.)

(def +moe-spine-default-union-budget+ 8)
(def +moe-spine-default-max-fork+     2)
(def +moe-spine-max-nodes+            32)

(defstruct moe-spine-shaper
  ((is-moe?             : :boolean)
   (top-k               : :fixnum)
   (n-experts           : :fixnum)
   (union-budget        : :fixnum)
   (max-spine-depth     : :fixnum)
   (max-fork-width      : :fixnum)
   (effective-depth     : :fixnum)
   (baseline-b1-ms      : :flonum)
   (ewma-wave-ms        : :flonum)
   (ewma-k-acc          : :flonum)
   (miss-streak         : :fixnum)
   (last-union-count    : :fixnum)
   (union-caps-enforced : :fixnum)
   (roi-shrinks         : :fixnum))
  transparent: #t
  final: #t)

(def (moe-spine-clamp-union-budget (req-union : :fixnum)
                                   (budget : :fixnum := +moe-spine-default-union-budget+))
  => :fixnum
  (let ((b (fxmax 1 (fxmin +moe-spine-default-union-budget+ budget))))
    (cond
      ((fx< req-union 1) 1)
      ((fx> req-union b) b)
      (else req-union))))

(def (create-moe-spine-shaper (is-moe? : :boolean := #t)
                              (top-k : :fixnum := 4)
                              (n-experts : :fixnum := 64)
                              (union-budget : :fixnum := +moe-spine-default-union-budget+)
                              (max-spine-depth : :fixnum := 4)
                              (max-fork-width : :fixnum := +moe-spine-default-max-fork+)
                              (baseline-b1-ms : :flonum := 16.0))
  (let* ((ub   (if is-moe?
                 (moe-spine-clamp-union-budget union-budget +moe-spine-default-union-budget+)
                 (fxmax 1 (fxmin +moe-spine-max-nodes+ union-budget))))
         (sdep (fxmax 1 (fxmin 16 max-spine-depth)))
         (fw   (fxmax 1 (fxmin +moe-spine-default-max-fork+ max-fork-width))))
    (make-moe-spine-shaper
      is-moe?
      (fxmax 1 top-k)
      (fxmax 1 n-experts)
      ub sdep fw sdep
      (if (and (flonum? baseline-b1-ms) (finite? baseline-b1-ms) (fl> baseline-b1-ms 0.0))
        baseline-b1-ms 16.0)
      0.0 1.0 0 0 0 0)))

;; Count distinct expert IDs across a list of expert-id lists.
(def (moe-spine-count-distinct-experts expert-lists) => :fixnum
  (let ((seen (make-hash-table-eqv)))
    (for-each
      (lambda (es)
        (when (list? es)
          (for-each (lambda (e) (when (fixnum? e) (hash-put! seen e #t))) es)))
      expert-lists)
    (hash-length seen)))

(def (%union-size-with-experts seen-ht exps) => :fixnum
  (let ((extra (let lp ((xs exps) (acc 0))
                 (if (null? xs)
                   acc
                   (let ((e (car xs)))
                     (lp (cdr xs)
                         (if (and (fixnum? e) (not (hash-get seen-ht e)))
                           (fx+ acc 1)
                           acc)))))))
    (fx+ (hash-length seen-ht) extra)))

(def (%add-experts! seen-ht exps)
  (for-each (lambda (e) (when (fixnum? e) (hash-put! seen-ht e #t))) exps))

;; Conservative per-node distinct expert estimate when exact router masks are unavailable.
(def (%synthetic-node-experts (idx : :fixnum) (is-fork? : :boolean) (top-k : :fixnum) (ub : :fixnum))
  (cond
    ((fx= idx 0)
     (let ((k0 (fxmin top-k ub)))
       (let lp ((i 0) (acc '()))
         (if (fx>= i k0) acc (lp (fx+ i 1) (cons i acc))))))
    (is-fork?
     (list (fx+ top-k (fx* idx 2)) (fx+ top-k (fx* idx 2) 1)))
    (else
     (list (fx+ top-k idx)))))

;; Shape a Spine-First narrow-fork speculative tree into `(toks-out, pars-out)`.
;; Returns `(values total-nodes distinct-expert-union)` strictly satisfying
;; `distinct-expert-union <= union-budget <= 8` on sparse MoE models.
(def (moe-spine-shape-tree! (sh : moe-spine-shaper)
                            (root-tok : :fixnum)
                            primary-spine
                            fork-pairs
                            (max-nodes : :fixnum)
                            (toks-out : :s32vector)
                            (pars-out : :s32vector)
                            (expert-fn #f))
  (let* ((cap       (fxmax 1 (fxmin max-nodes (fxmin +moe-spine-max-nodes+ (s32vector-length toks-out)))))
         (is-moe?   (moe-spine-shaper-is-moe? sh))
         (ub        (moe-spine-shaper-union-budget sh))
         (top-k     (moe-spine-shaper-top-k sh))
         (eff-depth (fxmin (moe-spine-shaper-max-spine-depth sh)
                           (moe-spine-shaper-effective-depth sh)))
         (max-fw    (moe-spine-shaper-max-fork-width sh))
         (seen      (make-hash-table-eqv))
         (child-cnt (make-s32vector cap 0))
         (spine-idx (make-s32vector (fx+ eff-depth 2) -1)))
    (s32vector-set! toks-out 0 root-tok)
    (s32vector-set! pars-out 0 -1)
    (s32vector-set! spine-idx 0 0)
    (when is-moe?
      (let* ((raw-e (if (procedure? expert-fn)
                      (expert-fn 0 root-tok #f)
                      (%synthetic-node-experts 0 #f top-k ub)))
             (lim-e (let take ((xs raw-e) (k ub) (acc '()))
                      (if (or (null? xs) (fx<= k 0))
                        (reverse acc)
                        (take (cdr xs) (fx- k 1) (cons (car xs) acc))))))
        (%add-experts! seen lim-e)))
    ;; Priority 1: Admit deep primary spine first while `U <= ub`.
    (let ((n-after-spine
           (let lp ((xs primary-spine) (depth 1) (cur-n 1) (par 0))
             (if (or (null? xs) (fx> depth eff-depth) (fx>= cur-n cap))
               cur-n
               (let* ((tk (car xs))
                      (ex (if is-moe?
                            (if (procedure? expert-fn)
                              (expert-fn depth tk #f)
                              (%synthetic-node-experts depth #f top-k ub))
                            '()))
                      (next-u (if is-moe? (%union-size-with-experts seen ex) 1)))
                 (if (and is-moe? (fx> next-u ub))
                   (begin
                     (set! (moe-spine-shaper-union-caps-enforced sh)
                           (fx+ (moe-spine-shaper-union-caps-enforced sh) 1))
                     cur-n)
                   (begin
                     (when is-moe? (%add-experts! seen ex))
                     (s32vector-set! toks-out cur-n tk)
                     (s32vector-set! pars-out cur-n par)
                     (s32vector-set! child-cnt par (fx+ (s32vector-ref child-cnt par) 1))
                     (s32vector-set! spine-idx depth cur-n)
                     (lp (cdr xs) (fx+ depth 1) (fx+ cur-n 1) cur-n))))))))
      ;; Priority 2: Attach narrow top-2 forks ONLY where `children < max-fw` and `U <= ub`.
      (let ((final-n
             (let lp ((fs fork-pairs) (cur-n n-after-spine))
               (if (or (null? fs) (fx>= cur-n cap))
                 cur-n
                 (let* ((fp    (car fs))
                        (att-d (if (pair? fp) (car fp) -1))
                        (ftok  (if (pair? fp) (cdr fp) -1))
                        (pidx  (if (and (fixnum? att-d) (fx>= att-d 0) (fx<= att-d eff-depth))
                                 (s32vector-ref spine-idx att-d)
                                 -1)))
                   (cond
                     ((or (fx< pidx 0) (fx< ftok 0)
                          (fx>= (s32vector-ref child-cnt pidx) max-fw))
                      (lp (cdr fs) cur-n))
                     ((let dup ((j (fx+ pidx 1)))
                        (cond ((fx>= j cur-n) #f)
                              ((and (fx= (s32vector-ref pars-out j) pidx)
                                    (fx= (s32vector-ref toks-out j) ftok)) #t)
                              (else (dup (fx+ j 1)))))
                      (lp (cdr fs) cur-n))
                     (else
                      (let* ((ex (if is-moe?
                                   (if (procedure? expert-fn)
                                     (expert-fn (fx+ att-d 1) ftok #t)
                                     (%synthetic-node-experts cur-n #t top-k ub))
                                   '()))
                             (next-u (if is-moe? (%union-size-with-experts seen ex) 1)))
                        (if (and is-moe? (fx> next-u ub))
                          (begin
                            (set! (moe-spine-shaper-union-caps-enforced sh)
                                  (fx+ (moe-spine-shaper-union-caps-enforced sh) 1))
                            (lp (cdr fs) cur-n))
                          (begin
                            (when is-moe? (%add-experts! seen ex))
                            (s32vector-set! toks-out cur-n ftok)
                            (s32vector-set! pars-out cur-n pidx)
                            (s32vector-set! child-cnt pidx (fx+ (s32vector-ref child-cnt pidx) 1))
                            (lp (cdr fs) (fx+ cur-n 1))))))))))))
        (let ((final-u (if is-moe? (fxmax 1 (hash-length seen)) 1)))
          (set! (moe-spine-shaper-last-union-count sh) final-u)
          (values final-n final-u))))))

;; Conservation inequality: `t_draft + t_dense + c_exp * U < k_acc * (t_dense + c_exp * K)`.
(def (moe-spine-beats-b1? (t-draft : :fixnum) (t-dense : :fixnum) (c-exp : :fixnum)
                          (top-k : :fixnum) (union-u : :fixnum) (k-acc : :fixnum))
  => :boolean
  (fx< (fx+ t-draft (fx+ t-dense (fx* c-exp union-u)))
       (fx* k-acc (fx+ t-dense (fx* c-exp top-k)))))

;; Online ROI depth controller: shrinks speculative spine depth when `wave-ms / k-acc >= b1-ms`.
(def (moe-spine-record-wave-roi! (sh : moe-spine-shaper)
                                 (wave-ms : :flonum)
                                 (k-acc : :fixnum))
  => :fixnum
  (when (and (finite? wave-ms) (fl> wave-ms 0.0) (fx>= k-acc 1))
    (let* ((alpha 0.25)
           (prev-w (moe-spine-shaper-ewma-wave-ms sh))
           (nw (if (fl<= prev-w 0.0) wave-ms (fl+ (fl* (fl- 1.0 alpha) prev-w) (fl* alpha wave-ms))))
           (nk (fl+ (fl* (fl- 1.0 alpha) (moe-spine-shaper-ewma-k-acc sh))
                    (fl* alpha (exact->inexact k-acc))))
           (ms-per-tok (fl/ wave-ms (exact->inexact k-acc)))
           (b1         (moe-spine-shaper-baseline-b1-ms sh)))
      (set! (moe-spine-shaper-ewma-wave-ms sh) nw)
      (set! (moe-spine-shaper-ewma-k-acc sh) nk)
      (cond
        ((fl>= ms-per-tok b1)
         (let ((ms (fx+ (moe-spine-shaper-miss-streak sh) 1)))
           (set! (moe-spine-shaper-miss-streak sh) ms)
           (when (and (fx>= ms 2) (fx> (moe-spine-shaper-effective-depth sh) 1))
             (set! (moe-spine-shaper-effective-depth sh)
                   (fx- (moe-spine-shaper-effective-depth sh) 1))
             (set! (moe-spine-shaper-roi-shrinks sh)
                   (fx+ (moe-spine-shaper-roi-shrinks sh) 1))
             (set! (moe-spine-shaper-miss-streak sh) 0))))
        ((and (fx>= k-acc 2) (fl< ms-per-tok (fl* 0.90 b1)))
         (set! (moe-spine-shaper-miss-streak sh) 0)
         (when (fx< (moe-spine-shaper-effective-depth sh) (moe-spine-shaper-max-spine-depth sh))
           (set! (moe-spine-shaper-effective-depth sh)
                 (fx+ (moe-spine-shaper-effective-depth sh) 1)))))))
  (moe-spine-shaper-effective-depth sh))

(def (moe-spine-telemetry (sh : moe-spine-shaper))
  (hash ("is_moe"              (moe-spine-shaper-is-moe? sh))
        ("union_budget"        (moe-spine-shaper-union-budget sh))
        ("last_union_count"    (moe-spine-shaper-last-union-count sh))
        ("effective_depth"     (moe-spine-shaper-effective-depth sh))
        ("max_spine_depth"     (moe-spine-shaper-max-spine-depth sh))
        ("max_fork_width"      (moe-spine-shaper-max-fork-width sh))
        ("union_caps_enforced" (moe-spine-shaper-union-caps-enforced sh))
        ("roi_shrinks"         (moe-spine-shaper-roi-shrinks sh))
        ("ewma_wave_ms"        (moe-spine-shaper-ewma-wave-ms sh))
        ("ewma_k_acc"          (moe-spine-shaper-ewma-k-acc sh))))

(.def (MoeSpineShaperBase. self [AlgorithmEngineBase.])
  feature-name:        'moe-spine-shaper
  implementation-name: 'spine-first-narrow-fork-moe-union-shaper
  zero-ulp-exact?:     #t
  union-budget:        +moe-spine-default-union-budget+
  create:              create-moe-spine-shaper
  shape-tree!:         moe-spine-shape-tree!
  record-wave-roi!:    moe-spine-record-wave-roi!
  beats-b1?:           moe-spine-beats-b1?
  telemetry:           moe-spine-telemetry)
