;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-Inherited Pure-Gambit Short-Circuit Epistemic MMU
;;; (`runtime/emmu-kv/short-circuit-mmu.ss`, ADR-0191).
;;;
;;; Uses Gerbil POO prototype inheritance (`:clan/poo/object`) to compose the
;;; post-bandwidth Short-Circuit EMMU cleanly with zero integer-enum or struct
;;; boilerplate (`docs/designs/epistemic-mmu-short-circuit-architecture.org`):
;;;   - Translation Levels: `L0MorphismTlbLevel.`, `L1SlcMicroCoreLevel.`, `L2EpistemicFaultLevel.`
;;;     inheriting from `EpistemicLevelBase.`.
;;;   - Composable EMMU Chain: `EpistemicTlbMixin.` -> `UpwardCompilerMixin.` ->
;;;     `ResidualStateMixin.` -> `FaultElevatorMixin.` -> `ShortCircuitEmmu.`
;;;     (backed directly by `gambit-emmu-slab` 128B `still` `u64vector` slab).

(import (only-in :clan/poo/object .def .o .@ .call)
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab)

(export EpistemicLevelBase.
        L0MorphismTlbLevel.
        L1SlcMicroCoreLevel.
        L2EpistemicFaultLevel.
        EpistemicTlbMixin.
        UpwardCompilerMixin.
        ResidualStateMixin.
        FaultElevatorMixin.
        ShortCircuitEmmu.
        make-eva
        make-short-circuit-emmu-instance)

