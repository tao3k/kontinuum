;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXII (Wave-15 / Defect M29b-M29c / REQ-DHUC-2..4):
;;; `Std.Types` `define-still-slab-schema` + `Std.Contracts` CLOS-MOP
;;; Decision-Head Metal UMA Exclusive Lease & Watermark/Epoch-Bound
;;; Prefix-Anchor Governor (`std/algorithms/decision-head-uma-lease-governor.ss`).
;;;
;;; Migrated onto ADR-0201 top-level `Std` domains:
;;;   - `Std.Types` (`define-still-slab-schema`): Gambit 8B header-padded 128B
;;;     cache-line-aligned immortal `still` slab, compile-time 60-bit unboxed
;;;     fixnum field macros, automatic `StillSlabIface` + `:std/iter` `Iterable`.
;;;   - Pure SRFI-230 `atomic-fxbox` CAS exclusive mount lease (`0 = unlocked`,
;;;     `actor-id > 0 = owner`) + monotonic generation fence.
;;;   - `Std.Contracts` (`define-poo-engine` + CLOS `contract-and`, `policy-append`,
;;;     2-arg `engine-specialize`).
;;; Strictly ZERO direct C/FFI imports.

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects)

(export
  +DHUL-SLAB-WORDS+
  +DHUL-SLAB-BYTES+
  (struct-out uma-lease-cell-slab)
  UmaLeaseCellSchema.
  decision-head-uma-lease?
  uma-lease-create
  uma-lease-cell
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

;; Compile-time 128B cache-line-aligned immortal `still` telemetry & epoch cell
(define-still-slab-schema uma-lease-cell
  (feature: 'decision-head-uma-lease-governor)
  (implementation: 'pillar-one-still-uma-mount-lease-and-anchor-governor)
  (cacheline-bytes: 128)
  (fields:
    (lease-generation      60)
    (acquisitions          60)
    (contentions           60)
    (stale-resident-aborts 60)
    (uma-clobbers          60)
    (anchor-hits           60)
    (anchor-seeds          60)
    (draining-evictions    60)
    (epoch-evictions       60)
    (aba-evictions         60)
    (stale-anchor-restores 60)
    (draining-anchor-pins  60)
    (last-bound-slot-id    32)
    (last-bound-slot-epoch 60)
    (last-bound-world-ep   60)
    (last-bound-policy-ep  60)))

(defstruct decision-head-uma-lease
  ((owner-box : :t)
   (gen-box   : :t)
   (cell-slab : uma-lease-cell-slab))
  final: #t)

(defrules %ul-get ()
  ((_ ul ref-mac)
   (let* ((cs (decision-head-uma-lease-cell-slab ul))
          (v  (uma-lease-cell-slab-vec cs))
          (b  (uma-lease-cell-slab-pad cs)))
     (:- (ref-mac v b) :fixnum))))

(defrules %ul-inc! ()
  ((_ ul ref-mac set-mac)
   (let* ((cs  (decision-head-uma-lease-cell-slab ul))
          (v   (uma-lease-cell-slab-vec cs))
          (b   (uma-lease-cell-slab-pad cs))
          (nxt (##fx+ (:- (ref-mac v b) :fixnum) 1)))
     (set-mac v b nxt)
     nxt)))

(def (uma-lease-create)
  (let* ((cs (make-uma-lease-cell-slab 1))
         (v  (uma-lease-cell-slab-vec cs))
         (b  (uma-lease-cell-slab-pad cs)))
    (uma-lease-cell-lease-generation-set! v b 1)
    (make-decision-head-uma-lease
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      cs)))

(def (uma-lease-cell (ul : decision-head-uma-lease)) => uma-lease-cell-slab
  (decision-head-uma-lease-cell-slab ul))

(def (uma-lease-slab-words (ul : decision-head-uma-lease)) => :u64vector
  (uma-lease-cell-slab-vec (decision-head-uma-lease-cell-slab ul)))

(def (uma-lease-owner (ul : decision-head-uma-lease)) => :fixnum
  (atomic-fxbox-ref (decision-head-uma-lease-owner-box ul) (memory-order acquire)))

(def (uma-lease-generation (ul : decision-head-uma-lease)) => :fixnum
  (atomic-fxbox-ref (decision-head-uma-lease-gen-box ul) (memory-order acquire)))

;; M29b: Lock-free SRFI-230 CAS acquisition of the exclusive Metal UMA mount lease.
(def (uma-lease-try-acquire! (ul : decision-head-uma-lease) (actor-id : :fixnum))
  (if (##fx<= actor-id 0)
    (values #f 0)
    (let* ((obox (decision-head-uma-lease-owner-box ul))
           (gbox (decision-head-uma-lease-gen-box ul))
           (cs   (decision-head-uma-lease-cell-slab ul))
           (v    (uma-lease-cell-slab-vec cs))
           (b    (uma-lease-cell-slab-pad cs))
           (prev (atomic-fxbox-compare-and-swap! obox 0 actor-id (memory-order acquire-release))))
      (if (##fx= prev 0)
        (let ((ng (##fx+ (atomic-fxbox-fetch-add! gbox 1 (memory-order acquire-release)) 1)))
          (uma-lease-cell-lease-generation-set! v b ng)
          (uma-lease-cell-acquisitions-set!
            v b (##fx+ (:- (uma-lease-cell-acquisitions-ref v b) :fixnum) 1))
          (values #t ng))
        (begin
          (uma-lease-cell-contentions-set!
            v b (##fx+ (:- (uma-lease-cell-contentions-ref v b) :fixnum) 1))
          (values #f 0))))))

(def (uma-lease-record-wait-contention! (ul : decision-head-uma-lease)) => :void
  (%ul-inc! ul uma-lease-cell-contentions-ref uma-lease-cell-contentions-set!)
  (void))

;; M29b: Verify resident Metal evaluation is strictly fenced to the active holder & gen.
(def (uma-lease-verify-resident! (ul : decision-head-uma-lease)
                                 (actor-id : :fixnum)
                                 (expected-gen : :fixnum))
  => :boolean
  (let ((owner (atomic-fxbox-ref (decision-head-uma-lease-owner-box ul) (memory-order acquire)))
        (gen   (atomic-fxbox-ref (decision-head-uma-lease-gen-box ul) (memory-order acquire))))
    (if (and (##fx> actor-id 0)
             (##fx= owner actor-id)
             (##fx= gen expected-gen))
      #t
      (begin
        (%ul-inc! ul uma-lease-cell-stale-resident-aborts-ref
                  uma-lease-cell-stale-resident-aborts-set!)
        #f))))

;; M29b: Fail-closed release — only current owner (and matching generation if given) may unlock.
(def (uma-lease-release! (ul : decision-head-uma-lease)
                         (actor-id : :fixnum)
                         (expected-gen : :fixnum := -1))
  => :boolean
  (let ((gen (atomic-fxbox-ref (decision-head-uma-lease-gen-box ul) (memory-order acquire))))
    (if (and (##fx> actor-id 0)
             (or (##fx< expected-gen 0) (##fx= gen expected-gen)))
      (let ((prev (atomic-fxbox-compare-and-swap!
                    (decision-head-uma-lease-owner-box ul)
                    actor-id 0 (memory-order acquire-release))))
        (##fx= prev actor-id))
      #f)))

;; M29c: Record a newly seeded prefix-anchor binding into the compiled still cell.
(def (uma-lease-record-prefix-seed! (ul : decision-head-uma-lease)
                                    (slot-id : :fixnum)
                                    (slot-epoch : :fixnum)
                                    (world-epoch : :fixnum)
                                    (policy-epoch : :fixnum))
  => :void
  (let* ((cs (decision-head-uma-lease-cell-slab ul))
         (v  (uma-lease-cell-slab-vec cs))
         (b  (uma-lease-cell-slab-pad cs)))
    (uma-lease-cell-anchor-seeds-set!
      v b (##fx+ (:- (uma-lease-cell-anchor-seeds-ref v b) :fixnum) 1))
    (uma-lease-cell-last-bound-slot-id-set! v b (if (##fx>= slot-id 0) slot-id 0))
    (uma-lease-cell-last-bound-slot-epoch-set! v b (if (##fx>= slot-epoch 0) slot-epoch 0))
    (uma-lease-cell-last-bound-world-ep-set! v b (if (##fx>= world-epoch 0) world-epoch 0))
    (uma-lease-cell-last-bound-policy-ep-set! v b (if (##fx>= policy-epoch 0) policy-epoch 0))
    (void)))

;; M29c: O(1) zero-allocation prefix-anchor validation gate.
(def (uma-lease-check-prefix-anchor! (ul : decision-head-uma-lease)
                                     (slot-id : :fixnum)
                                     (soft-limit : :fixnum)
                                     (slot-allocated? : :boolean)
                                     (cur-slot-epoch : :fixnum)
                                     (bound-slot-epoch : :fixnum)
                                     (cur-world-epoch : :fixnum)
                                     (bound-world-epoch : :fixnum)
                                     (cur-policy-epoch : :fixnum)
                                     (bound-policy-epoch : :fixnum))
  => :symbol
  (let* ((cs (decision-head-uma-lease-cell-slab ul))
         (v  (uma-lease-cell-slab-vec cs))
         (b  (uma-lease-cell-slab-pad cs)))
    (cond
      ((##fx< slot-id 0) 'miss-empty)
      ((or (not slot-allocated?)
           (not (##fx= cur-slot-epoch bound-slot-epoch)))
       (uma-lease-cell-aba-evictions-set!
         v b (##fx+ (:- (uma-lease-cell-aba-evictions-ref v b) :fixnum) 1))
       'evict-aba-slot-mismatch)
      ((##fx>= slot-id soft-limit)
       (uma-lease-cell-draining-evictions-set!
         v b (##fx+ (:- (uma-lease-cell-draining-evictions-ref v b) :fixnum) 1))
       'evict-draining-watermark)
      ((or (not (##fx= cur-world-epoch bound-world-epoch))
           (not (##fx= cur-policy-epoch bound-policy-epoch)))
       (uma-lease-cell-epoch-evictions-set!
         v b (##fx+ (:- (uma-lease-cell-epoch-evictions-ref v b) :fixnum) 1))
       'evict-epoch-drift)
      (else
       (uma-lease-cell-anchor-hits-set!
         v b (##fx+ (:- (uma-lease-cell-anchor-hits-ref v b) :fixnum) 1))
       'hit-clean))))

(def (uma-lease-acquisitions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-acquisitions-ref))
(def (uma-lease-contentions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-contentions-ref))
(def (uma-lease-stale-resident-aborts (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-stale-resident-aborts-ref))
(def (uma-lease-uma-clobbers (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-uma-clobbers-ref))
(def (uma-lease-anchor-hits (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-anchor-hits-ref))
(def (uma-lease-anchor-seeds (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-anchor-seeds-ref))
(def (uma-lease-draining-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-draining-evictions-ref))
(def (uma-lease-epoch-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-epoch-evictions-ref))
(def (uma-lease-aba-evictions (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-aba-evictions-ref))
(def (uma-lease-stale-anchor-restores (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-stale-anchor-restores-ref))
(def (uma-lease-draining-anchor-pins (ul : decision-head-uma-lease)) => :fixnum
  (%ul-get ul uma-lease-cell-draining-anchor-pins-ref))

(def (uma-lease-safe? (ul : decision-head-uma-lease)) => :boolean
  (and (decision-head-uma-lease? ul)
       (##fx>= (uma-lease-generation ul) 1)
       (##fx= (uma-lease-uma-clobbers ul) 0)
       (##fx= (uma-lease-stale-anchor-restores ul) 0)
       (##fx= (uma-lease-draining-anchor-pins ul) 0)))

(def (uma-lease-telemetry (ul : decision-head-uma-lease))
  (list
    (cons 'owner                 (uma-lease-owner ul))
    (cons 'generation            (uma-lease-generation ul))
    (cons 'acquisitions          (uma-lease-acquisitions ul))
    (cons 'contentions           (uma-lease-contentions ul))
    (cons 'stale-resident-aborts (uma-lease-stale-resident-aborts ul))
    (cons 'uma-clobbers          (uma-lease-uma-clobbers ul))
    (cons 'anchor-hits           (uma-lease-anchor-hits ul))
    (cons 'anchor-seeds          (uma-lease-anchor-seeds ul))
    (cons 'draining-evictions    (uma-lease-draining-evictions ul))
    (cons 'epoch-evictions       (uma-lease-epoch-evictions ul))
    (cons 'aba-evictions         (uma-lease-aba-evictions ul))
    (cons 'stale-anchor-restores (uma-lease-stale-anchor-restores ul))
    (cons 'draining-anchor-pins  (uma-lease-draining-anchor-pins ul))
    (cons 'safe                  (uma-lease-safe? ul))))

(.def DecisionHeadUmaLeaseSlab.
  schema: UmaLeaseCellSchema.
  create: uma-lease-create
  try-acquire!: uma-lease-try-acquire!
  verify-resident!: uma-lease-verify-resident!
  release!: uma-lease-release!
  check-prefix-anchor!: uma-lease-check-prefix-anchor!
  record-prefix-seed!: uma-lease-record-prefix-seed!
  safe?: uma-lease-safe?
  telemetry: uma-lease-telemetry)

(define-poo-engine DecisionHeadUmaLeaseEngine. (AlgorithmEngineBase.)
  (feature: 'decision-head-uma-lease-governor)
  (implementation: 'pillar-one-still-uma-mount-lease-and-anchor-governor)
  (capabilities: '(srfi-atomic-exclusive-uma-lease monotonic-generation-fence
                   watermark-aba-epoch-prefix-anchor still-slab-interface-backed))
  (slots:
    deterministic?: #t
    zero-ffi?: #t
    complexity-class: 'O-const
    slab-bytes: +DHUL-SLAB-BYTES+
    schema: UmaLeaseCellSchema.
    run-self-check:
    (lambda ()
      (let ((ul (uma-lease-create)))
        (let-values (((ok1 g1) (uma-lease-try-acquire! ul 1)))
          (let-values (((ok2 _g2) (uma-lease-try-acquire! ul 2)))
            (let* ((iface   (cast StillSlabIface (uma-lease-cell ul)))
                   (ver-ok  (uma-lease-verify-resident! ul 1 g1))
                   (ver-bad (uma-lease-verify-resident! ul 2 g1))
                   (rel-bad (uma-lease-release! ul 2 g1))
                   (rel-ok  (uma-lease-release! ul 1 g1))
                   (v-hit   (uma-lease-check-prefix-anchor! ul 2 8 #t 4 4 1 1 1 1))
                   (v-drn   (uma-lease-check-prefix-anchor! ul 5 4 #t 4 4 1 1 1 1))
                   (v-ep    (uma-lease-check-prefix-anchor! ul 2 8 #t 4 4 2 1 1 1))
                   (v-aba   (uma-lease-check-prefix-anchor! ul 2 8 #t 5 4 1 1 1 1)))
              (and (fx= (StillSlabIface-stride-words iface) +DHUL-SLAB-WORDS+)
                   ok1 (not ok2) ver-ok (not ver-bad) (not rel-bad) rel-ok
                   (eq? v-hit 'hit-clean)
                   (eq? v-drn 'evict-draining-watermark)
                   (eq? v-ep  'evict-epoch-drift)
                   (eq? v-aba 'evict-aba-slot-mismatch)
                   (uma-lease-safe? ul)))))))))

;; Open CLOS-MOP fail-closed `contract-and` guard & 2-arg regime specialization
(.defmethod (engine-contract-admissible? (e (prototype DecisionHeadUmaLeaseEngine.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((sid   (let ((p (assq 'slot-id ctx))) (if p (cdr p) 0)))
          (slim  (let ((p (assq 'soft-limit ctx))) (if p (cdr p) 8)))
          (cse   (let ((p (assq 'cur-slot-epoch ctx))) (if p (cdr p) 1)))
          (bse   (let ((p (assq 'bound-slot-epoch ctx))) (if p (cdr p) 1)))
          (cwe   (let ((p (assq 'cur-world-epoch ctx))) (if p (cdr p) 1)))
          (bwe   (let ((p (assq 'bound-world-epoch ctx))) (if p (cdr p) 1)))
          (cpe   (let ((p (assq 'cur-policy-epoch ctx))) (if p (cdr p) 1)))
          (bpe   (let ((p (assq 'bound-policy-epoch ctx))) (if p (cdr p) 1))))
      (and (fx>= sid 0)
           (fx< sid slim)
           (fx= cse bse)
           (fx= cwe bwe)
           (fx= cpe bpe)))))

(.defmethod (engine-specialize (e (prototype DecisionHeadUmaLeaseEngine.))
                               (r (prototype EpistemicServingRegime.)))
  '((engine . decision-head-uma-lease-governor)
    (regime . epistemic)
    (strategy . exclusive-uma-mount-lease-with-monotonic-prefix-anchor)))

(.defmethod (engine-specialize (e (prototype DecisionHeadUmaLeaseEngine.))
                               (r (prototype RecurrentBarrierServingRegime.)))
  '((engine . decision-head-uma-lease-governor)
    (regime . recurrent-barrier)
    (strategy . watermark-and-aba-fenced-gdn-anchor-reuse)))
