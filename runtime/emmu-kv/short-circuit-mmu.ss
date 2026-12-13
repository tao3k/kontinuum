;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-Inherited Pure-Gambit Short-Circuit Epistemic MMU
;;; (`runtime/emmu-kv/short-circuit-mmu.ss`, ADR-0191 / Ceiling XXXIX).
;;;
;;; Uses Gerbil POO prototype inheritance (`:clan/poo/object`) and ADR-0203
;;; tracked CLOS-MOP (`defmethod/tracked`) to compose the entropy-law
;;; Short-Circuit EMMU cleanly with zero FFI and zero-alloc hot L0 path:
;;;   - Translation Levels: `L0MorphismTlbLevel.`, `L1SlcMicroCoreLevel.`, `L2EpistemicFaultLevel.`
;;;     inheriting from `EpistemicLevelBase.`.
;;;   - Composable EMMU Chain: `EpistemicTlbMixin.` -> `UpwardCompilerMixin.` ->
;;;     `ResidualStateMixin.` -> `FaultElevatorMixin.` -> `EpistemicPersistenceMixin.`
;;;     -> `ShortCircuitEmmu.` backed by typed `final: #t` `short-circuit-emmu-state`
;;;     and ARM64-fenced tombstone-free `gambit-emmu-slab`.

(import (only-in :clan/poo/object .def .o .@ .call)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        (prefix-in :tao3k/kontinuum/std/algorithms/epistemic-governor gov.)
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab)

(export EpistemicLevelBase.
        L0MorphismTlbLevel.
        L1SlcMicroCoreLevel.
        L2EpistemicFaultLevel.
        EpistemicTlbMixin.
        UpwardCompilerMixin.
        ResidualStateMixin.
        FaultElevatorMixin.
        EpistemicPersistenceMixin.
        ShortCircuitEmmu.
        (struct-out short-circuit-emmu-state)
        make-eva
        eva-key-parts
        make-short-circuit-emmu-instance)

