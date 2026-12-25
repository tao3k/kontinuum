;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-1a..1e`) Serving Authoritative
;;; Scientific Laws (Shannon Predictive Entropy & Rate-Distortion, Hardware
;;; Memory-Bandwidth Physics, MVCC/Causal Consistency & Formal Soundness):
;;;   Full-Line No-Decode Closure (`std/lease/full-line-nodecode-closure.ss`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `dev/proofs/lean/InferenceContextSystem/FullLineNoDecodeClosureSafety.lean`
;;;     (`0 sorry`, `0 axiom`, `-DwarningAsError=true`, `RED-NEG-ND-1..8`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsFullLineNoDecodeClosureSpec.lean`
;;;     -> `ics_full_line_nodecode_closure_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def)
        "pre-wired-expert-slab-pool.ss"
        "holographic-residency-corouting.ss"
        "fused-prefill-verify-and-hotcore-closure.ss")

(export
  +nd-max-fused-nodes+
  +nd-q16-one+
  +nd-verify-fidelity-floor-q16+
  +nd-query-prefix-floor-q16+
  +nd-max-risk-lcb-mnats+
  +nd-max-shortlist-branch+
  +nd-max-trie-hops+
  +nd-max-cold-miss-streak+
  +nd-action-zero-gpu-ff+
  +nd-action-shortlist-collapse+
  +nd-action-fano-escape+
  nd-forced-prefix-len
  nd-cold-fpv-admissible?
  nd-draft-node-parent-valid?
  nd-lmhead-tail-slice-valid?
  nd-fact-clause-admissible?
  nd-style-template-reusable?
  nd-closed-set-action
  nd-prob-bp->risk-lcb-mnats
  nd-shortlist-stride-padded-len
  nd-fused-row-floor-q16
  nd-prune-fused-envelope-batch!
  nd-cold-draft-budget
  FullLineNoDecodePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd-max-fused-nodes+          64)
(def +nd-q16-one+                  65536)
(def +nd-verify-fidelity-floor-q16+ 63488) ;; 31/32 = 96.875% verify-row fidelity (`b > fpl`)
(def +nd-query-prefix-floor-q16+   61440)  ;; 15/16 = 93.75% warm query-prefix floor (`b < fpl`)
(def +nd-max-risk-lcb-mnats+       105)    ;; DPI stop ceiling (`R^LCB <= 105 mnats`)
(def +nd-max-shortlist-branch+     64)
(def +nd-max-trie-hops+            4)
(def +nd-max-cold-miss-streak+     2)

(def +nd-action-zero-gpu-ff+         0)
(def +nd-action-shortlist-collapse+  1)
(def +nd-action-fano-escape+         2)

;; ============================================================================
;; 1. `ND-1a`: Cold-Start Grounded Fused Prefill-Verify (Linear & Tree `B <= 64`)
;; ============================================================================

;; Bit-identical to Lean 4 `ndForcedPrefixLen`.
(def (nd-forced-prefix-len (q-len : :fixnum)) => :fixnum
  (if (fx> q-len 0) (fx- q-len 1) 0))

;; Bit-identical to Lean 4 `ndColdFpvAdmissible`:
;;   - Pure-Attention / MoE (`has-rec? = #f`, `has-ple? = #f`): BOTH linear AND tree up to `B <= 64`!
;;   - GDN Recurrent (`has-rec? = #t`, `has-ple? = #f`): strictly linear (`is-tree? = #f`) up to `B <= 64`!
(def (nd-cold-fpv-admissible?
       (active-cut-len : :fixnum)
       (q-len : :fixnum)
       (draft-len : :fixnum)
       (max-seq : :fixnum)
       (is-tree? : :boolean)
       (has-rec? : :boolean)
       (has-ple? : :boolean)) => :boolean
  (and (fx>= q-len 2)
       (fx>= draft-len 0)
       (fx<= (fx+ q-len draft-len) +nd-max-fused-nodes+)
       (fx< (fx+ (fxmax 0 active-cut-len) (fx+ q-len draft-len)) max-seq)
       (not has-ple?)
       (or (not is-tree?) (not has-rec?))))

;; Bit-identical to Lean 4 `ndDraftNodeParentValid`:
;; Every draft node strictly attaches at or after spine `fpl = q-len - 1` with `parent < node`.
(def (nd-draft-node-parent-valid?
       (q-len : :fixnum)
       (node-idx : :fixnum)
       (parent-idx : :fixnum)) => :boolean
  (let ((fpl (nd-forced-prefix-len q-len)))
    (and (fx>= q-len 2)
         (fx> node-idx fpl)
         (fx< node-idx +nd-max-fused-nodes+)
         (fx>= parent-idx fpl)
         (fx< parent-idx node-idx))))

