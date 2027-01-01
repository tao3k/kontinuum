;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/serving-convergence-coordinator
;;; Feature: ServingConvergenceCoordinator (`REQ-DELC-46`)
;;;
;;; Pure-Scheme `:clan/poo` + CLOS-MOP unified serving-plane convergence
;;; coordinator bridging HTTP 5-Tier, Decision-Head/Causal-IR, and IDWR
;;; Span-First RPC workers onto one C4-linearized 5-lane dispatch hierarchy
;;; with lock-free atomic-latch breaker eviction (ABBA-free inside `cb.mu`)
;;; and 0-byte Shadow-DRAM preserved multi-turn anchor resume across breaker
;;; trips.
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call .has? object? object-revision)
        (only-in :clan/poo/mop .defgeneric prototype clos-find-generic-function)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked))

(export
  +serving-convergence-max-seam-drift-bps+
  ServingConvergencePolicy.
  classify-serving-convergence-lane
  classify-serving-convergence-lane$clos-generic
  classify-serving-convergence-lane/fast
  ServingConvergenceCoordinatorProto.
  serving-convergence-coordinator?
  make-serving-convergence-coordinator)

(declare (block) (standard-bindings) (extended-bindings))

(def +serving-convergence-max-seam-drift-bps+ 800)

;; C4-linearized 5-lane serving convergence policy:
;;   1. zero-gpu-proof-or-l0 (0 GPU, 0 locks — immune to breaker/pressure)
;;   2. fail-closed-pressure-deny (breaker open or memory pressure denied)
;;   3. idwr-gpu-exact-lcp (live GPU KV+GDN zero-reset exact LCP hit)
;;   4. shadow-dram-preserved-resume (0-byte Shadow-DRAM anchor restore <= 800 bps seam)
;;   5. breaker-fenced-gpu-wave (concave breaker-admitted GPU wave)
(.def (ServingConvergencePolicy. self)
  policy-name: 'unified-serving-convergence-c4
  max-seam-drift-bps: +serving-convergence-max-seam-drift-bps+
  lane-precedence:
  '(zero-gpu-proof-or-l0
    idwr-gpu-exact-lcp
    shadow-dram-preserved-resume
    breaker-fenced-gpu-wave
    fail-closed-pressure-deny))

(.defgeneric classify-serving-convergence-lane
  (policy zero-gpu-ready? breaker-open? gpu-exact-lcp?
   shadow-dram-ready? seam-drift-bps pressure-admit?))

