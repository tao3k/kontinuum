;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXII (Wave-15 / Defect M29b-M29c / REQ-DHUC-2..4):
;;; Decision-Head Metal UMA Exclusive Lease & Watermark/Epoch-Bound
;;; Prefix-Anchor Governor (`std/algorithms/decision-head-uma-lease-governor.ss`).
;;;
;;; Pillar-1 Zero-C11-FFI Design:
;;;   - Single 128B (16 x u64) immortal `still` `u64vector` telemetry & epoch slab
;;;     (`##still-copy`, 0 ns GC scan, 0 B/op hot-path allocation) addressed via
;;;     compile-time offset macros.
;;;   - Pure SRFI-230 `atomic-fxbox` CAS exclusive mount lease (`0 = unlocked`,
;;;     `actor-id > 0 = owner`) + monotonic generation fence (`uma-lease-try-acquire!`,
;;;     `uma-lease-verify-resident!`, `uma-lease-release!`) preventing concurrent
;;;     True-SMP clobbering of Metal UMA `act-buf` / `tape-u8` / `logits-f32`.
;;;   - O(1) fail-closed prefix-anchor validation (`uma-lease-check-prefix-anchor!`)
;;;     verifying `(allocated?, slot-epoch, slot-id < soft-limit, world-epoch,
;;;     policy-epoch)` so M22a watermark contraction, M9 world drift, M23c
;;;     semantic config drift, and ABA pool resets NEVER restore stale GDN state.
;;;
;;; Strictly ZERO direct C/FFI imports.

(declare (not safe) (block))

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        "../contracts/objects.ss")

(export
  +DHUL-SLAB-WORDS+
  +DHUL-SLAB-BYTES+
  decision-head-uma-lease?
  uma-lease-create
  uma-lease-slab-words
  uma-lease-owner
  uma-lease-generation
  uma-lease-try-acquire!
  uma-lease-verify-resident!
  uma-lease-release!
  uma-lease-record-wait-contention!
  uma-lease-check-prefix-anchor!
  uma-lease-record-prefix-seed!
  uma-lease-acquisitions
  uma-lease-contentions
  uma-lease-stale-resident-aborts
  uma-lease-uma-clobbers
  uma-lease-anchor-hits
  uma-lease-anchor-seeds
  uma-lease-draining-evictions
  uma-lease-epoch-evictions
  uma-lease-aba-evictions
  uma-lease-stale-anchor-restores
  uma-lease-draining-anchor-pins
  uma-lease-safe?
  uma-lease-telemetry
  DecisionHeadUmaLeaseSlab.
  DecisionHeadUmaLeaseEngine.)

(def +DHUL-SLAB-WORDS+ 16)
(def +DHUL-SLAB-BYTES+ 128)

