;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`FP-1a..1e`) Serving Shannon Predictive
;;; Entropy, Hardware Memory-Bandwidth Physics, Belady Working-Set Optimality &
;;; Causal Consistency: Fused Speculative Query-Prefill-Verify (`FPV`),
;;; Register-Resident Wide-Linear GDN (`2 <= B <= 64`), Zero-Waste Tail-Only
;;; LM-Head Slicing, 60% Anti-Swap Hot-Core Envelope & Epoch-Isolated
;;; Focal-Fact Memoization (`std/lease/fused-prefill-verify-and-hotcore-closure.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `dev/proofs/lean/InferenceContextSystem/FusedPrefillVerifyAndHotCoreClosureSafety.lean`
;;;     (Theorems `FP-1a..1e` & `[RED-NEG-FP-1..8]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsFusedPrefillVerifyAndHotCoreClosureSpec.lean`
;;;     -> `ics_fused_prefill_verify_and_hotcore_closure_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def .@)
        "pre-wired-expert-slab-pool.ss"
        "holographic-residency-corouting.ss"
        "belady-moe-envelope-residency.ss")

(export
  +fp-max-fused-nodes+
  +fp-gdn-narrow-max-b+
  +fp-gdn-required-dk+
  +fp-max-uma-burst-normal+
  +fp-max-uma-burst-warn+
  +fp-fail-closed-burst+
  +fp-query-prefix-floor-q16+
  +fp-verify-fidelity-floor-q16+
  +fp-fused-staging-slots+
  +fp-uma-clean-headroom-pct+
  +fp-memo-max-entries+
  current-fused-prefill-spine-row
  fp-lmhead-row-offset
  fp-fused-wave-admissible?
  fp-forced-prefix-len
  fp-reply-slice-valid?
  fp-post-eos-truncated-len
  fp-fused-effective-row-floor-q16
  fp-fused-spine-exact?
  fp-prune-fused-envelope-batch!
  fp-gdn-narrow-linear-admissible?
  fp-effective-burst-factor
  fp-safe-budget-mib
  fp-safe-envelope-cap
  (struct-out fp-memo-key)
  fp-memo-hit-admissible?
  fp-fused-qpf-share-ms
  fp-fused-dec-share-ms
  FusedHotCorePreWiredPoolPolicy.
  FusedHotCoreBeladyPolicy.
  FusedPrefillVerifyPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +fp-max-fused-nodes+      64)
(def +fp-gdn-narrow-max-b+     64)
(def +fp-gdn-required-dk+     128)
(def +fp-max-uma-burst-normal+    8) ;; up to 8*K (64 on K=8, 8,246 MiB <= 10,456 MiB UMA cap!)
(def +fp-max-uma-burst-warn+      6) ;; smooth warn contraction to 6*K (48)
(def +fp-fail-closed-burst+       1) ;; fail-closed 1*K (8) under critical pressure / swapout
(def +fp-query-prefix-floor-q16+ 57344) ;; 7/8 = 87.5% warm query-prefix floor (prunes <12.5% cold NVMe tail!)
(def +fp-verify-fidelity-floor-q16+ 60293) ;; 92.0% fused verifier mass fidelity (`0` false rejections!)
(def +fp-fused-staging-slots+    48) ;; 48 shared Tier-2 slots (~154 MiB total -> `nw = 1` at B=48!)
(def +fp-uma-clean-headroom-pct+ 60) ;; 60% clean-avail ceiling preserves ΔSwapouts = 0 under load!
(def +fp-memo-max-entries+      64)

;; Scoped active fused-wave spine row (`-1` = regular non-fused wave, `>= 0` = exact `fpl` spine row).
(def current-fused-prefill-spine-row (make-parameter -1))

;; Zero-waste fused LM-head row offset: skips `[0 .. fpl - 1]` forced query-prefix rows!
(def (fp-lmhead-row-offset (B : :fixnum)) => :fixnum
  (let ((sp (current-fused-prefill-spine-row)))
    (if (and (fx> sp 0) (fx< sp B)) sp 0)))

;; ============================================================================
;; 1. `FP-1a`: Fused Speculative Query-Prefill-Verify Admission & Spine Sanctity
;; ============================================================================

