;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-5a..5e`) Serving Authoritative
;;; Scientific Laws (Causal Self-Attention Prefix Invariance, Hardware
;;; Memory-Bandwidth Physics, Shannon Predictive Entropy & Formal Soundness):
;;;   - `ND-5a`: Hot-Core-Invariant Causal Top-Mass Prefix Co-Routing
;;;   - `ND-5b`: Spine-Adjacent Suffix Exactness Shielding (`W_adj`)
;;;   - `ND-5c`: Causal Prefix-Only Deterministic Layer-Union Compaction
;;;   - `ND-5d`: Defeat-Fenced Grounded Candidate Cold-Tail Drafter Pre-Seeding
;;;   - `ND-5e`: Verify-Row Exact Parity for 100% Pass-1/Pass-2 Trace-JIT Closure
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def)
        "holographic-residency-corouting.ss"
        "full-line-nodecode-closure.ss"
        "tight-moe-shared-cut-nodecode.ss"
        "dependent-tier-fpv-and-zero-spill-moe.ss")

(export
  +nd5-spine-adj-window+
  +nd5-prefix-union-hard-floor-q16+
  +nd5-max-cold-seed-candidates+
  current-nd5-spine-adj-window
  current-nd5-verify-exact?
  current-nd5-init-prefix-floor-q16
  current-nd5-prefix-union-cap-override
  nd5-row-is-spine-shielded?
  nd5-causal-row-floor-q16
  nd5-causal-row-k-min
  nd5-prefix-union-cap
  nd5-prefix-union-fit-admissible?
  nd5-cold-drafter-seed-admissible?
  nd5-prune-causal-fused-envelope-batch!
  HotCoreInvariantPrefixPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd5-spine-adj-window+           4)     ;; Shield `<= 4` turn-header rows preceding any spine row
(def +nd5-prefix-union-hard-floor-q16+ 52431) ;; Exact `ArgmaxInvariantCert.` `80.0%` certified mass floor
(def +nd5-max-cold-seed-candidates+   4)     ;; Max defeat-fenced grounded candidate strings seeded per cold turn

;; Diagnostic/policy parameters (defaults = formally verified ND-5 constants).
(def current-nd5-spine-adj-window          (make-parameter +nd5-spine-adj-window+))
(def current-nd5-verify-exact?             (make-parameter #t))
(def current-nd5-init-prefix-floor-q16     (make-parameter 0))
(def current-nd5-prefix-union-cap-override (make-parameter 0))

;; ============================================================================
;; 1. `ND-5b`: Spine & Spine-Adjacent Suffix Exactness Shielding
;; ============================================================================

;; True iff `row-idx` is an active spine row OR lies within `[s - adj-window, s]`
;; for some active spine row `s` (`primary-spine` or any set bit in `spine-mask`).
;; Pure deterministic function of `(row-idx, primary-spine, spine-mask, batch, adj-window)`.
(def (nd5-row-is-spine-shielded?
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0)
       (batch : :fixnum := 64)
       (adj-window : :fixnum := +nd5-spine-adj-window+)) => :boolean
  (let ((w (fxmax 0 adj-window)))
    (and (fx>= row-idx 0)
         (fx< row-idx batch)
         (or (and (fx>= primary-spine 0)
                  (fx<= row-idx primary-spine)
                  (fx>= row-idx (fx- primary-spine w)))
             (and (> spine-mask 0)
                  (let ((lim (fxmin (fxmin batch +nd-max-fused-nodes+) (fx+ row-idx (fx+ w 1)))))
                    (let lp ((s row-idx))
                      (cond
                        ((fx>= s lim) #f)
                        ((not (= (bitwise-and spine-mask (arithmetic-shift 1 s)) 0)) #t)
                        (else (lp (fx+ s 1)))))))))))

;; ============================================================================
;; 2. `ND-5a` & `ND-5e`: Pool-Independent, Warmup-Independent Causal Row Floor
;; ============================================================================

;; Pure deterministic function of `(alpha-q16, batch, row-idx, primary-spine, env-cap, spine-mask, adj-window, verify-exact?)`.
;; STRUCTURALLY TAKES NO `pool` AND NO `live-hot-slots`!
(def (nd5-causal-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (env-cap : :fixnum)
       (spine-mask : :integer := 0)
       (adj-window : :fixnum := +nd5-spine-adj-window+)
       (verify-exact? : :boolean := #t)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +nd-q16-one+)
    ((or (fx< row-idx 0) (fx>= row-idx batch)) +nd-q16-one+)
    ((nd5-row-is-spine-shielded? row-idx primary-spine spine-mask batch adj-window) +nd-q16-one+)
    (else
     (let* ((max-sp    (nd3-max-spine-row primary-spine spine-mask batch))
            (res-floor (fxmax 0 (fx- +nd-q16-one+ (fxmin +nd-q16-one+ alpha-q16))))
            (hr-floor  (hr-res-mass-floor-q16 alpha-q16)))
       (if (fx<= row-idx max-sp)
         (if (and (fx> env-cap 0) (fx< env-cap +nd3-tight-env-cap-threshold+))
           (fxmax +nd5-prefix-union-hard-floor-q16+ hr-floor)
           (fxmax +nd-query-prefix-floor-q16+ res-floor))
         (if verify-exact?
           +nd-q16-one+
           (fxmax +nd-verify-fidelity-floor-q16+ res-floor)))))))

(def (nd5-causal-row-k-min
       (alpha-q16 : :fixnum)
       (top-k : :fixnum)
       (env-cap : :fixnum)
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0)
       (batch : :fixnum := 64)
       (adj-window : :fixnum := +nd5-spine-adj-window+)
       (verify-exact? : :boolean := #t)) => :fixnum
  (cond
    ((fx<= top-k 0) 0)
    ((fx<= alpha-q16 0) top-k)
    ((nd5-row-is-spine-shielded? row-idx primary-spine spine-mask batch adj-window) top-k)
    ((fx> row-idx (nd3-max-spine-row primary-spine spine-mask batch))
     (if verify-exact? top-k (hr-default-k-min top-k)))
    ((and (fx> env-cap 0) (fx< env-cap +nd3-tight-env-cap-threshold+))
     (fxmin top-k 2))
    (else (hr-default-k-min top-k))))

;; ============================================================================
;; 3. `ND-5c`: Causal Prefix-Only Deterministic Layer-Union Compaction Budget
;; ============================================================================

;; Deterministic prefix-only unique expert cap (`0` if disabled).
;; Depends ONLY on `(env-cap, stage-cap)` — NEVER on `pool`, `live-hot-slots`, or verify rows `b > max-sp`!
(def (nd5-prefix-union-cap (env-cap : :fixnum) (stage-cap : :fixnum)) => :fixnum
  (if (or (fx<= env-cap 0) (fx>= env-cap +nd3-tight-env-cap-threshold+) (fx<= stage-cap 0))
    0
    (fxmin stage-cap (fx+ env-cap (fxquotient stage-cap 4)))))

(def (nd5-prefix-union-fit-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (unique-prefix-experts : :fixnum)
       (protected-prefix-experts : :fixnum)) => :boolean
  (let ((pcap (nd5-prefix-union-cap env-cap stage-cap)))
    (and fused?
         (fx> alpha-q16 0)
         (fx> pcap 0)
         (fx> unique-prefix-experts pcap)
         (fx> unique-prefix-experts protected-prefix-experts))))

;; ============================================================================
;; 4. `ND-5d`: Defeat-Fenced Grounded Candidate Cold-Tail Drafter Pre-Seeding
;; ============================================================================

(def (nd5-cold-drafter-seed-admissible?
       (warm-hit? : :boolean)
       (stale-in-cut : :fixnum)
       (enable-thinking? : :boolean)
       (has-ple? : :boolean)
       (tenant-match? : :boolean)
       (all-clauses-admissible? : :boolean)
       (cand-count : :fixnum)
       (tail-restored? : :boolean)) => :boolean
  (and (not warm-hit?)
       (fx= stale-in-cut 0)
       (not enable-thinking?)
       (not has-ple?)
       tenant-match?
       all-clauses-admissible?
       (fx>= cand-count 1)
       (fx<= cand-count +nd5-max-cold-seed-candidates+)
       tail-restored?))

;; ============================================================================
;; 5. In-Place `ND-5a + ND-5b + ND-5c + ND-5e` Causal Fused Co-Router
;; ============================================================================

(def (%nd5-sort-desc (xs : :list)) => :list
  ;; Entries are `(cons k (cons eid w))` -> sort strictly by `(w desc, eid asc)`
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((p (car r)) (ys acc))
            (if (or (null? ys)
                    (fl> (cddr p) (cddr (car ys)))
                    (and (fl= (cddr p) (cddr (car ys)))
                         (fx<= (cadr p) (cadr (car ys)))))
              (cons p ys)
              (cons (car ys) (ins p (cdr ys)))))))))

(def (%nd5-sort-shed-asc (xs : :list)) => :list
  ;; Entries are `(cons eid mass)` -> sort strictly by `(mass asc, eid asc)`
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((p (car r)) (ys acc))
            (if (or (null? ys)
                    (fl< (cdr p) (cdr (car ys)))
                    (and (fl= (cdr p) (cdr (car ys)))
                         (fx<= (car p) (car (car ys)))))
              (cons p ys)
              (cons (car ys) (ins p (cdr ys)))))))))

;; In-place Hot-Core-Invariant Causal Fused Co-Router (`ND-5a/5b/5c/5e`).
;; STRUCTURALLY ACCEPTS NO `pool`, NO `li`, AND NO `live-hot-slots`!
;; Guarantees BIT-IDENTICAL post-pruning `(ids[0..max-sp], ws[0..max-sp])` across:
;;   - Arbitrary Hot-Core pool membership / evictions / promotions,
;;   - Cold-fill vs warm-pool phases (`live-hot-slots = 0` vs `env-cap`),
;;   - Arbitrary speculative verify-row suffix `b > max-sp` (`Cold-FPV` vs `Warm-FPV` vs `0`-draft)!
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (nd5-prune-causal-fused-envelope-batch!
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (k-min : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0))
  (let* ((adj-w   (current-nd5-spine-adj-window))
         (vex?    (current-nd5-verify-exact?))
         (init-ov (current-nd5-init-prefix-floor-q16))
         (pcap-ov (current-nd5-prefix-union-cap-override))
         (tot-zw  0)
         (tot-cd  0)
         (r-prun  0)
         (r-ex    0)
         (pf-prun 0)
         (any-ren? #f)
         (max-sp  (nd3-max-spine-row primary-spine spine-mask B))
         (scan-b  (fxmin B (fx+ max-sp 1)))
         (row-orig (make-f32vector scan-b 0.0))
         (row-cur  (make-f32vector scan-b 0.0))
         (row-top1 (make-s32vector scan-b -1))
         (row-prot (make-vector scan-b #f)))
    ;; Row-selection pass (`ND-5a + ND-5b + ND-5e`): Per-row pure deterministic Top-Mass selection!
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let* ((base   (fx* b K))
             (is-pf? (fx<= b max-sp))
             (sh?    (and is-pf? (nd5-row-is-spine-shielded? b primary-spine spine-mask B adj-w)))
             (base-fl (nd5-causal-row-floor-q16
                        alpha-q16 B b primary-spine env-cap spine-mask adj-w vex?))
             (eff-fl (if (and is-pf? (not sh?) (fx> alpha-q16 0) (fx> init-ov 0) (fx< base-fl +nd-q16-one+))
                       (fxmin +nd-q16-one+ (fxmax base-fl init-ov))
                       base-fl))
             (eff-km (fxmin k-min (nd5-causal-row-k-min
                                    alpha-q16 K env-cap b primary-spine spine-mask B adj-w vex?)))
             (orig-s 0.0)
             (row-zw 0)
             (top1-k -1)
             (top1-w -1.0)
             (valid  '()))
        (when is-pf? (vector-set! row-prot b sh?))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ base k))
                 (eid (u32vector-ref ids-u32 idx))
                 (w   (f32vector-ref ws-f32 idx)))
            (if (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
              (begin
                (set! orig-s (fl+ orig-s w))
                (set! valid (cons (cons k (cons eid w)) valid))
                (when (fl> w top1-w) (set! top1-w w) (set! top1-k k)))
              (begin
                (u32vector-set! ids-u32 idx n-experts)
                (set! row-zw (fx+ row-zw 1))))))
        (set! tot-zw (fx+ tot-zw row-zw))
        (when is-pf?
          (f32vector-set! row-orig b orig-s)
          (f32vector-set! row-cur b orig-s)
          (s32vector-set! row-top1 b top1-k))
        (if (or (fx>= eff-fl +nd-q16-one+) (fl<= orig-s 1e-12))
          (set! r-ex (fx+ r-ex 1))
          (let* ((floor-f (fl/ (exact->inexact eff-fl) 65536.0))
                 (target  (fl* floor-f orig-s))
                 (svalid  (%nd5-sort-desc valid)))
            (let admit ((r svalid) (acc '()) (drop '()) (cs 0.0) (cc 0))
              (cond
                ((null? r)
                 (let ((nd (length drop)))
                   (if (fx= nd 0)
                     (set! r-ex (fx+ r-ex 1))
                     (let ((scale (if (fl> cs 1e-12) (fl/ orig-s cs) 1.0)))
                       (set! tot-cd (fx+ tot-cd nd))
                       (set! r-prun (fx+ r-prun 1))
                       (when is-pf? (set! pf-prun (fx+ pf-prun nd)))
                       (set! any-ren? #t)
                       (for-each
                         (lambda (p)
                           (let ((idx (fx+ base (car p))))
                             (u32vector-set! ids-u32 idx n-experts)
                             (f32vector-set! ws-f32 idx 0.0)))
                         drop)
                       (for-each
                         (lambda (p)
                           (let ((idx (fx+ base (car p))))
                             (f32vector-set! ws-f32 idx (fl* (cddr p) scale))))
                         acc)
                       (when is-pf?
                         (f32vector-set! row-cur b cs))))))
                ((or (fx= cc 0) (fl< cs target) (fx< cc eff-km))
                 (let ((p (car r)))
                   (admit (cdr r) (cons p acc) drop (fl+ cs (cddr p)) (fx+ cc 1))))
                (else
                 (admit (cdr r) acc (cons (car r) drop) cs cc))))))))
    ;; Prefix-union pass (`ND-5c`): Causal Prefix-Only Deterministic Layer-Union Compaction!
    ;; STRICTLY scans ONLY `b in [0 .. scan-b - 1]` (NEVER `b > max-sp`, NEVER `pool`!).
    (let ((pcap (if (fx> pcap-ov 0) pcap-ov (nd5-prefix-union-cap env-cap stage-cap))))
      (when (and (fx> alpha-q16 0) (fx> env-cap 0) (fx< env-cap +nd3-tight-env-cap-threshold+)
                 (fx> pcap 0) (fx> scan-b 0))
        (let ((exp-st   (make-s32vector n-experts 0))   ;; `0=absent, 1=sheddable, 2=protected`
              (exp-mass (make-f32vector n-experts 0.0))
              (row-mod  (make-vector scan-b #f)))
          ;; Restore pre-renorm weights temporarily in mass check via `row-cur` scaling ratio:
          ;; Note: after row-selection, row `b`'s stored weights sum to `orig-s`, while true unrenormed
          ;; retained mass is `row-cur[b]`. So true weight of slot `idx` is `w_stored * (cur / orig)`!
          (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
            (let* ((base  (fx* b K))
                   (prot? (vector-ref row-prot b))
                   (t1k   (s32vector-ref row-top1 b))
                   (orig  (f32vector-ref row-orig b))
                   (cur   (f32vector-ref row-cur b))
                   (unsc  (if (fl> orig 1e-12) (fl/ cur orig) 1.0)))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let* ((idx (fx+ base k))
                       (eid (u32vector-ref ids-u32 idx))
                       (ws  (f32vector-ref ws-f32 idx)))
                  (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? ws) (fl> ws 0.0))
                    (if (or prot? (fx= k t1k))
                      (s32vector-set! exp-st eid 2)
                      (begin
                        (when (fx= (s32vector-ref exp-st eid) 0)
                          (s32vector-set! exp-st eid 1))
                        (f32vector-set! exp-mass eid
                          (fl+ (f32vector-ref exp-mass eid) (fl* ws unsc))))))))))
          (let ((u-pf 0) (p-pf 0) (scands '()))
            (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
              (let ((st (s32vector-ref exp-st e)))
                (when (fx> st 0)
                  (set! u-pf (fx+ u-pf 1))
                  (if (fx= st 2)
                    (set! p-pf (fx+ p-pf 1))
                    (set! scands (cons (cons e (f32vector-ref exp-mass e)) scands))))))
            (when (and (fx> u-pf pcap) (fx> u-pf p-pf))
              (let* ((need   (fx- u-pf pcap))
                     (sorted (%nd5-sort-shed-asc scands))
                     (hard-f (fl/ (exact->inexact +nd5-prefix-union-hard-floor-q16+) 65536.0))
                     (shed-e 0)
                     (row-ren-base (make-f32vector scan-b 0.0)))
                ;; Snapshot pre-compaction stored sum (`orig`) and true unrenormed mass (`cur`)
                (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
                  (f32vector-set! row-ren-base b (f32vector-ref row-cur b)))
                (let slp ((xs sorted))
                  (when (and (pair? xs) (fx< shed-e need))
                    (let* ((eid (:- (caar xs) :fixnum))
                           (safe?
                             (let rchk ((b 0))
                               (if (fx>= b scan-b)
                                 #t
                                 (if (vector-ref row-prot b)
                                   (rchk (fx+ b 1))
                                   (let* ((base  (fx* b K))
                                          (t1k   (s32vector-ref row-top1 b))
                                          (orig  (f32vector-ref row-orig b))
                                          (rbase (f32vector-ref row-ren-base b))
                                          (unsc  (if (fl> orig 1e-12) (fl/ rbase orig) 1.0))
                                          (dw    (let klp ((k 0) (acc 0.0))
                                                   (if (fx>= k K) acc
                                                     (let ((idx (fx+ base k)))
                                                       (if (and (not (fx= k t1k))
                                                                (fx= (u32vector-ref ids-u32 idx) eid))
                                                         (klp (fx+ k 1) (fl+ acc (fl* (f32vector-ref ws-f32 idx) unsc)))
                                                         (klp (fx+ k 1) acc)))))))
                                     (if (fl<= dw 0.0)
                                       (rchk (fx+ b 1))
                                       (let ((rem (fl- (f32vector-ref row-cur b) dw)))
                                         (if (and (fl> orig 1e-12) (fl>= rem (fl* hard-f orig)))
                                           (rchk (fx+ b 1))
                                           #f)))))))))
                      (when safe?
                        (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
                          (unless (vector-ref row-prot b)
                            (let* ((base  (fx* b K))
                                   (t1k   (s32vector-ref row-top1 b))
                                   (orig  (f32vector-ref row-orig b))
                                   (rbase (f32vector-ref row-ren-base b))
                                   (unsc  (if (fl> orig 1e-12) (fl/ rbase orig) 1.0)))
                              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                                (let ((idx (fx+ base k)))
                                  (when (and (not (fx= k t1k)) (fx= (u32vector-ref ids-u32 idx) eid))
                                    (let ((dw (fl* (f32vector-ref ws-f32 idx) unsc)))
                                      (u32vector-set! ids-u32 idx n-experts)
                                      (f32vector-set! ws-f32 idx 0.0)
                                      (f32vector-set! row-cur b (fl- (f32vector-ref row-cur b) dw))
                                      (vector-set! row-mod b #t)
                                      (set! tot-cd (fx+ tot-cd 1))
                                      (set! pf-prun (fx+ pf-prun 1)))))))))
                        (set! shed-e (fx+ shed-e 1)))
                      (slp (cdr xs)))))
                (when (fx> shed-e 0)
                  (set! any-ren? #t)
                  (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
                    (when (vector-ref row-mod b)
                      (let* ((base  (fx* b K))
                             (orig  (f32vector-ref row-orig b))
                             (rem-s (let sm ((k 0) (a 0.0))
                                      (if (fx>= k K) a
                                        (let ((idx (fx+ base k)))
                                          (if (fx< (u32vector-ref ids-u32 idx) n-experts)
                                            (sm (fx+ k 1) (fl+ a (f32vector-ref ws-f32 idx)))
                                            (sm (fx+ k 1) a))))))
                             (scale (if (fl> rem-s 1e-12) (fl/ orig rem-s) 1.0)))
                        (do ((k 0 (fx+ k 1))) ((fx>= k K))
                          (let ((idx (fx+ base k)))
                            (when (fx< (u32vector-ref ids-u32 idx) n-experts)
                              (f32vector-set! ws-f32 idx (fl* (f32vector-ref ws-f32 idx) scale)))))))))))))))
    (values tot-zw tot-cd r-prun r-ex any-ren? pf-prun)))

(.def HotCoreInvariantPrefixPolicy.
  policy-name:                  'nd-5-hotcore-invariant-prefix-and-cold-fpv-policy
  spine-adj-window:             +nd5-spine-adj-window+
  prefix-union-hard-floor-q16:  +nd5-prefix-union-hard-floor-q16+
  max-cold-seed-candidates:     +nd5-max-cold-seed-candidates+
  row-is-spine-shielded?:       nd5-row-is-spine-shielded?
  causal-row-floor-q16:         nd5-causal-row-floor-q16
  causal-row-k-min:             nd5-causal-row-k-min
  prefix-union-cap:             nd5-prefix-union-cap
  prefix-union-fit-admissible?: nd5-prefix-union-fit-admissible?
  cold-drafter-seed-admissible?: nd5-cold-drafter-seed-admissible?
  prune-causal-fused-batch!:    nd5-prune-causal-fused-envelope-batch!)
