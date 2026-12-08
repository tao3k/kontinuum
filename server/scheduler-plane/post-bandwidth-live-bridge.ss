;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Live Post-Bandwidth Serving Spine Bridge (Ceilings I-XXX)
;;; (`server/scheduler-plane/post-bandwidth-live-bridge.ss`, ADR-0193 / ADR-0195).
;;;
;;; Unifies ALL Post-Bandwidth Epistemic Convergence planes into ONE authoritative
;;; serving controller wired across `Server.scheduler-plane` (`scheduler-core.ss`),
;;; `Server.http-plane` (`kontinuum-serve.ss`, `epistemic-short-circuit-adapter.ss`,
;;; `metrics-routes.ss`), and `Server.speculative-plane` (`draft-provider.ss`) with
;;; strictly ZERO C/FFI imports:
;;;   - Ceilings I-VI:     `EpistemicFrameScheduler` (Stage 0 P-core, L0 Seqlock
;;;                        TLB, Closed-Set, 120Hz FrameQuantumBank, VCV/NSR)
;;;   - Ceilings VII-XIV:  `FrontierGovernanceCoord` attached to live server
;;;                        `LineagePoolDrafter.` (Graph-Diff, Ceiling XIV rewind,
;;;                        Ceiling X Unsat-Core auto-quarantine, Byzantine CRDT)
;;;   - Ceilings XVI-XVIII: `+single-node-lowmem-energy-engine` (Asymmetric
;;;                        Host/Vector/Matrix energy-optimal routing, TDP cap)
;;;   - Ceilings XIX-XXI:  `LongHorizonCoordinator` (sub-horizon drift collapse,
;;;                        Ascent Defect M6 fence, Pareto Defect M7 firewall)
;;;   - Ceilings XXII-XXIV: `+long-horizon-resumable-branch-governor` (A/B crash-
;;;                        resumable milestone ring, Defect M8 branch firewall,
;;;                        Defect M9 surgical dirty-cone world-drift fence)
;;;   - Wave-11/12 Closure: Live `EpistemicServingPlane` (`short-circuit-serving.ss`):
;;;                        `REQ-EZPR-5` Boot Barrier, durable alternating A/B
;;;                        `EpistemicSlabPackStore` cold-restart warm hydration,
;;;                        lock-free flat `still` L0 TLB, single coherent surgical
;;;                        invalidation fence across ALL L0 slabs & LineagePool!

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/kv-tiering-plane/lineage-pool
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor)

(export
  (struct-out post-bandwidth-live-bridge)
  post-bandwidth-live-bridge-create
  default-post-bandwidth-live-bridge
  reset-default-post-bandwidth-live-bridge!
  fact-id->cone-mask
  post-bandwidth-boot-serving-plane!
  post-bandwidth-serving-online?
  post-bandwidth-install-short-circuit!
  post-bandwidth-try-http-short-circuit!
  post-bandwidth-seal-and-persist!
  post-bandwidth-spec-branch-fork!
  post-bandwidth-spec-branch-commit!
  post-bandwidth-scheduler-tick!
  post-bandwidth-on-fact-mutation!
  post-bandwidth-reverify-cone!
  post-bandwidth-dispatch-request!
  post-bandwidth-health-summary
  post-bandwidth-hot-reload-config!
  post-bandwidth-live-metrics-payload)

(def +pb-cone-bits+ 52) ;; stay strictly inside 56-bit world-drift mask
(def +pb-default-est-weight-bytes+ 20000000) ;; 20 MB per avoided neural forward pass
(def +pb-zero-fwht+ (fwht-pack-five-lanes (make-u8vector 32 0)))