;; ── 1. Polymorphic Translation Level Prototypes (zero integer enum tags) ──
(.def (EpistemicLevelBase. self)
  level-name: 'base
  dram-weight-bytes: 0
  wakes-gpu?: #f
  admit?: (lambda (_mmu _eva) #f))

(.def (L0MorphismTlbLevel. self [EpistemicLevelBase.])
  level-name: 'l0-morphism-tlb
  dram-weight-bytes: 0
  wakes-gpu?: #f
  max-trust-radius: +emmu-default-trust-radius+)

(.def (L1SlcMicroCoreLevel. self [EpistemicLevelBase.])
  level-name: 'l1-slc-micro-core
  dram-weight-bytes: 0
  wakes-gpu?: #f
  min-choices: 2
  max-choices: 16
  admit?: (lambda (_mmu eva)
            (and (not (.@ eva audit-zero-ulp?))
                 (let ((c (.@ eva legal-choices)))
                   (and (fx>= c (.@ self min-choices))
                        (fx<= c (.@ self max-choices)))))))

(.def (L2EpistemicFaultLevel. self [EpistemicLevelBase.])
  level-name: 'l2-epistemic-fault
  wakes-gpu?: #t
  admit?: (lambda (_mmu _eva) #t))

;; Lightweight POO EVA (Epistemic Virtual Address) constructor
(def (make-eva split-merkle-spine choice-context intent-schema invariant-mask fwht-lanes
               (legal-choices : :fixnum := 0) (audit-zero-ulp? : :boolean := #f))
  (.o (split-merkle-spine := split-merkle-spine)
      (choice-context     := choice-context)
      (intent-schema      := intent-schema)
      (invariant-mask     := invariant-mask)
      (fwht-lanes         := fwht-lanes)
      (legal-choices      := legal-choices)
      (audit-zero-ulp?    := audit-zero-ulp?)))

(def (%eva-key eva)
  (bitwise-xor (mask-unboxed-lane (.@ eva split-merkle-spine))
               (arithmetic-shift (fxand (.@ eva intent-schema) #xFFFFF) 20)
               (fxand (.@ eva choice-context) #xFFFFF)))

;; ── 2. Mixin 1: L0/L1/L2 Zero-DRAM Translation & Module-Scoped <= 8 MiB TLB ──
(.def (EpistemicTlbMixin. self [AlgorithmEngineBase.])
  feature-name: 'epistemic-tlb
  implementation-name: 'pure-gambit-short-circuit-tlb
  zero-ulp-exact?: #t
  tlb-quota-bytes: (* 8 1024 1024)
  default-trust-radius: +emmu-default-trust-radius+
  levels: (list L0MorphismTlbLevel. L1SlcMicroCoreLevel. L2EpistemicFaultLevel.)

  translate:
  (lambda (eva)
    (let ((st (.@ self state)))
      (if (.@ eva audit-zero-ulp?)
        (begin
          (atomic-fxbox-fetch-add! (hash-ref st 'l2-faults) 1)
          (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel))
        (let* ((key (%eva-key eva))
               (slot (with-lock (hash-ref st 'mu)
                       (lambda () (hash-get (hash-ref st 'slot-index) key)))))
          (if (and (fixnum? slot) (fx>= slot 0))
            (let-values (((hit? handler)
                          (gambit-emmu-slab-lookup-tlb
                           (hash-ref st 'slab) slot
                           (.@ eva split-merkle-spine)
                           (.@ eva invariant-mask)
                           (.@ eva intent-schema)
                           (.@ eva fwht-lanes))))
              (if hit?
                (begin
                  (atomic-fxbox-fetch-add! (hash-ref st 'l0-hits) 1)
                  (values L0MorphismTlbLevel. slot handler))
                (begin
                  (atomic-fxbox-fetch-add! (hash-ref st 'l2-faults) 1)
                  (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel))))
            (if ((.@ L1SlcMicroCoreLevel. admit?) self eva)
              (begin
                (atomic-fxbox-fetch-add! (hash-ref st 'l1-hits) 1)
                (values L1SlcMicroCoreLevel. -1 #f))
              (begin
                (atomic-fxbox-fetch-add! (hash-ref st 'l2-faults) 1)
                (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel)))))))))

;; ── 3. Mixin 2: Probationary Upward Compilation (N >= 3) & Subsumption GC ──
(.def (UpwardCompilerMixin. self [EpistemicTlbMixin.])
  probation-hits-required: +emmu-probation-hits-required+

  install-l0!:
  (lambda (slot eva handler (warm-res #f) (trust-radius (.@ self default-trust-radius)))
    (let* ((st (.@ self state))
           (slab (hash-ref st 'slab))
           (key (%eva-key eva)))
      (gambit-emmu-slab-install-morphism!
       slab slot (.@ eva split-merkle-spine) (.@ eva invariant-mask)
       (.@ eva intent-schema) (.@ eva fwht-lanes) handler
       trust-radius: (fxmin trust-radius (.@ L0MorphismTlbLevel. max-trust-radius)))
      (with-lock (hash-ref st 'mu)
        (lambda ()
          (let ((prev? (hash-get (hash-ref st 'slot-index) key)))
            (hash-put! (hash-ref st 'slot-index) key slot)
            (when warm-res (hash-put! (hash-ref st 'warm-residuals) slot warm-res))
            (hash-remove! (hash-ref st 'nvme-evicted) slot)
            (unless prev? (atomic-fxbox-fetch-add! (hash-ref st 'active-bytes) 128)))))
      slot))

  confirm-hit!:
  (lambda (slot)
    (let* ((st (.@ self state))
           (slab (hash-ref st 'slab))
           (was-grad? (gambit-emmu-slab-graduated? slab slot))
           (now-grad? (gambit-emmu-slab-record-clean-hit! slab slot)))
      (when (and now-grad? (not was-grad?))
        (atomic-fxbox-fetch-add! (hash-ref st 'graduations) 1)
        (with-lock (hash-ref st 'mu)
          (lambda ()
            (when (hash-get (hash-ref st 'warm-residuals) slot)
              (hash-remove! (hash-ref st 'warm-residuals) slot)
              (hash-put! (hash-ref st 'nvme-evicted) slot #t)
              (atomic-fxbox-fetch-add! (hash-ref st 'nvme-evictions) 1)))))
      now-grad?))

  record-deopt!:
  (lambda (slot delta)
    (let ((st (.@ self state)))
      (atomic-fxbox-fetch-add! (hash-ref st 'deopts) 1)
      (let ((new-r (gambit-emmu-slab-record-counterexample! (hash-ref st 'slab) slot delta)))
        (with-lock (hash-ref st 'mu)
          (lambda () (values new-r (hash-get (hash-ref st 'warm-residuals) slot)))))))

  subsumption-gc!:
  (lambda (subsumed-slots)
    (let ((st (.@ self state)) (reclaimed 0))
      (for-each
       (lambda (slot)
         (gambit-emmu-slab-revoke-morphism! (hash-ref st 'slab) slot)
         (with-lock (hash-ref st 'mu)
           (lambda ()
             (hash-remove! (hash-ref st 'warm-residuals) slot)
             (hash-remove! (hash-ref st 'nvme-evicted) slot)
             (let ((cur (atomic-fxbox-ref (hash-ref st 'active-bytes))))
               (when (fx>= cur 128) (atomic-fxbox-set! (hash-ref st 'active-bytes) (fx- cur 128))))
             (set! reclaimed (fx+ reclaimed 1)))))
       subsumed-slots)
      (when (fx> reclaimed 0) (atomic-fxbox-fetch-add! (hash-ref st 'gc-reclaimed) reclaimed))
      reclaimed)))

;; ── 4. Mixin 3: Lossless Orthogonal Residual Partition & Margin-Safe Attention ──
(.def (ResidualStateMixin. self [UpwardCompilerMixin.])
  partition-residual:
  (lambda (raw-tokens sym-tokens extract-cost attn-cost-per-tok (audit-zero-ulp? #f))
    (let* ((raw (fxmax 0 raw-tokens))
           (sym (fxmin raw (fxmax 0 sym-tokens)))
           (res (fx- raw sym))
           (use-res? (and (not audit-zero-ulp?) (fx> sym 0)
                          (fl< extract-cost (fl* (exact->inexact sym) attn-cost-per-tok)))))
      (.o (raw-tokens        := raw)
          (sym-tokens        := (if use-res? sym 0))
          (res-tokens        := (if use-res? res raw))
          (use-residual?     := use-res?)
          (no-allocate-dram? := use-res?)
          (audit-bypass?     := audit-zero-ulp?))))

  interval-attn-certified?:
  (lambda (logit1 logit2 max-perturb (audit-zero-ulp? #f))
    (and (not audit-zero-ulp?)
         (fl>= max-perturb 0.0)
         (fl> (fl- logit1 logit2) (fl* 2.0 max-perturb)))))

;; ── 5. Mixin 4: 3-Trigger Fault Elevator & 4-Tier VSync-Bounded Drafting ──
(.def (FaultElevatorMixin. self [ResidualStateMixin.])
  elevator-batch-trigger: 4
  elevator-fg-deadline-us: 2000
  vsync-slice-budget-us: 1500
  vsync-max-tree-width: 16

  elevator-enqueue!:
  (lambda (actor-id eva foreground? now-us (payload #f))
    (let ((st (.@ self state)))
      (with-lock (hash-ref st 'mu)
        (lambda ()
          (let ((item (.o (actor-id := actor-id) (eva := eva) (foreground? := foreground?)
                          (enqueue-us := now-us) (payload := payload)))
                (q (hash-ref st 'elevator-queue)))
            (hash-put! st 'elevator-queue (cons item q))
            (fx+ (length q) 1))))))

  elevator-should-dispatch?:
  (lambda (runnable-symbolic now-us)
    (let ((st (.@ self state)))
      (with-lock (hash-ref st 'mu)
        (lambda ()
          (let* ((q (hash-ref st 'elevator-queue))
                 (depth (length q)))
            (cond
             ((fx= depth 0) #f)
             ((fx<= runnable-symbolic 0) 'zero-runnable-symbolic)
             ((fx>= depth (.@ self elevator-batch-trigger)) 'batch-depth)
             (else
              (let lp ((xs q) (oldest 0))
                (cond
                 ((null? xs) (and (>= oldest (.@ self elevator-fg-deadline-us)) 'foreground-deadline))
                 ((.@ (car xs) foreground?)
                  (let ((age (- now-us (.@ (car xs) enqueue-us))))
                    (lp (cdr xs) (if (> age oldest) age oldest))))
                 (else (lp (cdr xs) oldest)))))))))))

  elevator-drain!:
  (lambda ()
    (let ((st (.@ self state)))
      (with-lock (hash-ref st 'mu)
        (lambda ()
          (let ((items (reverse (hash-ref st 'elevator-queue))))
            (hash-put! st 'elevator-queue '())
            items)))))

  draft-tier-admit:
  (lambda (legal-choices copy-hit? rank-hits rank-tries cost-l3 cost-rank)
    (cond
     ((fx= legal-choices 1) 'tier0-forced-span)
     (copy-hit? 'tier1-zero-dram-copy)
     ((and (fx>= legal-choices 2) (fx<= legal-choices 16)
           (or (fx= rank-tries 0)
               (fl> (fl* (exact->inexact rank-hits) cost-l3)
                    (fl* (exact->inexact rank-tries) cost-rank))))
      'tier2-ast-narrowed-ranker)
     (else 'tier3-direct-backbone)))

  clamp-tree-width:
  (lambda (req-width (us-per-node 90) (budget-us (.@ self vsync-slice-budget-us)))
    (let* ((max-by-us (fxmax 1 (fxquotient (fxmin budget-us (.@ self vsync-slice-budget-us))
                                           (fxmax 1 us-per-node)))))
      (fxmax 1 (fxmin req-width (fxmin (.@ self vsync-max-tree-width) max-by-us))))))

;; ── 6. Unified Composable Short-Circuit EMMU Prototype ──
(.def (ShortCircuitEmmu. self [FaultElevatorMixin.])
  feature-name: 'short-circuit-emmu
  implementation-name: 'pure-gambit-poo-short-circuit-emmu
  module-id: "default"

  stats:
  (lambda ()
    (let ((st (.@ self state)))
      (list (cons 'module-id (.@ self module-id))
            (cons 'active-bytes (atomic-fxbox-ref (hash-ref st 'active-bytes)))
            (cons 'quota-bytes (.@ self tlb-quota-bytes))
            (cons 'l0-hits (atomic-fxbox-ref (hash-ref st 'l0-hits)))
            (cons 'l1-hits (atomic-fxbox-ref (hash-ref st 'l1-hits)))
            (cons 'l2-faults (atomic-fxbox-ref (hash-ref st 'l2-faults)))
            (cons 'deopts (atomic-fxbox-ref (hash-ref st 'deopts)))
            (cons 'graduations (atomic-fxbox-ref (hash-ref st 'graduations)))
            (cons 'nvme-evictions (atomic-fxbox-ref (hash-ref st 'nvme-evictions)))
            (cons 'gc-reclaimed (atomic-fxbox-ref (hash-ref st 'gc-reclaimed)))
            (cons 'slab (gambit-emmu-slab-stats (hash-ref st 'slab)))))))

(def (make-short-circuit-emmu-instance (mod-id : :string)
                                       (max-cells : :fixnum := 1024)
                                       (quota : :fixnum := (* 8 1024 1024)))
  (let* ((eff-quota (fxmin (fxmax quota 4096) (* 8 1024 1024)))
         (cells (fxmin (fxmax max-cells 16) (fxmax 16 (fxquotient eff-quota 128))))
         (st (make-hash-table)))
    (hash-put! st 'slab (gambit-emmu-slab-create cells))
    (hash-put! st 'mu (make-mutex 'short-circuit-emmu))
    (hash-put! st 'slot-index (make-hash-table))
    (hash-put! st 'warm-residuals (make-hash-table))
    (hash-put! st 'nvme-evicted (make-hash-table))
    (hash-put! st 'elevator-queue '())
    (hash-put! st 'active-bytes (make-atomic-fxbox 0))
    (hash-put! st 'l0-hits (make-atomic-fxbox 0))
    (hash-put! st 'l1-hits (make-atomic-fxbox 0))
    (hash-put! st 'l2-faults (make-atomic-fxbox 0))
    (hash-put! st 'deopts (make-atomic-fxbox 0))
    (hash-put! st 'graduations (make-atomic-fxbox 0))
    (hash-put! st 'nvme-evictions (make-atomic-fxbox 0))
    (hash-put! st 'gc-reclaimed (make-atomic-fxbox 0))
    (.o (:: @ ShortCircuitEmmu.)
        (module-id := mod-id)
        (tlb-quota-bytes := eff-quota)
        (state := st))))
