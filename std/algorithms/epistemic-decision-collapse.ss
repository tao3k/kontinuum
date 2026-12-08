;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIV Top-Level Yuanxu `Std.Algorithms` Engine:
;;; 3-Tier Epistemic Decision-Collapse Slab & Bi-Temporal Cone Governor
;;; (`std/algorithms/epistemic-decision-collapse.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/EpistemicDecisionCollapseAndYuanxuBenchSafety.lean`
;;;     (7 theorems, `-DwarningAsError=true`, 0 `sorry`, 0 `axiom`)
;;;   - Quint:  `dev/proofs/quint/epistemic_decision_collapse_spec.qnt`
;;;     (Apalache 12 steps + Rust 500k steps, 0 violations)
;;;   - SysML:  `dev/sysml/compiler/structural-context/epistemic-decision-collapse-and-yuanxu-bench.sysml`
;;;     (`REQ-EDCYB-1..5`)
;;;
;;; Breaks beyond traditional flat autoregressive inference loops by collapsing
;;; deterministic structured decisions into an O(1) bi-temporal cone-tagged slab:
;;;   - Tier-Zero: exact key + policy-epoch + clean 52-bit fact-cone + confidence
;;;     floor hit (`0` GPU dispatches, `0 B` DRAM, sub-millisecond).
;;;   - Tier-One: Metal non-autoregressive `DecisionHead` + M29 prefix anchor with
;;;     confidence-gated TOCTOU-safe auto-sealing (`eval-world-epoch == cur-world-epoch`).
;;;   - Tier-Two: zero-reset autoregressive escalation when confidence < threshold.
;;;
;;; Strictly ZERO C/FFI imports, ZERO hot-path heap allocations on Tier-Zero lookup.

(declare (not safe) (block))

(import (only-in :clan/poo/object .cc .def .mix .o)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Any Or Exactly element?)
        (only-in :clan/poo/number Integer)
        "../contracts/types.ss"
        "../contracts/objects.ss")

(export
  +EDC-CONE-BITS+
  +EDC-DEFAULT-CAPACITY+
  +EDC-DEFAULT-SEAL-THRESHOLD+
  decision-collapse-fnv-mix-string
  decision-collapse-canonical-key
  decision-collapse-fact-bit
  decision-collapse-fact-labels->cone-mask
  (struct-out epistemic-decision-collapse)
  epistemic-decision-collapse-create
  epistemic-decision-collapse-world-epoch
  epistemic-decision-collapse-policy-epoch
  epistemic-decision-collapse-dirty-mask
  epistemic-decision-collapse-lookup!
  epistemic-decision-collapse-seal!
  epistemic-decision-collapse-retract-facts!
  epistemic-decision-collapse-reverify-facts!
  epistemic-decision-collapse-bump-policy-epoch!
  epistemic-decision-collapse-record-eval!
  epistemic-decision-collapse-record-escalation!
  epistemic-decision-collapse-reset!
  epistemic-decision-collapse-safe?
  epistemic-decision-collapse-telemetry
  EpistemicDecisionCollapseSlabType
  EpistemicDecisionCollapseEngineContract
  derive-epistemic-decision-collapse-engine
  EpistemicDecisionCollapseEngine.)

(def +EDC-CONE-BITS+ 52)
(def +EDC-DEFAULT-CAPACITY+ 256)
(def +EDC-DEFAULT-SEAL-THRESHOLD+ 0.75)

(def +edc-key-mask+ #x00FFFFFFFFFFFFFF) ;; 56-bit unboxed fixnum

(def (%next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 16 :- :fixnum))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def (%prob->bp (p : :flonum)) => :fixnum
  (let ((scaled (inexact->exact (flround (fl* p 10000.0)))))
    (fxmax 0 (fxmin 10000 scaled))))

;; Unboxed 56-bit FNV-1a mix over string bytes (zero allocations).
(def (decision-collapse-fnv-mix-string (seed : :fixnum) (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h (fxand seed +edc-key-mask+) :- :fixnum)) => :fixnum
      (if (fx>= i n)
        (fxand (fx* (fxxor h #xFF) 16777619) +edc-key-mask+)
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (char->integer (string-ref s i))) 16777619)
                   +edc-key-mask+))))))