(defstruct post-bandwidth-live-bridge
  ((mu                        : :t)
   (frame-sched               : epistemic-frame-scheduler)
   (frontier                  : frontier-governance-coord)
   (serving-plane             : epistemic-serving-plane)
   (long-horizon              : :t)
   (resume-ring               : :t)
   (branch-gov                : :t)
   (world-drift               : :t)
   (effect-ledger             : :t)
   (handoff-firewall          : :t)
   (config-fence              : :t)
   (slot-cap                  : :fixnum)
   (slot-cone-masks           : :s64vector)
   (slot-next                 : :t)
   (scheduler-ticks           : :t)
   (fact-mutations-seen       : :t)
   (dirty-blocks-seen         : :t)
   (http-short-circuit-hits   : :t)
   (http-short-circuit-misses : :t)
   (http-boot-barrier-blocks  : :t)
   (slab-commits              : :t)
   (slab-revocations          : :t)
   (spec-tree-scratch-waves   : :t)
   (last-island-code          : :t)
   (thermal-cap-mw            : :fixnum))
  final: #t)

;; Deterministic 1-bit surgical cone mask in [0, 51] derived from fact ID string.
(def (fact-id->cone-mask (fact-id : :string)) => :fixnum
  (let ((n (string-length fact-id)))
    (let lp ((i 0) (h 2166136261))
      (if (fx>= i n)
        (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +pb-cone-bits+))
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (char->integer (string-ref fact-id i))) 16777619)
                   #x3FFFFFFF))))))

;; Map island code to stable telemetry string.
(def (%island-code->name (code : :fixnum)) => :string
  (cond ((fx= code 0) "host_cpu")
        ((fx= code 2) "matrix_cube")
        (else "vector_simd")))

(def (post-bandwidth-live-bridge-create
       (tlb-cap : :fixnum := 64)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (lpool #f)
       (store-dir : :string := ".cache/epistemic-slab")
       (model-id : :string := "kontinuum-default")
       (grammar-id : :string := "openai-canonical-v1")
       (abi-id : :string := "kontinuum-abi-v1"))
  (let* ((cap (fxmax 16 tlb-cap))
         (lp  (or lpool (ensure-lineage-pool!)))
         (fs  (epistemic-frame-scheduler-create cap))
         (fg  (frontier-governance-create 64 512 #b0111 #b1111 lp))
         (sp  (epistemic-serving-plane-create
                "kontinuum-live-bridge" store-dir model-id grammar-id abi-id cap))
         (lh  (make-long-horizon-coordinator))
         (rr  (resume-ring-create +HLHR-DEFAULT-MAX-SLOTS+ +HLHR-DEFAULT-SLOT-BYTES+))
         (bg  (branch-gov-create +SLBI-DEFAULT-MAX-BRANCHES+))
         ;; Initialize all 52 fact-cone bits sealed cleanly at world-epoch 1.
         (wd (world-drift-create (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (el (tool-effect-ledger-create))
         (hf (causal-handoff-create +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+ (fx- (fxarithmetic-shift-left 1 16) 1)))
         (cf (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
    (make-post-bandwidth-live-bridge
      (make-mutex 'post-bandwidth-live-bridge)
      fs fg sp lh rr bg wd el hf cf
      cap
      (make-s64vector cap 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      thermal-cap-mw)))

(def %default-pb-bridge-mu (make-mutex 'default-pb-bridge))
(def %default-pb-bridge #f)

(def (default-post-bandwidth-live-bridge)
  (let ((cur %default-pb-bridge))
    (if (post-bandwidth-live-bridge? cur)
      cur
      (begin
        (mutex-lock! %default-pb-bridge-mu)
        (let ((b (or %default-pb-bridge
                     (let ((nb (post-bandwidth-live-bridge-create)))
                       (set! %default-pb-bridge nb)
                       nb))))
          (mutex-unlock! %default-pb-bridge-mu)
          b)))))

(def (reset-default-post-bandwidth-live-bridge!
       (store-dir : :string := ".cache/epistemic-slab"))
  (mutex-lock! %default-pb-bridge-mu)
  (let ((nb (post-bandwidth-live-bridge-create 64 +SILICON-TDP-CAP-MW+ #f store-dir)))
    (set! %default-pb-bridge nb)
    (mutex-unlock! %default-pb-bridge-mu)
    nb))

;; REQ-EZPR-5 Cold-Start Boot Barrier:
;;   - Hydrates durable alternating A/B `EpistemicSlabPackStore` against the
;;     `Runtime.evidence` 4-tuple provenance seal (or clean `gen = 0` fallback).
;;   - Re-populates `slot-cone-masks` directly from the hydrated `still` slab
;;     invariant-mask words so surgical invalidation stays 100% coherent across restarts!
(def (post-bandwidth-boot-serving-plane! (br : post-bandwidth-live-bridge)
                                         (policy-epoch : :fixnum := 1)
                                         (resolve-morphism #f))
  (let* ((sp  (post-bandwidth-live-bridge-serving-plane br))
         (mu  (post-bandwidth-live-bridge-mu br))
         (cap (post-bandwidth-live-bridge-slot-cap br))
         (cm  (post-bandwidth-live-bridge-slot-cone-masks br)))
    (mutex-lock! mu)
    (let ((res (epistemic-serving-plane-boot! sp policy-epoch resolve-morphism)))
      ;; Synchronize slot-cone-masks from hydrated slab words (word +1 = invariant-mask).
      (let* ((emmu  (epistemic-serving-plane-emmu sp))
             (st    (.@ emmu state))
             (slab  (hash-ref st 'slab))
             (words (gambit-emmu-slab-snapshot-words slab))
             (lim   (fxmin cap (gambit-emmu-slab-capacity slab))))
        (let lp ((s 0))
          (when (fx< s lim)
            (let* ((base (fx* s +emmu-slab-cell-words+))
                   (bh   (:- (##u64vector-ref words base) :fixnum))
                   (im   (:- (##u64vector-ref words (fx+ base 1)) :fixnum)))
              (s64vector-set! cm s (if (fx= bh 0) 0 im)))
            (lp (fx+ s 1)))))
      (mutex-unlock! mu)
      res)))

(def (post-bandwidth-serving-online? (br : post-bandwidth-live-bridge)) => :boolean
  (epistemic-serving-plane-online? (post-bandwidth-live-bridge-serving-plane br)))

;; Install a verified deterministic `SpecComplete` short-circuit morphism into BOTH:
;;   1. `EpistemicServingPlane` flat `still` L0 TLB (persisted via PackStore), and
;;   2. `EpistemicFrameScheduler` L0 Seqlock TLB (coherent with VSync telemetry).
;; Returns the allocated slot index.
(def (post-bandwidth-install-short-circuit! (br : post-bandwidth-live-bridge)
                                            (prompt-hash : :fixnum)
                                            (contract-hash : :fixnum)
                                            (cone-mask : :fixnum)
                                            (handler-fn : :procedure)
                                            (rule-id : :fixnum := 1)
                                            (guard-ir-digest : :fixnum := 1)
                                            (explicit-slot : :fixnum := -1))
  => :fixnum
  (let* ((cap  (post-bandwidth-live-bridge-slot-cap br))
         (slot (if (and (fx>= explicit-slot 0) (fx< explicit-slot cap))
                 explicit-slot
                 (fxremainder
                   (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-slot-next br) 1
                                            (memory-order relaxed))
                   cap)))
         (bh   (mask-unboxed-lane (fxmax 1 prompt-hash)))
         (ch   (fxand contract-hash #xFFFFF))
         (im   (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (eva  (make-eva bh ch ch im +pb-zero-fwht+ 1 #f))
         (sp   (post-bandwidth-live-bridge-serving-plane br))
         (fs   (post-bandwidth-live-bridge-frame-sched br))
         (mu   (post-bandwidth-live-bridge-mu br)))
    (mutex-lock! mu)
    (.call (epistemic-serving-plane-emmu sp) install-l0!
           slot eva handler-fn #f +emmu-default-trust-radius+ rule-id guard-ir-digest)
    (s64vector-set! (post-bandwidth-live-bridge-slot-cone-masks br) slot im)
    (epistemic-scheduler-install-morphism!
      fs bh im ch 0 0 0 0 0 rule-id guard-ir-digest im #t handler-fn 2 #t)
    (mutex-unlock! mu)
    slot))

;; Live zero-DRAM HTTP/SSE Short-Circuit Gate invoked by `Server.http-plane`
;; (`epistemic-short-circuit-adapter.ss` inside sealed `/v1/chat/completions` &
;; `/v1/completions`) BEFORE waking the GPU or allocating KV pages:
;;   1. `REQ-EZPR-5` Boot Barrier: refuses short-circuit until online.
;;   2. `SpecComplete` vs `IntentOpen` autonomy firewall: refuses stochastic
;;      (`temperature > 0`) or non-deterministic requests (zero hallucination risk).
;;   3. Ceiling XXIV Defect M9 dirty-cone fence: fails closed if any touched fact
;;      cone was mutated and not yet surgically re-verified.
;;   4. Lock-free flat `still` L0 Morphism TLB lookup (`0 B` DRAM, `0` GPU wakeup).
;; Returns `(values status answer-or-#f telemetry-alist)`.
(def (post-bandwidth-try-http-short-circuit! (br : post-bandwidth-live-bridge)
                                             (prompt-hash : :fixnum)
                                             (contract-hash : :fixnum)
                                             (cone-mask : :fixnum)
                                             (spec-complete? : :boolean)
                                             (ctx #f)
                                             (seal-world-epoch : :fixnum := 0)
                                             (dfa-bytes #f))
  (let ((sp (post-bandwidth-live-bridge-serving-plane br)))
    (cond
      ((not (epistemic-serving-plane-online? sp))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-boot-barrier-blocks br) 1
                                (memory-order relaxed))
       (values 'boot-barrier-not-ready #f '((boot-barrier-online . #f))))
      ((not spec-complete?)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-misses br) 1
                                (memory-order relaxed))
       (values 'intent-open-gpu-fallback #f '((reason . intent-open))))
      (else
       (let* ((mu (post-bandwidth-live-bridge-mu br))
              (wd (post-bandwidth-live-bridge-world-drift br))
              (im (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
              (clean?
                (if (fx= im 0)
                  #t
                  (begin
                    (mutex-lock! mu)
                    (let* ((eff-ep (if (fx> seal-world-epoch 0)
                                     seal-world-epoch
                                     (world-drift-epoch wd)))
                           (ok?    (world-drift-attempt-commit! wd eff-ep im)))
                      (mutex-unlock! mu)
                      ok?)))))
         (if (not clean?)
           (begin
             (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1
                                      (memory-order relaxed))
             (values 'dirty-cone-reverify-required #f
                     `((cone-mask . ,im)
                       (world-epoch . ,(world-drift-epoch wd)))))
           (let* ((bh  (mask-unboxed-lane (fxmax 1 prompt-hash)))
                  (ch  (fxand contract-hash #xFFFFF))
                  (eva (make-eva bh ch ch im +pb-zero-fwht+ 0 #f))
                  (res (epistemic-serving-plane-handle!
                         sp 0 eva ctx #t 0 1200 1 0 dfa-bytes -1 #f #f 120)))
             (if (eq? (.@ res status) 'l0-short-circuit)
               (begin
                 (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-hits br) 1
                                          (memory-order relaxed))
                 ;; Synchronize hit into EpistemicFrameScheduler so VCV/NSR/DRAM metrics reflect it.
                 (epistemic-scheduler-admit-request!
                   (post-bandwidth-live-bridge-frame-sched br)
                   (make-epistemic-request-desc
                     bh im ch 0 0 0 0 0 0 1 #t #t 0 +pb-default-est-weight-bytes+ 1.2))
                 (let* ((emmu-st (.call (epistemic-serving-plane-emmu sp) stats))
                        (gen-p   (assq 'hydrated-gen emmu-st))
                        (gen     (if gen-p (cdr gen-p) 0)))
                   (values 'l0-short-circuit
                           (.@ res value)
                           `((slot . ,(.@ res slot))
                             (graduated . ,(.@ res graduated?))
                             (dram-bytes-avoided . ,+pb-default-est-weight-bytes+)
                             (world-epoch . ,(world-drift-epoch wd))
                             (slab-generation . ,gen)))))
               (begin
                 (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-misses br) 1
                                          (memory-order relaxed))
                 (values (if (eq? (.@ res status) 'perm-dfa-rejected)
                           'perm-dfa-rejected
                           'l2-gpu-fallback)
                         #f
                         `((status . ,(.@ res status))
                           (world-epoch . ,(world-drift-epoch wd)))))))))))))

;; Durable lock-step milestone seal + Subsumption GC + alternating A/B PackStore commit.
(def (post-bandwidth-seal-and-persist! (br : post-bandwidth-live-bridge)
                                       (verified? : :boolean := #t)
                                       (folded-bytes : :fixnum := 2048)
                                       (subsumed-slots : :list := '())
                                       (simulate-crash-stage 'none))
  (let* ((mu (post-bandwidth-live-bridge-mu br))
         (sp (post-bandwidth-live-bridge-serving-plane br))
         (cm (post-bandwidth-live-bridge-slot-cone-masks br))
         (cap (post-bandwidth-live-bridge-slot-cap br)))
    (mutex-lock! mu)
    (for-each
      (lambda (s)
        (when (and (fixnum? s) (fx>= s 0) (fx< s cap))
          (s64vector-set! cm s 0)))
      subsumed-slots)
    (let ((res (epistemic-serving-plane-seal-checkpoint!
                 sp verified? folded-bytes subsumed-slots simulate-crash-stage)))
      (mutex-unlock! mu)
      (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-slab-commits br) 1
                               (memory-order relaxed))
      res)))

;; Ceiling XXIII Defect M8 speculative branch isolation helpers for `draft-provider.ss`.
(def (post-bandwidth-spec-branch-fork! (br : post-bandwidth-live-bridge)
                                       (n-branches : :fixnum)) => :fixnum
  (let* ((mu (post-bandwidth-live-bridge-mu br))
         (bg (post-bandwidth-live-bridge-branch-gov br))
         (n  (fxmax 1 (fxmin +SLBI-DEFAULT-MAX-BRANCHES+ n-branches))))
    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-spec-tree-scratch-waves br) 1
                             (memory-order relaxed))
    (mutex-lock! mu)
    (let* ((ok? (branch-gov-fork! bg n))
           (ep  (branch-gov-committed-epoch bg)))
      (mutex-unlock! mu)
      (if ok? ep -1))))

(def (post-bandwidth-spec-branch-commit! (br : post-bandwidth-live-bridge)
                                         (branch-epoch : :fixnum)
                                         (verified? : :boolean)
                                         (delta-mask : :fixnum := 1)) => :boolean
  (let ((mu (post-bandwidth-live-bridge-mu br))
        (bg (post-bandwidth-live-bridge-branch-gov br)))
    (mutex-lock! mu)
    (let ((ok? (branch-gov-commit-winner! bg branch-epoch verified? delta-mask)))
      (mutex-unlock! mu)
      ok?)))

;; Live per-wave hook invoked by `Server.scheduler-plane/scheduler-core.ss`.
(def (post-bandwidth-scheduler-tick! (br : post-bandwidth-live-bridge)
                                     (step-gpu-ms : :flonum)
                                     (active-reqs : :fixnum)
                                     (pending-reqs : :fixnum)) => :void
  (let* ((tick-n (fx+ (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-scheduler-ticks br) 1
                                               (memory-order relaxed))
                      1))
         (gpu-us (if (> step-gpu-ms 0.0)
                   (inexact->exact (round (* step-gpu-ms 1000.0)))
                   0))
         (k-ops  (fxmax 1 (fx+ (fx* (fxmax 1 active-reqs) 16)
                               (fxquotient gpu-us 32))))
         (island (asymmetric-island-route
                   k-ops (post-bandwidth-live-bridge-thermal-cap-mw br)
                   10 4 5 2 6000
                   45 2 18 1 18000
                   120 1 40 1 28000))
         (fg-wait (if (fx> (fx+ active-reqs pending-reqs) 0) 1 0))
         (press   (if (fx> gpu-us 3000) 1 0))
         (mu      (post-bandwidth-live-bridge-mu br)))
    (atomic-fxbox-set! (post-bandwidth-live-bridge-last-island-code br) island (memory-order release))
    (epistemic-scheduler-begin-vsync-frame!
      (post-bandwidth-live-bridge-frame-sched br) fg-wait press)
    (epistemic-serving-plane-reset-vsync-frame!
      (post-bandwidth-live-bridge-serving-plane br) tick-n fg-wait press)
    (mutex-lock! mu)
    (let* ((lh (post-bandwidth-live-bridge-long-horizon br))
           (rr (post-bandwidth-live-bridge-resume-ring br))
           (ep (lh-coord-epoch lh))
           (drift (fxmin 10 (fxmax 1 (fxquotient gpu-us 500))))
           (bit   (fxarithmetic-shift-left 1 (fxremainder tick-n 16)))
           (ok?   (lh-coord-step! lh drift bit ep #t)))
      (unless ok?
        (lh-coord-seal-milestone! lh #t 1024)
        (resume-ring-append-commit! rr bit)))
    (mutex-unlock! mu)
    (void)))

;; Single Coherent Invalidation Fence invoked by `Server.http-plane/metrics-routes.ss`:
;;   1. Computes exact 1-bit surgical cone mask (`clean-cone-wasted == 0`).
;;   2. Surgically invalidates ONLY matching entries in `EpistemicFrameScheduler` L0 TLB.
;;   3. Surgically revokes ONLY matching slots in `EpistemicServingPlane` flat `still`
;;      L0 slab via `subsumption-gc!` (zero split-brain stale answers; unrelated cones stay hot!).
;;   4. Triggers Ceiling XXIV `world-drift-external-shift!` (Defect M9 fence).
;;   5. When `valid?` is `#f` (retraction), logs verified Unsat-Core refutation in
;;      `FrontierGovernanceCoord`, auto-quarantining the dead cone in `LineagePoolDrafter.`.
(def (post-bandwidth-on-fact-mutation! (br : post-bandwidth-live-bridge)
                                       (fact-id : :string)
                                       (valid? : :boolean)
                                       (lineage-key : :fixnum := 0))
  (let* ((mask (fact-id->cone-mask fact-id))
         (fs   (post-bandwidth-live-bridge-frame-sched br))
         (fg   (post-bandwidth-live-bridge-frontier br))
         (sp   (post-bandwidth-live-bridge-serving-plane br))
         (wd   (post-bandwidth-live-bridge-world-drift br))
         (cm   (post-bandwidth-live-bridge-slot-cone-masks br))
         (cap  (post-bandwidth-live-bridge-slot-cap br))
         (mu   (post-bandwidth-live-bridge-mu br)))
    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-fact-mutations-seen br) 1
                             (memory-order relaxed))
    (let ((tlb-inv (epistemic-scheduler-invalidate-cone! fs mask)))
      (mutex-lock! mu)
      (let ((dirty-slots
              (let lp ((s 0) (acc '()))
                (if (fx>= s cap)
                  acc
                  (let ((sm (s64vector-ref cm s)))
                    (if (and (not (fx= sm 0)) (not (fx= (fxand sm mask) 0)))
                      (begin
                        (s64vector-set! cm s 0)
                        (lp (fx+ s 1) (cons s acc)))
                      (lp (fx+ s 1) acc)))))))
        (when (pair? dirty-slots)
          (.call (epistemic-serving-plane-emmu sp) subsumption-gc! dirty-slots)
          (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-slab-revocations br)
                                   (length dirty-slots) (memory-order relaxed))))
      (world-drift-external-shift! wd mask)
      (let ((new-ep (world-drift-epoch wd)))
        (mutex-unlock! mu)
        (when (not valid?)
          (frontier-refute-and-quarantine!
            fg (if (fx> lineage-key 0) lineage-key mask) #t #t #t #t))
        (values mask tlb-inv new-ep)))))

;; Surgical re-verification after external fact mutation: clears ONLY the
;; re-verified cone mask back into `sealed-mask`, restoring Defect M9 commit eligibility.
(def (post-bandwidth-reverify-cone! (br : post-bandwidth-live-bridge)
                                    (cone-mask : :fixnum)
                                    (verified? : :boolean)) => :boolean
  (let ((mu (post-bandwidth-live-bridge-mu br))
        (wd (post-bandwidth-live-bridge-world-drift br)))
    (mutex-lock! mu)
    (let ((ok? (world-drift-surgical-reverify! wd cone-mask verified?)))
      (mutex-unlock! mu)
      ok?)))

;; Unified live Post-Bandwidth request dispatch with Ceiling XXIV Defect M9 guard.
(def (post-bandwidth-dispatch-request! (br : post-bandwidth-live-bridge)
                                       (req : epistemic-request-desc)
                                       (seal-world-epoch : :fixnum := 0))
  (let* ((mu       (post-bandwidth-live-bridge-mu br))
         (wd       (post-bandwidth-live-bridge-world-drift br))
         (req-mask (epistemic-request-desc-inv-mask req))
         (clean?
           (if (fx= req-mask 0)
             #t
             (begin
               (mutex-lock! mu)
               (let* ((eff-ep (if (fx> seal-world-epoch 0) seal-world-epoch (world-drift-epoch wd)))
                      (ok?    (world-drift-attempt-commit! wd eff-ep req-mask)))
                 (mutex-unlock! mu)
                 ok?)))))
    (if (not clean?)
      (begin
        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1
                                 (memory-order relaxed))
        (make-epistemic-dispatch-verdict 'dirty-cone-reverify-required 0 #t -1 8333 #t))
      (epistemic-scheduler-admit-request! (post-bandwidth-live-bridge-frame-sched br) req))))

;; Compact `/health` Boot Barrier & Epistemic Convergence readiness payload.
(def (post-bandwidth-health-summary (br : post-bandwidth-live-bridge))
  (let* ((sp      (post-bandwidth-live-bridge-serving-plane br))
         (online? (epistemic-serving-plane-online? sp))
         (emmu-st (.call (epistemic-serving-plane-emmu sp) stats))
         (gen-p   (assq 'hydrated-gen emmu-st)))
    (hash ("boot_barrier_online" online?)
          ("slab_generation" (if gen-p (cdr gen-p) 0))
          ("http_short_circuit_hits"
           (atomic-fxbox-ref (post-bandwidth-live-bridge-http-short-circuit-hits br) (memory-order acquire)))
          ("world_drift_epoch" (world-drift-epoch (post-bandwidth-live-bridge-world-drift br))))))

;; Ceiling XXX (M22a-M22c): Turn-quiescent live config reload bridge hook.
(def (post-bandwidth-hot-reload-config! (br : post-bandwidth-live-bridge)
                                        (enable-thinking? : :boolean)
                                        (proj-mode : :fixnum)
                                        (gdn-target : :fixnum))
  (let ((mu (post-bandwidth-live-bridge-mu br))
        (cf (post-bandwidth-live-bridge-config-fence br)))
    (mutex-lock! mu)
    (let ((st (turn-config-fence-apply-reload! cf enable-thinking? proj-mode gdn-target)))
      (mutex-unlock! mu)
      st)))

;; JSON-ready `/metrics` payload exported under `"post_bandwidth_convergence"`.
(def (post-bandwidth-live-metrics-payload (br : post-bandwidth-live-bridge))
  (let* ((ftel (epistemic-scheduler-telemetry (post-bandwidth-live-bridge-frame-sched br)))
         (gtel (frontier-governance-telemetry (post-bandwidth-live-bridge-frontier br)))
         (sp   (post-bandwidth-live-bridge-serving-plane br))
         (spm  (epistemic-serving-plane-metrics sp 1.0))
         (emst (.@ spm emmu-stats))
         (al   (lambda (a k d) (let ((p (assq k a))) (if p (cdr p) d))))
         (mu   (post-bandwidth-live-bridge-mu br))
         (lh   (post-bandwidth-live-bridge-long-horizon br))
         (rr   (post-bandwidth-live-bridge-resume-ring br))
         (bg   (post-bandwidth-live-bridge-branch-gov br))
         (wd   (post-bandwidth-live-bridge-world-drift br))
         (el   (post-bandwidth-live-bridge-effect-ledger br))
         (hf   (post-bandwidth-live-bridge-handoff-firewall br))
         (cf   (post-bandwidth-live-bridge-config-fence br)))
    (mutex-lock! mu)
    (let ((lh-ep   (lh-coord-epoch lh))
          (lh-st   (lh-coord-total-steps lh))
          (lh-dr   (lh-coord-peak-drift lh))
          (lh-by   (lh-coord-peak-bytes lh))
          (lh-m6   (lh-coord-m6-blocked lh))
          (lh-m7   (lh-coord-m7-rejected lh))
          (rr-dur  (resume-ring-durable-milestones rr))
          (rr-by   (resume-ring-active-bytes rr))
          (bg-act  (branch-gov-active-branches bg))
          (bg-lk   (branch-gov-cross-branch-leaks bg))
          (wd-ep   (world-drift-epoch wd))
          (wd-dty  (world-drift-dirty-mask wd))
          (wd-stl  (world-drift-stale-commits wd))
          (wd-blk  (world-drift-blocked-stale wd))
          (wd-wst  (world-drift-clean-cone-wasted wd)))
      (mutex-unlock! mu)
      (hash
        ("paradigm" "post_bandwidth_epistemic_convergence")
        ("epistemic_boot_barrier_online" (.@ spm online?))
        ("epistemic_slab_generation" (al emst 'hydrated-gen 0))
        ("http_short_circuit_hits" (atomic-fxbox-ref (post-bandwidth-live-bridge-http-short-circuit-hits br) (memory-order acquire)))
        ("http_short_circuit_misses" (atomic-fxbox-ref (post-bandwidth-live-bridge-http-short-circuit-misses br) (memory-order acquire)))
        ("http_boot_barrier_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-http-boot-barrier-blocks br) (memory-order acquire)))
        ("slab_commits" (atomic-fxbox-ref (post-bandwidth-live-bridge-slab-commits br) (memory-order acquire)))
        ("slab_revocations" (atomic-fxbox-ref (post-bandwidth-live-bridge-slab-revocations br) (memory-order acquire)))
        ("spec_tree_scratch_waves" (atomic-fxbox-ref (post-bandwidth-live-bridge-spec-tree-scratch-waves br) (memory-order acquire)))
        ("scheduler_ticks" (atomic-fxbox-ref (post-bandwidth-live-bridge-scheduler-ticks br) (memory-order acquire)))
        ("fact_mutations_seen" (atomic-fxbox-ref (post-bandwidth-live-bridge-fact-mutations-seen br) (memory-order acquire)))
        ("dirty_cone_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-blocks-seen br) (memory-order acquire)))
        ("active_silicon_island" (%island-code->name (atomic-fxbox-ref (post-bandwidth-live-bridge-last-island-code br) (memory-order acquire))))
        ("thermal_cap_mw" (post-bandwidth-live-bridge-thermal-cap-mw br))
        ("nsr" (al ftel 'nsr 0.0))
        ("vcv_bits_per_sec" (al ftel 'vcv-bits-per-sec 0.0))
        ("ui_headroom_us" (al ftel 'ui-headroom-us 8333))
        ("dram_bytes_avoided" (al ftel 'dram-bytes-avoided 0))
        ("total_requests" (al ftel 'total-requests 0))
        ("pcore_bypass" (al ftel 'silent-pcore-hits 0))
        ("tlb_hits" (al ftel 'tlb-hits 0))
        ("closed_set_hits" (al ftel 'closed-set-hits 0))
        ("l3_gpu_fallbacks" (al ftel 'l3-gpu-fallbacks 0))
        ("slc_within_ceiling" (al ftel 'slc-within-ceiling #t))
        ("waves_committed" (al gtel 'waves-committed 0))
        ("cones_rewound" (al gtel 'cones-rewound 0))
        ("motifs_refuted" (al gtel 'motifs-refuted 0))
        ("unsat_core_size" (al gtel 'unsat-core-size 0))
        ("long_horizon_epoch" lh-ep)
        ("long_horizon_steps" lh-st)
        ("long_horizon_peak_drift" lh-dr)
        ("long_horizon_peak_bytes" lh-by)
        ("defect_m6_blocked" lh-m6)
        ("defect_m7_rejected" lh-m7)
        ("resumable_milestones" rr-dur)
        ("resumable_active_bytes" rr-by)
        ("spec_branches_active" bg-act)
        ("defect_m8_cross_branch_leaks" bg-lk)
        ("world_drift_epoch" wd-ep)
        ("world_drift_dirty_mask" wd-dty)
        ("defect_m9_stale_commits" wd-stl)
        ("defect_m9_blocked_stale" wd-blk)
        ("defect_m9_clean_cone_wasted" wd-wst)
        ("effect_ledger_safe" (tool-effect-ledger-safe? el))
        ("handoff_firewall_safe" (causal-handoff-safe? hf))
        ("config_fence_safe" (turn-config-fence-safe? cf))
        ("config_live_gen" (turn-config-fence-live-gen cf))
        ("config_gdn_soft_limit" (turn-config-fence-soft-limit cf))
        ("config_gdn_draining_pinned" (turn-config-fence-draining-pinned-count cf))))))
