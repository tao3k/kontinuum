;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/sparse-expert-residency
;;; Pure-Scheme multi-platform C4-linearized sparse MoE expert residency
;;; controller, micro-wave partitioner, and Jacobi G4 lookahead confiner
;;; (`REQ-DELC-59`, `REQ-DELC-64`). Zero C/FFI, zero raw mutex, zero upstream deps.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        :tao3k/kontinuum/std/protocols/dispatch-guard
        "moe-exfold-tripath.ss"
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 make-sparse-expert-residency-port-capability
                 register-sparse-expert-residency-port-capability!))

(export
  +tier-cold-mmap+
  +tier-warm-prefetch+
  +tier-hot-regime+
  +tier-wave-pinned+
  +tier-spine-locked+
  (struct-out sparse-expert-slot)
  (struct-out sparse-expert-controller)
  SpineLockedResidencyBase.
  WarmPrefetchMixin.
  HotRegimeLfuMixin.
  WavePinnedResidencyMixin.
  SparseExpertResidencyGovernor.
  sparse-residency-tier-evictable?  sparse-residency-tier-evictable?$clos-generic  sparse-residency-tier-evictable?-guarded
  sparse-residency-thrash-window    sparse-residency-thrash-window$clos-generic    sparse-residency-thrash-window-guarded
  sparse-residency-thrash-cooldown  sparse-residency-thrash-cooldown$clos-generic  sparse-residency-thrash-cooldown-guarded
  partition-micro-waves
  confine-jacobi-lookahead-experts
  execute-sparse-expert-routed-waves!
  create-sparse-expert-controller
  sparse-expert-register-spine!
  sparse-expert-register!
  sparse-expert-evict-unpinned!
  sparse-expert-admit-sub-wave!
  sparse-expert-complete-sub-wave!
  sparse-expert-speculative-prefetch!
  sparse-expert-shift-budget!
  sparse-expert-controller-stats
  sparse-expert-telemetry-reset!
  sparse-expert-telemetry-snapshot)

(declare (block) (standard-bindings) (extended-bindings))

;; Strict C4 residency tier ranks (matching `ExpertResidencyTier.tierRank` in Lean 4)
(def +tier-cold-mmap+     1)
(def +tier-warm-prefetch+ 2)
(def +tier-hot-regime+    3)
(def +tier-wave-pinned+   4)
(def +tier-spine-locked+  5)

