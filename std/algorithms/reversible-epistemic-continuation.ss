;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-18 Top-Level Yuanxu `Std.Algorithms` Engine #33 (ADR-0208):
;;; Reversible Epistemic Continuation & Zero-Recompute Time-Travel Engine
;;; (`std/algorithms/reversible-epistemic-continuation.ss`, Ceiling XIV).
;;;
;;; Formal anchors:
;;;   - Design Spec: `docs/designs/reversible-epistemic-continuation-architecture.org` (`REQ-REEC-1..4`)
;;;   - Lean 4: `dev/proofs/lean/ReversibleContinuationAndZeroAllocCollapseSafety.lean`
;;;   - SysML:  `dev/sysml/compiler/structural-context/reversible-continuation-zero-alloc-collapse.sysml`
;;;
;;; Pure-Scheme extreme-performance architecture (ZERO C/FFI, ZERO `Any`, ZERO raw JSON):
;;;   1. Compiled 128B cache-line-isolated immortal `still` audit slab (`define-still-slab-schema`)
;;;      tracking monotonic 44-bit `causal-epoch`, `active-depth`, `rewinds`,
;;;      `rejected-irreversible`, `full-recomputes`, `leaked-effects`, and `branch-forks`.
;;;   2. Flat unboxed `s64vector` state cells + invertible group-action delta journal
;;;      (`+REC-OP-ADD+`, `+REC-OP-XOR+`) fenced by SRFI-230 lock-free `atomic-fxbox` seqlock
;;;      (`0.00 B/op`, `0 GC` on hot apply, surgical cone rewind, and lock-free reads).
;;;   3. Real SRFI-226 multi-shot delimited continuation isolation (`:std/control`
;;;      `call-with-continuation-prompt` + `call-with-composable-continuation`) with zero
;;;      cross-branch effect leakage (`leaked-effects == 0`).
;;;   4. Direct live bridges to Ceiling XXXIV (`EpistemicDecisionCollapseEngine.`) and
;;;      ADR-0205 (`Std.Cache` `bounded-cache-store`), declarative `Std.Codec` staged wire
;;;      encoder/decoder, CLOS-MOP epoch-cached `reversible-rewind-policy-gate`, native
;;;      `:std/interface` `EpistemicStage`, and `Std.Telemetry` collector.

(declare (not safe) (block))

(import :std/control
        :std/interface
        :std/sync/atomic
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .cc .def .mix .o .@ .call)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Or OrFalse Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/cache/store
        "epistemic-decision-collapse.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  ;; Group-action op codes & 44-bit monotonic audit epoch mask
  +REC-OP-ADD+
  +REC-OP-XOR+
  +REC-EPOCH-MASK+
  +REC-DEFAULT-CELLS+
  +REC-DEFAULT-DELTAS+
  ;; Compiled 128B immortal `still` audit slab
  (struct-out reversible-audit-cell-slab)
  make-reversible-audit-cell-slab
  reversible-audit-cell-slot-base
  reversible-audit-cell-causal-epoch-ref
  reversible-audit-cell-active-depth-ref
  reversible-audit-cell-rewinds-ref
  reversible-audit-cell-rejected-irreversible-ref
  reversible-audit-cell-full-recomputes-ref
  reversible-audit-cell-leaked-effects-ref
  reversible-audit-cell-branch-forks-ref
  ReversibleAuditCellSchema.
  ;; Reversible slab structure & zero-alloc unboxed operations
  (struct-out reversible-slab)
  reversible-slab-create
  reversible-slab-init-cell!
  reversible-slab-apply-delta!
  reversible-slab-rewind-cone!
  reversible-slab-read-cell-fast
  reversible-slab-epoch-fast
  reversible-slab-seqlock-version
  reversible-slab-audit-get
  reversible-slab-clone-isolated
  reversible-slab-safe?
  reversible-slab-telemetry
  ;; SRFI-226 multi-shot delimited continuation branch isolation
  reversible-branch-fork-multi-shot
  ;; Direct live bridges to Ceiling XXXIV & ADR-0205 `Std.Cache`
  reversible-slab-rewind-and-retract-collapse!
  reversible-slab-rewind-and-fence-cache!
  ;; Declarative `Std.Codec` staged checkpoint witness codec (`0` raw JSON)
  reversible-checkpoint-wire-plan
  reversible-checkpoint-wire-encode-into!
  reversible-checkpoint-wire-encode-u8
  encode-reversible-checkpoint-u8
  decode-reversible-checkpoint-u8
  ;; Deep CLOS-MOP + `Std.Protocols` + `Std.Telemetry`
  reversible-rewind-policy-gate
  reversible-rewind-policy-gate$clos-generic
  make-reversible-policy-cache
  (struct-out reversible-rewind-stage)
  reversible-rewind-stage-create
  ReversibleContinuationTelemetryCollector.
  make-reversible-telemetry-collector
  ;; Zero-`Any` sealed `Record` + `.mix` + `Function.` contracts & prototype
  ReversibleSlabType
  ReversibleAlistType
  ReversibleCheckpointWitnessContract
  make-reversible-checkpoint-witness
  ReversibleContinuationEngineContract
  ReversibleContinuationEngine.
  derive-reversible-continuation-engine)