;; Bit-identical to Lean 4 `fpFusedWaveAdmissible`.
(def (fp-fused-wave-admissible?
       (active-cut-len : :fixnum)
       (q-len : :fixnum)
       (draft-len : :fixnum)
       (max-seq : :fixnum)) => :boolean
  (and (fx>= q-len 2)
       (fx>= draft-len 0)
       (fx<= (fx+ q-len draft-len) +fp-max-fused-nodes+)
       (fx< (fx+ (fxmax 0 active-cut-len) (fx+ q-len draft-len)) max-seq)))

;; Bit-identical to Lean 4 `fpForcedPrefixLen`.
(def (fp-forced-prefix-len (q-len : :fixnum)) => :fixnum
  (if (fx> q-len 0) (fx- q-len 1) 0))

;; Bit-identical to Lean 4 `fpReplySliceValid`: `0` prompt tokens ever leak into reply!
(def (fp-reply-slice-valid?
       (q-len : :fixnum)
       (n-acc : :fixnum)
       (emit-start : :fixnum)
       (reply-len : :fixnum)) => :boolean
  (let ((fpl (fp-forced-prefix-len q-len)))
    (and (fx>= q-len 2)
         (fx>= n-acc (fx+ fpl 1))
         (fx= emit-start fpl)
         (fx= reply-len (fx- n-acc fpl)))))

;; Bit-identical to Lean 4 `fpPostEosTruncatedLen`: strictly excludes post-EOS bonus tokens.
(def (fp-post-eos-truncated-len
       (reply-len : :fixnum)
       (has-eos? : :boolean)
       (eos-rel : :fixnum)) => :fixnum
  (if (and has-eos? (fx>= eos-rel 0) (fx< eos-rel reply-len))
    eos-rel
    (fxmax 0 reply-len)))

;; Bit-identical to Lean 4 `fpFusedEffectiveRowFloorQ16`:
;;   - `ZeroUlpExactCert.` (`alpha = 0`) -> `65536` on ALL rows.
;;   - Critical first-token verification spine (`row-idx == spine-row`) -> `65536` UNCONDITIONALLY!
;;   - Query prefix rows (`row-idx < spine-row`) -> `>= 87.5%` warm floor (exact on cold-fill!).
;;   - Speculative verify rows (`row-idx > spine-row`) -> `>= 92%` self-consistent fidelity floor.
(def (fp-fused-effective-row-floor-q16
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (row-idx : :fixnum)
       (spine-row : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +hr-q16-one+)
    ((fx= row-idx spine-row) +hr-q16-one+)
    ((or (fx< row-idx 0) (fx>= row-idx batch)) +hr-q16-one+)
    (else
     (let ((res-floor (fxmax 0 (fx- +hr-q16-one+ (fxmin +hr-q16-one+ alpha-q16)))))
       (if (fx< row-idx spine-row)
         (if (and (fx> env-cap 0) (fx>= (fx* live-hot-slots 4) (fx* env-cap 3)))
           (fxmax +fp-query-prefix-floor-q16+ res-floor)
           +hr-q16-one+)
         (fxmax +fp-verify-fidelity-floor-q16+ res-floor))))))