;; Bit-identical to Lean 4 `ndLmHeadTailSliceValid`:
;; Tail-only `LM_HEAD_ARGMAX` skips `[0 .. fpl - 1]` and always covers spine `fpl` + all drafts.
(def (nd-lmhead-tail-slice-valid?
       (q-len : :fixnum)
       (draft-len : :fixnum)
       (lm-offset : :fixnum)
       (lm-rows : :fixnum)) => :boolean
  (let ((fpl (nd-forced-prefix-len q-len))
        (tot (fx+ q-len draft-len)))
    (and (fx>= q-len 2)
         (fx>= draft-len 0)
         (fx<= tot +nd-max-fused-nodes+)
         (fx= lm-offset fpl)
         (fx= lm-rows (fx- tot fpl))
         (fx>= lm-rows 1))))

;; ============================================================================
;; 2. `ND-1b`: Online Relational Quotient Style Lifting & Zero-Value Leakage
;; ============================================================================

;; Bit-identical to Lean 4 `ndFactClauseAdmissible`.
(def (nd-fact-clause-admissible?
       (active-tenant-id : :integer)
       (node-tenant-id : :integer)
       (focal? : :boolean)
       (defeated? : :boolean)
       (shadowed? : :boolean)) => :boolean
  (and (= active-tenant-id node-tenant-id)
       focal?
       (not defeated?)
       (not shadowed?)))

;; Bit-identical to Lean 4 `ndStyleTemplateReusable`:
;; Style templates MUST NEVER carry raw corpus values and stay fenced to `(model, tenant, thinking, arity)`.
(def (nd-style-template-reusable?
       (tpl-model-fp : :integer)
       (cur-model-fp : :integer)
       (tpl-tenant-id : :integer)
       (cur-tenant-id : :integer)
       (tpl-arity : :fixnum)
       (req-arity : :fixnum)
       (tpl-thinking? : :boolean)
       (cur-thinking? : :boolean)
       (carries-raw-values? : :boolean)) => :boolean
  (and (not carries-raw-values?)
       (= tpl-model-fp cur-model-fp)
       (= tpl-tenant-id cur-tenant-id)
       (eq? tpl-thinking? cur-thinking?)
       (fx>= tpl-arity 1)
       (fx>= req-arity 1)
       (fx= tpl-arity req-arity)))

;; ============================================================================
;; 3. `ND-1c`: Scale-Free `KONTGAR1` x Quotient-DFA Closed-Set `K = 0` No-Decode
;; ============================================================================

;; Bit-identical to Lean 4 `ndClosedSetAction`:
;;   0 = zero-gpu-fastforward (`|C| == 1`)
;;   1 = shortlist-collapse   (`2 <= |C| <= 64`, `stale == 0`, `sum-risk <= max-risk <= 105`)
;;   2 = fano-escape-to-fpv   (fail-closed on defeaters, excess risk, or undisambiguated prefix)
(def (nd-closed-set-action
       (candidate-count : :fixnum)
       (hop-count : :fixnum)
       (sum-risk-mnats : :fixnum)
       (max-risk-mnats : :fixnum)
       (stale-in-cut : :fixnum)
       (cut-admitted? : :boolean)
       (has-strict-prefix? : :boolean)
       (eos-disambiguated? : :boolean)) => :fixnum
  (cond
    ((or (not cut-admitted?)
         (fx> stale-in-cut 0)
         (fx<= candidate-count 0)
         (fx<= hop-count 0)
         (fx> hop-count +nd-max-trie-hops+)
         (fx< max-risk-mnats 0)
         (fx> max-risk-mnats +nd-max-risk-lcb-mnats+)
         (fx< sum-risk-mnats 0)
         (fx> sum-risk-mnats max-risk-mnats)
         (and has-strict-prefix? (not eos-disambiguated?)))
     +nd-action-fano-escape+)
    ((fx= candidate-count 1)
     +nd-action-zero-gpu-ff+)
    ((fx<= candidate-count +nd-max-shortlist-branch+)
     +nd-action-shortlist-collapse+)
    (else
     +nd-action-fano-escape+)))

;; Exact pure-rational conservative Shannon posterior risk `ceil(-ln(p) * 1000)` in milli-nats
;; from `prob-bp in [0..10000]` (ZERO floating-point `libm` dependency, ZERO drift!).
(def (nd-prob-bp->risk-lcb-mnats (prob-bp : :fixnum)) => :fixnum
  (cond
    ((fx>= prob-bp 10000) 0)
    ((fx<= prob-bp 0)     10000)
    (else
     (let lp ((bp prob-bp) (halvings 0))
       (if (fx< bp 5000)
         (lp (fx* bp 2) (fx+ halvings 1))
         (let* ((x  (/ (- 10000 bp) 10000))
                (x2 (* x x)) (x3 (* x2 x)) (x4 (* x3 x))
                (x5 (* x4 x)) (x6 (* x5 x)) (x7 (* x6 x))
                ;; For `x in [0, 1/2]`: `sum_{k>=7} x^k/k <= (2/7)*x^7`, strictly conservative upper bound!
                (ln-hi (+ x (/ x2 2) (/ x3 3) (/ x4 4) (/ x5 5) (/ x6 6) (/ (* 2 x7) 7)))
                (tot   (+ (* halvings 693148/1000) (* ln-hi 1000))))
           (fxmax 0 (inexact->exact (ceiling tot)))))))))

