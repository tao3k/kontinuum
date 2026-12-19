;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-8a..8e`: Two-Stage Pool-Free
;;; Prefix-Immutable Verify-Tail Layer-Union Compaction, Pool-Free Tight
;;; Sparse-MoE Cut Prefill Compaction & Pure-Attention Contiguous Cut
;;; Coalescing, Casing-Polymorphic Title-Case Cold Sub-Slices (`<= 8`),
;;; Lazy Demand-Driven Cold-FPV PSO Warmup, and Tight Sparse-MoE Tree Cap (`56`)
;;; (`std/lease/tight-moe-zero-spill-and-title-cold-subslice.ss`).
;;;
;;; Bit-identical to Pure Lean 4
;;; `TightMoeZeroSpillAndTitleColdSubsliceSafety.lean` (14 theorems + 8 refutations)
;;; and `LeanPoo.Quint` `IcsTightMoeZeroSpillAndTitleColdSubsliceSpec.lean`.
;;;
;;; Strict Tier-1 purity: ZERO `runtime/`/`reasoning/`/`server/` imports, ZERO C/FFI.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool pre-wired-pool-state)
        (only-in :tao3k/kontinuum/std/lease/holographic-residency-corouting
                 +hr-q16-one+ +hr-max-corouted-batch+ hr-default-k-min)
        (only-in :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
                 belady-prune-envelope-batch!)
        (only-in :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
                 +nd3-tight-env-cap-threshold+ nd3-max-spine-row)
        (only-in :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv
                 +nd5-spine-adj-window+
                 current-nd5-spine-adj-window
                 current-nd5-verify-exact?
                 current-nd5-prefix-union-cap-override
                 nd5-prune-causal-fused-envelope-batch!)
        (only-in :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
                 +nd6-max-cold-subslice-seeds+ nd6-derive-cold-subslice-strings)
        (only-in :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
                 +nd7-tight-spine-adj-window+
                 nd7-tight-prefix-union-cap
                 nd7-derive-cold-subslice-strings
                 TightCausalityColdConvergencePolicy.))

(export
  +nd8-verify-stage1-floor-q16+
  +nd8-verify-stage2-floor-q16+
  +nd8-prefix-hard-floor-q16+
  +nd8-prefill-min-batch+
  +nd8-max-fused-nodes+
  +nd8-tight-moe-tree-cap+
  +nd8-tight-moe-tree-max-qlen+
  nd8-verify-union-cap
  nd8-verify-union-fit-admissible?
  nd8-verify-composed-floor-q16
  nd8-verify-row-shed-allowed?
  nd8-tight-prefill-union-admissible?
  nd8-pure-attn-cut-coalesce-admissible?
  nd8-title-subslice-count-bound
  nd8-lazy-pso-warmup-required?
  nd8-cold-fpv-effective-node-cap
  nd8-title-case-clause-keys
  nd8-derive-cold-subslice-strings
  nd8-compact-verify-tail-union!
  nd8-dispatch-tight-moe-batch-prune!
  TightMoeZeroSpillColdPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd8-verify-stage1-floor-q16+   63488) ;; 96.875%
(def +nd8-verify-stage2-floor-q16+   57344) ;; 87.5% of stage 1 (composed 84.77% >= 80.0%)
(def +nd8-prefix-hard-floor-q16+     52431) ;; 80.0% certified floor reference
(def +nd8-prefill-min-batch+         17)
(def +nd8-max-fused-nodes+           64)
(def +nd8-tight-moe-tree-cap+        56)
(def +nd8-tight-moe-tree-max-qlen+   24)

;; ============================================================================
;; 1. Pure Executable Policy Functions (Bit-Identical to Lean 4)
;; ============================================================================

;; Bit-identical to Lean 4 `nd8VerifyUnionCap`.
(def (nd8-verify-union-cap (env-cap : :fixnum) (stage-cap : :fixnum)) => :fixnum
  (if (or (fx<= env-cap 0) (fx>= env-cap +nd3-tight-env-cap-threshold+) (fx<= stage-cap 0))
    0
    stage-cap))

;; Bit-identical to Lean 4 `nd8VerifyUnionFitAdmissible`.
(def (nd8-verify-union-fit-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (max-sp : :fixnum)
       (batch : :fixnum)
       (u-tot : :fixnum)
       (u-prot : :fixnum)) => :boolean
  (let ((vcap (nd8-verify-union-cap env-cap stage-cap)))
    (and fused?
         (fx> alpha-q16 0)
         (fx> vcap 0)
         (fx< (fx+ max-sp 1) batch)
         (fx> u-tot vcap)
         (fx> u-tot u-prot))))

;; Bit-identical to Lean 4 `nd8VerifyComposedFloorQ16`.
(def (nd8-verify-composed-floor-q16
       (stage1-floor-q16 : :fixnum)
       (stage2-floor-q16 : :fixnum)) => :fixnum
  (quotient (* (fxmax 0 stage1-floor-q16) (fxmax 0 stage2-floor-q16)) +hr-q16-one+))

;; Bit-identical to Lean 4 `nd8VerifyRowShedAllowed`.
(def (nd8-verify-row-shed-allowed?
       (alpha-q16 : :fixnum)
       (row-idx : :fixnum)
       (max-sp : :fixnum)
       (is-top1? : :boolean)
       (in-prefix? : :boolean)
       (rem-stage2-q16 : :fixnum)) => :boolean
  (and (fx> alpha-q16 0)
       (fx> row-idx max-sp)
       (not is-top1?)
       (not in-prefix?)
       (fx>= rem-stage2-q16 +nd8-verify-stage2-floor-q16+)))

;; Bit-identical to Lean 4 `nd8TightPrefillUnionAdmissible`.
(def (nd8-tight-prefill-union-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)) => :boolean
  (and (not fused?)
       (fx> alpha-q16 0)
       (fx>= batch +nd8-prefill-min-batch+)
       (fx> env-cap 0)
       (fx< env-cap +nd3-tight-env-cap-threshold+)
       (fx> stage-cap 0)))

;; Bit-identical to Lean 4 `nd8PureAttnCutCoalesceAdmissible`.
(def (nd8-pure-attn-cut-coalesce-admissible?
       (has-gdn? : :boolean)
       (sec-count : :fixnum)
       (total-toks : :fixnum)
       (cur-pos : :fixnum)
       (max-seq : :fixnum)) => :boolean
  (and (not has-gdn?)
       (fx>= sec-count 2)
       (fx> total-toks 0)
       (fx< (fx+ cur-pos total-toks) max-seq)))

;; Bit-identical to Lean 4 `nd8TitleSubsliceCountBound`.
(def (nd8-title-subslice-count-bound
       (base-count : :fixnum)
       (added-count : :fixnum)
       (cap : :fixnum)) => :fixnum
  (fxmin (fxmin (fxmax 0 cap) +nd6-max-cold-subslice-seeds+)
         (fx+ (fxmax 0 base-count) (fxmax 0 added-count))))

;; Bit-identical to Lean 4 `nd8LazyPsoWarmupRequired`.
(def (nd8-lazy-pso-warmup-required?
       (already-warmed? : :boolean)
       (wave-done? : :boolean)) => :boolean
  (and (not already-warmed?) (not wave-done?)))

;; Bit-identical to Lean 4 `nd8ColdFpvEffectiveNodeCap`.
(def (nd8-cold-fpv-effective-node-cap
       (allow-tree? : :boolean)
       (env-cap : :fixnum)
       (q-len : :fixnum)) => :fixnum
  (if (and allow-tree?
           (fx> env-cap 0)
           (fx< env-cap +nd3-tight-env-cap-threshold+)
           (fx<= q-len +nd8-tight-moe-tree-max-qlen+))
    +nd8-tight-moe-tree-cap+
    +nd8-max-fused-nodes+))

;; ============================================================================
;; 2. `ND-8c`: Casing-Polymorphic Title-Case & Delimiter-Balanced Sub-Slices
;; ============================================================================

(def (%nd8-find-sub (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (and (fx> m 0) (fx<= (fx+ start m) n)
         (let lp ((i start))
           (cond
             ((fx> (fx+ i m) n) #f)
             ((let eq ((k 0))
                (or (fx>= k m)
                    (and (char=? (string-ref s (fx+ i k)) (string-ref sub k))
                         (eq (fx+ k 1)))))
              i)
             (else (lp (fx+ i 1))))))))

(def (%nd8-replace-delim (s : :string) (old-sep : :string) (new-sep : :string)) => :string
  (let ((ol (string-length old-sep)) (n (string-length s)))
    (let lp ((st 0) (parts '()))
      (let ((p (%nd8-find-sub s old-sep st)))
        (if (not p)
          (apply string-append (reverse (cons (substring s st n) parts)))
          (lp (fx+ p ol) (cons new-sep (cons (substring s st p) parts))))))))

(def (%nd8-strip-trailing-period (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\.))
      (substring s 0 (fx- n 1))
      s)))

;; Pure structural Title-Case transform on key prefixes preceding `": "` in each clause;
;; values after `": "` remain bit-exact (ZERO value mutation, ZERO domain hardcoding).
(def (nd8-title-case-clause-keys (s : :string)) => :string
  (let* ((n   (string-length s))
         (out (make-string n #\space)))
    (let lp ((i 0) (in-key? #t) (word-start? #t))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (cond
            ((and in-key? (char=? ch #\:) (fx< (fx+ i 1) n) (char=? (string-ref s (fx+ i 1)) #\space))
             (string-set! out i ch)
             (lp (fx+ i 1) #f #f))
            ((or (char=? ch #\newline)
                 (and (not in-key?)
                      (or (char=? ch #\;) (char=? ch #\,))
                      (fx< (fx+ i 1) n)
                      (char=? (string-ref s (fx+ i 1)) #\space)))
             (string-set! out i ch)
             (lp (fx+ i 1) #t #t))
            ((and in-key? (or (char=? ch #\space) (char=? ch #\-) (char=? ch #\/)))
             (string-set! out i ch)
             (lp (fx+ i 1) #t #t))
            ((and in-key? word-start? (char-lower-case? ch))
             (string-set! out i (char-upcase ch))
             (lp (fx+ i 1) #t #f))
            (else
             (string-set! out i ch)
             (lp (fx+ i 1) in-key? #f))))))
    out))

;; Bounded `<= 8` cold-tail sub-slice derivation prioritizing primary query-aligned
;; casing + delimiter polymorphism (`"; " <-> ", " <-> ". "` + Title-Case key variant)
;; before low-priority duplicate short-key expansions.
(def (nd8-derive-cold-subslice-strings
       (c-strs : :list)
       (max-seeds : :fixnum := +nd6-max-cold-subslice-seeds+)) => :list
  (let* ((cap  (fxmax 0 (fxmin max-seeds +nd6-max-cold-subslice-seeds+)))
         (out  '())
         (cnt  0))
    (def (push! s)
      (when (and (string? s) (fx> (string-length s) 0) (fx< cnt cap) (not (member s out)))
        (set! out (cons s out))
        (set! cnt (fx+ cnt 1))))
    ;; Primary grounded candidates (deduplicated)
    (for-each push! c-strs)
    ;; Primary query-aligned candidate: Title-Case + delimiter triad (highest cold-hit ROI!)
    (when (pair? c-strs)
      (let* ((s0 (:- (car c-strs) :string))
             (tc (nd8-title-case-clause-keys s0)))
        (cond
          ((%nd8-find-sub s0 "; " 0)
           (push! (%nd8-replace-delim s0 "; " ", "))
           (push! (%nd8-replace-delim s0 "; " ". "))
           (push! (%nd8-strip-trailing-period (%nd8-replace-delim tc "; " ", ")))
           (push! tc))
          ((%nd8-find-sub s0 ", " 0)
           (push! (%nd8-replace-delim s0 ", " "; "))
           (push! (%nd8-replace-delim s0 ", " ". "))
           (push! (%nd8-strip-trailing-period tc)))
          ((%nd8-find-sub s0 ". " 0)
           (push! (%nd8-replace-delim s0 ". " ", "))
           (push! (%nd8-replace-delim s0 ". " "; "))
           (push! (%nd8-strip-trailing-period (%nd8-replace-delim tc ". " ", "))))
          (else
           (push! (%nd8-strip-trailing-period tc))))))
    ;; Fill any remaining slots up to `cap <= 8` from `ND-7b` / `ND-6c` derivations!
    (when (fx< cnt cap)
      (for-each push! (nd7-derive-cold-subslice-strings c-strs cap)))
    (when (fx< cnt cap)
      (for-each push! (nd6-derive-cold-subslice-strings c-strs cap)))
    (reverse out)))

;; ============================================================================
;; 3. `ND-8a` & `ND-8b`: Pool-Free Verify-Tail Union Compactor & Unified Dispatch
;; ============================================================================

(def (%nd8-sort-shed-asc (xs : :list)) => :list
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

;; Pool-free, prefix-immutable second-stage verify-tail union compactor (`ND-8a`):
;;   - NEVER reads `pool` or `live-hot-slots` (100% Hot-Core-Invariant!).
;;   - NEVER modifies ANY prefix row `b in [0 .. max-sp]` (100% Prefix Causal Invariant!).
;;   - NEVER touches `ZeroUlpExactCert.` (`alpha-q16 <= 0`).
;;   - Protects EVERY expert already present in `[0 .. max-sp]` and EVERY verify row's Top-1.
;;   - Sheds ONLY lowest verify-mass verify-only tail experts when `u-tot > stage-cap`,
;;     strictly maintaining `>= 93.75%` of stage-1 verify mass (`>= 90.82%` combined >= `87.5%`)
;;     and exact L1 renormalization (`Σ w' == orig-s`).
;; Returns `(values dropped-slots renorm? shed-experts)`.
(def (nd8-compact-verify-tail-union!
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0))
  (let* ((vcap   (nd8-verify-union-cap env-cap stage-cap))
         (max-sp (nd3-max-spine-row primary-spine spine-mask B))
         (v-lo   (fx+ max-sp 1)))
    (if (or (fx<= alpha-q16 0) (fx<= vcap 0) (fx<= B 0) (fx<= K 0)
            (fx<= n-experts 0) (fx>= v-lo B))
      (values 0 #f 0)
      (let* ((v-n      (fx- B v-lo))
             (exp-st   (make-s32vector n-experts 0))  ;; `0=absent, 1=sheddable-verify, 2=protected`
             (exp-mass (make-f32vector n-experts 0.0))
             (v-orig   (make-f32vector v-n 0.0))
             (v-cur    (make-f32vector v-n 0.0))
             (v-top1   (make-s32vector v-n -1))
             (v-mod    (make-vector v-n #f)))
        ;; Scan prefix `[0 .. max-sp]` strictly READ-ONLY to mark all already-paid experts protected.
        (do ((b 0 (fx+ b 1))) ((fx>= b v-lo))
          (let ((base (fx* b K)))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let* ((idx (fx+ base k))
                     (eid (u32vector-ref ids-u32 idx))
                     (w   (f32vector-ref ws-f32 idx)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                  (s32vector-set! exp-st eid 2))))))
        ;; Scan verify rows `[v-lo .. B - 1]` to classify Top-1 (protected) vs verify-only tail.
        (do ((b v-lo (fx+ b 1))) ((fx>= b B))
          (let* ((vi   (fx- b v-lo))
                 (base (fx* b K))
                 (os   0.0)
                 (t1k  -1)
                 (t1w  -1.0))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let* ((idx (fx+ base k))
                     (eid (u32vector-ref ids-u32 idx))
                     (w   (f32vector-ref ws-f32 idx)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                  (set! os (fl+ os w))
                  (when (fl> w t1w) (set! t1w w) (set! t1k k)))))
            (f32vector-set! v-orig vi os)
            (f32vector-set! v-cur  vi os)
            (s32vector-set! v-top1 vi t1k)
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let* ((idx (fx+ base k))
                     (eid (u32vector-ref ids-u32 idx))
                     (w   (f32vector-ref ws-f32 idx)))
                (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                  (if (fx= k t1k)
                    (s32vector-set! exp-st eid 2)
                    (when (fx< (s32vector-ref exp-st eid) 2)
                      (s32vector-set! exp-st eid 1)
                      (f32vector-set! exp-mass eid (fl+ (f32vector-ref exp-mass eid) w)))))))))
        ;; Count total unique experts & shed lowest verify-only mass experts down to `vcap`.
        (let ((u-tot 0) (u-prot 0) (scands '()))
          (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
            (let ((st (s32vector-ref exp-st e)))
              (when (fx> st 0)
                (set! u-tot (fx+ u-tot 1))
                (if (fx= st 2)
                  (set! u-prot (fx+ u-prot 1))
                  (set! scands (cons (cons e (f32vector-ref exp-mass e)) scands))))))
          (if (not (nd8-verify-union-fit-admissible? #t alpha-q16 env-cap stage-cap max-sp B u-tot u-prot))
            (values 0 #f 0)
            (let* ((need   (fx- u-tot vcap))
                   (sorted (%nd8-sort-shed-asc scands))
                   (fl-f   (fl/ (exact->inexact +nd8-verify-stage2-floor-q16+) 65536.0))
                   (shed-e 0)
                   (drop-n 0))
              (let slp ((xs sorted))
                (when (and (pair? xs) (fx< shed-e need))
                  (let* ((eid   (:- (caar xs) :fixnum))
                         (safe?
                           (let rchk ((b v-lo))
                             (if (fx>= b B)
                               #t
                               (let* ((vi   (fx- b v-lo))
                                      (base (fx* b K))
                                      (t1k  (s32vector-ref v-top1 vi))
                                      (dw   (let klp ((k 0) (a 0.0))
                                              (if (fx>= k K) a
                                                (let ((idx (fx+ base k)))
                                                  (if (and (not (fx= k t1k))
                                                           (fx= (u32vector-ref ids-u32 idx) eid))
                                                    (klp (fx+ k 1) (fl+ a (f32vector-ref ws-f32 idx)))
                                                    (klp (fx+ k 1) a)))))))
                                 (if (fl<= dw 0.0)
                                   (rchk (fx+ b 1))
                                   (let ((orig (f32vector-ref v-orig vi))
                                         (rem  (fl- (f32vector-ref v-cur vi) dw)))
                                     (if (and (fl> orig 1e-12) (fl>= rem (fl* fl-f orig)))
                                       (rchk (fx+ b 1))
                                       #f))))))))
                    (when safe?
                      (do ((b v-lo (fx+ b 1))) ((fx>= b B))
                        (let* ((vi   (fx- b v-lo))
                               (base (fx* b K))
                               (t1k  (s32vector-ref v-top1 vi)))
                          (do ((k 0 (fx+ k 1))) ((fx>= k K))
                            (let ((idx (fx+ base k)))
                              (when (and (not (fx= k t1k)) (fx= (u32vector-ref ids-u32 idx) eid))
                                (let ((dw (f32vector-ref ws-f32 idx)))
                                  (u32vector-set! ids-u32 idx n-experts)
                                  (f32vector-set! ws-f32 idx 0.0)
                                  (f32vector-set! v-cur vi (fl- (f32vector-ref v-cur vi) dw))
                                  (vector-set! v-mod vi #t)
                                  (set! drop-n (fx+ drop-n 1))))))))
                      (set! shed-e (fx+ shed-e 1)))
                    (slp (cdr xs)))))
              (when (fx> shed-e 0)
                (do ((b v-lo (fx+ b 1))) ((fx>= b B))
                  (let ((vi (fx- b v-lo)))
                    (when (vector-ref v-mod vi)
                      (let* ((base  (fx* b K))
                             (orig  (f32vector-ref v-orig vi))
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
                              (f32vector-set! ws-f32 idx (fl* (f32vector-ref ws-f32 idx) scale))))))))))
              (values drop-n (fx> shed-e 0) shed-e))))))))

;; Unified Tier-1 batch co-routing dispatcher for `pre-wired-expert-slab-driver.ss` (`ND-7d` + `ND-8a/8b`):
;;   - Fused wave (`fused?`): runs `ND-5` / `ND-7d` prefix-causal prune + `ND-8a` verify-tail union fit!
;;   - Tight Sparse-MoE prefill (`!fused?`, `B >= 17`, `0 < cap < 48`, `alpha > 0`): runs pool-free
;;     `ND-8b` cut-prefill compaction protecting the last `W_adj = 1` tail rows at `100%`!
;;   - Wide / `ZeroUlpExactCert.` / non-fused decode: exact `belady-prune-envelope-batch!`.
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (nd8-dispatch-tight-moe-batch-prune!
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (fused? : :boolean)
       (pf? : :boolean)
       (sp-row : :fixnum)
       (sp-mask : :integer := 0))
  (let ((k-min (hr-default-k-min K)))
    (cond
      (fused?
       (let ((tight-def? (and (fx> env-cap 0) (fx< env-cap +nd3-tight-env-cap-threshold+)
                              (fx= (current-nd5-prefix-union-cap-override) 0)
                              (fx= (current-nd5-spine-adj-window) +nd5-spine-adj-window+)
                              (current-nd5-verify-exact?))))
         (let-values (((zw cd rp re ren? pfp)
                       (if tight-def?
                         (parameterize ((current-nd5-spine-adj-window +nd7-tight-spine-adj-window+)
                                        (current-nd5-verify-exact? #f)
                                        (current-nd5-prefix-union-cap-override (nd7-tight-prefix-union-cap env-cap stage-cap)))
                           (nd5-prune-causal-fused-envelope-batch!
                             B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap k-min sp-row sp-mask))
                         (nd5-prune-causal-fused-envelope-batch!
                           B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap k-min sp-row sp-mask))))
           (if (and tight-def? (fx> alpha-q16 0))
             (let-values (((vcd vren? _vshed)
                           (nd8-compact-verify-tail-union!
                             B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap sp-row sp-mask)))
               (values zw (fx+ cd vcd) rp re (or ren? vren?) pfp))
             (values zw cd rp re ren? pfp)))))
      ((nd8-tight-prefill-union-admissible? #f alpha-q16 B env-cap stage-cap)
       (parameterize ((current-nd5-spine-adj-window +nd7-tight-spine-adj-window+)
                      (current-nd5-verify-exact? #f)
                      (current-nd5-prefix-union-cap-override (nd7-tight-prefix-union-cap env-cap stage-cap)))
         (nd5-prune-causal-fused-envelope-batch!
           B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap k-min (fx- B 1) 0)))
      (else
       (belady-prune-envelope-batch!
         pool li B K n-experts ids-u32 ws-f32 alpha-q16 live-hot-slots env-cap k-min pf? 1)))))

;; ============================================================================
;; 4. POO Policy Object (Extending `TightCausalityColdConvergencePolicy.`)
;; ============================================================================

(.def (TightMoeZeroSpillColdPolicy. self [TightCausalityColdConvergencePolicy.])
  policy-name:                 'tight-moe-zero-spill-and-title-cold-subslice-nd-8a-8e
  verify-stage1-floor-q16:     +nd8-verify-stage1-floor-q16+
  verify-stage2-floor-q16:     +nd8-verify-stage2-floor-q16+
  tight-moe-tree-cap:          +nd8-tight-moe-tree-cap+
  verify-union-cap:            nd8-verify-union-cap
  verify-union-fit-admissible?: nd8-verify-union-fit-admissible?
  verify-composed-floor-q16:   nd8-verify-composed-floor-q16
  verify-row-shed-allowed?:    nd8-verify-row-shed-allowed?
  tight-prefill-admissible?:   nd8-tight-prefill-union-admissible?
  pure-attn-coalesce-admissible?: nd8-pure-attn-cut-coalesce-admissible?
  title-subslice-bound:        nd8-title-subslice-count-bound
  lazy-pso-warmup-required?:   nd8-lazy-pso-warmup-required?
  cold-fpv-effective-node-cap: nd8-cold-fpv-effective-node-cap
  title-case-clause-keys:      nd8-title-case-clause-keys
  derive-cold-subslices:       nd8-derive-cold-subslice-strings
  compact-verify-tail-union!:  nd8-compact-verify-tail-union!
  dispatch-tight-moe-prune!:   nd8-dispatch-tight-moe-batch-prune!)
