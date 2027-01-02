;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-10a..10e`: User Demand x ISO GQL x
;;; Reasoning x Lineage-Driven Hot/Cold Expert Triggering and POO C4
;;; Epoch-Fenced Zero-Alloc Tier-1 Hot-Core Hot-Reloading
;;; (`std/lease/lineage-demand-expert-hot-reload.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4 (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`):
;;;     `dev/proofs/lean/InferenceContextSystem/LineageDemandExpertHotReloadSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry` 62/62, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsLineageDemandExpertHotReloadSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill)

(export
  +nd10-q16-one+
  +nd10-min-anti-thrash-hyst+
  +nd10-max-madvise-per-layer+
  +nd10-max-advise-layers+
  +nd10-max-total-advises-switch+
  +nd10-demand-prefill-mount+
  +nd10-demand-closed-set+
  +nd10-demand-query-decode+
  +nd10-demand-mcone-holedag+
  (struct-out nd10-clamped-policy)
  LineageDemandExpertHotReloadPolicy.
  PrefillMountTriggerMixin.
  ClosedSetTriggerMixin.
  QueryDecodeTriggerMixin.
  MconeHoleDagTriggerMixin.
  nd10-demand-kind->code
  nd10-demand-mixin-for-kind
  nd10-compose-trigger-policy
  nd10-lineage-trigger-admissible?
  nd10-demand-swap-cap
  nd10-clamp-hot-reload-policy
  nd10-tier1-hot-reload-admissible?
  nd10-post-reload-live-slots
  nd10-expert-slice-byte-off
  nd10-hot-reload-routing-invariant?
  nd10-footprint-commit-admissible?
  nd10-madvise-total-cap
  nd10-c4-resolve-lineage-stratum-weights)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd10-q16-one+                 65536)
(def +nd10-min-anti-thrash-hyst+    2)
(def +nd10-max-madvise-per-layer+   8)
(def +nd10-max-advise-layers+       32)
(def +nd10-max-total-advises-switch+ 128)
(def +nd10-demand-prefill-mount+    0)
(def +nd10-demand-closed-set+       1)
(def +nd10-demand-query-decode+     2)
(def +nd10-demand-mcone-holedag+    3)

(defstruct nd10-clamped-policy
  ((eff-cap               : :fixnum)
   (eff-swap-per-layer    : :fixnum)
   (eff-max-total-swaps   : :fixnum)
   (eff-hyst              : :fixnum)
   (eff-madvise-k         : :fixnum)
   (eff-advise-layers     : :fixnum)
   (eff-max-total-advises : :fixnum)
   (demand-swap-cap       : :fixnum)
   (focal-cut-w-q16       : :fixnum)
   (focal-sec-w-q16       : :fixnum)
   (ancestor-w-q16        : :fixnum)
   (branch-w-q16          : :fixnum)
   (min-trigger-score     : :fixnum)
   (enabled?              : :boolean)
   (floor-protected?      : :boolean)
   (uma-cap-protected?    : :boolean))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Declarative POO Trigger & Hot-Reload Policy Hierarchy (`ND-10b`)
;; ============================================================================

;; Base policy prototype extending `SingleAuthorityMconeNoDecodePolicy.`.
;; Any caller, tenant, or vertical domain extends this via `:clan/poo/object`
;; `.mix` / `=>` while `nd10-clamp-hot-reload-policy` enforces monotonic UMA,
;; floor-anchor, and anti-thrash safety bounds fail-closed.
(.def (LineageDemandExpertHotReloadPolicy. self [SingleAuthorityMconeNoDecodePolicy.])
  policy-id:                    'nd10-lineage-demand-expert-hot-reload
  floor-anchors-protected?:     #t
  uma-cap-protected?:           #t
  lineage-hot-reload-enabled?:  #t
  max-swaps-per-layer:          2
  max-total-swaps-per-switch:   60
  reload-hysteresis:            2
  madvise-top-k-per-layer:      4
  max-advise-layers:            30
  max-total-advises-per-switch: 120
  focal-cut-weight-q16:         65536
  focal-section-weight-q16:     49152
  ancestor-section-weight-q16:  24576
  branch-baseline-weight-q16:   16384
  min-trigger-score:            2)

;; Demand-regime POO mixins composed onto the live policy via `.mix` at turn start.
(.def (PrefillMountTriggerMixin. self [])
  demand-regime:                'prefill-mount
  max-swaps-per-layer:          0
  max-total-swaps-per-switch:   0
  madvise-top-k-per-layer:      4)

(.def (ClosedSetTriggerMixin. self [])
  demand-regime:                'closed-set-collapse
  max-swaps-per-layer:          1
  max-total-swaps-per-switch:   16
  madvise-top-k-per-layer:      4)

(.def (QueryDecodeTriggerMixin. self [])
  demand-regime:                'query-decode
  max-swaps-per-layer:          2
  max-total-swaps-per-switch:   48
  madvise-top-k-per-layer:      4)

(.def (MconeHoleDagTriggerMixin. self [])
  demand-regime:                'mcone-holedag
  max-swaps-per-layer:          4
  max-total-swaps-per-switch:   96
  madvise-top-k-per-layer:      6)

(def (nd10-demand-kind->code (demand-kind : :symbol)) => :fixnum
  (cond
    ((eq? demand-kind 'prefill-mount)       +nd10-demand-prefill-mount+)
    ((eq? demand-kind 'closed-set-collapse) +nd10-demand-closed-set+)
    ((eq? demand-kind 'query-decode)        +nd10-demand-query-decode+)
    ((or (eq? demand-kind 'mcone-multi-hole)
         (eq? demand-kind 'holedag-nodecode)
         (eq? demand-kind 'mcone-holedag))  +nd10-demand-mcone-holedag+)
    (else +nd10-demand-query-decode+)))

(def (nd10-demand-mixin-for-kind (demand-kind : :symbol))
  (let ((c (nd10-demand-kind->code demand-kind)))
    (cond
      ((fx= c +nd10-demand-prefill-mount+) PrefillMountTriggerMixin.)
      ((fx= c +nd10-demand-closed-set+)    ClosedSetTriggerMixin.)
      ((fx= c +nd10-demand-query-decode+)  QueryDecodeTriggerMixin.)
      (else                                MconeHoleDagTriggerMixin.))))

;; Compose a list of POO mixins onto `base-policy` using genuine `.mix`
;; (head-most overlay wins in C4 linearization; immutable base stays at tail).
(def (nd10-compose-trigger-policy base-policy (overlays : :list))
  (let lp ((rs (reverse overlays)) (acc base-policy))
    (if (null? rs)
      acc
      (let ((m (car rs)))
        (lp (cdr rs) (if m (.mix m acc) acc))))))

;; ============================================================================
;; 2. `ND-10a`: Defeat-Fenced Tenant x Epoch x Branch x Lineage Triggering
;; ============================================================================

;; Bit-identical to Lean 4 `nd10LineageTriggerAdmissible`.
(def (nd10-lineage-trigger-admissible?
       (fp-tenant : :integer) (req-tenant : :integer)
       (fp-epoch : :fixnum) (live-epoch : :fixnum)
       (fp-branch : :fixnum) (req-branch : :fixnum)
       (stale-in-cut : :fixnum) (defeated? : :boolean)
       (score : :fixnum)) => :boolean
  (and (= fp-tenant req-tenant)
       (fx= fp-epoch live-epoch)
       (fx= fp-branch req-branch)
       (fx= stale-in-cut 0)
       (not defeated?)
       (fx> score 0)))

;; ============================================================================
;; 3. `ND-10b`: Fail-Closed POO Policy Clamping & Demand-Aware Scaling
;; ============================================================================

;; Bit-identical to Lean 4 `nd10DemandSwapCap`.
(def (nd10-demand-swap-cap (demand-code : :fixnum) (eff-swap-per-layer : :fixnum)) => :fixnum
  (let ((es (fxmax 0 eff-swap-per-layer)))
    (cond
      ((fx= demand-code +nd10-demand-prefill-mount+) 0)
      ((fx= demand-code +nd10-demand-closed-set+)    (fxmin 1 es))
      ((fx= demand-code +nd10-demand-query-decode+)  (fxmin 2 es))
      (else                                          (fxmin 4 es)))))

(def (%safe-slot-fx obj slot-fn (fallback : :fixnum)) => :fixnum
  (let ((v (slot-fn obj)))
    (if (fixnum? v) (:- v :fixnum) fallback)))

;; Bit-identical to Lean 4 `nd10ClampHotReloadPolicy` (plus weight extraction).
;; Fail-closed clamps ANY caller/vertical POO `.mix` override against UMA cap,
;; floor protection, and minimum anti-thrash hysteresis.
(def (nd10-clamp-hot-reload-policy
       policy
       (um2a-safe-cap : :fixnum)
       (n-layers : :fixnum)
       (demand-kind : :symbol := 'query-decode)
       raw-cap-opt: (raw-cap-opt : :t := #f)) => nd10-clamped-policy
  (let* ((dcode    (nd10-demand-kind->code demand-kind))
         (prefill? (fx= dcode +nd10-demand-prefill-mount+))
         (ucap     (fxmax 0 um2a-safe-cap))
         (nl       (fxmax 0 n-layers))
         (rcap     (if (fixnum? raw-cap-opt) (fxmax 0 (:- raw-cap-opt :fixnum)) ucap))
         (eff-cap  (fxmin rcap ucap))
         (rswap    (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p max-swaps-per-layer)) 2)))
         (rtot     (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p max-total-swaps-per-switch)) 60)))
         (rhyst    (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p reload-hysteresis)) +nd10-min-anti-thrash-hyst+)))
         (rmadv    (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p madvise-top-k-per-layer)) 4)))
         (rmlay    (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p max-advise-layers)) 30)))
         (rmtot    (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p max-total-advises-per-switch)) +nd10-max-total-advises-switch+)))
         (eff-swap (if (or prefill? (fx= eff-cap 0)) 0 (fxmin rswap eff-cap)))
         (dswap    (nd10-demand-swap-cap dcode eff-swap))
         (eff-tot  (fxmin rtot (fx* nl eff-swap)))
         (eff-hyst (fxmax rhyst +nd10-min-anti-thrash-hyst+))
         (eff-mk   (fxmin rmadv +nd10-max-madvise-per-layer+))
         (eff-ml   (fxmin nl (fxmin rmlay +nd10-max-advise-layers+)))
         (eff-mtot (fxmin (fxmin rmtot +nd10-max-total-advises-switch+)
                          (fx* eff-ml eff-mk)))
         (en?      (and (.@ policy lineage-hot-reload-enabled?) #t))
         (fw       (fxmin +nd10-q16-one+ (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p focal-cut-weight-q16)) 65536))))
         (sw       (fxmin +nd10-q16-one+ (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p focal-section-weight-q16)) 49152))))
         (aw       (fxmin +nd10-q16-one+ (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p ancestor-section-weight-q16)) 24576))))
         (bw       (fxmin +nd10-q16-one+ (fxmax 0 (%safe-slot-fx policy (lambda (p) (.@ p branch-baseline-weight-q16)) 16384))))
         (mscore   (fxmax 1 (%safe-slot-fx policy (lambda (p) (.@ p min-trigger-score)) 2))))
    (make-nd10-clamped-policy
      eff-cap eff-swap eff-tot eff-hyst eff-mk eff-ml eff-mtot dswap
      fw sw aw bw mscore en? #t #t)))

;; ============================================================================
;; 4. `ND-10c` / `ND-10d` / `ND-10e`: Epoch-Fenced Hot-Reload & Exactness Guards
;; ============================================================================

;; Bit-identical to Lean 4 `nd10Tier1HotReloadAdmissible`.
(def (nd10-tier1-hot-reload-admissible?
       (slot-idx : :fixnum) (cap-per-layer : :fixnum)
       (new-eid : :fixnum) (n-experts : :fixnum)
       (already-resident? : :boolean) (is-free-slot? : :boolean)
       (old-is-floor? : :boolean) (old-in-desired? : :boolean)
       (slot-last-gpu-epoch : :fixnum) (completed-epoch : :fixnum)
       (slot-pinned-wave-epoch : :fixnum) (next-wave-epoch : :fixnum)
       (new-score : :fixnum) (old-score : :fixnum) (eff-hyst : :fixnum)
       (swaps-used-layer : :fixnum) (eff-swap-per-layer : :fixnum)
       (swaps-used-total : :fixnum) (eff-max-total-swaps : :fixnum)) => :boolean
  (and (fx>= slot-idx 0)
       (fx< slot-idx cap-per-layer)
       (fx>= new-eid 0)
       (fx< new-eid n-experts)
       (not already-resident?)
       (fx< swaps-used-layer eff-swap-per-layer)
       (fx< swaps-used-total eff-max-total-swaps)
       (if is-free-slot?
         #t
         (and (not old-is-floor?)
              (not old-in-desired?)
              (fx<= slot-last-gpu-epoch completed-epoch)
              (fx< slot-pinned-wave-epoch next-wave-epoch)
              (fx>= new-score (fx+ old-score eff-hyst))))))

;; Bit-identical to Lean 4 `nd10PostReloadLiveSlots`.
(def (nd10-post-reload-live-slots
       (live-slots : :fixnum) (cap-per-layer : :fixnum)
       (is-free-slot? : :boolean) (admitted? : :boolean)) => :fixnum
  (if (and admitted? is-free-slot? (fx< live-slots cap-per-layer))
    (fx+ live-slots 1)
    live-slots))

;; Bit-identical to Lean 4 `nd10ExpertSliceByteOff`.
(def (nd10-expert-slice-byte-off
       (base-off : :integer) (eid : :fixnum) (stride : :integer)) => :integer
  (+ base-off (* eid stride)))

;; Bit-identical to Lean 4 `nd10HotReloadRoutingInvariant`.
(def (nd10-hot-reload-routing-invariant?
       (tier1-off : :integer) (tier2-off : :integer)
       (renorm-mutated? : :boolean) (zero-weight-injected : :fixnum)) => :boolean
  (and (= tier1-off tier2-off)
       (not renorm-mutated?)
       (fx= zero-weight-injected 0)))

;; Bit-identical to Lean 4 `nd10FootprintCommitAdmissible`.
(def (nd10-footprint-commit-admissible?
       (turn-admitted? : :boolean) (stale-in-cut : :fixnum)
       (turn-epoch : :fixnum) (live-epoch : :fixnum)
       (defeated? : :boolean)) => :boolean
  (and turn-admitted?
       (fx= stale-in-cut 0)
       (fx= turn-epoch live-epoch)
       (not defeated?)))

;; Bit-identical to Lean 4 `nd10MadviseTotalCap`.
(def (nd10-madvise-total-cap (n-layers : :fixnum) (eff-madvise-k : :fixnum)) => :fixnum
  (fxmin +nd10-max-total-advises-switch+
         (fx* (fxmin (fxmax 0 n-layers) +nd10-max-advise-layers+)
              (fxmax 0 eff-madvise-k))))

;; Pure C4-order lineage stratum weight resolver (`ND-10a` + `ND-10b`):
;; Walks `precedence-list` (most-specific -> root), deduplicating diamonds by
;; first occurrence and strictly dropping every ID present in `shadowed-ids`
;; or `external-defeats`. Focal sections receive `focal-sec-w-q16`; non-defeated
;; causal ancestors receive `ancestor-w-q16` (decayed slightly by depth).
(def (nd10-c4-resolve-lineage-stratum-weights
       (precedence-list : :list)
       (focal-ids : :list)
       (shadowed-ids : :list)
       (external-defeats : :list)
       (clamped : nd10-clamped-policy)) => :list
  (let ((defeated-ht (make-hash-table))
        (focal-ht    (make-hash-table))
        (seen-ht     (make-hash-table))
        (fw          (nd10-clamped-policy-focal-sec-w-q16 clamped))
        (aw          (nd10-clamped-policy-ancestor-w-q16 clamped))
        (out         '())
        (anc-depth   0))
    (for-each (lambda (s) (when (string? s) (hash-put! defeated-ht s #t))) shadowed-ids)
    (for-each (lambda (s) (when (string? s) (hash-put! defeated-ht s #t))) external-defeats)
    (for-each (lambda (s) (when (string? s) (hash-put! focal-ht s #t))) focal-ids)
    (for-each
      (lambda (sid)
        (when (and (string? sid)
                   (not (hash-key? seen-ht sid))
                   (not (hash-key? defeated-ht sid)))
          (hash-put! seen-ht sid #t)
          (if (hash-key? focal-ht sid)
            (when (fx> fw 0)
              (set! out (cons (cons sid fw) out)))
            (let ((dw (fxmax 1 (fxarithmetic-shift-right aw (fxmin 3 anc-depth)))))
              (set! anc-depth (fx+ anc-depth 1))
              (when (fx> aw 0)
                (set! out (cons (cons sid dw) out)))))))
      precedence-list)
    (reverse out)))