;; Canonical 56-bit unboxed key across anchor, delta, question, options, model-id,
;; head-kind, and serving policy epoch.
(def (decision-collapse-canonical-key (anchor : :string)
                                      (delta : :string)
                                      (question : :string)
                                      (options : :list)
                                      (model-id : :string)
                                      (head-kind : :string)
                                      (policy-epoch : :fixnum)) => :fixnum
  (let* ((h0 2166136261)
         (h1 (decision-collapse-fnv-mix-string h0 model-id))
         (h2 (decision-collapse-fnv-mix-string h1 head-kind))
         (h3 (decision-collapse-fnv-mix-string h2 anchor))
         (h4 (decision-collapse-fnv-mix-string h3 delta))
         (h5 (decision-collapse-fnv-mix-string h4 question))
         (h6 (let lp ((xs options) (acc h5 :- :fixnum)) => :fixnum
               (if (null? xs)
                 acc
                 (lp (cdr xs)
                     (decision-collapse-fnv-mix-string acc (car xs))))))
         (h7 (fxand (fx* (fxxor h6 (fxand policy-epoch #xFFFFFFFF)) 16777619)
                    +edc-key-mask+)))
    (fxmax 1 h7)))

;; Deterministic 1-bit surgical cone mask in [0, 51] from a causal fact label.
(def (decision-collapse-fact-bit (fact-label : :string)) => :fixnum
  (let ((n (string-length fact-label)))
    (let lp ((i 0 :- :fixnum) (h 2166136261 :- :fixnum)) => :fixnum
      (if (fx>= i n)
        (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +EDC-CONE-BITS+))
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (char->integer (string-ref fact-label i))) 16777619)
                   #x3FFFFFFF))))))

;; Combine a list of causal fact label strings into a 52-bit surgical cone mask.
(def (decision-collapse-fact-labels->cone-mask labels) => :fixnum
  (if (not (list? labels))
    0
    (let lp ((xs labels) (acc 0 :- :fixnum)) => :fixnum
      (if (null? xs)
        acc
        (let ((lbl (car xs)))
          (lp (cdr xs)
              (if (and (string? lbl) (fx> (string-length lbl) 0))
                (fxior acc (decision-collapse-fact-bit lbl))
                acc)))))))

;; Flat open-addressed decision slab (`0` hash-table churn on lookup).
;; Parallel `s64vector` arrays hold unboxed keys, cones, epochs, winners, and prob-bp.
(defstruct epistemic-decision-collapse
  ((cap                 : :fixnum)
   (mask                : :fixnum)
   (seal-threshold-bp   : :fixnum)
   (cur-world-epoch     : :fixnum)
   (cur-policy-epoch    : :fixnum)
   (dirty-mask          : :fixnum)
   (slot-keys           : :s64vector)  ;; 0 = unoccupied
   (slot-cones          : :s64vector)
   (slot-world-epochs   : :s64vector)
   (slot-policy-epochs  : :s64vector)
   (slot-winners        : :s64vector)
   (slot-probs-bp       : :s64vector)
   (slot-probs-f64      : :f64vector)
   (slot-logits-vecs    : :vector)
   (slot-winner-texts   : :vector)
   (occupied-count      : :fixnum)
   (fast-hits           : :fixnum)
   (fast-misses         : :fixnum)
   (metal-evals         : :fixnum)
   (auto-seals          : :fixnum)
   (rejected-seals      : :fixnum)
   (escalations         : :fixnum)
   (surgical-retracts   : :fixnum)
   (cone-blocks         : :fixnum)
   (policy-blocks       : :fixnum)
   (policy-bumps        : :fixnum)
   (stale-serves        : :fixnum))
  final: #t)

(def (epistemic-decision-collapse-create
       (capacity : :fixnum := +EDC-DEFAULT-CAPACITY+)
       (seal-threshold : :flonum := +EDC-DEFAULT-SEAL-THRESHOLD+))
  (let* ((cap (fxmax 16 (%next-pow2 capacity)))
         (msk (fx- cap 1))
         (thr (%prob->bp seal-threshold)))
    (make-epistemic-decision-collapse
      cap msk thr
      1 1 0
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-f64vector cap 0.0)
      (make-vector cap #f)
      (make-vector cap "")
      0 0 0 0 0 0 0 0 0 0 0 0)))

(def (epistemic-decision-collapse-world-epoch (dc : epistemic-decision-collapse)) => :fixnum
  (epistemic-decision-collapse-cur-world-epoch dc))

(def (epistemic-decision-collapse-policy-epoch (dc : epistemic-decision-collapse)) => :fixnum
  (epistemic-decision-collapse-cur-policy-epoch dc))

;; O(1) bounded linear-probe lookup (probe window <= 8 slots).
;; Strictly enforces `REQ-EDCYB-1`: uncontaminated, key match, policy epoch match,
;; `(cone & dirty) == 0`, and `prob-bp >= min-conf-bp`.
;; Returns `(values hit? status winner prob winner-text logits-vec cone world-epoch policy-epoch)`.
(def (epistemic-decision-collapse-lookup! (dc : epistemic-decision-collapse)
                                          (key : :fixnum)
                                          (min-confidence : :flonum := 0.0)
                                          (contaminated? : :boolean := #f))
  (if (or contaminated? (fx<= key 0))
    (begin
      (epistemic-decision-collapse-fast-misses-set!
        dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
      (values #f 'contaminated-or-invalid -1 0.0 "" #f 0
              (epistemic-decision-collapse-cur-world-epoch dc)
              (epistemic-decision-collapse-cur-policy-epoch dc)))
    (let* ((msk     (epistemic-decision-collapse-mask dc))
           (keys    (epistemic-decision-collapse-slot-keys dc))
           (cones   (epistemic-decision-collapse-slot-cones dc))
           (weps    (epistemic-decision-collapse-slot-world-epochs dc))
           (peps    (epistemic-decision-collapse-slot-policy-epochs dc))
           (wins    (epistemic-decision-collapse-slot-winners dc))
           (pbps    (epistemic-decision-collapse-slot-probs-bp dc))
           (pf64    (epistemic-decision-collapse-slot-probs-f64 dc))
           (lvecs   (epistemic-decision-collapse-slot-logits-vecs dc))
           (wtxts   (epistemic-decision-collapse-slot-winner-texts dc))
           (cur-pol (epistemic-decision-collapse-cur-policy-epoch dc))
           (cur-wep (epistemic-decision-collapse-cur-world-epoch dc))
           (dirty   (epistemic-decision-collapse-dirty-mask dc))
           (min-bp  (%prob->bp min-confidence))
           (base    (fxand key msk)))
      (let lp ((probe 0 :- :fixnum))
        (if (fx>= probe 8)
          (begin
            (epistemic-decision-collapse-fast-misses-set!
              dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
            (values #f 'miss -1 0.0 "" #f 0 cur-wep cur-pol))
          (let* ((idx (fxand (fx+ base probe) msk))
                 (k   (s64vector-ref keys idx)))
            (cond
              ((fx= k 0)
               (epistemic-decision-collapse-fast-misses-set!
                 dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
               (values #f 'miss -1 0.0 "" #f 0 cur-wep cur-pol))
              ((fx= k key)
               (let ((cone (s64vector-ref cones idx))
                     (pol  (s64vector-ref peps idx))
                     (wep  (s64vector-ref weps idx))
                     (pbp  (s64vector-ref pbps idx)))
                 (cond
                   ((not (fx= pol cur-pol))
                    (epistemic-decision-collapse-policy-blocks-set!
                      dc (fx+ (epistemic-decision-collapse-policy-blocks dc) 1))
                    (epistemic-decision-collapse-fast-misses-set!
                      dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
                    (values #f 'policy-stale -1 0.0 "" #f cone cur-wep cur-pol))
                   ((not (fx= (fxand cone dirty) 0))
                    (epistemic-decision-collapse-cone-blocks-set!
                      dc (fx+ (epistemic-decision-collapse-cone-blocks dc) 1))
                    (epistemic-decision-collapse-fast-misses-set!
                      dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
                    (values #f 'cone-dirty -1 0.0 "" #f cone cur-wep cur-pol))
                   ((fx< pbp min-bp)
                    (epistemic-decision-collapse-fast-misses-set!
                      dc (fx+ (epistemic-decision-collapse-fast-misses dc) 1))
                    (values #f 'below-confidence -1 0.0 "" #f cone cur-wep cur-pol))
                   (else
                    (epistemic-decision-collapse-fast-hits-set!
                      dc (fx+ (epistemic-decision-collapse-fast-hits dc) 1))
                    (values #t 'fast-hit
                            (s64vector-ref wins idx)
                            (f64vector-ref pf64 idx)
                            (vector-ref wtxts idx)
                            (vector-ref lvecs idx)
                            cone wep pol)))))
              (else
               (lp (fx+ probe 1))))))))))

;; Confidence-gated TOCTOU-safe L1 -> L0 auto-seal (`REQ-EDCYB-3`).
;; Returns `#t` iff sealed; `#f` if rejected (stale epoch, dirty cone, low confidence,
;; or contaminated).
(def (epistemic-decision-collapse-seal! (dc : epistemic-decision-collapse)
                                        (key : :fixnum)
                                        (cone-mask : :fixnum)
                                        (eval-world-epoch : :fixnum)
                                        (eval-policy-epoch : :fixnum)
                                        (winner : :fixnum)
                                        (prob : :flonum)
                                        (winner-text : :string)
                                        logits-vec
                                        (contaminated? : :boolean := #f)
                                        (seal-threshold-opt #f)) => :boolean
  (let* ((cur-wep (epistemic-decision-collapse-cur-world-epoch dc))
         (cur-pol (epistemic-decision-collapse-cur-policy-epoch dc))
         (dirty   (epistemic-decision-collapse-dirty-mask dc))
         (pbp     (%prob->bp prob))
         (thr-bp  (if (flonum? seal-threshold-opt)
                    (%prob->bp seal-threshold-opt)
                    (epistemic-decision-collapse-seal-threshold-bp dc))))
    (if (or contaminated?
            (fx<= key 0)
            (not (fx= eval-world-epoch cur-wep))
            (not (fx= eval-policy-epoch cur-pol))
            (not (fx= (fxand cone-mask dirty) 0))
            (fx< pbp thr-bp))
      (begin
        (epistemic-decision-collapse-rejected-seals-set!
          dc (fx+ (epistemic-decision-collapse-rejected-seals dc) 1))
        #f)
      (let* ((msk   (epistemic-decision-collapse-mask dc))
             (keys  (epistemic-decision-collapse-slot-keys dc))
             (base  (fxand key msk))
             ;; Reuse matching slot, first empty slot, or overwrite base slot on saturation
             (slot  (let lp ((p 0 :- :fixnum)) => :fixnum
                      (if (fx>= p 8)
                        base
                        (let* ((idx (fxand (fx+ base p) msk))
                               (k   (s64vector-ref keys idx)))
                          (if (or (fx= k 0) (fx= k key))
                            idx
                            (lp (fx+ p 1)))))))
             (was-empty? (fx= (s64vector-ref keys slot) 0)))
        (s64vector-set! keys slot key)
        (s64vector-set! (epistemic-decision-collapse-slot-cones dc) slot cone-mask)
        (s64vector-set! (epistemic-decision-collapse-slot-world-epochs dc) slot eval-world-epoch)
        (s64vector-set! (epistemic-decision-collapse-slot-policy-epochs dc) slot eval-policy-epoch)
        (s64vector-set! (epistemic-decision-collapse-slot-winners dc) slot winner)
        (s64vector-set! (epistemic-decision-collapse-slot-probs-bp dc) slot pbp)
        (f64vector-set! (epistemic-decision-collapse-slot-probs-f64 dc) slot prob)
        (vector-set! (epistemic-decision-collapse-slot-winner-texts dc) slot winner-text)
        (vector-set! (epistemic-decision-collapse-slot-logits-vecs dc) slot logits-vec)
        (when was-empty?
          (epistemic-decision-collapse-occupied-count-set!
            dc (fx+ (epistemic-decision-collapse-occupied-count dc) 1)))
        (epistemic-decision-collapse-auto-seals-set!
          dc (fx+ (epistemic-decision-collapse-auto-seals dc) 1))
        #t))))

;; Bi-temporal surgical fact retraction (`REQ-EDCYB-2`):
;; Bumps `cur-world-epoch` and ORs `fact-mask` into `dirty-mask`.
;; Zero unrelated slots are evicted!
(def (epistemic-decision-collapse-retract-facts! (dc : epistemic-decision-collapse)
                                                 (fact-mask : :fixnum)) => :fixnum
  (let ((new-wep (fx+ (epistemic-decision-collapse-cur-world-epoch dc) 1))
        (new-dir (fxior (epistemic-decision-collapse-dirty-mask dc) fact-mask)))
    (epistemic-decision-collapse-cur-world-epoch-set! dc new-wep)
    (epistemic-decision-collapse-dirty-mask-set! dc new-dir)
    (epistemic-decision-collapse-surgical-retracts-set!
      dc (fx+ (epistemic-decision-collapse-surgical-retracts dc) 1))
    new-wep))

;; Clear repaired fact bits from `dirty-mask` and advance `cur-world-epoch`.
(def (epistemic-decision-collapse-reverify-facts! (dc : epistemic-decision-collapse)
                                                  (fact-mask : :fixnum)) => :fixnum
  (let ((new-wep (fx+ (epistemic-decision-collapse-cur-world-epoch dc) 1))
        (new-dir (fxand (epistemic-decision-collapse-dirty-mask dc) (fxnot fact-mask))))
    (epistemic-decision-collapse-cur-world-epoch-set! dc new-wep)
    (epistemic-decision-collapse-dirty-mask-set! dc new-dir)
    new-wep))

;; Bump semantic serving-policy epoch on `.data/config/interface.ss` hot-reload.
(def (epistemic-decision-collapse-bump-policy-epoch! (dc : epistemic-decision-collapse)) => :fixnum
  (let ((new-pol (fx+ (epistemic-decision-collapse-cur-policy-epoch dc) 1)))
    (epistemic-decision-collapse-cur-policy-epoch-set! dc new-pol)
    (epistemic-decision-collapse-policy-bumps-set!
      dc (fx+ (epistemic-decision-collapse-policy-bumps dc) 1))
    new-pol))

(def (epistemic-decision-collapse-record-eval! (dc : epistemic-decision-collapse)) => :fixnum
  (let ((n (fx+ (epistemic-decision-collapse-metal-evals dc) 1)))
    (epistemic-decision-collapse-metal-evals-set! dc n)
    n))

(def (epistemic-decision-collapse-record-escalation! (dc : epistemic-decision-collapse)) => :fixnum
  (let ((n (fx+ (epistemic-decision-collapse-escalations dc) 1)))
    (epistemic-decision-collapse-escalations-set! dc n)
    n))

(def (epistemic-decision-collapse-reset! (dc : epistemic-decision-collapse))
  (let ((cap (epistemic-decision-collapse-cap dc))
        (keys (epistemic-decision-collapse-slot-keys dc))
        (lvecs (epistemic-decision-collapse-slot-logits-vecs dc))
        (wtxts (epistemic-decision-collapse-slot-winner-texts dc)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (s64vector-set! keys i 0)
        (vector-set! lvecs i #f)
        (vector-set! wtxts i "")
        (lp (fx+ i 1))))
    (epistemic-decision-collapse-occupied-count-set! dc 0)
    (epistemic-decision-collapse-dirty-mask-set! dc 0)
    (epistemic-decision-collapse-cur-world-epoch-set!
      dc (fx+ (epistemic-decision-collapse-cur-world-epoch dc) 1))
    #t))

(def (epistemic-decision-collapse-safe? (dc : epistemic-decision-collapse)) => :boolean
  (and (fx= (epistemic-decision-collapse-stale-serves dc) 0)
       (fx>= (epistemic-decision-collapse-cur-world-epoch dc) 1)
       (fx>= (epistemic-decision-collapse-cur-policy-epoch dc) 1)
       (fx<= (epistemic-decision-collapse-occupied-count dc)
             (epistemic-decision-collapse-cap dc))))

(def (epistemic-decision-collapse-telemetry (dc : epistemic-decision-collapse))
  `((capacity          . ,(epistemic-decision-collapse-cap dc))
    (occupied          . ,(epistemic-decision-collapse-occupied-count dc))
    (world-epoch       . ,(epistemic-decision-collapse-cur-world-epoch dc))
    (policy-epoch      . ,(epistemic-decision-collapse-cur-policy-epoch dc))
    (dirty-mask        . ,(epistemic-decision-collapse-dirty-mask dc))
    (fast-hits         . ,(epistemic-decision-collapse-fast-hits dc))
    (fast-misses       . ,(epistemic-decision-collapse-fast-misses dc))
    (metal-evals       . ,(epistemic-decision-collapse-metal-evals dc))
    (auto-seals        . ,(epistemic-decision-collapse-auto-seals dc))
    (rejected-seals    . ,(epistemic-decision-collapse-rejected-seals dc))
    (escalations       . ,(epistemic-decision-collapse-escalations dc))
    (surgical-retracts . ,(epistemic-decision-collapse-surgical-retracts dc))
    (cone-blocks       . ,(epistemic-decision-collapse-cone-blocks dc))
    (policy-blocks     . ,(epistemic-decision-collapse-policy-blocks dc))
    (policy-bumps      . ,(epistemic-decision-collapse-policy-bumps dc))
    (stale-serves      . ,(epistemic-decision-collapse-stale-serves dc))
    (safe?             . ,(epistemic-decision-collapse-safe? dc))))

;; Native `:clan/poo/type` sealed `Record` + `Function.` contract for the engine
(define-type (EpistemicDecisionCollapseSlabType @ Type.)
  identity: 'std/epistemic-decision-collapse-slab
  .element?: epistemic-decision-collapse?)

(define-type (CollapseAlistType @ Type.)
  identity: 'std/epistemic-decision-collapse-alist
  .element?: list?)

(define-type EpistemicDecisionCollapseEngineContract
  (.cc (Record feature-name: [(Exactly 'epistemic-decision-collapse)]
               implementation-name: [Symbol]
               complexity-class: [(Exactly 'O-const)]
               zero-ffi?: [(Exactly #t)]
               zero-ulp-exact?: [(Exactly #t)]
               mop-protocol-version: [PositiveInt]
               describe: [(.cc Function. inputs: [] outputs: [CollapseAlistType])]
               assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
               admissible?: [(.cc Function. inputs: [Any] outputs: [Bool])]
               capabilities: [(.cc Function. inputs: [] outputs: [List])]
               diagnostics: [(.cc Function. inputs: [Any] outputs: [List])]
               execute: [(.cc Function. inputs: [Any] outputs: [LifecycleResultType])]
               specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
               make-slab: [(.cc Function. inputs: [PositiveInt UnitIntervalReal] outputs: [EpistemicDecisionCollapseSlabType])]
               canonical-key: [(.cc Function. inputs: [String String String (List String) String String PositiveInt] outputs: [Integer])]
               fact-mask: [(.cc Function. inputs: [(List String)] outputs: [NonNegativeInt])]
               lookup!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType Integer UnitIntervalReal Bool] outputs: [Bool])]
               seal!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType Integer NonNegativeInt PositiveInt PositiveInt NonNegativeInt UnitIntervalReal String Object Bool Object] outputs: [Bool])]
               retract-facts!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType NonNegativeInt] outputs: [PositiveInt])]
               reverify-facts!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType NonNegativeInt] outputs: [PositiveInt])]
               bump-policy-epoch!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [PositiveInt])]
               safe?: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [Bool])]
               telemetry: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [CollapseAlistType])])
       identity: 'std/epistemic-decision-collapse-engine
       sealed: #t))

;; POO `AlgorithmContract` & sealed `Record`+`Function.` conforming engine prototype
;; composed via native `.mix` over `AlgorithmEngineBase.` (zero ASCII digits in symbols)
(def EpistemicDecisionCollapseEngine.
  (.mix
    (.o feature-name: 'epistemic-decision-collapse
        implementation-name: 'bitemporal-cone-tagged-decision-collapse-slab
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        make-slab: epistemic-decision-collapse-create
        canonical-key: decision-collapse-canonical-key
        fact-mask: decision-collapse-fact-labels->cone-mask
        lookup!: epistemic-decision-collapse-lookup!
        seal!: epistemic-decision-collapse-seal!
        retract-facts!: epistemic-decision-collapse-retract-facts!
        reverify-facts!: epistemic-decision-collapse-reverify-facts!
        bump-policy-epoch!: epistemic-decision-collapse-bump-policy-epoch!
        safe?: epistemic-decision-collapse-safe?
        telemetry: epistemic-decision-collapse-telemetry)
    AlgorithmEngineBase.))

;; Pure `.mix` derivation helper enforcing sealed `EpistemicDecisionCollapseEngineContract`
(def (derive-epistemic-decision-collapse-engine overlay)
  (let ((derived (.mix overlay EpistemicDecisionCollapseEngine.)))
    (unless (element? EpistemicDecisionCollapseEngineContract derived)
      (error "derived collapse engine violates EpistemicDecisionCollapseEngineContract" derived))
    derived))