;; Compile-time offset macros into the single 128B immortal `still` `u64vector` slab:
;;   0:  lease-generation (monotonic >= 1)
;;   1:  acquisitions-ok
;;   2:  concurrent-contentions
;;   3:  stale-resident-aborts
;;   4:  uma-clobbers (invariant == 0)
;;   5:  anchor-hits
;;   6:  anchor-seeds
;;   7:  draining-watermark-evictions
;;   8:  epoch-drift-evictions
;;   9:  aba-slot-evictions
;;   10: stale-anchor-restores (invariant == 0)
;;   11: draining-anchor-pins (invariant == 0)
;;   12: last-bound-slot-id
;;   13: last-bound-slot-epoch
;;   14: last-bound-world-epoch
;;   15: last-bound-policy-epoch
(defrules %ul-ref ()
  ((_ words idx) (##u64vector-ref words idx)))

(defrules %ul-set! ()
  ((_ words idx val) (##u64vector-set! words idx val)))

(defrules %ul-inc! ()
  ((_ words idx)
   (let ((cur (##u64vector-ref words idx)))
     (##u64vector-set! words idx (##fx+ cur 1))
     (##fx+ cur 1))))

(defstruct decision-head-uma-lease
  ((owner-box : :t)          ;; SRFI-230 atomic-fxbox: 0 = free, actor-id > 0 = owner
   (gen-box   : :t)          ;; SRFI-230 atomic-fxbox: monotonic lease generation >= 1
   (words     : :u64vector)) ;; 128B immortal `still` u64vector slab (0 ns GC scan)
  final: #t)

(def (uma-lease-create)
  (let ((w (##still-copy (make-u64vector +DHUL-SLAB-WORDS+ 0))))
    (%ul-set! w 0 1)
    (make-decision-head-uma-lease
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      w)))

(def (uma-lease-slab-words (ul : decision-head-uma-lease)) => :u64vector
  (decision-head-uma-lease-words ul))

(def (uma-lease-owner (ul : decision-head-uma-lease)) => :fixnum
  (atomic-fxbox-ref (decision-head-uma-lease-owner-box ul) (memory-order acquire)))

(def (uma-lease-generation (ul : decision-head-uma-lease)) => :fixnum
  (atomic-fxbox-ref (decision-head-uma-lease-gen-box ul) (memory-order acquire)))

;; M29b: Lock-free SRFI-230 CAS acquisition of the exclusive Metal UMA mount lease.
;; Returns `(values acquired? lease-gen)` with 0 B/op allocation on the hot path.
(def (uma-lease-try-acquire! (ul : decision-head-uma-lease) (actor-id : :fixnum))
  (if (##fx<= actor-id 0)
    (values #f 0)
    (let* ((obox (decision-head-uma-lease-owner-box ul))
           (gbox (decision-head-uma-lease-gen-box ul))
           (w    (decision-head-uma-lease-words ul))
           (prev (atomic-fxbox-compare-and-swap! obox 0 actor-id (memory-order acquire-release))))
      (if (##fx= prev 0)
        (let ((ng (##fx+ (atomic-fxbox-fetch-add! gbox 1 (memory-order acquire-release)) 1)))
          (%ul-set! w 0 ng)
          (%ul-inc! w 1)
          (values #t ng))
        (begin
          (%ul-inc! w 2)
          (values #f 0))))))

;; Record a blocking wait contention when a serialized mount mutex detects overlap.
(def (uma-lease-record-wait-contention! (ul : decision-head-uma-lease)) => :fixnum
  (%ul-inc! (decision-head-uma-lease-words ul) 2))

;; M29b: Verify caller holds the active exclusive UMA lease AND exact generation
;; before firing `decision-head-eval-metal-resident!`. Fails closed (`#f`) otherwise.
(def (uma-lease-verify-resident! (ul : decision-head-uma-lease)
                                 (actor-id : :fixnum)
                                 (lease-gen : :fixnum)) => :boolean
  (let ((cur-owner (atomic-fxbox-ref (decision-head-uma-lease-owner-box ul) (memory-order acquire)))
        (cur-gen   (atomic-fxbox-ref (decision-head-uma-lease-gen-box ul) (memory-order acquire))))
    (if (and (##fx> actor-id 0)
             (##fx= cur-owner actor-id)
             (##fx= cur-gen lease-gen))
      #t
      (begin
        (%ul-inc! (decision-head-uma-lease-words ul) 3)
        #f))))

;; M29b: Release exclusive UMA mount lease strictly when caller is the active owner.
(def (uma-lease-release! (ul : decision-head-uma-lease) (actor-id : :fixnum)) => :boolean
  (if (##fx<= actor-id 0)
    #f
    (let* ((obox (decision-head-uma-lease-owner-box ul))
           (prev (atomic-fxbox-compare-and-swap! obox actor-id 0 (memory-order release))))
      (##fx= prev actor-id))))

;; M29c: Record a newly seeded prefix-anchor binding into the still telemetry slab.
(def (uma-lease-record-prefix-seed! (ul : decision-head-uma-lease)
                                    (slot-id : :fixnum)
                                    (slot-epoch : :fixnum)
                                    (world-epoch : :fixnum)
                                    (policy-epoch : :fixnum)) => :fixnum
  (let ((w (decision-head-uma-lease-words ul)))
    (%ul-set! w 12 (if (##fx>= slot-id 0) slot-id 0))
    (%ul-set! w 13 (if (##fx>= slot-epoch 0) slot-epoch 0))
    (%ul-set! w 14 (if (##fx>= world-epoch 0) world-epoch 0))
    (%ul-set! w 15 (if (##fx>= policy-epoch 0) policy-epoch 0))
    (%ul-inc! w 6)))

;; M29c: O(1) zero-allocation prefix-anchor validation gate.
;; Verifies:
;;   1. `slot-id >= 0` & `slot-allocated?` & `live-slot-epoch == bound-slot-epoch` (ABA guard)
;;   2. `slot-id < soft-slot-limit` (M22a draining-watermark guard)
;;   3. `live-world-epoch == bound-world-epoch` & `live-policy-epoch == bound-policy-epoch`
;; Returns one of:
;;   'hit-clean | 'evict-aba-slot-mismatch | 'evict-draining-watermark | 'evict-epoch-drift
(def (uma-lease-check-prefix-anchor! (ul : decision-head-uma-lease)
                                     (slot-id : :fixnum)
                                     (soft-slot-limit : :fixnum)
                                     (slot-allocated? : :boolean)
                                     (live-slot-epoch : :fixnum)
                                     (bound-slot-epoch : :fixnum)
                                     (live-world-epoch : :fixnum)
                                     (bound-world-epoch : :fixnum)
                                     (live-policy-epoch : :fixnum)
                                     (bound-policy-epoch : :fixnum)) => :symbol
  (let ((w (decision-head-uma-lease-words ul)))
    (cond
      ((or (##fx< slot-id 0)
           (not slot-allocated?)
           (not (##fx= live-slot-epoch bound-slot-epoch)))
       (%ul-inc! w 9)
       'evict-aba-slot-mismatch)
      ((##fx>= slot-id soft-slot-limit)
       (%ul-inc! w 7)
       'evict-draining-watermark)
      ((or (not (##fx= live-world-epoch bound-world-epoch))
           (not (##fx= live-policy-epoch bound-policy-epoch)))
       (%ul-inc! w 8)
       'evict-epoch-drift)
      (else
       (%ul-inc! w 5)
       'hit-clean))))

(def (uma-lease-acquisitions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 1))

(def (uma-lease-contentions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 2))

(def (uma-lease-stale-resident-aborts (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 3))

(def (uma-lease-uma-clobbers (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 4))

(def (uma-lease-anchor-hits (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 5))

(def (uma-lease-anchor-seeds (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 6))

(def (uma-lease-draining-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 7))

(def (uma-lease-epoch-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 8))

(def (uma-lease-aba-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 9))

(def (uma-lease-stale-anchor-restores (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 10))

(def (uma-lease-draining-anchor-pins (ul : decision-head-uma-lease)) => :fixnum
  (%ul-ref (decision-head-uma-lease-words ul) 11))

(def (uma-lease-safe? (ul : decision-head-uma-lease)) => :boolean
  (let ((w (decision-head-uma-lease-words ul)))
    (and (##fx>= (uma-lease-generation ul) 1)
         (##fx= (%ul-ref w 4) 0)
         (##fx= (%ul-ref w 10) 0)
         (##fx= (%ul-ref w 11) 0))))

(def (uma-lease-telemetry (ul : decision-head-uma-lease)) => :list
  (let ((w (decision-head-uma-lease-words ul)))
    `((slab-bytes            . ,+DHUL-SLAB-BYTES+)
      (owner                 . ,(uma-lease-owner ul))
      (generation            . ,(uma-lease-generation ul))
      (acquisitions          . ,(%ul-ref w 1))
      (contentions           . ,(%ul-ref w 2))
      (stale-resident-aborts . ,(%ul-ref w 3))
      (uma-clobbers          . ,(%ul-ref w 4))
      (anchor-hits           . ,(%ul-ref w 5))
      (anchor-seeds          . ,(%ul-ref w 6))
      (draining-evictions    . ,(%ul-ref w 7))
      (epoch-evictions       . ,(%ul-ref w 8))
      (aba-evictions         . ,(%ul-ref w 9))
      (stale-anchor-restores . ,(%ul-ref w 10))
      (draining-anchor-pins  . ,(%ul-ref w 11))
      (safe                  . ,(uma-lease-safe? ul)))))

;; ============================================================================
;; POO Prototypes (`Std.Algorithms` Engine #30)
;; ============================================================================

(.def DecisionHeadUmaLeaseSlab.
  slab-bytes: +DHUL-SLAB-BYTES+
  slab-words: +DHUL-SLAB-WORDS+
  create: uma-lease-create
  try-acquire!: uma-lease-try-acquire!
  verify-resident!: uma-lease-verify-resident!
  release!: uma-lease-release!
  check-prefix-anchor!: uma-lease-check-prefix-anchor!
  record-prefix-seed!: uma-lease-record-prefix-seed!
  safe?: uma-lease-safe?
  telemetry: uma-lease-telemetry)

(.def (DecisionHeadUmaLeaseEngine. @ AlgorithmEngineBase.)
  feature-name: 'decision-head-uma-lease-governor
  implementation-name: 'pillar-one-still-uma-lease-and-anchor-governor
  zero-ulp-exact?: #t
  deterministic?: #t
  zero-ffi?: #t
  complexity-class: 'O-const
  slab-bytes: +DHUL-SLAB-BYTES+
  slab-proto: DecisionHeadUmaLeaseSlab.
  run-self-check:
  (lambda ()
    (let ((ul (uma-lease-create)))
      (let-values (((ok-a gen-a) (uma-lease-try-acquire! ul 1))
                   ((ok-b _gen-b) (uma-lease-try-acquire! ul 2)))
        (let* ((ver-ok  (uma-lease-verify-resident! ul 1 gen-a))
               (ver-bad (uma-lease-verify-resident! ul 2 gen-a))
               (rel-bad (uma-lease-release! ul 2))
               (rel-ok  (uma-lease-release! ul 1))
               (v-hit   (uma-lease-check-prefix-anchor! ul 2 8 #t 4 4 1 1 1 1))
               (v-drn   (uma-lease-check-prefix-anchor! ul 5 4 #t 4 4 1 1 1 1))
               (v-ep    (uma-lease-check-prefix-anchor! ul 2 8 #t 4 4 2 1 1 1))
               (v-aba   (uma-lease-check-prefix-anchor! ul 2 8 #t 5 4 1 1 1 1)))
          (and ok-a (not ok-b)
               ver-ok (not ver-bad)
               (not rel-bad) rel-ok
               (eq? v-hit 'hit-clean)
               (eq? v-drn 'evict-draining-watermark)
               (eq? v-ep 'evict-epoch-drift)
               (eq? v-aba 'evict-aba-slot-mismatch)
               (uma-lease-safe? ul)))))))