;; ── 0. Typed `final: #t` Runtime State Struct (REQ-ESDH-5 / M38e: 0 hash probe on hot path) ──
(defstruct short-circuit-emmu-state
  ((slab           : gambit-emmu-slab)
   (rx-ring        : still-byte-ring)
   (tx-ring        : still-byte-ring)
   (mu             : :t)
   (warm-residuals : :t)
   (nvme-evicted   : :t)
   (elevator-queue : :list)
   (slab-ready     : :t)
   (runtime-online : :t)
   (hydrated-gen   : :t)
   (active-bytes   : :t)
   (l0-hits        : :t)
   (l1-hits        : :t)
   (l2-faults      : :t)
   (deopts         : :t)
   (graduations    : :t)
   (nvme-evictions : :t)
   (gc-reclaimed   : :t))
  final: #t)

(def (%sync-active-bytes! (rs : short-circuit-emmu-state)) => :fixnum
  (let ((ab (fx* (gambit-emmu-slab-dir-count rs.slab) 128)))
    (atomic-fxbox-set! rs.active-bytes ab (memory-order release))
    ab))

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

;; Zero-allocation 60-bit fixnum avalanche mixer for `(bisim-hash, domain-tag, choice-ctx)`.
;; Single Source of Truth across `short-circuit-mmu`, `short-circuit-serving`, and
;; `epistemic-serving-bridge`. Prevents linear XOR cancellation when `bisim-hash` and
;; `choice-ctx` co-increment (e.g. `(#x1001, 1)` vs `(#x1003, 3)`).
(def (eva-key-parts bisim-hash domain-tag choice-ctx) => :fixnum
  (let* ((a  (mask-unboxed-lane bisim-hash))
         (b  (##fxand domain-tag #xFFFFF))
         (c  (##fxand choice-ctx #xFFFFF))
         (a0 (##fxand a #x3FFFFFFF))
         (a1 (##fxarithmetic-shift-right a 30))
         (m1 (##fx* a0 #x9E3779B))
         (m2 (##fx* (##fxand (##fxxor a1 b) #x3FFFFFFF) #x85EBCA7))
         (m3 (##fx* c #xC2B2AE3))
         (h  (mask-unboxed-lane
               (##fxxor m1
                        (##fxarithmetic-shift-left (##fxand m2 #xFFFFFFF) 17)
                        (##fxarithmetic-shift-right m2 13)
                        m3
                        (##fxarithmetic-shift-left (##fxand m3 #xFFFFF) 29)))))
    (if (##fx= h 0) 1 h)))

(def (%eva-key eva)
  (eva-key-parts (.@ eva split-merkle-spine)
                 (.@ eva intent-schema)
                 (.@ eva choice-context)))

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
    (let ((rs (.@ self rt-state)))
      (if (.@ eva audit-zero-ulp?)
        (begin
          (atomic-fxbox-fetch-add! (short-circuit-emmu-state-l2-faults rs) 1 (memory-order relaxed))
          (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel))
        (let* ((slab (short-circuit-emmu-state-slab rs))
               (key  (%eva-key eva))
               ;; Lock-free, ARM64-fenced, tombstone-free flat `still` directory lookup.
               (slot (gambit-emmu-slab-dir-lookup slab key)))
          (if (fx>= slot 0)
            (let-values (((hit? handler)
                          (gambit-emmu-slab-lookup-tlb
                           slab slot
                           (.@ eva split-merkle-spine)
                           (.@ eva invariant-mask)
                           (.@ eva intent-schema)
                           (.@ eva fwht-lanes))))
              (if (eq? hit? 'l0-hit)
                (begin
                  (atomic-fxbox-fetch-add! (short-circuit-emmu-state-l0-hits rs) 1 (memory-order relaxed))
                  (values L0MorphismTlbLevel. slot handler))
                (begin
                  (atomic-fxbox-fetch-add! (short-circuit-emmu-state-l2-faults rs) 1 (memory-order relaxed))
                  (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel))))
            (if ((.@ L1SlcMicroCoreLevel. admit?) self eva)
              (begin
                (atomic-fxbox-fetch-add! (short-circuit-emmu-state-l1-hits rs) 1 (memory-order relaxed))
                (values L1SlcMicroCoreLevel. -1 #f))
              (begin
                (atomic-fxbox-fetch-add! (short-circuit-emmu-state-l2-faults rs) 1 (memory-order relaxed))
                (values L2EpistemicFaultLevel. -1 %emmu-deopt-sentinel)))))))))

;; ── 3. Mixin 2: Probationary Upward Compilation (N >= 3) & Tombstone-Free Subsumption GC ──
(.def (UpwardCompilerMixin. self [EpistemicTlbMixin.])
  probation-hits-required: +emmu-probation-hits-required+

  install-l0!:
  (lambda (slot eva handler (warm-res #f) (trust-radius (.@ self default-trust-radius))
                (rule-id 0) (guard-ir-digest 0))
    (let* ((rs   (.@ self rt-state))
           (slab (short-circuit-emmu-state-slab rs))
           (cap  (gambit-emmu-slab-capacity slab)))
      (if (or (not (fixnum? slot)) (fx< slot 0) (fx>= slot cap))
        -1
        (let ((key (%eva-key eva)))
          ;; Fused atomic cell + tombstone-free directory install (`REQ-ESDH-2`).
          (gambit-emmu-slab-install-with-dir!
           slab slot key
           (.@ eva split-merkle-spine) (.@ eva invariant-mask)
           (.@ eva intent-schema) (.@ eva fwht-lanes) handler
           trust-radius: (fxmin trust-radius (.@ L0MorphismTlbLevel. max-trust-radius))
           rule-id: rule-id
           guard-ir-digest: guard-ir-digest
           choice-context: (.@ eva choice-context))
          (%sync-active-bytes! rs)
          (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
            (lambda ()
              (let ((wr (short-circuit-emmu-state-warm-residuals rs))
                    (ne (short-circuit-emmu-state-nvme-evicted rs)))
                (if warm-res
                  (hash-put! wr slot warm-res)
                  (hash-remove! wr slot))
                (hash-remove! ne slot))))
          slot))))

  ;; Exact-once graduation (`REQ-ESDH-4 / M38d`): ONLY the single linearized Actor that
  ;; flipped `graduated` `0 -> 1` increments `graduations` and evicts `warm-residuals`.
  confirm-hit!:
  (lambda (slot)
    (let* ((rs   (.@ self rt-state))
           (slab (short-circuit-emmu-state-slab rs)))
      (let-values (((now-grad? transitioned-now?)
                    (gambit-emmu-slab-record-clean-hit-ex! slab slot)))
        (when transitioned-now?
          (atomic-fxbox-fetch-add! (short-circuit-emmu-state-graduations rs) 1 (memory-order release))
          (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
            (lambda ()
              ;; Re-verify slot was not concurrently demoted by `record-deopt!`.
              (when (and (gambit-emmu-slab-graduated? slab slot)
                         (hash-get (short-circuit-emmu-state-warm-residuals rs) slot))
                (hash-remove! (short-circuit-emmu-state-warm-residuals rs) slot)
                (hash-put! (short-circuit-emmu-state-nvme-evicted rs) slot #t)
                (atomic-fxbox-fetch-add! (short-circuit-emmu-state-nvme-evictions rs) 1 (memory-order release))))))
        now-grad?)))

  record-deopt!:
  (lambda (slot delta)
    (let ((rs (.@ self rt-state)))
      (atomic-fxbox-fetch-add! (short-circuit-emmu-state-deopts rs) 1 (memory-order relaxed))
      (let ((new-r (gambit-emmu-slab-record-counterexample! (short-circuit-emmu-state-slab rs) slot delta)))
        (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
          (lambda () (values new-r (hash-get (short-circuit-emmu-state-warm-residuals rs) slot)))))))

  ;; Tombstone-free backward-shift revocation (`REQ-ESDH-2`) + exact active-bytes sync (`REQ-ESDH-5`).
  subsumption-gc!:
  (lambda (subsumed-slots)
    (let* ((rs   (.@ self rt-state))
           (slab (short-circuit-emmu-state-slab rs))
           (cap  (gambit-emmu-slab-capacity slab))
           (reclaimed 0))
      (for-each
       (lambda (slot)
         (when (and (fixnum? slot) (fx>= slot 0) (fx< slot cap))
           (gambit-emmu-slab-revoke-with-dir! slab slot)
           (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
             (lambda ()
               (hash-remove! (short-circuit-emmu-state-warm-residuals rs) slot)
               (hash-remove! (short-circuit-emmu-state-nvme-evicted rs) slot)
               (set! reclaimed (fx+ reclaimed 1))))))
       subsumed-slots)
      (%sync-active-bytes! rs)
      (when (fx> reclaimed 0)
        (atomic-fxbox-fetch-add! (short-circuit-emmu-state-gc-reclaimed rs) reclaimed (memory-order release)))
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
         (flonum? logit1) (flonum? logit2) (flonum? max-perturb)
         (finite? logit1) (finite? logit2) (finite? max-perturb)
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
    (let ((rs (.@ self rt-state)))
      (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
        (lambda ()
          (let ((item (.o (actor-id := actor-id) (eva := eva) (foreground? := foreground?)
                          (enqueue-us := now-us) (payload := payload)))
                (q (short-circuit-emmu-state-elevator-queue rs)))
            (set! (short-circuit-emmu-state-elevator-queue rs) (cons item q))
            (fx+ (length q) 1))))))

  elevator-should-dispatch?:
  (lambda (runnable-symbolic now-us)
    (let ((rs (.@ self rt-state)))
      (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
        (lambda ()
          (let* ((q (short-circuit-emmu-state-elevator-queue rs))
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
    (let ((rs (.@ self rt-state)))
      (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
        (lambda ()
          (let ((items (reverse (short-circuit-emmu-state-elevator-queue rs))))
            (set! (short-circuit-emmu-state-elevator-queue rs) '())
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

;; ── 6. Mixin 5: Zero-Copy Slab Persistence, Atomic Single-Pass Hydrate & Boot Barrier ──
(.def (EpistemicPersistenceMixin. self [FaultElevatorMixin.])
  slab-ready?:
  (lambda ()
    (fx= (atomic-fxbox-ref (short-circuit-emmu-state-slab-ready (.@ self rt-state)) (memory-order acquire)) 1))

  runtime-online?:
  (lambda ()
    (fx= (atomic-fxbox-ref (short-circuit-emmu-state-runtime-online (.@ self rt-state)) (memory-order acquire)) 1))

  ;; REQ-EZPR-5 Boot Barrier: NEVER transition online until `slab-ready?` is `#t`!
  boot-online!:
  (lambda ()
    (let ((rs (.@ self rt-state)))
      (if (fx= (atomic-fxbox-ref (short-circuit-emmu-state-slab-ready rs) (memory-order acquire)) 1)
        (begin
          (atomic-fxbox-set! (short-circuit-emmu-state-runtime-online rs) 1 (memory-order release))
          #t)
        #f)))

  ;; Atomic alternating dual-superblock commit via `Std.Algorithms` `+epistemic-slab-packstore`.
  commit-slab!:
  (lambda (store-dir seal (simulate-crash-stage 'none))
    (let* ((rs   (.@ self rt-state))
           (slab (short-circuit-emmu-state-slab rs))
           (snap (gambit-emmu-slab-snapshot-words slab))
           (res  (epistemic-slab-store-commit-raw!
                   store-dir (gambit-emmu-slab-capacity slab) snap 0 seal simulate-crash-stage)))
      (when (slab-commit-result-committed? res)
        (atomic-fxbox-set! (short-circuit-emmu-state-hydrated-gen rs)
                           (slab-commit-result-generation res)
                           (memory-order release)))
      res))

  ;; Single-pass atomic verified hydration + Wave-20 A/B candidate fallback (`REQ-ESDH-3`).
  hydrate-slab!:
  (lambda (store-dir live-seal (resolve-morphism #f))
    (let* ((rs   (.@ self rt-state))
           (slab (short-circuit-emmu-state-slab rs))
           (cap  (gambit-emmu-slab-capacity slab)))
      (let-values (((cands rej-stale rej-corrupt)
                    (epistemic-slab-store-hydrate-raw-candidates store-dir live-seal)))
        (let* ((chosen
                 (let lp ((cs cands))
                   (cond
                     ((null? cs) #f)
                     ((and (slab-raw-hydrate-result-hydrated-from-disk? (car cs))
                           (u64vector? (slab-raw-hydrate-result-words (car cs))))
                      (car cs))
                     (else (lp (cdr cs))))))
               (from-disk? (and chosen #t))
               (disk-words (if from-disk? (slab-raw-hydrate-result-words chosen) #f))
               (disk-cap   (if from-disk? (slab-raw-hydrate-result-capacity-slots chosen) 0))
               (gen        (if from-disk? (slab-raw-hydrate-result-generation chosen) 0))
               (fb-used?   (if from-disk?
                             (or (slab-raw-hydrate-result-fallback-used? chosen)
                                 (and (pair? cands) (not (eq? chosen (car cands)))))
                             #f)))
          ;; Single-pass atomic slab+dir rebuild under ONE `s.mu` + ONE odd `dir-seqlock`.
          (let-values (((restored rebound sentinels _entries)
                        (gambit-emmu-slab-hydrate-atomic-with-dir!
                          slab disk-words disk-cap resolve-morphism eva-key-parts)))
            ;; Clear stale `warm-residuals` & `nvme-evicted` so hot reloads NEVER leak old residuals.
            (call-with-completion-fifo-gate (short-circuit-emmu-state-mu rs)
              (lambda ()
                (hash-clear! (short-circuit-emmu-state-warm-residuals rs))
                (hash-clear! (short-circuit-emmu-state-nvme-evicted rs))))
            (%sync-active-bytes! rs)
            (atomic-fxbox-set! (short-circuit-emmu-state-hydrated-gen rs) gen (memory-order release))
            (atomic-fxbox-set! (short-circuit-emmu-state-slab-ready rs) 1 (memory-order release))
            (.o (generation          := gen)
                (slab-ready?         := #t)
                (hydrated-from-disk? := from-disk?)
                (fallback-used?      := fb-used?)
                (rejected-stale      := rej-stale)
                (rejected-corrupt    := rej-corrupt)
                (restored-cells      := restored)
                (rebound-closures    := rebound)
                (sentinel-slots      := sentinels)))))))

  with-fault-prompt:
  (lambda (thunk on-fault)
    (with-epistemic-fault-prompt thunk on-fault))

  tail-cascade:
  (lambda (slots init-ctx)
    (gambit-emmu-slab-tail-cascade (short-circuit-emmu-state-slab (.@ self rt-state)) slots init-ctx))

  enqueue-tx-frame!:
  (lambda (src src-start len (flags 0))
    (still-byte-ring-try-enqueue-slice! (short-circuit-emmu-state-tx-ring (.@ self rt-state)) src src-start len flags))

  dequeue-tx-frame!:
  (lambda (dst dst-start)
    (still-byte-ring-try-dequeue-slice! (short-circuit-emmu-state-tx-ring (.@ self rt-state)) dst dst-start))

  recv-port-into-ring!:
  (lambda (port want-len (flags 0))
    (still-byte-ring-try-read-from-port! (short-circuit-emmu-state-rx-ring (.@ self rt-state)) port want-len flags))

  send-ring-to-port!:
  (lambda (port)
    (still-byte-ring-try-write-to-port! (short-circuit-emmu-state-tx-ring (.@ self rt-state)) port))

  dequeue-rx-frame!:
  (lambda (dst dst-start)
    (still-byte-ring-try-dequeue-slice! (short-circuit-emmu-state-rx-ring (.@ self rt-state)) dst dst-start))

  route-symbolic-first:
  (lambda (unresolved-bifurcations legal-choices
           (fingerprint-known? #t) (grammar-constrained? #t) (recent-nsr-pct 85))
    (if (and (fx> unresolved-bifurcations 0)
             (gov.cold-novelty-fast-bypass? fingerprint-known? grammar-constrained? recent-nsr-pct))
      'cold-novelty-l3-bypass
      (gov.symbolic-route-decision unresolved-bifurcations legal-choices)))

  disjoint-panel-foldable?:
  (lambda (read-a write-a read-b write-b dep-depth)
    (gov.disjoint-panel-foldable? read-a write-a read-b write-b dep-depth)))

;; ── 7. Unified Composable Short-Circuit EMMU Prototype ──
(.def (ShortCircuitEmmu. self [EpistemicPersistenceMixin.])
  feature-name: 'short-circuit-emmu
  implementation-name: 'pure-gambit-poo-short-circuit-emmu
  module-id: "default"

  stats:
  (lambda ()
    (let ((rs (.@ self rt-state)))
      (list (cons 'module-id (.@ self module-id))
            (cons 'active-bytes (atomic-fxbox-ref (short-circuit-emmu-state-active-bytes rs) (memory-order acquire)))
            (cons 'quota-bytes (.@ self tlb-quota-bytes))
            (cons 'slab-ready? (fx= (atomic-fxbox-ref (short-circuit-emmu-state-slab-ready rs) (memory-order acquire)) 1))
            (cons 'runtime-online? (fx= (atomic-fxbox-ref (short-circuit-emmu-state-runtime-online rs) (memory-order acquire)) 1))
            (cons 'hydrated-gen (atomic-fxbox-ref (short-circuit-emmu-state-hydrated-gen rs) (memory-order acquire)))
            (cons 'l0-hits (atomic-fxbox-ref (short-circuit-emmu-state-l0-hits rs) (memory-order acquire)))
            (cons 'l1-hits (atomic-fxbox-ref (short-circuit-emmu-state-l1-hits rs) (memory-order acquire)))
            (cons 'l2-faults (atomic-fxbox-ref (short-circuit-emmu-state-l2-faults rs) (memory-order acquire)))
            (cons 'deopts (atomic-fxbox-ref (short-circuit-emmu-state-deopts rs) (memory-order acquire)))
            (cons 'graduations (atomic-fxbox-ref (short-circuit-emmu-state-graduations rs) (memory-order acquire)))
            (cons 'nvme-evictions (atomic-fxbox-ref (short-circuit-emmu-state-nvme-evictions rs) (memory-order acquire)))
            (cons 'gc-reclaimed (atomic-fxbox-ref (short-circuit-emmu-state-gc-reclaimed rs) (memory-order acquire)))
            (cons 'slab (gambit-emmu-slab-stats (short-circuit-emmu-state-slab rs)))))))

(def (make-short-circuit-emmu-instance (mod-id : :string)
                                       (max-cells : :fixnum := 1024)
                                       (quota : :fixnum := (* 8 1024 1024)))
  (let* ((eff-quota (fxmin (fxmax quota 4096) (* 8 1024 1024)))
         (cells     (fxmin (fxmax max-cells 16) (fxmax 16 (fxquotient eff-quota 128))))
         (slab      (gambit-emmu-slab-create cells))
         (rx-ring   (still-byte-ring-create 64 512))
         (tx-ring   (still-byte-ring-create 64 512))
         (mu        (make-completion-fifo-gate 'short-circuit-emmu))
         (warm-res  (make-hash-table))
         (nvme-ev   (make-hash-table))
         (b-ready   (make-atomic-fxbox 0))
         (b-online  (make-atomic-fxbox 0))
         (b-hgen    (make-atomic-fxbox 0))
         (b-abytes  (make-atomic-fxbox 0))
         (b-l0      (make-atomic-fxbox 0))
         (b-l1      (make-atomic-fxbox 0))
         (b-l2      (make-atomic-fxbox 0))
         (b-deopts  (make-atomic-fxbox 0))
         (b-grads   (make-atomic-fxbox 0))
         (b-nvme    (make-atomic-fxbox 0))
         (b-gcrec   (make-atomic-fxbox 0))
         (rs (make-short-circuit-emmu-state
               slab rx-ring tx-ring mu warm-res nvme-ev '()
               b-ready b-online b-hgen b-abytes
               b-l0 b-l1 b-l2 b-deopts b-grads b-nvme b-gcrec))
         ;; Backward-compatible shared `state` hash-table for external callers.
         (st (make-hash-table)))
    (hash-put! st 'slab slab)
    (hash-put! st 'rx-ring rx-ring)
    (hash-put! st 'tx-ring tx-ring)
    (hash-put! st 'mu mu)
    (hash-put! st 'warm-residuals warm-res)
    (hash-put! st 'nvme-evicted nvme-ev)
    (hash-put! st 'slab-ready b-ready)
    (hash-put! st 'runtime-online b-online)
    (hash-put! st 'hydrated-gen b-hgen)
    (hash-put! st 'active-bytes b-abytes)
    (hash-put! st 'l0-hits b-l0)
    (hash-put! st 'l1-hits b-l1)
    (hash-put! st 'l2-faults b-l2)
    (hash-put! st 'deopts b-deopts)
    (hash-put! st 'graduations b-grads)
    (hash-put! st 'nvme-evictions b-nvme)
    (hash-put! st 'gc-reclaimed b-gcrec)
    (.o (:: @ ShortCircuitEmmu.)
        (module-id := mod-id)
        (tlb-quota-bytes := eff-quota)
        (rt-state := rs)
        (state := st))))

;; ── 8. ADR-0203 Tracked CLOS-MOP Specialization (`REQ-ESDH-5` / Defect M38e) ──
(def (%emmu-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype ShortCircuitEmmu.)) ctx)
  (qualifier contract-and)
  (let ((seq-fenced? (%emmu-ctx-get ctx 'seqlock-fenced? #t))
        (dir-clean?  (%emmu-ctx-get ctx 'dir-tombstone-free? #t))
        (slab-rdy?   (%emmu-ctx-get ctx 'slab-ready? #t))
        (ab          (%emmu-ctx-get ctx 'active-bytes 0))
        (qb          (%emmu-ctx-get ctx 'quota-bytes (* 8 1024 1024))))
    (and (boolean? seq-fenced?) seq-fenced?
         (boolean? dir-clean?) dir-clean?
         (boolean? slab-rdy?) slab-rdy?
         (fixnum? ab) (fx>= ab 0)
         (fixnum? qb) (fx<= ab qb))))

(defmethod/tracked (engine-capabilities (eng (prototype ShortCircuitEmmu.)))
  (qualifier policy-append)
  '(arm-fenced-seqlock-slab
    knuth-backward-shift-directory
    single-pass-atomic-slab-hydrate
    exact-once-probationary-graduation
    typed-lockfree-emmu-state))

(defmethod/tracked (engine-specialize (eng (prototype ShortCircuitEmmu.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . lockfree-l0-morphism-tlb-short-circuit)
    (tombstone-free-dir? . #t)
    (exact-once-graduation? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype ShortCircuitEmmu.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . bypass-l0-l1-on-cold-novelty)
    (tombstone-free-dir? . #t)
    (exact-once-graduation? . #t)))