(defstruct sparse-expert-slot
  ((key              : :t)       ;; `(layer-id . expert-id)` or symbol
   (layer-id         : :fixnum)
   (expert-id        : :fixnum)
   (byte-size        : :fixnum)
   (tier-rank        : :fixnum)
   (pin-count        : :fixnum)
   (resident?        : :boolean)
   (decayed-freq     : :fixnum)
   (last-used-epoch  : :fixnum)
   (last-evict-epoch : :fixnum))
  transparent: #t)

(defstruct sparse-expert-controller
  ((expert-budget-bytes : :fixnum)
   (spine-bytes         : :fixnum)
   (resident-bytes      : :fixnum)
   (pinned-bytes        : :fixnum)
   (epoch               : :fixnum)
   (thrash-count        : :fixnum)
   (prefetch-cooldown   : :fixnum)
   (slots-ht            : :t)
   (policy              : :t)
   (gate                : :t))
  transparent: #t)

;; C4-linearized multi-platform POO hierarchy
(.def (SpineLockedResidencyBase. self [])
  spine-rank:           +tier-spine-locked+
  spine-evictable?:     #f
  default-budget-bytes: (* 1024 1024 1024))

(.def (WarmPrefetchMixin. self [SpineLockedResidencyBase.])
  warm-rank:             +tier-warm-prefetch+
  thrash-window-epochs:  2
  thrash-cooldown-waves: 3)

(.def (HotRegimeLfuMixin. self [SpineLockedResidencyBase.])
  hot-rank:              +tier-hot-regime+
  lfu-decay-shift:       1)

(.def (WavePinnedResidencyMixin. self [SpineLockedResidencyBase.])
  pinned-rank:           +tier-wave-pinned+
  allow-unbounded-batch?: #t)

(.def (SparseExpertResidencyGovernor. self
        [WavePinnedResidencyMixin. HotRegimeLfuMixin. WarmPrefetchMixin.])
  governor-id:           'sparse-expert-residency-governor)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Lock-Free Telemetry Counters (`:std/sync/atomic`)
;; ============================================================================

(def *ser-waves-admitted-af*     (make-atomic-fxbox 0))
(def *ser-micro-splits-af*       (make-atomic-fxbox 0))
(def *ser-evictions-af*          (make-atomic-fxbox 0))
(def *ser-thrash-events-af*      (make-atomic-fxbox 0))
(def *ser-prefetch-admits-af*    (make-atomic-fxbox 0))
(def *ser-prefetch-skips-af*     (make-atomic-fxbox 0))
(def *ser-pressure-shifts-af*    (make-atomic-fxbox 0))

(def (%inc! af (d 1))
  (atomic-fxbox-fetch-add! af d (memory-order relaxed)))

(def (sparse-expert-telemetry-snapshot) => :list
  (list (cons 'waves-admitted  (atomic-fxbox-ref *ser-waves-admitted-af*  (memory-order acquire)))
        (cons 'micro-splits    (atomic-fxbox-ref *ser-micro-splits-af*    (memory-order acquire)))
        (cons 'evictions       (atomic-fxbox-ref *ser-evictions-af*       (memory-order acquire)))
        (cons 'thrash-events   (atomic-fxbox-ref *ser-thrash-events-af*   (memory-order acquire)))
        (cons 'prefetch-admits (atomic-fxbox-ref *ser-prefetch-admits-af* (memory-order acquire)))
        (cons 'prefetch-skips  (atomic-fxbox-ref *ser-prefetch-skips-af*  (memory-order acquire)))
        (cons 'pressure-shifts (atomic-fxbox-ref *ser-pressure-shifts-af* (memory-order acquire)))))

(def (sparse-expert-telemetry-reset!) => :void
  (atomic-fxbox-set! *ser-waves-admitted-af*  0 (memory-order release))
  (atomic-fxbox-set! *ser-micro-splits-af*    0 (memory-order release))
  (atomic-fxbox-set! *ser-evictions-af*       0 (memory-order release))
  (atomic-fxbox-set! *ser-thrash-events-af*   0 (memory-order release))
  (atomic-fxbox-set! *ser-prefetch-admits-af* 0 (memory-order release))
  (atomic-fxbox-set! *ser-prefetch-skips-af*  0 (memory-order release))
  (atomic-fxbox-set! *ser-pressure-shifts-af* 0 (memory-order release))
  (void))

;; ============================================================================
;; 2. Tracked CLOS-MOP Generics Over C4-Linearized POO Prototypes
;; ============================================================================

(.defgeneric sparse-residency-tier-evictable? (pol tier-rank))
(.defgeneric sparse-residency-thrash-window (pol))
(.defgeneric sparse-residency-thrash-cooldown (pol))

(defmethod/tracked (sparse-residency-tier-evictable?
                    (pol (prototype SpineLockedResidencyBase.)) tier-rank)
  (if (or (fx= tier-rank +tier-spine-locked+)
          (fx= tier-rank +tier-wave-pinned+))
    #f
    (or (fx= tier-rank +tier-warm-prefetch+)
        (fx= tier-rank +tier-hot-regime+))))

(defmethod/tracked (sparse-residency-thrash-window
                    (pol (prototype WarmPrefetchMixin.)))
  (.@ pol thrash-window-epochs))

(defmethod/tracked (sparse-residency-thrash-cooldown
                    (pol (prototype WarmPrefetchMixin.)))
  (.@ pol thrash-cooldown-waves))

;; O(1) `< 20 ns` revision-guarded dispatch via `Std.Protocols.DispatchGuard`
;; eliminating per-slot CLOS overhead inside `%pick-c4-victim` while preserving `.defmethod`.
(def %ser-evictable-guard (make-clos-revision-guard sparse-residency-tier-evictable?$clos-generic))
(def %ser-thrash-win-guard (make-clos-revision-guard sparse-residency-thrash-window$clos-generic))
(def %ser-thrash-cd-guard  (make-clos-revision-guard sparse-residency-thrash-cooldown$clos-generic))
(def %ser-default-thrash-win (:- (.@ SparseExpertResidencyGovernor. thrash-window-epochs) :fixnum))
(def %ser-default-thrash-cd  (:- (.@ SparseExpertResidencyGovernor. thrash-cooldown-waves) :fixnum))

(def (sparse-residency-tier-evictable?-guarded pol (tier-rank : :fixnum)) => :boolean
  (if (and (eq? pol SparseExpertResidencyGovernor.)
           (clos-dispatch-guard-coherent? %ser-evictable-guard))
    (if (or (fx= tier-rank +tier-spine-locked+)
            (fx= tier-rank +tier-wave-pinned+))
      #f
      (or (fx= tier-rank +tier-warm-prefetch+)
          (fx= tier-rank +tier-hot-regime+)))
    (and (sparse-residency-tier-evictable? pol tier-rank) #t)))

(def (sparse-residency-thrash-window-guarded pol) => :fixnum
  (if (and (eq? pol SparseExpertResidencyGovernor.)
           (clos-dispatch-guard-coherent? %ser-thrash-win-guard))
    %ser-default-thrash-win
    (:- (sparse-residency-thrash-window pol) :fixnum)))

(def (sparse-residency-thrash-cooldown-guarded pol) => :fixnum
  (if (and (eq? pol SparseExpertResidencyGovernor.)
           (clos-dispatch-guard-coherent? %ser-thrash-cd-guard))
    %ser-default-thrash-cd
    (:- (sparse-residency-thrash-cooldown pol) :fixnum)))

;; ============================================================================
;; 3. Unbounded Greedy Micro-Wave Partitioner (`SparseExpertResidencySafety.lean`)
;; ============================================================================

;; Partitions an arbitrary-length list of `(item . demand-bytes)` (or bare fixnum
;; demand-bytes) into disjoint micro-waves whose per-wave byte sum is `<= budget`.
;; Guarantees 100% completeness (`sum(len(w_i)) == len(items)`) and zero deadlock
;; for ANY batch size `B` (including `B = 128`, `256`, `512` > legacy 64 cap!).
(def (partition-micro-waves (budget : :fixnum) (items : :list)) => :list
  (let ((b (fxmax 1 budget)))
    (let lp ((xs items) (cur-sum 0) (cur-rev '()) (waves-rev '()))
      (if (null? xs)
        (let ((res (reverse (if (null? cur-rev)
                              waves-rev
                              (cons (reverse cur-rev) waves-rev)))))
          (when (and (pair? res) (pair? (cdr res)))
            (%inc! *ser-micro-splits-af* (fx- (length res) 1)))
          res)
        (let* ((it (car xs))
               (d  (if (pair? it) (:- (cdr it) :fixnum) (:- it :fixnum))))
          (cond
            ((fx<= (fx+ cur-sum d) b)
             (lp (cdr xs) (fx+ cur-sum d) (cons it cur-rev) waves-rev))
            ((null? cur-rev)
             ;; Single-item wave (never drops item)
             (lp (cdr xs) 0 '() (cons (list it) waves-rev)))
            (else
             (lp (cdr xs) d (list it) (cons (reverse cur-rev) waves-rev)))))))))

;; ============================================================================
;; 4. Sparse Expert Residency Controller (C4 Eviction + Pin Safety + Thrash Guard)
;; ============================================================================

(def (create-sparse-expert-controller (expert-budget-bytes : :fixnum)
                                      (policy SparseExpertResidencyGovernor.))
  => sparse-expert-controller
  (make-sparse-expert-controller
    (fxmax 1 expert-budget-bytes)
    0 0 0 0 0 0
    (make-hash-table)
    policy
    (make-completion-fifo-gate 'sparse-expert-controller)))

(def (%expert-key (layer-id : :fixnum) (expert-id : :fixnum))
  (cons layer-id expert-id))

(def (sparse-expert-register-spine! (ctrl : sparse-expert-controller)
                                    (spine-id : :symbol)
                                    (byte-size : :fixnum))
  => sparse-expert-slot
  (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
    (let* ((sz (fxmax 0 byte-size))
           (sl (make-sparse-expert-slot spine-id -1 -1 sz
                                        +tier-spine-locked+ 999999 #t 0 0 -1000000)))
      (hash-put! (sparse-expert-controller-slots-ht ctrl) spine-id sl)
      (set! (sparse-expert-controller-spine-bytes ctrl)
            (fx+ (sparse-expert-controller-spine-bytes ctrl) sz))
      sl)))

(def (sparse-expert-register! (ctrl : sparse-expert-controller)
                              (layer-id : :fixnum)
                              (expert-id : :fixnum)
                              (byte-size : :fixnum))
  => sparse-expert-slot
  (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
    (let* ((k  (%expert-key layer-id expert-id))
           (ht (sparse-expert-controller-slots-ht ctrl))
           (ex (hash-get ht k)))
      (or ex
          (let ((sl (make-sparse-expert-slot k layer-id expert-id (fxmax 1 byte-size)
                                             +tier-cold-mmap+ 0 #f 0 0 -1000000)))
            (hash-put! ht k sl)
            sl)))))

;; Select strictly lowest-precedence UNPINNED evictable resident victim:
;;   1. tier-rank ascending (`WarmPrefetch` (2) strictly before `HotRegime` (3))
;;   2. decayed-freq ascending
;;   3. last-used-epoch ascending (LRU tiebreak)
;; SpineLocked (5) and WavePinnedActive (4) / `pin-count > 0` are NEVER selected!
(def (%pick-c4-victim (ctrl : sparse-expert-controller))
  (let ((pol  (sparse-expert-controller-policy ctrl))
        (best #f))
    (hash-for-each
      (lambda (_k v)
        (let ((sl (:- v sparse-expert-slot)))
          (when (and (sparse-expert-slot-resident? sl)
                     (fx= (sparse-expert-slot-pin-count sl) 0)
                     (sparse-residency-tier-evictable?-guarded pol (sparse-expert-slot-tier-rank sl)))
            (when (or (not best)
                      (let ((bsl (:- best sparse-expert-slot)))
                        (or (fx< (sparse-expert-slot-tier-rank sl)
                                 (sparse-expert-slot-tier-rank bsl))
                            (and (fx= (sparse-expert-slot-tier-rank sl)
                                      (sparse-expert-slot-tier-rank bsl))
                                 (or (fx< (sparse-expert-slot-decayed-freq sl)
                                          (sparse-expert-slot-decayed-freq bsl))
                                     (and (fx= (sparse-expert-slot-decayed-freq sl)
                                               (sparse-expert-slot-decayed-freq bsl))
                                          (fx< (sparse-expert-slot-last-used-epoch sl)
                                               (sparse-expert-slot-last-used-epoch bsl))))))))
              (set! best sl)))))
      (sparse-expert-controller-slots-ht ctrl))
    best))

;; Leaf-locked eviction helper: collects evicted slots in order so caller runs
;; optional `evict-cb` strictly outside the controller gate.
(def (%sparse-expert-evict-unpinned-locked! (ctrl : sparse-expert-controller)
                                            (target-bytes : :fixnum))
  => :list
  (let ((ep (sparse-expert-controller-epoch ctrl)))
    (let lp ((evicted-rev '()))
      (if (fx<= (sparse-expert-controller-resident-bytes ctrl) target-bytes)
        (reverse evicted-rev)
        (let ((v (%pick-c4-victim ctrl)))
          (if (not v)
            (reverse evicted-rev)
            (let ((sl (:- v sparse-expert-slot)))
              (set! (sparse-expert-slot-resident? sl) #f)
              (set! (sparse-expert-slot-tier-rank sl) +tier-cold-mmap+)
              (set! (sparse-expert-slot-last-evict-epoch sl) ep)
              (set! (sparse-expert-controller-resident-bytes ctrl)
                    (fxmax 0 (fx- (sparse-expert-controller-resident-bytes ctrl)
                                  (sparse-expert-slot-byte-size sl))))
              (%inc! *ser-evictions-af* 1)
              (lp (cons sl evicted-rev)))))))))

;; Evict unpinned resident experts in C4 order until `resident-bytes <= target-bytes`
;; or no evictable victims remain. Invokes optional `evict-cb` strictly outside gate.
(def (sparse-expert-evict-unpinned! (ctrl : sparse-expert-controller)
                                    (target-bytes : :fixnum)
                                    (evict-cb #f))
  => :fixnum
  (let ((evicted (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
                   (%sparse-expert-evict-unpinned-locked! ctrl target-bytes))))
    (when evict-cb
      (for-each evict-cb evicted))
    (length evicted)))

;; Admit and wave-pin a micro-wave of expert keys `(layer-id . expert-id)` list.
;; Evicts ONLY unpinned C4 victims to guarantee `resident-bytes <= expert-budget-bytes`.
;; Detects regime-flip thrashing and activates speculative prefetch cooldown.
;; Returns `(values ok? pinned-slots)`.
(def (sparse-expert-admit-sub-wave! (ctrl : sparse-expert-controller)
                                    (expert-keys : :list)
                                    (evict-cb #f)
                                    (load-cb #f))
  (let-values (((ok? slots evicted loaded)
                (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
                  (let* ((ht     (sparse-expert-controller-slots-ht ctrl))
                         (pol    (sparse-expert-controller-policy ctrl))
                         (ep     (fx+ (sparse-expert-controller-epoch ctrl) 1))
                         (tw     (sparse-residency-thrash-window-guarded pol))
                         (tc     (sparse-residency-thrash-cooldown-guarded pol))
                         (budget (sparse-expert-controller-expert-budget-bytes ctrl))
                         (seen   (make-hash-table))
                         (slots  (let lp ((ks expert-keys) (acc '()))
                                   (if (null? ks)
                                     (reverse acc)
                                     (let* ((k  (car ks))
                                            (sl (hash-get ht k)))
                                       (if (and sl (not (hash-get seen k)))
                                         (begin (hash-put! seen k #t) (lp (cdr ks) (cons sl acc)))
                                         (lp (cdr ks) acc))))))
                         (need-new-bytes
                          (let lp ((ss slots) (acc 0))
                            (if (null? ss) acc
                              (let ((sl (:- (car ss) sparse-expert-slot)))
                                (lp (cdr ss) (if (sparse-expert-slot-resident? sl)
                                               acc
                                               (fx+ acc (sparse-expert-slot-byte-size sl))))))))
                         (need-pin-bytes
                          (let lp ((ss slots) (acc 0))
                            (if (null? ss) acc
                              (let ((sl (:- (car ss) sparse-expert-slot)))
                                (lp (cdr ss) (if (fx> (sparse-expert-slot-pin-count sl) 0)
                                               acc
                                               (fx+ acc (sparse-expert-slot-byte-size sl)))))))))
                    (set! (sparse-expert-controller-epoch ctrl) ep)
                    (when (fx> (sparse-expert-controller-prefetch-cooldown ctrl) 0)
                      (set! (sparse-expert-controller-prefetch-cooldown ctrl)
                            (fx- (sparse-expert-controller-prefetch-cooldown ctrl) 1)))
                    (if (fx> (fx+ (sparse-expert-controller-pinned-bytes ctrl) need-pin-bytes) budget)
                      (values #f '() '() '())
                      (let ((evicted
                             (if (fx> (fx+ (sparse-expert-controller-resident-bytes ctrl) need-new-bytes) budget)
                               (%sparse-expert-evict-unpinned-locked!
                                 ctrl (fxmax 0 (fx- budget need-new-bytes)))
                               '())))
                        (if (fx> (fx+ (sparse-expert-controller-resident-bytes ctrl) need-new-bytes) budget)
                          (values #f '() evicted '())
                          (let ((loaded-rev '()))
                            (for-each
                              (lambda (v)
                                (let ((sl (:- v sparse-expert-slot)))
                                  (unless (sparse-expert-slot-resident? sl)
                                    (when (fx<= (fx- ep (sparse-expert-slot-last-evict-epoch sl)) tw)
                                      (set! (sparse-expert-controller-thrash-count ctrl)
                                            (fx+ (sparse-expert-controller-thrash-count ctrl) 1))
                                      (set! (sparse-expert-controller-prefetch-cooldown ctrl) tc)
                                      (%inc! *ser-thrash-events-af* 1))
                                    (set! loaded-rev (cons sl loaded-rev))
                                    (set! (sparse-expert-slot-resident? sl) #t)
                                    (set! (sparse-expert-controller-resident-bytes ctrl)
                                          (fx+ (sparse-expert-controller-resident-bytes ctrl)
                                               (sparse-expert-slot-byte-size sl))))
                                  (when (fx= (sparse-expert-slot-pin-count sl) 0)
                                    (set! (sparse-expert-controller-pinned-bytes ctrl)
                                          (fx+ (sparse-expert-controller-pinned-bytes ctrl)
                                               (sparse-expert-slot-byte-size sl))))
                                  (set! (sparse-expert-slot-pin-count sl)
                                        (fx+ (sparse-expert-slot-pin-count sl) 1))
                                  (set! (sparse-expert-slot-tier-rank sl) +tier-wave-pinned+)
                                  (set! (sparse-expert-slot-decayed-freq sl)
                                        (fx+ (sparse-expert-slot-decayed-freq sl) 1))
                                  (set! (sparse-expert-slot-last-used-epoch sl) ep)))
                              slots)
                            (%inc! *ser-waves-admitted-af* 1)
                            (values #t slots evicted (reverse loaded-rev))))))))))
    (when (and evict-cb (pair? evicted))
      (for-each evict-cb evicted))
    (when (and load-cb (pair? loaded))
      (for-each load-cb loaded))
    (values ok? slots)))

;; Complete an active sub-wave: decrement wave pins & demote unpinned slots to HotRegime (3).
(def (sparse-expert-complete-sub-wave! (ctrl : sparse-expert-controller) (pinned-slots : :list)) => :void
  (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
    (for-each
      (lambda (v)
        (let ((sl (:- v sparse-expert-slot)))
          (when (and (not (fx= (sparse-expert-slot-tier-rank sl) +tier-spine-locked+))
                     (fx> (sparse-expert-slot-pin-count sl) 0))
            (let ((np (fx- (sparse-expert-slot-pin-count sl) 1)))
              (set! (sparse-expert-slot-pin-count sl) np)
              (when (fx= np 0)
                (set! (sparse-expert-slot-tier-rank sl) +tier-hot-regime+)
                (set! (sparse-expert-controller-pinned-bytes ctrl)
                      (fxmax 0 (fx- (sparse-expert-controller-pinned-bytes ctrl)
                                    (sparse-expert-slot-byte-size sl)))))))))
      pinned-slots))
  (void))

;; Speculative prefetch: strictly requires `prefetch-cooldown == 0` AND existing free
;; headroom (`resident + sz <= budget`). NEVER evicts active or hot experts!
(def (sparse-expert-speculative-prefetch! (ctrl : sparse-expert-controller)
                                          expert-key
                                          (prefetch-cb #f))
  => :boolean
  (let ((prefetched
         (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
           (let ((sl (hash-get (sparse-expert-controller-slots-ht ctrl) expert-key)))
             (if (or (not sl)
                     (sparse-expert-slot-resident? (:- sl sparse-expert-slot))
                     (fx> (sparse-expert-controller-prefetch-cooldown ctrl) 0))
               (begin (%inc! *ser-prefetch-skips-af* 1) #f)
               (let* ((s  (:- sl sparse-expert-slot))
                      (sz (sparse-expert-slot-byte-size s)))
                 (if (fx> (fx+ (sparse-expert-controller-resident-bytes ctrl) sz)
                          (sparse-expert-controller-expert-budget-bytes ctrl))
                   (begin (%inc! *ser-prefetch-skips-af* 1) #f)
                   (begin
                     (set! (sparse-expert-slot-resident? s) #t)
                     (set! (sparse-expert-slot-tier-rank s) +tier-warm-prefetch+)
                     (set! (sparse-expert-slot-last-used-epoch s) (sparse-expert-controller-epoch ctrl))
                     (set! (sparse-expert-controller-resident-bytes ctrl)
                           (fx+ (sparse-expert-controller-resident-bytes ctrl) sz))
                     (%inc! *ser-prefetch-admits-af* 1)
                     s))))))))
    (if prefetched
      (begin
        (when prefetch-cb (prefetch-cb prefetched))
        #t)
      #f)))

;; Dynamic mid-flight OS memory pressure budget shift: updates budget, activates
;; prefetch cooldown on shrinkage, and immediately drains unpinned excess.
(def (sparse-expert-shift-budget! (ctrl : sparse-expert-controller)
                                  (new-budget-bytes : :fixnum)
                                  (evict-cb #f))
  => :fixnum
  (let-values (((nb evicted)
                (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
                  (let ((old-b (sparse-expert-controller-expert-budget-bytes ctrl))
                        (nb    (fxmax 1 new-budget-bytes)))
                    (set! (sparse-expert-controller-expert-budget-bytes ctrl) nb)
                    (%inc! *ser-pressure-shifts-af* 1)
                    (if (fx< nb old-b)
                      (begin
                        (set! (sparse-expert-controller-prefetch-cooldown ctrl)
                              (fxmax 2 (sparse-expert-controller-prefetch-cooldown ctrl)))
                        (values nb (%sparse-expert-evict-unpinned-locked! ctrl nb)))
                      (values nb '()))))))
    (when (and evict-cb (pair? evicted))
      (for-each evict-cb evicted))
    nb))

;; ============================================================================
;; 5. Unified Lock-Free Tri-Path MoE + Jacobi G4 Confinement + Micro-Wave
;;    RAII Executor (`REQ-DELC-64`, `SparseExpertWaveRoutingSafety.lean`)
;; ============================================================================

;; Hardware Gap G4 Confinement: restricts speculative lookahead expert requests
;; `j-experts` strictly to the verification active set `v-experts`, guaranteeing
;; `|V_exp U J_confined| == |V_exp|` (zero extra cold expert DRAM traffic).
;; Returns `(values confined-j rejected-j)`.
(def (confine-jacobi-lookahead-experts (v-experts : :list) (j-experts : :list))
  (let ((v-ht (make-hash-table)))
    (for-each (lambda (e) (hash-put! v-ht e #t)) v-experts)
    (let lp ((xs j-experts) (kept '()) (rej '()))
      (if (null? xs)
        (values (reverse kept) (reverse rej))
        (let ((e (car xs)))
          (if (hash-key? v-ht e)
            (lp (cdr xs) (cons e kept) rej)
            (lp (cdr xs) kept (cons e rej))))))))

(def (%dedup-unique-list xs)
  (let ((seen (make-hash-table)))
    (let lp ((cur xs) (acc '()))
      (if (null? cur)
        (reverse acc)
        (let ((e (car cur)))
          (if (hash-key? seen e)
            (lp (cdr cur) acc)
            (begin
              (hash-put! seen e #t)
              (lp (cdr cur) (cons e acc)))))))))

;; Executes a routed MoE wave under strict `SparseExpertResidency` physical floor
;; and RAII `unwind-protect` wave-pin lifecycle (`0` mutexes on routing hot path,
;; `0` orphan pin leaks even on exception, `|V_exp U J_confined| == |V_exp|`).
(def (execute-sparse-expert-routed-waves!
       (ctrl : sparse-expert-controller)
       (routes : :list)
       spine-mask
       (hot-expert-ids : :list)
       exfold-tbl
       (wave-fn : :procedure)
       jacobi-lookahead-experts: (j-experts '())
       tau-fold-bps: (tau-bps 150)
       max-fold-fanin: (max-fi 4)
       pdscope-min-tokens: (pd-min 4)
       cpu-i8mm-avail?: (i8mm-ok? #t)
       expert-bytes-fn: (bytes-fn (lambda (_eid) 1))
       evict-cb: (evict-cb #f)
       load-cb: (load-cb #f))
  (let* ((routed (route-moe-prefill-tripath
                   routes spine-mask hot-expert-ids exfold-tbl
                   tau-fold-bps: tau-bps
                   max-fold-fanin: max-fi
                   pdscope-min-tokens: pd-min
                   cpu-i8mm-avail?: i8mm-ok?))
         (gpu-hot (or (hash-get routed "gpu_hot_batch") '()))
         (pd-cold (or (hash-get routed "pdscope_prefetch") '()))
         (cpu-cold (or (hash-get routed "dops_i8mm_cpu") '()))
         (v-keys  (%dedup-unique-list
                    (append
                      (map (lambda (r) (cons (:- (list-ref r 0) :fixnum) (:- (list-ref r 2) :fixnum))) gpu-hot)
                      (map (lambda (r) (cons (:- (list-ref r 0) :fixnum) (:- (list-ref r 2) :fixnum))) pd-cold)
                      (map (lambda (r) (cons (:- (list-ref r 0) :fixnum) (:- (list-ref r 2) :fixnum))) cpu-cold))))
         (v-exp   (%dedup-unique-list (map cdr v-keys))))
    (let-values (((j-kept j-rej) (confine-jacobi-lookahead-experts v-exp j-experts)))
      (let* ((items (map (lambda (lk)
                           (let* ((lid (:- (car lk) :fixnum))
                                  (eid (:- (cdr lk) :fixnum))
                                  (sz  (fxmax 1 (:- (bytes-fn eid) :fixnum))))
                             (sparse-expert-register! ctrl lid eid sz)
                             (cons lk sz)))
                         v-keys))
             (budget (sparse-expert-controller-expert-budget-bytes ctrl))
             (waves  (partition-micro-waves budget items))
             (ran    0))
        (for-each
          (lambda (sw)
            (let ((keys (map car sw)))
              (let-values (((ok? pinned-slots) (sparse-expert-admit-sub-wave! ctrl keys evict-cb load-cb)))
                (when ok?
                  (unwind-protect
                    (begin
                      (wave-fn keys)
                      (set! ran (fx+ ran 1)))
                    (sparse-expert-complete-sub-wave! ctrl pinned-slots))))))
          waves)
        (hash-put! routed "v_experts_unique" v-exp)
        (hash-put! routed "jacobi_confined_experts" j-kept)
        (hash-put! routed "jacobi_rejected_experts" j-rej)
        (hash-put! routed "micro_waves_planned" (length waves))
        (hash-put! routed "micro_waves_executed" ran)
        (hash-put! routed "resident_bytes_after" (sparse-expert-controller-resident-bytes ctrl))
        (hash-put! routed "pinned_bytes_after" (sparse-expert-controller-pinned-bytes ctrl))
        routed))))

(def (sparse-expert-controller-stats (ctrl : sparse-expert-controller)) => :list
  (with-completion-fifo-gate (sparse-expert-controller-gate ctrl)
    (list (cons 'expert-budget-bytes (sparse-expert-controller-expert-budget-bytes ctrl))
          (cons 'spine-bytes         (sparse-expert-controller-spine-bytes ctrl))
          (cons 'resident-bytes      (sparse-expert-controller-resident-bytes ctrl))
          (cons 'pinned-bytes        (sparse-expert-controller-pinned-bytes ctrl))
          (cons 'epoch               (sparse-expert-controller-epoch ctrl))
          (cons 'thrash-count        (sparse-expert-controller-thrash-count ctrl))
          (cons 'prefetch-cooldown   (sparse-expert-controller-prefetch-cooldown ctrl)))))

(register-sparse-expert-residency-port-capability!
  (make-sparse-expert-residency-port-capability
    'native-sparse-expert-residency-port
    (lambda (budget-bytes) (create-sparse-expert-controller budget-bytes))
    sparse-expert-register-spine!
    sparse-expert-register!
    partition-micro-waves))
