;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-11a..11e`: POO Base-Profile Expert Core
;;; Partition, Targeted `/v1/models/warm` Base-Core Pre-Binding, Stratified
;;; `:gerbil-ascent` x ISO GQL Dynamic POO Overlay Expand/Remove, Miss-Density
;;; Adaptive Swaps, and Signed Sediment Isolation
;;; (`std/lease/expert-base-core-and-ascent-policy.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4 (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`):
;;;     `dev/proofs/lean/InferenceContextSystem/ExpertBaseCoreAndAscentDynamicSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry` 63/63, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsExpertBaseCoreAndAscentDynamicSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def .@ .has? .mix)
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload)

(export
  +nd11-q16-one+
  +nd11-sediment-schema-ver+
  +nd11-edge-depends-on+
  +nd11-edge-supports+
  +nd11-edge-mitigates+
  +nd11-edge-supersedes+
  +nd11-edge-contradicts+
  +nd11-edge-unknown+
  (struct-out nd11-base-partition)
  ExpertBaseCorePolicy.
  BaseCoreWarmMixin.
  DynamicRemoveMixin.
  nd11-edge-kind->code
  nd11-base-core-cap
  nd11-dynamic-pool-cap
  nd11-floor-anchor-count
  nd11-resolve-base-partition
  nd11-warm-base-core-admissible?
  nd11-ascent-must-pin?
  nd11-ascent-causal-active?
  nd11-ascent-safe-evict?
  nd11-explicit-remove-admissible?
  nd11-post-remove-live-slots
  nd11-semantic-neighbor-admissible?
  nd11-adaptive-layer-swap-cap
  nd11-same-cut-noop-skip?
  nd11-sediment-load-admissible?
  nd11-slice-byte-off)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd11-q16-one+            65536)
(def +nd11-sediment-schema-ver+ 1)
(def +nd11-edge-depends-on+    0)
(def +nd11-edge-supports+      1)
(def +nd11-edge-mitigates+     2)
(def +nd11-edge-supersedes+    3)
(def +nd11-edge-contradicts+   4)
(def +nd11-edge-unknown+       99)

(defstruct nd11-base-partition
  ((cap-per-layer             : :fixnum)
   (base-core-cap             : :fixnum)
   (dynamic-pool-cap          : :fixnum)
   (floor-anchor-count        : :fixnum)
   (semantic-neighbor-w-q16   : :fixnum)
   (warm-replace-blind-wire?  : :boolean)
   (lazy-dynamic-expand?      : :boolean)
   (lazy-auto-remove?         : :boolean)
   (sediment-persist-enabled? : :boolean))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Declarative POO Base-Profile Residency & Lazy Expand/Remove Hierarchy
;; ============================================================================

;; Extends `LineageDemandExpertHotReloadPolicy.` via genuine POO inheritance.
;; Model profiles in `profiles/inference/` inherit from this prototype to
;; declare default universal Base-Core ratios, floor counts, and lazy dynamic
;; pool boundaries; callers compose demand/semantic overlays via `.mix`.
(.def (ExpertBaseCorePolicy. self [LineageDemandExpertHotReloadPolicy.])
  policy-id:                    'nd11-expert-base-core-and-ascent
  base-core-ratio-q16:          26214   ;; `40%` of UMA Tier-1 cap for Base-Core
  min-dynamic-slots:            12      ;; guaranteed dynamic headroom for Expand/Remove
  base-floor-protect-count:     4       ;; immutable `TenantFloorAnchor` experts per layer
  semantic-neighbor-weight-q16: 20480   ;; `0.3125` weight for non-defeated 1-hop GQL neighbors
  warm-calibration-tokens:      6       ;; tiny quiescent probe budget if no prior sediment exists
  warm-replace-blind-wiring?:   #t      ;; replace blind 14.4 GB linear wiring on pre-wired MoE
  lazy-dynamic-expand?:         #t      ;; lazy-load dynamic experts into free/safe_evict slots
  lazy-auto-remove?:            #t      ;; auto-unbind departed/retracted overlays via Ascent
  sediment-persist-enabled?:    #t)

;; Composable mixin for `/v1/models/warm` Base-Core seeding.
(.def (BaseCoreWarmMixin. self [])
  overlay-kind:               'base-core-warm
  warm-replace-blind-wiring?: #t
  lazy-dynamic-expand?:       #t)

;; Composable mixin for explicit lazy overlay removal / idle reclamation.
(.def (DynamicRemoveMixin. self [])
  overlay-kind:       'dynamic-remove
  lazy-auto-remove?:  #t)

;; ============================================================================
;; 2. `ND-11a` / `ND-11b`: Base-Core Partition & Targeted Warm Admission
;; ============================================================================

(def (nd11-edge-kind->code ek) => :fixnum
  (cond
    ((eq? ek 'depends-on)  +nd11-edge-depends-on+)
    ((eq? ek 'supports)    +nd11-edge-supports+)
    ((eq? ek 'mitigates)   +nd11-edge-mitigates+)
    ((eq? ek 'supersedes)  +nd11-edge-supersedes+)
    ((eq? ek 'contradicts) +nd11-edge-contradicts+)
    (else                  +nd11-edge-unknown+)))

;; Bit-identical to Lean 4 `nd11BaseCoreCap`.
(def (nd11-base-core-cap (cap-per-layer : :fixnum)
                         (base-ratio-q16 : :fixnum)
                         (min-dyn-slots : :fixnum)) => :fixnum
  (let* ((c    (fxmax 0 cap-per-layer))
         (r    (fxmin +nd11-q16-one+ (fxmax 0 base-ratio-q16)))
         (md   (fxmax 0 min-dyn-slots))
         (rawb (fxquotient (fx* c r) +nd11-q16-one+))
         (maxb (if (fx> c md) (fx- c md) 0)))
    (fxmin rawb maxb)))

;; Bit-identical to Lean 4 `nd11DynamicPoolCap`.
(def (nd11-dynamic-pool-cap (cap-per-layer : :fixnum)
                            (base-ratio-q16 : :fixnum)
                            (min-dyn-slots : :fixnum)) => :fixnum
  (fx- (fxmax 0 cap-per-layer)
       (nd11-base-core-cap cap-per-layer base-ratio-q16 min-dyn-slots)))

;; Bit-identical to Lean 4 `nd11FloorAnchorCount`.
(def (nd11-floor-anchor-count (base-core-cap : :fixnum)
                              (req-floor : :fixnum)) => :fixnum
  (fxmin (fxmax 0 req-floor) (fxmax 0 base-core-cap)))

(def (%opt-slot-fx obj slot-sym (fallback : :fixnum)) => :fixnum
  (let ((v (cond
             ((and (eq? slot-sym 'base-core-ratio-q16) (.has? obj base-core-ratio-q16))
              (.@ obj base-core-ratio-q16))
             ((and (eq? slot-sym 'min-dynamic-slots) (.has? obj min-dynamic-slots))
              (.@ obj min-dynamic-slots))
             ((and (eq? slot-sym 'base-floor-protect-count) (.has? obj base-floor-protect-count))
              (.@ obj base-floor-protect-count))
             ((and (eq? slot-sym 'semantic-neighbor-weight-q16) (.has? obj semantic-neighbor-weight-q16))
              (.@ obj semantic-neighbor-weight-q16))
             (else fallback))))
    (if (fixnum? v) (:- v :fixnum) fallback)))

(def (%opt-slot-bool obj slot-sym (fallback : :boolean)) => :boolean
  (let ((v (cond
             ((and (eq? slot-sym 'warm-replace-blind-wiring?) (.has? obj warm-replace-blind-wiring?))
              (.@ obj warm-replace-blind-wiring?))
             ((and (eq? slot-sym 'lazy-dynamic-expand?) (.has? obj lazy-dynamic-expand?))
              (.@ obj lazy-dynamic-expand?))
             ((and (eq? slot-sym 'lazy-auto-remove?) (.has? obj lazy-auto-remove?))
              (.@ obj lazy-auto-remove?))
             ((and (eq? slot-sym 'sediment-persist-enabled?) (.has? obj sediment-persist-enabled?))
              (.@ obj sediment-persist-enabled?))
             (else fallback))))
    (and v #t)))

(def (nd11-resolve-base-partition policy (cap-per-layer : :fixnum)) => nd11-base-partition
  (let* ((c    (fxmax 0 cap-per-layer))
         (r    (%opt-slot-fx policy 'base-core-ratio-q16 26214))
         (md   (%opt-slot-fx policy 'min-dynamic-slots 12))
         (rf   (%opt-slot-fx policy 'base-floor-protect-count 4))
         (sw   (fxmin +nd11-q16-one+ (fxmax 0 (%opt-slot-fx policy 'semantic-neighbor-weight-q16 20480))))
         (bcap (nd11-base-core-cap c r md))
         (dcap (fx- c bcap))
         (fanc (nd11-floor-anchor-count bcap rf)))
    (make-nd11-base-partition
      c bcap dcap fanc sw
      (%opt-slot-bool policy 'warm-replace-blind-wiring? #t)
      (%opt-slot-bool policy 'lazy-dynamic-expand? #t)
      (%opt-slot-bool policy 'lazy-auto-remove? #t)
      (%opt-slot-bool policy 'sediment-persist-enabled? #t))))

;; Bit-identical to Lean 4 `nd11WarmBaseCoreAdmissible`.
(def (nd11-warm-base-core-admissible?
       (n-layers : :fixnum) (cap-per-layer : :fixnum)
       (base-cap : :fixnum) (target-count : :fixnum)
       (advise-slices : :fixnum) (blind-whole-file-wiring? : :boolean)) => :boolean
  (and (not blind-whole-file-wiring?)
       (fx>= n-layers 0) (fx>= cap-per-layer 0)
       (fx>= base-cap 0) (fx<= base-cap cap-per-layer)
       (fx>= target-count 0) (fx<= target-count base-cap)
       (fx>= advise-slices 0) (fx<= advise-slices (fx* 2 (fx* n-layers target-count)))))

;; ============================================================================
;; 3. `ND-11c`: Stratified `:gerbil-ascent` Eviction & Semantic Neighbor Fence
;; ============================================================================

;; Bit-identical to Lean 4 `nd11AscentMustPin`, `nd11AscentCausalActive`, `nd11AscentSafeEvict`.
(def (nd11-ascent-must-pin? (is-floor? : :boolean) (is-pinned? : :boolean)) => :boolean
  (or is-floor? is-pinned?))

(def (nd11-ascent-causal-active? (in-active-reach? : :boolean) (in-retracted-cone? : :boolean)) => :boolean
  (and in-active-reach? (not in-retracted-cone?)))

(def (nd11-ascent-safe-evict?
       (is-expert-node? : :boolean) (is-floor? : :boolean) (is-pinned? : :boolean)
       (in-active-reach? : :boolean) (in-retracted-cone? : :boolean)) => :boolean
  (and is-expert-node?
       (not (nd11-ascent-must-pin? is-floor? is-pinned?))
       (not (nd11-ascent-causal-active? in-active-reach? in-retracted-cone?))))

;; Bit-identical to Lean 4 `nd11ExplicitRemoveAdmissible`.
(def (nd11-explicit-remove-admissible?
       (slot-idx : :fixnum) (base-cap : :fixnum) (cap-per-layer : :fixnum) (live-slots : :fixnum)
       (is-floor? : :boolean) (is-pinned? : :boolean)
       (in-active-reach? : :boolean) (in-retracted-cone? : :boolean)
       (slot-last-gpu-epoch : :fixnum) (completed-epoch : :fixnum)
       (slot-pinned-wave-epoch : :fixnum) (next-wave-epoch : :fixnum)) => :boolean
  (and (fx>= slot-idx base-cap)
       (fx< slot-idx cap-per-layer)
       (fx> live-slots 0)
       (nd11-ascent-safe-evict? #t is-floor? is-pinned? in-active-reach? in-retracted-cone?)
       (fx<= slot-last-gpu-epoch completed-epoch)
       (fx< slot-pinned-wave-epoch next-wave-epoch)))

;; Bit-identical to Lean 4 `nd11PostRemoveLiveSlots`.
(def (nd11-post-remove-live-slots (live-slots : :fixnum) (admitted? : :boolean)) => :fixnum
  (if (and admitted? (fx> live-slots 0)) (fx- live-slots 1) (fxmax 0 live-slots)))

;; Bit-identical to Lean 4 `nd11SemanticNeighborAdmissible`.
(def (nd11-semantic-neighbor-admissible?
       (edge-kind-code : :fixnum) (is-tag-sibling? : :boolean)
       (target-shadowed? : :boolean) (target-external-defeat? : :boolean)
       (src-tenant : :integer) (dst-tenant : :integer)
       (src-epoch : :fixnum) (live-epoch : :fixnum)
       (stale-in-cut : :fixnum)) => :boolean
  (and (or is-tag-sibling?
           (fx= edge-kind-code +nd11-edge-depends-on+)
           (fx= edge-kind-code +nd11-edge-supports+)
           (fx= edge-kind-code +nd11-edge-mitigates+))
       (not target-shadowed?)
       (not target-external-defeat?)
       (= src-tenant dst-tenant)
       (fx= src-epoch live-epoch)
       (fx= stale-in-cut 0)))

;; ============================================================================
;; 4. `ND-11d` / `ND-11e`: Adaptive Budget, Same-Cut Hysteresis & Sediment Fence
;; ============================================================================

;; Bit-identical to Lean 4 `nd11AdaptiveLayerSwapCap`.
(def (nd11-adaptive-layer-swap-cap
       (layer-misses : :fixnum) (total-misses : :fixnum)
       (rem-budget : :fixnum) (dswap-cap : :fixnum)) => :fixnum
  (cond
    ((or (fx<= dswap-cap 0) (fx<= rem-budget 0)) 0)
    ((fx<= total-misses 0) (fxmin dswap-cap rem-budget))
    ((fx<= layer-misses 0) 0)
    (else
     (let ((prop (fxquotient (fx+ (fx* rem-budget layer-misses) (fx- total-misses 1))
                             total-misses)))
       (fxmin dswap-cap (fxmin rem-budget (fxmax 1 prop)))))))

;; Bit-identical to Lean 4 `nd11SameCutNoopSkip`.
(def (nd11-same-cut-noop-skip?
       (prev-cut : :integer) (cur-cut : :integer)
       (prev-epoch : :fixnum) (cur-epoch : :fixnum)
       (prev-branch : :fixnum) (cur-branch : :fixnum)
       (prev-demand : :fixnum) (cur-demand : :fixnum)
       (prev-policy-gen : :fixnum) (cur-policy-gen : :fixnum)
       (prev-overlay-gen : :fixnum) (cur-overlay-gen : :fixnum)) => :boolean
  (and (not (= cur-cut 0))
       (= prev-cut cur-cut)
       (fx= prev-epoch cur-epoch)
       (fx= prev-branch cur-branch)
       (fx<= cur-demand prev-demand)
       (fx= prev-policy-gen cur-policy-gen)
       (fx= prev-overlay-gen cur-overlay-gen)))

;; Bit-identical to Lean 4 `nd11SedimentLoadAdmissible`.
(def (nd11-sediment-load-admissible?
       (file-schema : :fixnum) (file-model-digest : :integer) (req-model-digest : :integer)
       (file-layers : :fixnum) (req-layers : :fixnum)
       (file-experts : :fixnum) (req-experts : :fixnum)
       (is-base-core? : :boolean)
       (file-tenant : :integer) (req-tenant : :integer)
       (file-epoch : :fixnum) (live-epoch : :fixnum)
       (file-branch : :fixnum) (req-branch : :fixnum)) => :boolean
  (and (fx= file-schema +nd11-sediment-schema-ver+)
       (not (= file-model-digest 0))
       (= file-model-digest req-model-digest)
       (fx= file-layers req-layers)
       (fx= file-experts req-experts)
       (or is-base-core?
           (and (= file-tenant req-tenant)
                (fx= file-epoch live-epoch)
                (fx= file-branch req-branch)))))

;; Bit-identical to Lean 4 `nd11SliceByteOff`.
(def (nd11-slice-byte-off (base-off : :integer) (eid : :fixnum) (stride : :integer)) => :integer
  (+ base-off (* eid stride)))
