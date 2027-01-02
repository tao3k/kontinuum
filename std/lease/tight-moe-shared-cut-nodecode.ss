;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-3a..3e`) Serving Authoritative
;;; Scientific Laws (Hardware Memory-Bandwidth Physics, Shannon Predictive
;;; Entropy, MVCC/Causal Consistency & Formal Soundness):
;;;   Tight-Headroom Sparse-MoE Non-Spine Query-Prefix Amortization, Same-Cut
;;;   Union-Fold Sibling Coalescing, Prefix-Shared Multi-Hole Closed-Set Tree
;;;   Shortlist & Compressor-Aware Anti-Swap Guard
;;;   (`std/lease/tight-moe-shared-cut-nodecode.ss`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `dev/proofs/lean/InferenceContextSystem/TightMoeSharedCutNodecodeSafety.lean`
;;;     (`12` positive theorems + `8` constructive refutations `RED-NEG-ND3-1..8`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsTightMoeSharedCutNodecodeSpec.lean`
;;;     -> `ics_tight_moe_shared_cut_nodecode_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def)
        "pre-wired-expert-slab-pool.ss"
        "holographic-residency-corouting.ss"
        "fused-prefill-verify-and-hotcore-closure.ss"
        "full-line-nodecode-closure.ss")

(export
  +nd3-tight-prefix-floor-q16+
  +nd3-tight-env-cap-threshold+
  +nd3-compressor-divisor+
  current-nd3-spine-mask
  current-nd3-union-fold-table
  nd3-row-is-spine?
  nd3-max-spine-row
  nd3-fused-row-floor-q16
  nd3-effective-row-k-min
  nd3-prune-fused-envelope-batch!
  nd3-union-fold-mask
  nd3-build-union-fold-prompt
  nd3-resolve-fold-prompt
  nd3-multi-closed-set-coalesce-admissible?
  nd3-compressor-adjusted-budget-mib
  nd3-compressor-adjusted-envelope-cap
  nd3-coalesced-closed-waves
  TightMoeSharedCutPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd3-tight-prefix-floor-q16+  49152) ;; 3/4 = 75.00% tight Sparse-MoE non-spine prefix lower bound
(def +nd3-tight-env-cap-threshold+    48) ;; `env-cap < 48` activates tight Sparse-MoE amortization
(def +nd3-compressor-divisor+          8) ;; 12.5% RAM compressor occupancy threshold

;; Scoped 64-bit bitmask of active spine rows for multi-hole tree waves (`0` = single primary spine).
(def current-nd3-spine-mask (make-parameter 0))

;; Scoped per-section `raw-query -> union-fold-prompt` table for `ND-3b` zero-toggle Hole-DAG turns.
(def current-nd3-union-fold-table (make-parameter #f))

;; ============================================================================
;; 1. `ND-3a`: Envelope-Aware Non-Spine Query-Prefix Fidelity Amortization
;; ============================================================================

(def (nd3-row-is-spine?
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0)) => :boolean
  (and (fx>= row-idx 0)
       (or (fx= row-idx primary-spine)
           (and (> spine-mask 0)
                (fx< row-idx +nd-max-fused-nodes+)
                (not (= (bitwise-and spine-mask (arithmetic-shift 1 row-idx)) 0))))))

(def (nd3-max-spine-row
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0)
       (batch : :fixnum := 64)) => :fixnum
  (if (<= spine-mask 0)
    primary-spine
    (let ((lim (fxmin batch +nd-max-fused-nodes+)))
      (let lp ((i (fx- lim 1)))
        (cond
          ((fx< i 0) primary-spine)
          ((not (= (bitwise-and spine-mask (arithmetic-shift 1 i)) 0)) (fxmax primary-spine i))
          (else (lp (fx- i 1))))))))

;; Bit-identical to Lean 4 `nd3FusedRowFloorQ16`:
;;   - `alpha-q16 <= 0` (`ZeroUlpExactCert.`) -> `65536` (`100%` literal `0-ULP`) on ALL rows.
;;   - Every active spine row (`nd3-row-is-spine?`) -> `65536` (`100%` exact) UNCONDITIONALLY.
;;   - Speculative verify rows (`row-idx > max-spine`) -> `>= 63488` (`96.875%`).
;;   - Non-spine query-prefix rows (`row-idx <= max-spine`):
;;       * Cold Tier-1 (`4 * live-hot-slots < 3 * env-cap`) -> `65536` (cold-fill exact).
;;       * Wide warm envelope (`env-cap >= 48`) -> `max(61440, res-floor)` (`>= 93.75%`).
;;       * Tight Sparse-MoE warm envelope (`0 < env-cap < 48`) ->
;;         `max(49152, hr-res-mass-floor-q16(alpha-q16))` (`= 52431` = `80.0%` for `ArgmaxInvariantCert.`).
(def (nd3-fused-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (spine-mask : :integer := 0)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +nd-q16-one+)
    ((nd3-row-is-spine? row-idx primary-spine spine-mask) +nd-q16-one+)
    ((or (fx< row-idx 0) (fx>= row-idx batch)) +nd-q16-one+)
    (else
     (let* ((max-sp    (nd3-max-spine-row primary-spine spine-mask batch))
            (res-floor (fxmax 0 (fx- +nd-q16-one+ (fxmin +nd-q16-one+ alpha-q16))))
            (hr-floor  (hr-res-mass-floor-q16 alpha-q16)))
       (if (fx<= row-idx max-sp)
         (if (and (fx> env-cap 0) (fx>= (fx* live-hot-slots 4) (fx* env-cap 3)))
           (if (fx< env-cap +nd3-tight-env-cap-threshold+)
             (fxmax +nd3-tight-prefix-floor-q16+ hr-floor)
             (fxmax +nd-query-prefix-floor-q16+ res-floor))
           +nd-q16-one+)
         (fxmax +nd-verify-fidelity-floor-q16+ res-floor))))))

;; Bit-identical to Lean 4 `nd3EffectiveRowKMin`.
(def (nd3-effective-row-k-min
       (alpha-q16 : :fixnum)
       (top-k : :fixnum)
       (env-cap : :fixnum)
       (row-idx : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0)
       (batch : :fixnum := 64)) => :fixnum
  (cond
    ((fx<= top-k 0) 0)
    ((or (fx<= alpha-q16 0) (nd3-row-is-spine? row-idx primary-spine spine-mask)) top-k)
    ((and (fx<= row-idx (nd3-max-spine-row primary-spine spine-mask batch))
          (fx> env-cap 0)
          (fx< env-cap +nd3-tight-env-cap-threshold+))
     (fxmin top-k 2))
    (else (hr-default-k-min top-k))))

(def (%nd3-sort-cold-desc (xs : :list)) => :list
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

;; In-place Envelope-Aware Fused Co-Router (`ND-3a`):
;; Keeps EVERY spine row (`primary-spine` + all bits in `spine-mask`) unconditionally `100%` exact,
;; keeps `ZeroUlpExactCert.` (`alpha = 0`) `100%` exact on ALL rows, keeps verify rows `>= 96.875%`,
;; shields Top-1 dominant needle expert + ALL resident Hot-Core experts + exact L1 mass conservation,
;; and amortizes tight-MoE (`env-cap < 48`) non-spine query-prefix rows to `hr-res-mass-floor-q16`!
(def (nd3-prune-fused-envelope-batch!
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
       (k-min : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0))
  (let ((tot-zw   0)
        (tot-cd   0)
        (r-pruned 0)
        (r-exact  0)
        (pf-prun  0)
        (any-ren? #f)
        (max-sp   (nd3-max-spine-row primary-spine spine-mask B)))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let* ((base   (fx* b K))
             (eff-fl (nd3-fused-row-floor-q16
                       alpha-q16 B b primary-spine live-hot-slots env-cap spine-mask))
             (eff-km (fxmin k-min (nd3-effective-row-k-min
                                    alpha-q16 K env-cap b primary-spine spine-mask B)))
             (orig-s 0.0)
             (row-zw 0)
             (top1-k -1)
             (top1-w -1.0))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((idx (fx+ base k))
                 (eid (u32vector-ref ids-u32 idx))
                 (w   (f32vector-ref ws-f32 idx)))
            (if (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
              (begin
                (set! orig-s (fl+ orig-s w))
                (when (fl> w top1-w) (set! top1-w w) (set! top1-k k)))
              (begin
                (u32vector-set! ids-u32 idx n-experts)
                (set! row-zw (fx+ row-zw 1))))))
        (set! tot-zw (fx+ tot-zw row-zw))
        (if (or (fx>= eff-fl +nd-q16-one+) (fl<= orig-s 1e-12))
          (set! r-exact (fx+ r-exact 1))
          (let ((floor-f (fl/ (exact->inexact eff-fl) 65536.0)))
            (let split ((k 0) (kept '()) (cold '()) (ks 0.0) (kc 0))
              (if (fx>= k K)
                (let* ((target (fl* floor-f orig-s))
                       (scold  (%nd3-sort-cold-desc cold)))
                  (let admit ((r scold) (acc kept) (drop '()) (cs ks) (cc kc))
                    (cond
                      ((null? r)
                       (let ((nd (length drop)))
                         (if (fx= nd 0)
                           (set! r-exact (fx+ r-exact 1))
                           (let ((scale (if (fl> cs 1e-12) (fl/ orig-s cs) 1.0)))
                             (set! tot-cd (fx+ tot-cd nd))
                             (set! r-pruned (fx+ r-pruned 1))
                             (when (fx<= b max-sp) (set! pf-prun (fx+ pf-prun nd)))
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
                               acc)))))
                      ((or (fl< cs target) (fx< cc eff-km))
                       (let ((p (car r)))
                         (admit (cdr r) (cons p acc) drop (fl+ cs (cddr p)) (fx+ cc 1))))
                      (else
                       (admit (cdr r) acc (cons (car r) drop) cs cc)))))
                (let* ((idx (fx+ base k))
                       (eid (u32vector-ref ids-u32 idx))
                       (w   (f32vector-ref ws-f32 idx)))
                  (if (fx>= eid n-experts)
                    (split (fx+ k 1) kept cold ks kc)
                    (if (or (fx= k top1-k) (fx>= (pre-wired-pool-lookup-slot pool li eid) 0))
                      (split (fx+ k 1) (cons (cons k (cons eid w)) kept) cold (fl+ ks w) (fx+ kc 1))
                      (split (fx+ k 1) kept (cons (cons k (cons eid w)) cold) ks kc))))))))))
    (values tot-zw tot-cd r-pruned r-exact any-ren? pf-prun)))

;; ============================================================================
;; 2. `ND-3b`: Same-Cut Union-Fold Sibling Coalescing (Zero Branch-Toggle)
;; ============================================================================

;; Bit-identical to Lean 4 `nd3UnionFoldMask`.
(def (nd3-union-fold-mask (masks : :list)) => :fixnum
  (let lp ((xs masks) (acc 0))
    (if (null? xs) acc
      (lp (cdr xs) (fxior acc (fxmax 0 (:- (car xs) :fixnum)))))))

;; Concatenate sibling prompts targeting one section so `sf-project-org-section-for-query`
;; unfolds the exact monotonic union `M_union = ∨ M_h` ONCE with ZERO silent omission!
(def (nd3-build-union-fold-prompt (prompts : :list)) => :string
  (let ((os (open-output-string)) (first? #t))
    (for-each
      (lambda (s)
        (when (and (string? s) (fx> (string-length (:- s :string)) 0))
          (unless first? (write-char #\space os))
          (display (:- s :string) os)
          (set! first? #f)))
      prompts)
    (get-output-string os)))

(def (nd3-resolve-fold-prompt raw-query (prompt-text : :string)) => :string
  (let ((ht (current-nd3-union-fold-table)))
    (if (hash-table? ht)
      (let ((u (hash-ref ht raw-query #f)))
        (if (and (string? u) (fx> (string-length (:- u :string)) 0))
          (:- u :string)
          prompt-text))
      prompt-text)))

;; ============================================================================
;; 3. `ND-3c`: Prefix-Shared Multi-Hole Closed-Set Tree Shortlist Admission
;; ============================================================================

;; Bit-identical to Lean 4 `nd3MultiClosedSetCoalesceAdmissible`.
(def (nd3-multi-closed-set-coalesce-admissible?
       (hole-count : :fixnum)
       (shared-prefix-len : :fixnum)
       (sum-suffix-len : :fixnum)
       (union-shortlist-len : :fixnum)
       (active-cut-len : :fixnum)
       (max-seq : :fixnum)
       (stale-in-cut : :fixnum)
       (has-rec? : :boolean)
       (has-ple? : :boolean)) => :boolean
  (and (fx>= hole-count 2)
       (fx>= shared-prefix-len 1)
       (fx>= sum-suffix-len hole-count)
       (fx<= (fx+ shared-prefix-len sum-suffix-len) +nd-max-fused-nodes+)
       (fx< (fx+ (fxmax 0 active-cut-len) (fx+ shared-prefix-len sum-suffix-len)) max-seq)
       (fx>= union-shortlist-len 2)
       (fx<= union-shortlist-len +nd-max-shortlist-branch+)
       (fx= stale-in-cut 0)
       (not has-rec?)
       (not has-ple?)))

;; ============================================================================
;; 4. `ND-3d` & `ND-3e`: Compressor-Aware Anti-Swap Ceiling & Wave Dominance
;; ============================================================================

;; Bit-identical to Lean 4 `nd3CompressorAdjustedBudgetMiB`.
(def (nd3-compressor-adjusted-budget-mib
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (total-ram-mib : :fixnum)
       (compressor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)) => :fixnum
  (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
    (fxmin (fxmax 0 host-uma-cap-mib) (fxmax 0 um2a-floor-mib))
    (let* ((clean       (fxmax 0 (fx- effective-avail-mib anti-swap-margin-mib)))
           (comp-thresh (fxquotient (fxmax 0 total-ram-mib) +nd3-compressor-divisor+))
           (comp-excess (fxmax 0 (fx- (fxmax 0 compressor-mib) comp-thresh)))
           (clean-adj   (fxmax 0 (fx- clean comp-excess)))
           (pct60-adj   (quotient (* clean-adj +fp-uma-clean-headroom-pct+) 100))
           (target      (fxmax (fxmax 0 um2a-floor-mib) (:- pct60-adj :fixnum))))
      (fxmin (fxmax 0 host-uma-cap-mib) (fxmin clean-adj target)))))

;; Compressor-aware Belady Hot-Core envelope cap (`ND-3d`).
(def (nd3-compressor-adjusted-envelope-cap
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (slice-bytes : :integer)
       (dense-kv-mib : :fixnum)
       (staging-mib : :fixnum)
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (total-ram-mib : :fixnum)
       (compressor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)) => :fixnum
  (let* ((budget   (nd3-compressor-adjusted-budget-mib
                     effective-avail-mib anti-swap-margin-mib host-uma-cap-mib um2a-floor-mib
                     total-ram-mib compressor-mib kernel-pressure swapout-rate))
         (base-mib (fx+ (fxmax 0 dense-kv-mib) (fxmax 0 staging-mib))))
    (cond
      ((or (fx<= n-layers 0) (fx<= top-k 0) (<= slice-bytes 0) (fx>= top-k n-experts)) 0)
      ((fx<= budget base-mib) 0)
      (else
       (let* ((rem-mib    (fx- budget base-mib))
              (layer-cost (* n-layers slice-bytes))
              (budget-cap (quotient (* rem-mib 1048576) layer-cost))
              (burst      (fp-effective-burst-factor kernel-pressure swapout-rate))
              (upper      (fxmin n-experts (fx* top-k burst)))
              (clamped    (min upper budget-cap)))
         (if (< clamped top-k) 0 (:- clamped :fixnum)))))))

;; Bit-identical to Lean 4 `nd3CoalescedClosedWaves`.
(def (nd3-coalesced-closed-waves (hole-count : :fixnum) (coalesced? : :boolean)) => :fixnum
  (cond
    ((fx<= hole-count 0) 0)
    (coalesced? 1)
    (else hole-count)))

(.def TightMoeSharedCutPolicy.
  policy-name:                  'nd-3-tight-moe-shared-cut-nodecode-policy
  tight-prefix-floor-q16:       +nd3-tight-prefix-floor-q16+
  tight-env-cap-threshold:      +nd3-tight-env-cap-threshold+
  compressor-divisor:           +nd3-compressor-divisor+
  fused-row-floor-q16:          nd3-fused-row-floor-q16
  effective-row-k-min:          nd3-effective-row-k-min
  union-fold-mask:              nd3-union-fold-mask
  coalesce-admissible?:         nd3-multi-closed-set-coalesce-admissible?
  compressor-adjusted-budget:   nd3-compressor-adjusted-budget-mib
  compressor-adjusted-cap:      nd3-compressor-adjusted-envelope-cap
  coalesced-closed-waves:       nd3-coalesced-closed-waves)