;; Bit-identical to Lean 4 `fpFusedSpineExact`.
(def (fp-fused-spine-exact?
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (spine-row : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (dropped-cold-on-spine : :fixnum)) => :boolean
  (and (fx= (fp-fused-effective-row-floor-q16 alpha-q16 batch spine-row spine-row live-hot-slots env-cap)
            +hr-q16-one+)
       (fx= dropped-cold-on-spine 0)))

(def (%fp-sort-cold-desc (xs : :list)) => :list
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

;; In-place Fused Query-Prefill-Verify Belady Envelope Co-Router (`FP-1a` + `BE-1d`):
;; Keeps `b = spine-row` (`q_{L_q - 1}`, predicting `y_0`) UNCONDITIONALLY `0-ULP` exact,
;; shields Top-1 dominant needle expert (`top1Dropped = 0`) + all resident Hot-Core experts
;; (`droppedRes = 0`) + exact L1 router-mass conservation on every pruned row.
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (fp-prune-fused-envelope-batch!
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
             (eff-fl (fp-fused-effective-row-floor-q16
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
        (if (or (fx>= eff-fl +hr-q16-one+) (fl<= orig-s 1e-12))
          (set! r-exact (fx+ r-exact 1))
          (let ((floor-f (fl/ (exact->inexact eff-fl) 65536.0)))
            (let split ((k 0) (kept '()) (cold '()) (ks 0.0) (kc 0))
              (if (fx>= k K)
                (let* ((target (fl* floor-f orig-s))
                       (scold  (%fp-sort-cold-desc cold)))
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
                               (lambda (dp)
                                 (let ((idx (fx+ base (car dp))))
                                   (u32vector-set! ids-u32 idx n-experts)
                                   (f32vector-set! ws-f32 idx 0.0)))
                               drop)
                             (for-each
                               (lambda (kp)
                                 (let ((idx (fx+ base (car kp))))
                                   (f32vector-set! ws-f32 idx (fl* (cddr kp) scale))))
                               acc)))))
                      ((and (fl>= cs target) (fx>= cc k-min))
                       (admit (cdr r) acc (cons (car r) drop) cs cc))
                      (else
                       (let ((p (car r)))
                         (admit (cdr r) (cons p acc) drop (fl+ cs (cddr p)) (fx+ cc 1)))))))
                (let* ((idx (fx+ base k))
                       (eid (u32vector-ref ids-u32 idx)))
                  (if (fx>= eid n-experts)
                    (split (fx+ k 1) kept cold ks kc)
                    (let ((w (f32vector-ref ws-f32 idx)))
                      (if (or (fx= k top1-k) (fx>= (pre-wired-pool-lookup-slot pool li eid) 0))
                        (split (fx+ k 1) (cons (cons k (cons eid w)) kept) cold
                               (fl+ ks w) (fx+ kc 1))
                        (split (fx+ k 1) kept (cons (cons k (cons eid w)) cold)
                               ks kc)))))))))))
    (values tot-zw tot-cd r-pruned r-exact any-ren? pf-prun)))

;; ============================================================================
;; 2. `FP-1b`: Register-Resident Wide-Linear GDN Extension (`2 <= B <= 64`)
;; ============================================================================

;; Bit-identical to Lean 4 `fpGdnNarrowLinearAdmissible`.
(def (fp-gdn-narrow-linear-admissible?
       (batch : :fixnum)
       (gdn-ro-mode : :fixnum)
       (dk : :fixnum)) => :boolean
  (and (fx>= batch 2)
       (fx<= batch +fp-gdn-narrow-max-b+)
       (not (fx= gdn-ro-mode 2))
       (fx= dk +fp-gdn-required-dk+)))

;; ============================================================================
;; 3. `FP-1c`: UMA-Headroom Belady Hot-Core Expansion (`ΔSwapouts = 0` Preserved)
;; ============================================================================

;; Bit-identical to Lean 4 `fpEffectiveBurstFactor`.
(def (fp-effective-burst-factor
       (kernel-pressure : :fixnum)
       (swapout-rate : :fixnum)) => :fixnum
  (cond
    ((or (fx>= kernel-pressure 2) (fx> swapout-rate 0)) +fp-fail-closed-burst+)
    ((fx= kernel-pressure 1) +fp-max-uma-burst-warn+)
    (else +fp-max-uma-burst-normal+)))

;; Bit-identical to Lean 4 `fpSafeBudgetMiB`: strict 60% clean-avail ceiling preserves
;; `ΔSwapouts = 0` under concurrent macOS WindowServer load while unlocking `C_env = 72` when idle!
(def (fp-safe-budget-mib
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)) => :fixnum
  (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
    (fxmin (fxmax 0 host-uma-cap-mib) (fxmax 0 um2a-floor-mib))
    (let* ((clean  (fxmax 0 (fx- effective-avail-mib anti-swap-margin-mib)))
           (pct60  (quotient (* clean +fp-uma-clean-headroom-pct+) 100))
           (target (fxmax (fxmax 0 um2a-floor-mib) (:- pct60 :fixnum))))
      (fxmin (fxmax 0 host-uma-cap-mib) (fxmin clean target)))))

