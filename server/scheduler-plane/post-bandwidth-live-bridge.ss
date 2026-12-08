;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Live Post-Bandwidth Serving Spine Bridge (Ceilings I-XXX)
;;; (`server/scheduler-plane/post-bandwidth-live-bridge.ss`, ADR-0193 / ADR-0195 / ADR-0196).
;;;
;;; Unifies ALL Post-Bandwidth Epistemic Convergence planes (0 C/FFI):
;;;   - Ceilings I-XIV: `EpistemicFrameScheduler` + `FrontierGovernanceCoord`
;;;   - Ceilings XVI-XXIV: Low-Mem Energy Engine, `LongHorizonCoordinator`, A/B
;;;     `ResumeRing`, Defect M8 `BranchGov`, Defect M9 `WorldDrift` surgical fence
;;;   - Wave-11/12/13 (Ceilings XXV-XXX): `EpistemicServingPlane` (`REQ-EZPR-5`
;;;     Boot Barrier, A/B `EpistemicSlabPackStore`, lock-free graduated L0 TLB,
;;;     `probationary-distiller` `k>=3`, `Runtime.config` + `TurnConfigFence`).

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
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
  post-bandwidth-try-http-short-circuit-fast!
  post-bandwidth-try-http-short-circuit!
  post-bandwidth-observe-l2-completion!
  post-bandwidth-mount-perm-dfa!
  post-bandwidth-stage-tool!
  post-bandwidth-commit-tools!
  post-bandwidth-guarded-rewind!
  post-bandwidth-admit-handoff!
  post-bandwidth-attach-dynamic-config!
  post-bandwidth-sync-dynamic-config!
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
   (distiller                 : probationary-distiller)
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
   (http-hit-stripes          : :vector)
   (http-hit-pads             : :vector)
   (http-short-circuit-misses : :t)
   (http-boot-barrier-blocks  : :t)
   (slab-commits              : :t)
   (slab-revocations          : :t)
   (spec-tree-scratch-waves   : :t)
   (last-island-code          : :t)
   (thermal-cap-mw            : :fixnum)
   (dirty-mask-box            : :t)        ;; atomic mirror of world-drift dirty mask
   (world-epoch-box           : :t)        ;; atomic mirror of world-drift epoch
   (cached-slab-gen-box       : :t)        ;; atomic mirror of hydrated/sealed PackStore gen
   (short-circuit-enabled-box : :t)        ;; 1 = enabled, 0 = dynamically disabled via Runtime.config
   (active-slice-us-box       : :t)        ;; synced from Runtime.config ServingConfigDomain
   (dynamic-config-rt         : :t)        ;; optional attached dynamic-config runtime handle
   (dynamic-config-gen-box    : :t)        ;; last synced dynamic-config generation
   (dynamic-config-syncs      : :t)        ;; total hot-reload applications
   (l2-auto-promotions        : :t))       ;; total L2 -> L0 k>=3 upward promotions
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
         (wd  (world-drift-create (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (el  (tool-effect-ledger-create))
         (hf  (causal-handoff-create +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+ (fx- (fxarithmetic-shift-left 1 16) 1)))
         (cf  (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+))
         (hs  (make-padded-cpu-stripes)))
    (make-post-bandwidth-live-bridge
      (make-mutex 'post-bandwidth-live-bridge)
      fs fg sp (probationary-distiller-create 256 3) lh rr bg wd el hf cf
      cap
      (make-s64vector cap 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (car hs)
      (cdr hs)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      thermal-cap-mw
      (make-atomic-fxbox 0)
      (make-atomic-fxbox (world-drift-epoch wd))
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 1200)
      #f
      (make-atomic-fxbox -1)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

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
      ;; Synchronize slot-cone-masks & cached slab generation from hydrated slab words.
      (let* ((emmu  (epistemic-serving-plane-emmu sp))
             (st    (.@ emmu state))
             (slab  (hash-ref st 'slab))
             (est   (.call emmu stats))
             (gen-p (assq 'hydrated-gen est))
             (words (gambit-emmu-slab-snapshot-words slab))
             (lim   (fxmin cap (gambit-emmu-slab-capacity slab))))
        (atomic-fxbox-set! (post-bandwidth-live-bridge-cached-slab-gen-box br)
                           (if gen-p (cdr gen-p) 0)
                           (memory-order release))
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

;; Zero-Lock, Zero-Alloc Live HTTP Short-Circuit Fast Core (Wave-13 Silicon Fast Path):
;;   1. `REQ-EZPR-5` Boot Barrier: single acquire read on `online-flag`.
;;   2. Live `Runtime.config` toggle: single acquire read on `short-circuit-enabled-box`.
;;   3. `SpecComplete` vs `IntentOpen` autonomy firewall.
;;   4. Ceiling XXIV Defect M9 dirty-cone fence: lock-free acquire read on `dirty-mask-box`
;;      (takes `br.mu` ONLY when `seal-world-epoch > 0` or a dirty bit intersects `im`).
;;   5. Calls `epistemic-serving-plane-handle-fast!` directly (0 POO `.o`, 0 `make-eva`,
;;      0 `stats` alist, 0 seqlock writes on graduated slots, 128B Per-CPU striped hits!).
;; Returns `(values status answer-or-#f slot world-epoch slab-gen)`.
(def (post-bandwidth-try-http-short-circuit-fast! (br : post-bandwidth-live-bridge)
                                                  (prompt-hash : :fixnum)
                                                  (contract-hash : :fixnum)
                                                  (cone-mask : :fixnum)
                                                  (spec-complete? : :boolean)
                                                  (ctx #f)
                                                  (seal-world-epoch : :fixnum := 0)
                                                  (dfa-bytes #f))
  (let* ((sp  (post-bandwidth-live-bridge-serving-plane br))
         (on? (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1)))
    (cond
      ((not on?)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-boot-barrier-blocks br) 1
                                (memory-order relaxed))
       (values 'boot-barrier-not-ready #f -1 0 0))
      ((##fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 0)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-misses br) 1
                                (memory-order relaxed))
       (values 'short-circuit-disabled #f -1
               (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
               (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
      ((not spec-complete?)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-misses br) 1
                                (memory-order relaxed))
       (values 'intent-open-gpu-fallback #f -1
               (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
               (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
      (else
       (let* ((im    (##fxand cone-mask (##fx- (##fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
              (dmask (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-mask-box br) (memory-order acquire)))
              (clean?
                (cond
                  ((##fx= im 0) #t)
                  ((and (##fx= seal-world-epoch 0) (##fx= (##fxand dmask im) 0)) #t)
                  (else
                   (let ((mu (post-bandwidth-live-bridge-mu br))
                         (wd (post-bandwidth-live-bridge-world-drift br)))
                     (mutex-lock! mu)
                     (let* ((eff-ep (if (fx> seal-world-epoch 0)
                                      seal-world-epoch
                                      (world-drift-epoch wd)))
                            (ok?    (world-drift-attempt-commit! wd eff-ep im)))
                       (mutex-unlock! mu)
                       ok?))))))
         (if (not clean?)
           (begin
             (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1
                                      (memory-order relaxed))
             (values 'dirty-cone-reverify-required #f -1
                     (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
                     (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
           (let ((bh (mask-unboxed-lane (##fxmax 1 prompt-hash)))
                 (ch (##fxand contract-hash #xFFFFF)))
             (let-values (((status slot val)
                           (epistemic-serving-plane-handle-fast!
                             sp bh ch ch im +pb-zero-fwht+ #f ctx dfa-bytes #f 120)))
               (let ((wep (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire)))
                     (gen (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
                 (if (eq? status 'l0-short-circuit)
                   (begin
                     (padded-cpu-stripe-inc! (post-bandwidth-live-bridge-http-hit-stripes br))
                     (values 'l0-short-circuit val slot wep gen))
                   (begin
                     (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-http-short-circuit-misses br) 1
                                              (memory-order relaxed))
                     (values (if (eq? status 'perm-dfa-rejected)
                               'perm-dfa-rejected
                               'l2-gpu-fallback)
                             #f slot wep gen))))))))))))

;; Backward-compatible wrapper returning `(values status answer-or-#f telemetry-alist)`.
(def (post-bandwidth-try-http-short-circuit! (br : post-bandwidth-live-bridge)
                                             (prompt-hash : :fixnum)
                                             (contract-hash : :fixnum)
                                             (cone-mask : :fixnum)
                                             (spec-complete? : :boolean)
                                             (ctx #f)
                                             (seal-world-epoch : :fixnum := 0)
                                             (dfa-bytes #f))
  (let-values (((status val slot wep gen)
                (post-bandwidth-try-http-short-circuit-fast!
                  br prompt-hash contract-hash cone-mask spec-complete? ctx seal-world-epoch dfa-bytes)))
    (cond
      ((eq? status 'l0-short-circuit)
       (let ((slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
         (values status val
                 `((slot . ,slot)
                   (graduated . ,(and (fx>= slot 0) (gambit-emmu-slab-graduated? slab slot)))
                   (dram-bytes-avoided . ,+pb-default-est-weight-bytes+)
                   (world-epoch . ,wep)
                   (slab-generation . ,gen)))))
      ((eq? status 'boot-barrier-not-ready)
       (values status #f '((boot-barrier-online . #f))))
      ((eq? status 'intent-open-gpu-fallback)
       (values status #f '((reason . intent-open))))
      ((eq? status 'dirty-cone-reverify-required)
       (values status #f `((cone-mask . ,cone-mask) (world-epoch . ,wep))))
      (else
       (values status #f `((status . ,status) (world-epoch . ,wep)))))))

;; Wave-13 Pillar B: Live L2 -> L0 Automatic Probationary Upward Distillation (`k >= 3`).
;; Observes verified deterministic `SpecComplete` L2 completions; after `k` consecutive
;; identical clean-cone observations, automatically installs & graduates the morphism into
;; the live L0 `still` slab (`0` restarts, Defect M9 dirty-cone guarded).
;; Returns `(values verdict count slot)`.
(def (post-bandwidth-observe-l2-completion! (br : post-bandwidth-live-bridge)
                                            (prompt-hash : :fixnum)
                                            (contract-hash : :fixnum)
                                            (cone-mask : :fixnum)
                                            (answer-text : :string)
                                            (spec-complete? : :boolean := #t)
                                            (rule-id : :fixnum := 9001)
                                            (guard-ir-digest : :fixnum := 9001))
  (let* ((im    (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (dmask (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-mask-box br) (memory-order acquire))))
    (cond
      ((or (not spec-complete?)
           (not (post-bandwidth-serving-online? br))
           (fx= (string-length answer-text) 0))
       (values 'ignored 0 -1))
      ((and (not (fx= im 0)) (not (fx= (fxand dmask im) 0)))
       (values 'dirty-cone-rejected 0 -1))
      (else
       (let-values (((verdict cnt)
                     (probationary-distiller-observe!
                       (post-bandwidth-live-bridge-distiller br)
                       prompt-hash contract-hash im answer-text)))
         (if (not (eq? verdict 'promote))
           (values verdict cnt -1)
           (let* ((captured answer-text)
                  (slot (post-bandwidth-install-short-circuit!
                          br prompt-hash contract-hash im
                          (lambda (_ctx) captured)
                          rule-id guard-ir-digest))
                  (slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
             ;; Already verified across `k` independent deterministic L2 runs; graduate immediately
             ;; so subsequent reads hit the zero-write lock-free L0 fast path.
             (let lp ((i 0))
               (when (fx< i +emmu-probation-hits-required+)
                 (gambit-emmu-slab-record-clean-hit! slab slot)
                 (lp (fx+ i 1))))
             (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-auto-promotions br) 1
                                      (memory-order relaxed))
             (values 'promoted cnt slot))))))))

;; Wave-13 Pillar B: Mount read-only `___PERM` Byte DFA + Ceilings XXV-XXVI/M18 forwarding.
(def (post-bandwidth-mount-perm-dfa! (br : post-bandwidth-live-bridge) (dfa : perm-byte-dfa)) => :void
  (epistemic-serving-plane-mount-perm-dfa! (post-bandwidth-live-bridge-serving-plane br) dfa) (void))

(def (post-bandwidth-stage-tool! (br : post-bandwidth-live-bridge) (eff-bit : :fixnum)
                                 (irreversible? : :boolean := #f)) => :boolean
  (epistemic-serving-plane-stage-tool! (post-bandwidth-live-bridge-serving-plane br) eff-bit irreversible?))

(def (post-bandwidth-commit-tools! (br : post-bandwidth-live-bridge) (branch-epoch : :fixnum)
                                   (verified? : :boolean) (tool-pos : :fixnum := 0)) => :boolean
  (epistemic-serving-plane-commit-tools! (post-bandwidth-live-bridge-serving-plane br) branch-epoch verified? tool-pos))

(def (post-bandwidth-guarded-rewind! (br : post-bandwidth-live-bridge) (target-pos : :fixnum)
                                     (sse-flushed-pos : :fixnum) (rewind-mask : :fixnum)) => :boolean
  (epistemic-serving-plane-guarded-rewind! (post-bandwidth-live-bridge-serving-plane br) target-pos sse-flushed-pos rewind-mask))

(def (post-bandwidth-admit-handoff! (br : post-bandwidth-live-bridge) env) => :boolean
  (epistemic-serving-plane-admit-handoff! (post-bandwidth-live-bridge-serving-plane br) env))

;; Wave-13 Pillar C: Attach & Hot-Sync `Runtime.config` POO runtime (Zero-Restart, Zero-FFI).
(def (post-bandwidth-attach-dynamic-config! (br : post-bandwidth-live-bridge) rt) => :boolean
  (set! (post-bandwidth-live-bridge-dynamic-config-rt br) rt)
  (atomic-fxbox-set! (post-bandwidth-live-bridge-dynamic-config-gen-box br) -1 (memory-order release))
  (post-bandwidth-sync-dynamic-config! br))

(def (post-bandwidth-sync-dynamic-config! (br : post-bandwidth-live-bridge)) => :boolean
  (let ((rt (or (post-bandwidth-live-bridge-dynamic-config-rt br)
                (unbox *active-serve-dynamic-config*))))
    (if (not rt)
      #f
      (let* ((cur-gen (dynamic-config-active-gen rt 'serving))
             (old-gen (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br)
                                        (memory-order acquire))))
        (if (fx= cur-gen old-gen)
          #f
          (let ((proto (dynamic-config-active-proto rt 'serving)))
            (let-values (((mw en? sl-us k-val _fmode)
                          (serving-config-proto->bridge-params proto)))
              (set! (post-bandwidth-live-bridge-thermal-cap-mw br) mw)
              (atomic-fxbox-set! (post-bandwidth-live-bridge-short-circuit-enabled-box br)
                                 (if en? 1 0) (memory-order release))
              (atomic-fxbox-set! (post-bandwidth-live-bridge-active-slice-us-box br)
                                 sl-us (memory-order release))
              (probationary-distiller-set-k! (post-bandwidth-live-bridge-distiller br) k-val)
              (atomic-fxbox-set! (post-bandwidth-live-bridge-dynamic-config-gen-box br)
                                 cur-gen (memory-order release))
              (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dynamic-config-syncs br) 1
                                       (memory-order relaxed))
              #t)))))))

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
      (let* ((est   (.call (epistemic-serving-plane-emmu sp) stats))
             (gen-p (assq 'hydrated-gen est)))
        (when gen-p
          (atomic-fxbox-set! (post-bandwidth-live-bridge-cached-slab-gen-box br)
                             (cdr gen-p) (memory-order release))))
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
  (post-bandwidth-sync-dynamic-config! br)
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
      ;; Also purge matching probationary L2 -> L0 candidates under the same coherent fence.
      (probationary-distiller-purge-cone! (post-bandwidth-live-bridge-distiller br) mask)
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
        (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br)
                           (world-drift-dirty-mask wd) (memory-order release))
        (atomic-fxbox-set! (post-bandwidth-live-bridge-world-epoch-box br)
                           new-ep (memory-order release))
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
      (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br)
                         (world-drift-dirty-mask wd) (memory-order release))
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

(def (%pb-total-http-hits (br : post-bandwidth-live-bridge)) => :fixnum
  (fx+ (atomic-fxbox-ref (post-bandwidth-live-bridge-http-short-circuit-hits br) (memory-order acquire))
       (padded-cpu-stripe-sum (post-bandwidth-live-bridge-http-hit-stripes br))))

;; Compact `/health` Boot Barrier & Epistemic Convergence readiness payload.
(def (post-bandwidth-health-summary (br : post-bandwidth-live-bridge))
  (let* ((sp      (post-bandwidth-live-bridge-serving-plane br))
         (online? (epistemic-serving-plane-online? sp))
         (emmu-st (.call (epistemic-serving-plane-emmu sp) stats))
         (gen-p   (assq 'hydrated-gen emmu-st)))
    (hash ("boot_barrier_online" online?)
          ("short_circuit_enabled"
           (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
          ("slab_generation" (if gen-p (cdr gen-p) 0))
          ("http_short_circuit_hits" (%pb-total-http-hits br))
          ("l2_auto_promotions"
           (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
          ("dynamic_config_gen"
           (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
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
         (dtel (probationary-distiller-telemetry (post-bandwidth-live-bridge-distiller br)))
         (sp   (post-bandwidth-live-bridge-serving-plane br))
         (spm  (epistemic-serving-plane-metrics sp 1.0))
         (emst (.@ spm emmu-stats))
         (al   (lambda (a k d) (let ((p (assq k a))) (if p (cdr p) d))))
         (hhit (%pb-total-http-hits br))
         (ftot (al ftel 'total-requests 0))
         (ftlb (al ftel 'tlb-hits 0))
         (fsl  (al ftel 'silent-pcore-hits 0))
         (fcls (al ftel 'closed-set-hits 0))
         (fdr  (al ftel 'dram-bytes-avoided 0))
         (tot-req (fx+ ftot hhit))
         (tot-sil (fx+ (fx+ fsl ftlb) (fx+ fcls hhit)))
         (nsr-val (if (fx> tot-req 0)
                    (fl/ (exact->inexact tot-sil) (exact->inexact tot-req))
                    (al ftel 'nsr 0.0)))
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
        ("short_circuit_enabled"
         (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
        ("http_short_circuit_hits" hhit)
        ("http_short_circuit_misses" (atomic-fxbox-ref (post-bandwidth-live-bridge-http-short-circuit-misses br) (memory-order acquire)))
        ("http_boot_barrier_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-http-boot-barrier-blocks br) (memory-order acquire)))
        ("l2_auto_promotions" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
        ("probation_k_threshold" (al dtel 'k-threshold 3))
        ("probation_candidates" (al dtel 'candidates 0))
        ("probation_drift_resets" (al dtel 'drift-resets 0))
        ("probation_cone_purges" (al dtel 'cone-purges 0))
        ("perm_dfa_mounted" (perm-byte-dfa? (epistemic-serving-plane-perm-dfa sp)))
        ("handoff_safe" (.@ spm handoff-safe?))
        ("dynamic_config_gen" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
        ("dynamic_config_syncs" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-syncs br) (memory-order acquire)))
        ("active_slice_us" (atomic-fxbox-ref (post-bandwidth-live-bridge-active-slice-us-box br) (memory-order acquire)))
        ("slab_commits" (atomic-fxbox-ref (post-bandwidth-live-bridge-slab-commits br) (memory-order acquire)))
        ("slab_revocations" (atomic-fxbox-ref (post-bandwidth-live-bridge-slab-revocations br) (memory-order acquire)))
        ("spec_tree_scratch_waves" (atomic-fxbox-ref (post-bandwidth-live-bridge-spec-tree-scratch-waves br) (memory-order acquire)))
        ("scheduler_ticks" (atomic-fxbox-ref (post-bandwidth-live-bridge-scheduler-ticks br) (memory-order acquire)))
        ("fact_mutations_seen" (atomic-fxbox-ref (post-bandwidth-live-bridge-fact-mutations-seen br) (memory-order acquire)))
        ("dirty_cone_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-blocks-seen br) (memory-order acquire)))
        ("active_silicon_island" (%island-code->name (atomic-fxbox-ref (post-bandwidth-live-bridge-last-island-code br) (memory-order acquire))))
        ("thermal_cap_mw" (post-bandwidth-live-bridge-thermal-cap-mw br))
        ("nsr" nsr-val)
        ("vcv_bits_per_sec" (fl+ (al ftel 'vcv-bits-per-sec 0.0) (.@ spm vcv-bits-per-sec)))
        ("ui_headroom_us" (al ftel 'ui-headroom-us 8333))
        ("dram_bytes_avoided" (fx+ fdr (fx* hhit +pb-default-est-weight-bytes+)))
        ("total_requests" tot-req)
        ("pcore_bypass" fsl)
        ("tlb_hits" (fx+ ftlb hhit))
        ("closed_set_hits" fcls)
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
        ("effect_ledger_safe" (and (.@ spm effect-ledger-safe?) (tool-effect-ledger-safe? el)))
        ("handoff_firewall_safe" (causal-handoff-safe? hf))
        ("config_fence_safe" (turn-config-fence-safe? cf))
        ("config_live_gen" (turn-config-fence-live-gen cf))
        ("config_gdn_soft_limit" (turn-config-fence-soft-limit cf))
        ("config_gdn_draining_pinned" (turn-config-fence-draining-pinned-count cf))))))