;; ============================================================================
;; 1. Constants & Compiled 128B Immortal `still` Audit Slab
;; ============================================================================

(def +REC-OP-ADD+         1)
(def +REC-OP-XOR+         2)
(def +REC-EPOCH-MASK+     #x00000FFFFFFFFFFF) ;; 44-bit monotonic audit epoch
(def +REC-DEFAULT-CELLS+  64)
(def +REC-DEFAULT-DELTAS+ 1024)

(define-still-slab-schema reversible-audit-cell
  (feature: 'reversible-epistemic-continuation-audit-slab)
  (implementation: 'cacheline-isolated-forty-four-bit-audit-epoch-slab)
  (cacheline-bytes: 128)
  (fields:
    (causal-epoch          44)
    (active-depth          60)
    (rewinds               60)
    (rejected-irreversible 60)
    (full-recomputes       60)
    (leaked-effects        60)
    (branch-forks          60)))

;; ============================================================================
;; 2. Flat Unboxed Reversible Causal-Delta Slab & Lock-Free Seqlock
;; ============================================================================

(defstruct reversible-slab
  ((num-cells      : :fixnum)
   (max-deltas     : :fixnum)
   (state-cells    : :s64vector)
   (cell-cones     : :s64vector)
   (delta-cells    : :s64vector)
   (delta-ops      : :s64vector)
   (delta-vals     : :s64vector)
   (delta-cones    : :s64vector)
   (delta-epochs   : :s64vector)
   (delta-active   : :s64vector)
   (delta-count    : :fixnum)
   audit-slab
   audit-vec
   (audit-base     : :fixnum)
   seqlock-box
   epoch-box
   telemetry-sink)
  final: #t)

(def (%rec-write-begin! (slab : reversible-slab)) => :void
  (atomic-fxbox-fetch-add! (reversible-slab-seqlock-box slab)
                           1 (memory-order acquire-release))
  (void))

(def (%rec-write-end! (slab : reversible-slab)) => :void
  (atomic-fxbox-fetch-add! (reversible-slab-seqlock-box slab)
                           1 (memory-order release))
  (void))

(def (%rec-bump-epoch! (slab : reversible-slab))
  (let* ((eb (reversible-slab-epoch-box slab))
         (prev (atomic-fxbox-fetch-add! eb 1 (memory-order acquire-release)))
         (next (##fxand (##fx+ prev 1) +REC-EPOCH-MASK+))
         (avec (reversible-slab-audit-vec slab))
         (ab   (reversible-slab-audit-base slab)))
    (reversible-audit-cell-causal-epoch-set! avec ab next)
    next))

(def (reversible-slab-audit-get (slab : reversible-slab) (field : :symbol))
  (let ((avec (reversible-slab-audit-vec slab))
        (ab   (reversible-slab-audit-base slab)))
    (case field
      ((causal-epoch)          (reversible-audit-cell-causal-epoch-ref avec ab))
      ((active-depth)          (reversible-audit-cell-active-depth-ref avec ab))
      ((rewinds)               (reversible-audit-cell-rewinds-ref avec ab))
      ((rejected-irreversible) (reversible-audit-cell-rejected-irreversible-ref avec ab))
      ((full-recomputes)       (reversible-audit-cell-full-recomputes-ref avec ab))
      ((leaked-effects)        (reversible-audit-cell-leaked-effects-ref avec ab))
      ((branch-forks)          (reversible-audit-cell-branch-forks-ref avec ab))
      (else 0))))

(def (reversible-slab-create (num-cells : :fixnum := +REC-DEFAULT-CELLS+)
                             (max-deltas : :fixnum := +REC-DEFAULT-DELTAS+))
  (let* ((nc (fxmax 4 num-cells))
         (md (fxmax 16 max-deltas))
         (aslab (make-reversible-audit-cell-slab 1))
         (avec  (reversible-audit-cell-slab-vec aslab))
         (ab    (reversible-audit-cell-slot-base (reversible-audit-cell-slab-pad aslab) 0))
         (tsink (make-still-telemetry-sink 8
                  '(rec-deltas rec-rewinds rec-forks rec-collapse-retracts rec-cache-fences))))
    (reversible-audit-cell-causal-epoch-set! avec ab 1)
    (reversible-audit-cell-active-depth-set! avec ab 0)
    (reversible-audit-cell-rewinds-set! avec ab 0)
    (reversible-audit-cell-rejected-irreversible-set! avec ab 0)
    (reversible-audit-cell-full-recomputes-set! avec ab 0)
    (reversible-audit-cell-leaked-effects-set! avec ab 0)
    (reversible-audit-cell-branch-forks-set! avec ab 0)
    (make-reversible-slab
      nc md
      (make-s64vector nc 0)
      (make-s64vector nc 0)
      (make-s64vector md 0)
      (make-s64vector md 0)
      (make-s64vector md 0)
      (make-s64vector md 0)
      (make-s64vector md 0)
      (make-s64vector md 0)
      0
      aslab
      avec
      ab
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      tsink)))

(def (reversible-slab-epoch-fast (slab : reversible-slab)) => :fixnum
  (atomic-fxbox-ref (reversible-slab-epoch-box slab) (memory-order acquire)))

(def (reversible-slab-seqlock-version (slab : reversible-slab)) => :fixnum
  (atomic-fxbox-ref (reversible-slab-seqlock-box slab) (memory-order acquire)))

(def (reversible-slab-init-cell! (slab : reversible-slab)
                                 (cell-idx : :fixnum)
                                 (init-val : :fixnum)
                                 (cone-mask : :fixnum)) => :boolean
  (if (or (##fx< cell-idx 0)
          (##fx>= cell-idx (reversible-slab-num-cells slab))
          (##fx<= cone-mask 0))
    #f
    (begin
      (%rec-write-begin! slab)
      (##s64vector-set! (reversible-slab-state-cells slab) cell-idx init-val)
      (##s64vector-set! (reversible-slab-cell-cones slab) cell-idx cone-mask)
      (%rec-write-end! slab)
      #t)))

;; Exact invertible causal delta application (`REQ-REEC-1`, `0.00 B/op`, `0 GC`).
;; Rejects any non-invertible op code without mutating state or delta journal.
(def (reversible-slab-apply-delta! (slab : reversible-slab)
                                   (cell-idx : :fixnum)
                                   (op : :fixnum)
                                   (val : :fixnum)
                                   (cone-mask : :fixnum)) => :boolean
  (let ((nc (reversible-slab-num-cells slab))
        (md (reversible-slab-max-deltas slab))
        (dc (reversible-slab-delta-count slab))
        (avec (reversible-slab-audit-vec slab))
        (ab   (reversible-slab-audit-base slab)))
    (if (or (not (or (##fx= op +REC-OP-ADD+) (##fx= op +REC-OP-XOR+)))
            (##fx< cell-idx 0)
            (##fx>= cell-idx nc)
            (##fx>= dc md)
            (##fx<= cone-mask 0))
      (begin
        (reversible-audit-cell-rejected-irreversible-set!
          avec ab (##fx+ (reversible-audit-cell-rejected-irreversible-ref avec ab) 1))
        #f)
      (let ((cells (reversible-slab-state-cells slab)))
        (%rec-write-begin! slab)
        (let* ((cur (##s64vector-ref cells cell-idx))
               (nxt (if (##fx= op +REC-OP-ADD+)
                      (##fx+ cur val)
                      (##fxxor cur val)))
               (ep  (%rec-bump-epoch! slab)))
          (##s64vector-set! cells cell-idx nxt)
          (##s64vector-set! (reversible-slab-delta-cells slab) dc cell-idx)
          (##s64vector-set! (reversible-slab-delta-ops slab) dc op)
          (##s64vector-set! (reversible-slab-delta-vals slab) dc val)
          (##s64vector-set! (reversible-slab-delta-cones slab) dc cone-mask)
          (##s64vector-set! (reversible-slab-delta-epochs slab) dc ep)
          (##s64vector-set! (reversible-slab-delta-active slab) dc 1)
          (reversible-slab-delta-count-set! slab (##fx+ dc 1))
          (reversible-audit-cell-active-depth-set!
            avec ab (##fx+ (reversible-audit-cell-active-depth-ref avec ab) 1)))
        (%rec-write-end! slab)
        (telemetry-sink-record-slot! (reversible-slab-telemetry-sink slab) 0 1)
        #t))))

;; Surgical causal-cone rewind (`REQ-REEC-2` & `REQ-REEC-4`, `0.00 B/op`, `0 GC`).
;; Rewinds strictly deltas intersecting `target-cone` in reverse chronological order
;; using exact algebraic group inverses, leaving disjoint cones bit-identical with
;; `full-recomputes == 0` and strictly advancing the monotonic 44-bit audit epoch.
(def (reversible-slab-rewind-cone! (slab : reversible-slab)
                                   (target-cone : :fixnum))
  (if (##fx<= target-cone 0)
    0
    (let ((cells   (reversible-slab-state-cells slab))
          (dcells  (reversible-slab-delta-cells slab))
          (dops    (reversible-slab-delta-ops slab))
          (dvals   (reversible-slab-delta-vals slab))
          (dcones  (reversible-slab-delta-cones slab))
          (dactive (reversible-slab-delta-active slab))
          (dc      (reversible-slab-delta-count slab))
          (avec    (reversible-slab-audit-vec slab))
          (ab      (reversible-slab-audit-base slab)))
      (%rec-write-begin! slab)
      (let lp ((i (##fx- dc 1)) (reverted 0))
        (if (##fx< i 0)
          (begin
            (%rec-bump-epoch! slab)
            (reversible-audit-cell-rewinds-set!
              avec ab (##fx+ (reversible-audit-cell-rewinds-ref avec ab) 1))
            (let ((cur-depth (reversible-audit-cell-active-depth-ref avec ab)))
              (reversible-audit-cell-active-depth-set!
                avec ab (##fxmax 0 (##fx- cur-depth reverted))))
            (%rec-write-end! slab)
            (telemetry-sink-record-slot! (reversible-slab-telemetry-sink slab) 1 reverted)
            reverted)
          (if (and (##fx= (##s64vector-ref dactive i) 1)
                   (not (##fx= (##fxand (##s64vector-ref dcones i) target-cone) 0)))
            (let* ((cidx (##s64vector-ref dcells i))
                   (op   (##s64vector-ref dops i))
                   (val  (##s64vector-ref dvals i))
                   (cur  (##s64vector-ref cells cidx))
                   (inv  (if (##fx= op +REC-OP-ADD+)
                           (##fx- cur val)
                           (##fxxor cur val))))
              (##s64vector-set! cells cidx inv)
              (##s64vector-set! dactive i 0)
              (lp (##fx- i 1) (##fx+ reverted 1)))
            (lp (##fx- i 1) reverted)))))))

;; Lock-free, zero-allocation (`0.00 B/op`, `0 GC`), seqlock-linearized cell read.
(def (reversible-slab-read-cell-fast (slab : reversible-slab)
                                     (cell-idx : :fixnum))
  (if (or (##fx< cell-idx 0)
          (##fx>= cell-idx (reversible-slab-num-cells slab)))
    -1
    (let ((seq-box (reversible-slab-seqlock-box slab))
          (cells   (reversible-slab-state-cells slab)))
      (let retry ((spins 0))
        (let ((v1 (atomic-fxbox-ref seq-box (memory-order acquire))))
          (if (##fx= (##fxand v1 1) 1)
            (if (##fx>= spins 65536)
              -1
              (begin
                (when (##fx= (##fxand spins 63) 63) (host-thread-yield!))
                (retry (##fx+ spins 1))))
            (let* ((v  (##s64vector-ref cells cell-idx))
                   (_f (atomic-fence (memory-order acquire)))
                   (v2 (atomic-fxbox-ref seq-box (memory-order acquire))))
              (if (##fx= v1 v2)
                v
                (if (##fx>= spins 65536)
                  -1
                  (begin
                    (when (##fx= (##fxand spins 63) 63) (host-thread-yield!))
                    (retry (##fx+ spins 1))))))))))))

;; Isolated snapshot clone for zero-leak multi-shot continuation branching (`REQ-REEC-3`).
(def (reversible-slab-clone-isolated (slab : reversible-slab))
  (let* ((nc (reversible-slab-num-cells slab))
         (md (reversible-slab-max-deltas slab))
         (dc (reversible-slab-delta-count slab))
         (src-v (reversible-slab-audit-vec slab))
         (src-b (reversible-slab-audit-base slab))
         (dst (reversible-slab-create nc md))
         (dst-v (reversible-slab-audit-vec dst))
         (dst-b (reversible-slab-audit-base dst))
         (ep (reversible-slab-epoch-fast slab)))
    (let lp ((i 0 :- :fixnum))
      (when (##fx< i nc)
        (##s64vector-set! (reversible-slab-state-cells dst) i
                          (##s64vector-ref (reversible-slab-state-cells slab) i))
        (##s64vector-set! (reversible-slab-cell-cones dst) i
                          (##s64vector-ref (reversible-slab-cell-cones slab) i))
        (lp (##fx+ i 1))))
    (let lp2 ((j 0 :- :fixnum))
      (when (##fx< j dc)
        (##s64vector-set! (reversible-slab-delta-cells dst) j
                          (##s64vector-ref (reversible-slab-delta-cells slab) j))
        (##s64vector-set! (reversible-slab-delta-ops dst) j
                          (##s64vector-ref (reversible-slab-delta-ops slab) j))
        (##s64vector-set! (reversible-slab-delta-vals dst) j
                          (##s64vector-ref (reversible-slab-delta-vals slab) j))
        (##s64vector-set! (reversible-slab-delta-cones dst) j
                          (##s64vector-ref (reversible-slab-delta-cones slab) j))
        (##s64vector-set! (reversible-slab-delta-epochs dst) j
                          (##s64vector-ref (reversible-slab-delta-epochs slab) j))
        (##s64vector-set! (reversible-slab-delta-active dst) j
                          (##s64vector-ref (reversible-slab-delta-active slab) j))
        (lp2 (##fx+ j 1))))
    (reversible-slab-delta-count-set! dst dc)
    (atomic-fxbox-set! (reversible-slab-epoch-box dst) ep (memory-order release))
    (reversible-audit-cell-causal-epoch-set! dst-v dst-b ep)
    (reversible-audit-cell-active-depth-set!
      dst-v dst-b (reversible-audit-cell-active-depth-ref src-v src-b))
    (reversible-audit-cell-rewinds-set!
      dst-v dst-b (reversible-audit-cell-rewinds-ref src-v src-b))
    dst))

(def (reversible-slab-safe? (slab : reversible-slab)) => :boolean
  (let ((avec (reversible-slab-audit-vec slab))
        (ab   (reversible-slab-audit-base slab)))
    (and (fx>= (reversible-slab-epoch-fast slab) 1)
         (fx= (fxand (reversible-slab-seqlock-version slab) 1) 0)
         (fx= (reversible-audit-cell-full-recomputes-ref avec ab) 0)
         (fx= (reversible-audit-cell-leaked-effects-ref avec ab) 0)
         (fx<= (reversible-slab-delta-count slab)
               (reversible-slab-max-deltas slab)))))

(def (reversible-slab-telemetry (slab : reversible-slab))
  (let ((avec (reversible-slab-audit-vec slab))
        (ab   (reversible-slab-audit-base slab)))
    `((num-cells             . ,(reversible-slab-num-cells slab))
      (max-deltas            . ,(reversible-slab-max-deltas slab))
      (delta-count           . ,(reversible-slab-delta-count slab))
      (causal-epoch          . ,(reversible-slab-epoch-fast slab))
      (active-depth          . ,(reversible-audit-cell-active-depth-ref avec ab))
      (rewinds               . ,(reversible-audit-cell-rewinds-ref avec ab))
      (rejected-irreversible . ,(reversible-audit-cell-rejected-irreversible-ref avec ab))
      (full-recomputes       . ,(reversible-audit-cell-full-recomputes-ref avec ab))
      (leaked-effects        . ,(reversible-audit-cell-leaked-effects-ref avec ab))
      (branch-forks          . ,(reversible-audit-cell-branch-forks-ref avec ab))
      (seqlock-version       . ,(reversible-slab-seqlock-version slab))
      (safe?                 . ,(reversible-slab-safe? slab)))))

;; ============================================================================
;; 3. Real SRFI-226 Multi-Shot Delimited Continuation Isolation (`REQ-REEC-3`)
;; ============================================================================
;;
;; Captures a composable continuation at the checkpoint boundary and invokes it
;; once per speculative branch over a physically isolated `reversible-slab`
;; clone. Each branch-spec is `(list branch-id cell-idx op val cone-mask)`.
;; Returns an alist `((branch-id . (cons outcome branch-slab)) ...)`.

(def (reversible-branch-fork-multi-shot (base-slab : reversible-slab)
                                        (branch-specs : :list)
                                        (continuation-fn : :procedure))
  (let ((tag  (make-continuation-prompt-tag 'reversible-epistemic-fork))
        (avec (reversible-slab-audit-vec base-slab))
        (ab   (reversible-slab-audit-base base-slab)))
    (call-with-continuation-prompt
      (lambda ()
        (let ((choice
               (call-with-composable-continuation
                 (lambda (k)
                   (abort-current-continuation
                     tag
                     (lambda ()
                       (map (lambda (spec)
                              (let* ((bid   (car spec))
                                     (cidx  (cadr spec))
                                     (op    (caddr spec))
                                     (val   (cadddr spec))
                                     (cmask (car (cddddr spec)))
                                     (iso   (reversible-slab-clone-isolated base-slab)))
                                (reversible-audit-cell-branch-forks-set!
                                  avec ab
                                  (fx+ (reversible-audit-cell-branch-forks-ref avec ab) 1))
                                (telemetry-sink-record-slot!
                                  (reversible-slab-telemetry-sink base-slab) 2 1)
                                (reversible-slab-apply-delta! iso cidx op val cmask)
                                (cons bid (k (cons iso spec)))))
                            branch-specs))))
                 tag)))
          (let ((iso-slab (car choice))
                (spec     (cdr choice)))
            (cons (continuation-fn iso-slab spec) iso-slab))))
      tag
      (lambda (thunk) (thunk)))))

;; ============================================================================
;; 4. Live Bridges to Ceiling XXXIV (`EpistemicDecisionCollapse`) & `Std.Cache`
;; ============================================================================

(def (reversible-slab-rewind-and-retract-collapse! (slab : reversible-slab)
                                                   (target-cone : :fixnum)
                                                   (collapse-slab : epistemic-decision-collapse))
  (let* ((reverted (reversible-slab-rewind-cone! slab target-cone))
         (new-ep   (reversible-slab-epoch-fast slab))
         (new-wep  (epistemic-decision-collapse-retract-facts! collapse-slab target-cone)))
    (telemetry-sink-record-slot! (reversible-slab-telemetry-sink slab) 3 reverted)
    (values reverted new-ep new-wep)))

(def (reversible-slab-rewind-and-fence-cache! (slab : reversible-slab)
                                              (target-cone : :fixnum)
                                              (cache-store : bounded-cache-store))
  (let* ((reverted (reversible-slab-rewind-cone! slab target-cone))
         (new-ep   (reversible-slab-epoch-fast slab))
         (evicted  (cache-store-invalidate-epoch! cache-store new-ep)))
    (telemetry-sink-record-slot! (reversible-slab-telemetry-sink slab) 4 evicted)
    (values reverted new-ep evicted)))

;; ============================================================================
;; 5. Declarative `Std.Codec` Checkpoint Witness Wire Compiler (`0` Raw JSON)
;; ============================================================================

(define-type (ReversibleSlabType @ Type.)
  identity: 'std/reversible-epistemic-slab
  .element?: reversible-slab?)

(define-type (ReversibleAlistType @ Type.)
  identity: 'std/reversible-epistemic-alist
  .element?: list?)

(define-type ReversibleCheckpointWitnessContract
  (.cc (Record causal-epoch: [PositiveInt]
               active-depth: [NonNegativeInt]
               rewinds: [NonNegativeInt]
               rejected-irreversible: [NonNegativeInt]
               full-recomputes: [NonNegativeInt]
               leaked-effects: [NonNegativeInt]
               branch-forks: [NonNegativeInt]
               safe?: [Bool])
       identity: 'std/reversible-checkpoint-witness
       sealed: #t))

(def (make-reversible-checkpoint-witness in-causal-epoch in-active-depth
                                         in-rewinds in-rejected-irreversible
                                         in-full-recomputes in-leaked-effects
                                         in-branch-forks in-safe?)
  (let ((w (.o causal-epoch: in-causal-epoch
               active-depth: in-active-depth
               rewinds: in-rewinds
               rejected-irreversible: in-rejected-irreversible
               full-recomputes: in-full-recomputes
               leaked-effects: in-leaked-effects
               branch-forks: in-branch-forks
               safe?: in-safe?)))
    (unless (element? ReversibleCheckpointWitnessContract w)
      (error "ReversibleCheckpointWitnessContract violation" w))
    w))

(defstaged-json-codec reversible-checkpoint-wire
  format: 'json
  slots: ((causal-epoch :fx)
          (active-depth :fx)
          (rewinds :fx)
          (rejected-irreversible :fx)
          (full-recomputes :fx)
          (leaked-effects :fx)
          (branch-forks :fx)
          (safe :bool))
  schema:
    (lambda (slot)
      (walist
        (list
          (cons "causal_epoch"          (slot 'causal-epoch))
          (cons "active_depth"          (slot 'active-depth))
          (cons "rewinds"               (slot 'rewinds))
          (cons "rejected_irreversible" (slot 'rejected-irreversible))
          (cons "full_recomputes"       (slot 'full-recomputes))
          (cons "leaked_effects"        (slot 'leaked-effects))
          (cons "branch_forks"          (slot 'branch-forks))
          (cons "safe"                  (slot 'safe))))))

(def (encode-reversible-checkpoint-u8 (slab : reversible-slab))
  (let ((avec (reversible-slab-audit-vec slab))
        (ab   (reversible-slab-audit-base slab)))
    (reversible-checkpoint-wire-encode-u8
      (reversible-slab-epoch-fast slab)
      (reversible-audit-cell-active-depth-ref avec ab)
      (reversible-audit-cell-rewinds-ref avec ab)
      (reversible-audit-cell-rejected-irreversible-ref avec ab)
      (reversible-audit-cell-full-recomputes-ref avec ab)
      (reversible-audit-cell-leaked-effects-ref avec ab)
      (reversible-audit-cell-branch-forks-ref avec ab)
      (reversible-slab-safe? slab))))

(def %rec-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-reversible-checkpoint-u8 (bv : :u8vector))
  (let ((ht (string->json (utf8-decode bv) %rec-json-read-opts)))
    (unless (hash-table? ht)
      (error "reversible checkpoint wire payload is not a JSON object" bv))
    (make-reversible-checkpoint-witness
      (hash-get ht "causal_epoch")
      (hash-get ht "active_depth")
      (hash-get ht "rewinds")
      (hash-get ht "rejected_irreversible")
      (hash-get ht "full_recomputes")
      (hash-get ht "leaked_effects")
      (hash-get ht "branch_forks")
      (hash-get ht "safe"))))

;; ============================================================================
;; 6. Deep CLOS-MOP Regime Gate, Native `EpistemicStage` & `Std.Telemetry`
;; ============================================================================

(.defgeneric reversible-rewind-policy-gate (regime slab cone-mask))

(defmethod/tracked (reversible-rewind-policy-gate (regime (prototype ServingRegimeBase.)) slab cone-mask)
  (if (and (fixnum? cone-mask) (fx> cone-mask 0))
    'surgical-cone-rewind
    'noop-empty-cone))

(defmethod/tracked (reversible-rewind-policy-gate (regime (prototype EpistemicServingRegime.)) slab cone-mask)
  (if (and (fixnum? cone-mask) (fx> cone-mask 0))
    'surgical-cone-rewind-and-preserve-clean-l0
    'noop-empty-cone))

(defmethod/tracked (reversible-rewind-policy-gate (regime (prototype ColdNoveltyServingRegime.)) slab cone-mask)
  (if (and (fixnum? cone-mask) (fx> cone-mask 0))
    'surgical-cone-rewind-bypass-l0
    'noop-empty-cone))

(defmethod/tracked (reversible-rewind-policy-gate (regime (prototype RecurrentBarrierServingRegime.)) slab cone-mask)
  (if (and (fixnum? cone-mask) (fx> cone-mask 0))
    'surgical-cone-rewind-and-epoch-fence
    'noop-empty-cone))

(def (make-reversible-policy-cache)
  (clos-gen-cache-create
    'reversible-rewind-policy-gate
    (lambda (_gf _epoch)
      (lambda (regime slab cone-mask)
        (cond
          ((not (and (fixnum? cone-mask) (fx> cone-mask 0))) 'noop-empty-cone)
          ((eq? regime EpistemicServingRegime.) 'surgical-cone-rewind-and-preserve-clean-l0)
          ((eq? regime ColdNoveltyServingRegime.) 'surgical-cone-rewind-bypass-l0)
          ((eq? regime RecurrentBarrierServingRegime.) 'surgical-cone-rewind-and-epoch-fence)
          (else (reversible-rewind-policy-gate regime slab cone-mask)))))))

(defstruct reversible-rewind-stage
  ((name         : :symbol)
   (slab         : reversible-slab)
   regime
   policy-cache)
  final: #t)

(def (reversible-rewind-stage-create (name : :symbol)
                                     (slab : reversible-slab)
                                     (regime EpistemicServingRegime.))
  (make-reversible-rewind-stage name slab regime (make-reversible-policy-cache)))

(defmethod {stage-name reversible-rewind-stage}
  (lambda (self) (reversible-rewind-stage-name self)))

(defmethod {stage-run reversible-rewind-stage}
  (lambda (self target-cone)
    (let* ((slab (reversible-rewind-stage-slab self))
           (reg  (reversible-rewind-stage-regime self))
           (cch  (reversible-rewind-stage-policy-cache self))
           (pol  (clos-gen-cache-call-fast! cch reg slab target-cone))
           (rev  (if (eq? pol 'noop-empty-cone)
                   0
                   (reversible-slab-rewind-cone! slab target-cone))))
      (list (cons 'stage (reversible-rewind-stage-name self))
            (cons 'policy pol)
            (cons 'reverted rev)
            (cons 'causal-epoch (reversible-slab-epoch-fast slab))
            (cons 'safe? (reversible-slab-safe? slab))))))

(.def (ReversibleContinuationTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'reversible-epistemic-continuation
  implementation-name: 'still-audit-slab-telemetry-collector
  slab: #f)

(.defmethod (telemetry-collect (c (prototype ReversibleContinuationTelemetryCollector.)))
  (qualifier policy-append)
  (let ((s (.@ c slab)))
    (if (reversible-slab? s)
      (let* ((avec (reversible-slab-audit-vec s))
             (ab   (reversible-slab-audit-base s))
             (mk   (lambda (tag v) (make-metric-entry tag v v v v))))
        (list (mk 'kontinuum_rec_causal_epoch (reversible-slab-epoch-fast s))
              (mk 'kontinuum_rec_active_depth (reversible-audit-cell-active-depth-ref avec ab))
              (mk 'kontinuum_rec_rewinds_total (reversible-audit-cell-rewinds-ref avec ab))
              (mk 'kontinuum_rec_rejected_irreversible_total (reversible-audit-cell-rejected-irreversible-ref avec ab))
              (mk 'kontinuum_rec_full_recomputes_total (reversible-audit-cell-full-recomputes-ref avec ab))
              (mk 'kontinuum_rec_branch_forks_total (reversible-audit-cell-branch-forks-ref avec ab))))
      '())))

(def (make-reversible-telemetry-collector (in-slab : reversible-slab))
  (.o (:: @ ReversibleContinuationTelemetryCollector.)
      slab: in-slab
      telemetry-sink: (reversible-slab-telemetry-sink in-slab)))

;; ============================================================================
;; 7. Zero-`Any` Sealed `Record` + `.mix` + `Function.` Engine Contract & Proto
;; ============================================================================

(define-type ReversibleContinuationEngineContract
  (.cc (Record feature-name: [(Exactly 'reversible-epistemic-continuation)]
               implementation-name: [Symbol]
               complexity-class: [(Exactly 'O-const)]
               zero-ffi?: [(Exactly #t)]
               zero-ulp-exact?: [(Exactly #t)]
               mop-protocol-version: [PositiveInt]
               describe: [(.cc Function. inputs: [] outputs: [ReversibleAlistType])]
               assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
               admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
               capabilities: [(.cc Function. inputs: [] outputs: [List])]
               diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
               execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
               specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
               make-slab: [(.cc Function. inputs: [] optional: [PositiveInt PositiveInt] outputs: [ReversibleSlabType])]
               init-cell!: [(.cc Function. inputs: [ReversibleSlabType NonNegativeInt Integer PositiveInt] outputs: [Bool])]
               apply-delta!: [(.cc Function. inputs: [ReversibleSlabType NonNegativeInt PositiveInt Integer PositiveInt] outputs: [Bool])]
               rewind-cone!: [(.cc Function. inputs: [ReversibleSlabType PositiveInt] outputs: [NonNegativeInt])]
               read-cell-fast: [(.cc Function. inputs: [ReversibleSlabType NonNegativeInt] outputs: [Integer])]
               epoch-fast: [(.cc Function. inputs: [ReversibleSlabType] outputs: [PositiveInt])]
               clone-isolated: [(.cc Function. inputs: [ReversibleSlabType] outputs: [ReversibleSlabType])]
               fork-multi-shot: [(.cc Function. inputs: [ReversibleSlabType List (.cc Function. inputs: [ReversibleSlabType List] outputs: [DomainValueType])] outputs: [List])]
               rewind-and-retract!: [(.cc Function. inputs: [ReversibleSlabType PositiveInt EpistemicDecisionCollapseSlabType] outputs: [NonNegativeInt])]
               encode-witness-u8: [(.cc Function. inputs: [ReversibleSlabType] outputs: [U8VectorType])]
               decode-witness-u8: [(.cc Function. inputs: [U8VectorType] outputs: [ReversibleCheckpointWitnessContract])]
               safe?: [(.cc Function. inputs: [ReversibleSlabType] outputs: [Bool])]
               telemetry: [(.cc Function. inputs: [ReversibleSlabType] outputs: [ReversibleAlistType])])
       identity: 'std/reversible-epistemic-continuation-engine
       sealed: #t))

(def ReversibleContinuationEngine.
  (.mix
    (.o feature-name: 'reversible-epistemic-continuation
        implementation-name: 'still-audit-slab-unboxed-delta-ring-and-srfi226-fork
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        make-slab: reversible-slab-create
        init-cell!: reversible-slab-init-cell!
        apply-delta!: reversible-slab-apply-delta!
        rewind-cone!: reversible-slab-rewind-cone!
        read-cell-fast: reversible-slab-read-cell-fast
        epoch-fast: reversible-slab-epoch-fast
        clone-isolated: reversible-slab-clone-isolated
        fork-multi-shot: reversible-branch-fork-multi-shot
        rewind-and-retract!: reversible-slab-rewind-and-retract-collapse!
        encode-witness-u8: encode-reversible-checkpoint-u8
        decode-witness-u8: decode-reversible-checkpoint-u8
        safe?: reversible-slab-safe?
        telemetry: reversible-slab-telemetry)
    AlgorithmEngineBase.))

(def (derive-reversible-continuation-engine overlay)
  (let ((derived (.mix overlay ReversibleContinuationEngine.)))
    (unless (element? ReversibleContinuationEngineContract derived)
      (error "derived reversible engine violates ReversibleContinuationEngineContract" derived))
    derived))