;; Stride-16 padded shortlist length (`M * 16`) for `mg_lmhead_shortlist` exact per-option logit extraction.
(def (nd-shortlist-stride-padded-len (option-count : :fixnum) (vocab-size : :fixnum)) => :fixnum
  (if (or (fx< option-count 2) (fx> option-count +nd-max-shortlist-branch+) (fx<= vocab-size 0))
    0
    (let ((need (fx* option-count 16)))
      (if (fx<= need vocab-size) need 0))))

;; ============================================================================
;; 4. `ND-1d`: Tightened Verify-Row Fidelity Floor (`96.875%` verify, `100%` spine)
;; ============================================================================

;; Bit-identical to Lean 4 `ndFusedRowFloorQ16`.
(def (nd-fused-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (spine-row : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +nd-q16-one+)
    ((fx= row-idx spine-row) +nd-q16-one+)
    ((or (fx< row-idx 0) (fx>= row-idx batch)) +nd-q16-one+)
    (else
     (let ((res-floor (fxmax 0 (fx- +nd-q16-one+ (fxmin +nd-q16-one+ alpha-q16)))))
       (if (fx< row-idx spine-row)
         (if (and (fx> env-cap 0) (fx>= (fx* live-hot-slots 4) (fx* env-cap 3)))
           (fxmax +nd-query-prefix-floor-q16+ res-floor)
           +nd-q16-one+)
         (fxmax +nd-verify-fidelity-floor-q16+ res-floor))))))

(def (%nd-sort-cold-desc (xs : :list)) => :list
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

;; In-place Fused Query-Prefill-Verify Belady Envelope Co-Router (`ND-1d`):
;; Keeps `b == spine-row` unconditionally `100%` exact, warm query prefix `>= 87.5%`,
;; and speculative verify rows `b > spine-row` at `>= 96.875%` (`63488/65536`) to
;; eliminate tie-breaking case/punctuation flips under tight UMA residency caps!
(def (nd-prune-fused-envelope-batch!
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
       (spine-row : :fixnum))
  (let ((tot-zw   0)
        (tot-cd   0)
        (r-pruned 0)
        (r-exact  0)
        (pf-prun  0)
        (any-ren? #f))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let* ((base   (fx* b K))
             (eff-fl (nd-fused-row-floor-q16
                       alpha-q16 B b spine-row live-hot-slots env-cap))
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
                       (scold  (%nd-sort-cold-desc cold)))
                  (let admit ((r scold) (acc kept) (drop '()) (cs ks) (cc kc))
                    (cond
                      ((null? r)
                       (let ((nd (length drop)))
                         (if (fx= nd 0)
                           (set! r-exact (fx+ r-exact 1))
                           (let ((scale (if (fl> cs 1e-12) (fl/ orig-s cs) 1.0)))
                             (set! tot-cd (fx+ tot-cd nd))
                             (set! r-pruned (fx+ r-pruned 1))
                             (when (fx< b spine-row) (set! pf-prun (fx+ pf-prun nd)))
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
                      ((or (fl< cs target) (fx< cc k-min))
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
;; 5. `ND-1e`: Maxwell's Demon Anti-Tax `Cold-FPV` ROI Gate
;; ============================================================================

;; Bit-identical to Lean 4 `ndColdDraftBudget`.
(def (nd-cold-draft-budget
       (admitted-facts : :fixnum)
       (miss-streak : :fixnum)
       (max-room : :fixnum)
       (warm-trace-hit? : :boolean)) => :fixnum
  (let ((rm (fxmax 0 max-room)))
    (cond
      (warm-trace-hit? rm)
      ((fx<= admitted-facts 0) 0)
      ((fx>= miss-streak +nd-max-cold-miss-streak+) 0)
      (else rm))))

;; ============================================================================
;; 6. POO Policy Object (Extending `FusedPrefillVerifyPolicy.`)
;; ============================================================================

(.def (FullLineNoDecodePolicy. self [FusedPrefillVerifyPolicy.])
  policy-name:             'full-line-nodecode-closure-nd-1a-1e
  max-fused-nodes:         +nd-max-fused-nodes+
  verify-fidelity-q16:     +nd-verify-fidelity-floor-q16+
  max-risk-lcb-mnats:      +nd-max-risk-lcb-mnats+
  max-shortlist-branch:    +nd-max-shortlist-branch+
  max-cold-miss-streak:    +nd-max-cold-miss-streak+
  cold-fpv-admissible?:    nd-cold-fpv-admissible?
  draft-parent-valid?:     nd-draft-node-parent-valid?
  lmhead-tail-slice-valid?: nd-lmhead-tail-slice-valid?
  style-template-reusable?: nd-style-template-reusable?
  closed-set-action:       nd-closed-set-action
  fused-row-floor-q16:     nd-fused-row-floor-q16
  prune-fused-batch!:      nd-prune-fused-envelope-batch!
  cold-draft-budget:       nd-cold-draft-budget)