(defmethod/tracked (classify-serving-convergence-lane
                     (policy (prototype ServingConvergencePolicy.))
                     zero-gpu-ready?
                     breaker-open?
                     gpu-exact-lcp?
                     shadow-dram-ready?
                     seam-drift-bps
                     pressure-admit?)
  (let ((max-seam (if (fixnum? (.@ policy max-seam-drift-bps))
                    (:- (.@ policy max-seam-drift-bps) :fixnum)
                    +serving-convergence-max-seam-drift-bps+)))
    (cond
      (zero-gpu-ready?
       'zero-gpu-proof-or-l0)
      ((or breaker-open? (not pressure-admit?))
       'fail-closed-pressure-deny)
      (gpu-exact-lcp?
       'idwr-gpu-exact-lcp)
      ((and shadow-dram-ready?
            (fixnum? seam-drift-bps)
            (fx>= seam-drift-bps 0)
            (fx<= seam-drift-bps max-seam))
       'shadow-dram-preserved-resume)
      (else
       'breaker-fenced-gpu-wave))))

(def %gf-serving-conv-lane   (clos-find-generic-function 'classify-serving-convergence-lane))
(def %rev0-serving-conv-lane (object-revision %gf-serving-conv-lane))

;; Revision-checked O(1) CLOS fast path (`clos_gen_checked_monitor_preserves_zero_stale_bypass`).
(def (classify-serving-convergence-lane/fast
       policy zero-gpu-ready? breaker-open? gpu-exact-lcp?
       shadow-dram-ready? seam-drift-bps pressure-admit?)
  (if (and (eq? policy ServingConvergencePolicy.)
           (fx= (object-revision %gf-serving-conv-lane) %rev0-serving-conv-lane))
    (cond
      (zero-gpu-ready?
       'zero-gpu-proof-or-l0)
      ((or breaker-open? (not pressure-admit?))
       'fail-closed-pressure-deny)
      (gpu-exact-lcp?
       'idwr-gpu-exact-lcp)
      ((and shadow-dram-ready?
            (fixnum? seam-drift-bps)
            (fx>= seam-drift-bps 0)
            (fx<= seam-drift-bps +serving-convergence-max-seam-drift-bps+))
       'shadow-dram-preserved-resume)
      (else
       'breaker-fenced-gpu-wave))
    (classify-serving-convergence-lane
      policy zero-gpu-ready? breaker-open? gpu-exact-lcp?
      shadow-dram-ready? seam-drift-bps pressure-admit?)))

(def (%tok-prefix? (pref : :list) (xs : :list)) => :boolean
  (let lp ((a pref) (b xs))
    => :boolean
    (cond
      ((null? a) #t)
      ((null? b) #f)
      ((and (fixnum? (car a)) (fixnum? (car b))
            (fx= (:- (car a) :fixnum) (:- (car b) :fixnum)))
       (lp (cdr a) (cdr b)))
      (else #f))))

(defstruct %serving-conv-state
  (policy
   (evict-req-box       : AtomicFxBox)
   (evict-ack-box       : AtomicFxBox)
   (prefix-epoch-box    : AtomicFxBox)
   (shadow-anchor-box   : AtomicBox)
   (shadow-demotions-b  : AtomicFxBox)
   (shadow-resumes-b    : AtomicFxBox)
   (zero-gpu-rescues-b  : AtomicFxBox)
   (breaker-denies-b    : AtomicFxBox)
   (zero-copy-bytes-b   : AtomicFxBox))
  final: #t)

(.def (ServingConvergenceCoordinatorProto. self)
  coordinator-tag: 'serving-convergence-coordinator
  state: #f

  .policy:
  (lambda ()
    (%serving-conv-state-policy (:- (.@ self state) %serving-conv-state)))

  .classify-lane:
  (lambda (zero-gpu-ready? breaker-open? gpu-exact-lcp?
           shadow-dram-ready? seam-drift-bps pressure-admit?)
    (let* ((st (:- (.@ self state) %serving-conv-state))
           (pol (%serving-conv-state-policy st)))
      (classify-serving-convergence-lane/fast
        pol zero-gpu-ready? breaker-open? gpu-exact-lcp?
        shadow-dram-ready? seam-drift-bps pressure-admit?)))

  ;; Publish an immutable dual-shadow multi-turn anchor (0 extra GPU->DRAM copies
  ;; required when a breaker later trips and evicts the GPU resident copy).
  .record-live-anchor!:
  (lambda (tok-list (byte-footprint 0))
    (let* ((st (:- (.@ self state) %serving-conv-state))
           (tlen (if (list? tok-list) (length tok-list) 0)))
      (if (fx<= tlen 0)
        0
        (let* ((ep (fx+ (atomic-fxbox-fetch-add!
                          (%serving-conv-state-prefix-epoch-box st) 1
                          (memory-order acquire-release))
                        1))
               (bfoot (if (and (fixnum? byte-footprint) (fx>= byte-footprint 0))
                        byte-footprint 0))
               (anc (vector ep tlen tok-list bfoot)))
          (atomic-box-set! (%serving-conv-state-shadow-anchor-box st) anc (memory-order release))
          ep))))

  ;; 100% LOCK-FREE breaker eviction latch safe to run inside `cb.mu` on-trip hooks!
  ;; Never acquires any worker mutex -> ABBA deadlock is mathematically impossible.
  ;; Preserves the dual-shadow DRAM anchor (`0` bytes copied on demotion).
  .latch-breaker-evict!:
  (lambda ()
    (let* ((st  (:- (.@ self state) %serving-conv-state))
           (req (fx+ (atomic-fxbox-fetch-add!
                       (%serving-conv-state-evict-req-box st) 1
                       (memory-order acquire-release))
                     1))
           (anc (atomic-box-ref (%serving-conv-state-shadow-anchor-box st)
                                (memory-order acquire))))
      (when (vector? anc)
        (atomic-fxbox-fetch-add! (%serving-conv-state-shadow-demotions-b st) 1 (memory-order relaxed)))
      req))

  .evict-req-seq:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (atomic-fxbox-ref (%serving-conv-state-evict-req-box st) (memory-order acquire))))

  .evict-ack-seq:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (atomic-fxbox-ref (%serving-conv-state-evict-ack-box st) (memory-order acquire))))

  .pending-evict-lag:
  (lambda ()
    (let* ((st  (:- (.@ self state) %serving-conv-state))
           (req (atomic-fxbox-ref (%serving-conv-state-evict-req-box st) (memory-order acquire)))
           (ack (atomic-fxbox-ref (%serving-conv-state-evict-ack-box st) (memory-order acquire))))
      (fxmax 0 (fx- req ack))))

  .ack-evict!:
  (lambda (req-seq)
    (let* ((st (:- (.@ self state) %serving-conv-state))
           (ab (%serving-conv-state-evict-ack-box st)))
      (let lp ()
        (let ((cur (atomic-fxbox-ref ab (memory-order acquire))))
          (if (fx>= cur req-seq)
            cur
            (if (fx= (atomic-fxbox-compare-and-swap! ab cur req-seq (memory-order acquire-release)) cur)
              req-seq
              (lp)))))))

  .shadow-anchor-present?:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (vector? (atomic-box-ref (%serving-conv-state-shadow-anchor-box st)
                               (memory-order acquire)))))

  ;; Attempt zero-copy Shadow-DRAM preserved anchor resume after breaker recovery.
  ;; Returns `(values lane matched-len anchor-epoch)`.
  .try-resume-shadow-anchor:
  (lambda (prompt-toks (seam-drift-bps 0) (breaker-open? #f) (pressure-admit? #t))
    (let* ((st   (:- (.@ self state) %serving-conv-state))
           (anc  (atomic-box-ref (%serving-conv-state-shadow-anchor-box st)
                                 (memory-order acquire)))
           (plen (if (list? prompt-toks) (length prompt-toks) 0))
           (ok?  (and (vector? anc)
                      (fx> plen 1)
                      (fx< (:- (vector-ref anc 1) :fixnum) plen)
                      (%tok-prefix? (:- (vector-ref anc 2) :list) prompt-toks)))
           (lane (classify-serving-convergence-lane/fast
                   (%serving-conv-state-policy st)
                   #f breaker-open? #f ok? seam-drift-bps pressure-admit?)))
      (cond
        ((eq? lane 'shadow-dram-preserved-resume)
         (atomic-fxbox-fetch-add! (%serving-conv-state-shadow-resumes-b st) 1 (memory-order relaxed))
         (values lane
                 (:- (vector-ref anc 1) :fixnum)
                 (:- (vector-ref anc 0) :fixnum)))
        ((eq? lane 'fail-closed-pressure-deny)
         (atomic-fxbox-fetch-add! (%serving-conv-state-breaker-denies-b st) 1 (memory-order relaxed))
         (values lane 0 0))
        (else
         (values lane 0 0)))))

  .record-zero-gpu-rescue!:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (atomic-fxbox-fetch-add! (%serving-conv-state-zero-gpu-rescues-b st) 1 (memory-order relaxed))))

  .record-breaker-deny!:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (atomic-fxbox-fetch-add! (%serving-conv-state-breaker-denies-b st) 1 (memory-order relaxed))))

  .clear-shadow-anchor!:
  (lambda ()
    (let ((st (:- (.@ self state) %serving-conv-state)))
      (atomic-box-set! (%serving-conv-state-shadow-anchor-box st) #f (memory-order release))
      (void)))

  .telemetry-snapshot:
  (lambda ()
    (let* ((st  (:- (.@ self state) %serving-conv-state))
           (anc (atomic-box-ref (%serving-conv-state-shadow-anchor-box st) (memory-order acquire)))
           (req (atomic-fxbox-ref (%serving-conv-state-evict-req-box st) (memory-order acquire)))
           (ack (atomic-fxbox-ref (%serving-conv-state-evict-ack-box st) (memory-order acquire))))
      `((prefix-epoch           . ,(atomic-fxbox-ref (%serving-conv-state-prefix-epoch-box st) (memory-order acquire)))
        (evict-req-seq          . ,req)
        (evict-ack-seq          . ,ack)
        (pending-evict-lag      . ,(fxmax 0 (fx- req ack)))
        (shadow-anchor-present? . ,(vector? anc))
        (shadow-anchor-len      . ,(if (vector? anc) (vector-ref anc 1) 0))
        (shadow-demotions       . ,(atomic-fxbox-ref (%serving-conv-state-shadow-demotions-b st) (memory-order acquire)))
        (shadow-resumes         . ,(atomic-fxbox-ref (%serving-conv-state-shadow-resumes-b st) (memory-order acquire)))
        (zero-gpu-rescues       . ,(atomic-fxbox-ref (%serving-conv-state-zero-gpu-rescues-b st) (memory-order acquire)))
        (breaker-denies         . ,(atomic-fxbox-ref (%serving-conv-state-breaker-denies-b st) (memory-order acquire)))
        (demote-copy-bytes      . ,(atomic-fxbox-ref (%serving-conv-state-zero-copy-bytes-b st) (memory-order acquire)))))))

(def (serving-convergence-coordinator? obj) => :boolean
  (if (and (object? obj)
           (.has? obj coordinator-tag)
           (eq? (.@ obj coordinator-tag) 'serving-convergence-coordinator))
    #t #f))

(def (make-serving-convergence-coordinator (policy ServingConvergencePolicy.))
  (let ((st (make-%serving-conv-state
              policy
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-box #f)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0))))
    (.def (inst self [ServingConvergenceCoordinatorProto.])
      state: st)
    inst))