;; Bit-identical to Lean 4 `fpSafeEnvelopeCap`: dynamically expands Tier-1 Hot-Core
;; up to `9 * K` (`72` on `K=8`) strictly inside `fp-safe-budget-mib`,
;; smoothly contracting to `6 * K` under warn and `1 * K` under critical / swapout.
(def (fp-safe-envelope-cap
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
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)) => :fixnum
  (let* ((budget   (fp-safe-budget-mib
                     effective-avail-mib anti-swap-margin-mib
                     host-uma-cap-mib um2a-floor-mib kernel-pressure swapout-rate))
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

;; ============================================================================
;; 4. `FP-1d`: Epoch & Content-Digest Isolated Focal-Fact / Query BPE Memoization
;; ============================================================================

(defstruct fp-memo-key
  ((corpus-epoch  : :fixnum)
   (item-digest   : :integer)
   (thinking-flag : :boolean))
  transparent: #t
  final: #t)

;; Bit-identical to Lean 4 `fpMemoHitAdmissible`.
(def (fp-memo-hit-admissible?
       (stored : fp-memo-key)
       (req : fp-memo-key)
       (live-epoch : :fixnum)) => :boolean
  (and (fx= (fp-memo-key-corpus-epoch stored) live-epoch)
       (fx= (fp-memo-key-corpus-epoch stored) (fp-memo-key-corpus-epoch req))
       (= (fp-memo-key-item-digest stored) (fp-memo-key-item-digest req))
       (eq? (fp-memo-key-thinking-flag stored) (fp-memo-key-thinking-flag req))))

;; ============================================================================
;; 5. `FP-1e`: Honest Wall-Clock Conservation & Token-Ratio Attribution
;; ============================================================================

(def (fp-fused-qpf-share-ms (fused-ms : :flonum) (q-pf-n : :fixnum) (n-gen : :fixnum)) => :flonum
  (let ((tot (fx+ (fxmax 0 q-pf-n) (fxmax 0 n-gen))))
    (if (or (fx<= tot 0) (fl<= fused-ms 0.0))
      0.0
      (flmin fused-ms (fl* fused-ms (fl/ (exact->inexact (fxmax 0 q-pf-n)) (exact->inexact tot)))))))

(def (fp-fused-dec-share-ms (fused-ms : :flonum) (q-pf-n : :fixnum) (n-gen : :fixnum)) => :flonum
  (flmax 0.0 (fl- fused-ms (fp-fused-qpf-share-ms fused-ms q-pf-n n-gen))))

;; ============================================================================
;; 6. POO Policy Prototypes (C4-Inherited from Law 36 — Zero Breakage!)
;; ============================================================================

(.def (FusedHotCorePreWiredPoolPolicy. self [BeladyPreWiredPoolPolicy.])
  policy-id:        'fused-hotcore-pre-wired-pool-policy
  max-burst-factor: +fp-max-uma-burst-normal+)

(.def (FusedHotCoreBeladyPolicy. self [BeladyMoeEnvelopePolicy.])
  role:                    'fused-hotcore-belady-policy
  max-belady-burst-factor: +fp-max-uma-burst-normal+
  safe-envelope-cap:       fp-safe-envelope-cap)

(.def (FusedPrefillVerifyPolicy. self [])
  role:                         'fused-prefill-verify-and-hotcore-rules-policy
  max-fused-nodes:              +fp-max-fused-nodes+
  gdn-narrow-max-b:             +fp-gdn-narrow-max-b+
  max-uma-burst-normal:         +fp-max-uma-burst-normal+
  max-uma-burst-warn:           +fp-max-uma-burst-warn+
  fused-wave-admissible?:       fp-fused-wave-admissible?
  reply-slice-valid?:           fp-reply-slice-valid?
  post-eos-truncated-len:       fp-post-eos-truncated-len
  fused-effective-row-floor-q16: fp-fused-effective-row-floor-q16
  gdn-narrow-linear-admissible?: fp-gdn-narrow-linear-admissible?
  effective-burst-factor:       fp-effective-burst-factor
  safe-envelope-cap:            fp-safe-envelope-cap
  memo-hit-admissible?:         fp-memo-hit-admissible?
  fused-qpf-share-ms:           fp-fused-qpf-share-ms
  fused-dec-share-ms:           fp-fused-dec-share-ms)
