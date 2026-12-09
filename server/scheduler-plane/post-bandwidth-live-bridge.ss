;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Live Post-Bandwidth Serving Spine Bridge (Ceilings I-XXXV)
;;; (`server/scheduler-plane/post-bandwidth-live-bridge.ss`, 0 C/FFI).

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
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
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor)

(export
  (struct-out post-bandwidth-live-bridge)
  post-bandwidth-live-bridge-create
  default-post-bandwidth-live-bridge
  reset-default-post-bandwidth-live-bridge!
  fact-id->cone-mask
  post-bandwidth-boot-serving-plane!
  post-bandwidth-serving-online?
  post-bandwidth-install-short-circuit!
  post-bandwidth-try-http-short-circuit-val!
  post-bandwidth-try-http-short-circuit-fast!
  post-bandwidth-try-http-short-circuit!
  post-bandwidth-observe-l2-completion!
  post-bandwidth-set-auto-seal-every!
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
  post-bandwidth-spec-branch-finish!
  post-bandwidth-scheduler-tick!
  post-bandwidth-on-fact-mutation!
  post-bandwidth-reverify-cone!
  post-bandwidth-register-fact-observer!
  post-bandwidth-unregister-fact-observer!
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
   (lease-slab                : :t)
   (slot-cap                  : :fixnum)
   (slot-cone-masks           : :s64vector)
   (slot-policy-epochs        : :s64vector)
   (slot-world-epochs         : :s64vector)
   (slot-next                 : :t)
   (scheduler-ticks           : :t)
   (fact-mutations-seen       : :t)
   (dirty-blocks-seen         : :t)
   (http-hit-stripes          : :vector)
   (http-hit-pads             : :vector)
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
  (let ((h (if (fx= (string-length fact-id) 0)
             +fnv32-offset+
             (fnv32-string fact-id +fnv32-offset+ #x3FFFFFFF))))
    (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +pb-cone-bits+))))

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
         (wd  (world-drift-create (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (el  (tool-effect-ledger-create))
         (hf  (causal-handoff-create +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+ (fx- (fxarithmetic-shift-left 1 16) 1)))
         (cf  (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+))
         (cl  (coherent-lease-create #t +TQCE-PROJ-DFA+ 8))
         (hs  (make-padded-cpu-stripes)))
    (make-post-bandwidth-live-bridge
      (make-mutex 'post-bandwidth-live-bridge)
      fs fg sp (probationary-distiller-create 256 3) lh rr bg wd el hf cf cl cap
      (make-s64vector cap 0) (make-s64vector cap 0) (make-s64vector cap 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (car hs) (cdr hs) (make-atomic-fxbox 1) thermal-cap-mw
      (make-atomic-fxbox 0) (make-atomic-fxbox (world-drift-epoch wd)) (make-atomic-fxbox 0)
      (make-atomic-fxbox 1) (make-atomic-fxbox 1200) #f
      (make-atomic-fxbox -1) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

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

;; REQ-EZPR-5 Cold-Start Boot Barrier: hydrates A/B PackStore & synchronizes
;; slot-cone-masks, slot-policy-epochs, slot-world-epochs & cached slab generation.
(def (post-bandwidth-boot-serving-plane! (br : post-bandwidth-live-bridge)
                                         (policy-epoch : :fixnum := 1)
                                         (resolve-morphism #f))
  (let* ((sp  (post-bandwidth-live-bridge-serving-plane br))
         (mu  (post-bandwidth-live-bridge-mu br))
         (cap (post-bandwidth-live-bridge-slot-cap br))
         (cm  (post-bandwidth-live-bridge-slot-cone-masks br)))
    (mutex-lock! mu)
    (let ((res (epistemic-serving-plane-boot! sp policy-epoch resolve-morphism)))
      (let* ((emmu  (epistemic-serving-plane-emmu sp))
             (st    (.@ emmu state))
             (slab  (hash-ref st 'slab))
             (est   (.call emmu stats))
             (gen-p (assq 'hydrated-gen est))
             (words (gambit-emmu-slab-snapshot-words slab))
             (lim   (fxmin cap (gambit-emmu-slab-capacity slab)))
             (spe   (post-bandwidth-live-bridge-slot-policy-epochs br))
             (swe   (post-bandwidth-live-bridge-slot-world-epochs br))
             (cur-p (coherent-lease-policy-epoch (post-bandwidth-live-bridge-lease-slab br)))
             (cur-w (world-drift-epoch (post-bandwidth-live-bridge-world-drift br))))
        (atomic-fxbox-set! (post-bandwidth-live-bridge-cached-slab-gen-box br)
                           (if gen-p (cdr gen-p) 0) (memory-order release))
        (let lp ((s 0))
          (when (fx< s lim)
            (let* ((base (fx* s +emmu-slab-cell-words+))
                   (bh   (:- (##u64vector-ref words base) :fixnum))
                   (im   (:- (##u64vector-ref words (fx+ base 1)) :fixnum)))
              (if (fx= bh 0)
                (begin (s64vector-set! cm s 0) (s64vector-set! spe s 0) (s64vector-set! swe s 0))
                (begin (s64vector-set! cm s im) (s64vector-set! spe s cur-p) (s64vector-set! swe s cur-w))))
            (lp (fx+ s 1)))))
      (mutex-unlock! mu)
      res)))

(def (post-bandwidth-serving-online? (br : post-bandwidth-live-bridge)) => :boolean
  (epistemic-serving-plane-online? (post-bandwidth-live-bridge-serving-plane br)))

;; Install a verified deterministic `SpecComplete` short-circuit morphism into BOTH
;; `EpistemicServingPlane` flat `still` L0 TLB and `EpistemicFrameScheduler`.
;; M23b/M23c: fails closed (`-1`) on dirty cone or stale `compile-world-epoch`.
(def (post-bandwidth-install-short-circuit! (br : post-bandwidth-live-bridge) (prompt-hash : :fixnum)
                                            (contract-hash : :fixnum) (cone-mask : :fixnum) (handler-fn : :procedure)
                                            (rule-id : :fixnum := 1) (guard-ir-digest : :fixnum := 1)
                                            (explicit-slot : :fixnum := -1) (compile-world-epoch : :fixnum := 0)) => :fixnum
  (let* ((cap (post-bandwidth-live-bridge-slot-cap br)) (bh (mask-unboxed-lane (fxmax 1 prompt-hash)))
         (ch (fxand contract-hash #xFFFFF)) (im (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (sp (post-bandwidth-live-bridge-serving-plane br)) (fs (post-bandwidth-live-bridge-frame-sched br))
         (wd (post-bandwidth-live-bridge-world-drift br)) (lease (post-bandwidth-live-bridge-lease-slab br))
         (mu (post-bandwidth-live-bridge-mu br)))
    (mutex-lock! mu)
    (let ((ok? (coherent-lease-check-install! lease im (world-drift-dirty-mask wd) compile-world-epoch (world-drift-epoch wd))))
      (if (not ok?)
        (begin (mutex-unlock! mu) -1)
        (let* ((slot (if (and (fx>= explicit-slot 0) (fx< explicit-slot cap))
                       explicit-slot
                       (fxremainder (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-slot-next br) 1 (memory-order relaxed)) cap)))
               (eva  (make-eva bh ch ch im +pb-zero-fwht+ 1 #f)))
          (.call (epistemic-serving-plane-emmu sp) install-l0! slot eva handler-fn #f +emmu-default-trust-radius+ rule-id guard-ir-digest)
          (s64vector-set! (post-bandwidth-live-bridge-slot-cone-masks br) slot im)
          (s64vector-set! (post-bandwidth-live-bridge-slot-policy-epochs br) slot (coherent-lease-policy-epoch lease))
          (s64vector-set! (post-bandwidth-live-bridge-slot-world-epochs br) slot (world-drift-epoch wd))
          (epistemic-scheduler-install-morphism! fs bh im ch 0 0 0 0 0 rule-id guard-ir-digest im #t handler-fn 2 #t)
          (mutex-unlock! mu)
          slot)))))

;; Lock-free Defect M9 dirty-cone check (`0` mutexes on clean cones with `seal-ep == 0`).
(def (%pb-cone-clean? (br : post-bandwidth-live-bridge) (im : :fixnum) (dmask : :fixnum) (seal-world-epoch : :fixnum)) => :boolean
  (if (and (##fx= seal-world-epoch 0) (or (##fx= im 0) (##fx= (##fxand dmask im) 0)))
    #t
    (let ((mu (post-bandwidth-live-bridge-mu br)) (wd (post-bandwidth-live-bridge-world-drift br)))
      (mutex-lock! mu)
      (let* ((eff-ep (if (fx> seal-world-epoch 0) seal-world-epoch (world-drift-epoch wd)))
             (ok?    (world-drift-attempt-commit! wd eff-ep im)))
        (mutex-unlock! mu)
        ok?))))

;; Zero-Alloc Single-Value Live HTTP Short-Circuit Core (ADR-0200 Wave-14 + M23b/M23c):
(def (post-bandwidth-try-http-short-circuit-val! (br : post-bandwidth-live-bridge)
                                                 (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                                 (cone-mask : :fixnum) (spec-complete? : :boolean)
                                                 (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f))
  (let ((sp (post-bandwidth-live-bridge-serving-plane br)) (lease (post-bandwidth-live-bridge-lease-slab br)))
    (cond
      ((not (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1))
       (coherent-lease-inc-boot-blocks! lease) #f)
      ((or (##fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 0)
           (not spec-complete?))
       (coherent-lease-inc-http-misses! lease) #f)
      (else
       (let* ((wd    (post-bandwidth-live-bridge-world-drift br))
              (im    (##fxand cone-mask (##fx- (##fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
              (dmask (world-drift-dirty-mask wd)))
         (if (not (%pb-cone-clean? br im dmask seal-world-epoch))
           (begin (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed)) #f)
           (let* ((bh   (mask-unboxed-lane (##fxmax 1 prompt-hash)))
                  (ch   (##fxand contract-hash #xFFFFF))
                  (slab (epistemic-serving-plane-slab sp))
                  (cand (gambit-emmu-slab-dir-lookup slab (##fxxor (##fxxor bh (##fxarithmetic-shift ch 20)) ch))))
             (if (##fx< cand 0)
               (begin (coherent-lease-inc-http-misses! lease) #f)
               (let* ((cap     (post-bandwidth-live-bridge-slot-cap br))
                      (slot-cm (if (##fx< cand cap) (s64vector-ref (post-bandwidth-live-bridge-slot-cone-masks br) cand) 0))
                      (slot-pe (if (##fx< cand cap) (s64vector-ref (post-bandwidth-live-bridge-slot-policy-epochs br) cand) 0))
                      (verdict (coherent-lease-check-serve! lease im slot-cm dmask slot-pe)))
                 (cond
                   ((eq? verdict 'dirty-cone-blocked)
                    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed)) #f)
                   ((eq? verdict 'config-epoch-stale)
                    (coherent-lease-inc-http-misses! lease) #f)
                   (else
                    (let ((val (epistemic-serving-plane-handle-fast-val! sp bh ch ch im +pb-zero-fwht+ #f ctx dfa-bytes #f 120)))
                      (if val
                        (begin (padded-cpu-stripe-inc! (post-bandwidth-live-bridge-http-hit-stripes br)) val)
                        (begin (coherent-lease-inc-http-misses! lease) #f))))))))))))))

;; Zero-Lock, Zero-Alloc Live HTTP Short-Circuit Fast Core (Wave-13 + Wave-14 M23b/M23c).
(def (post-bandwidth-try-http-short-circuit-fast! (br : post-bandwidth-live-bridge)
                                                  (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                                  (cone-mask : :fixnum) (spec-complete? : :boolean)
                                                  (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f))
  (let* ((sp    (post-bandwidth-live-bridge-serving-plane br))
         (lease (post-bandwidth-live-bridge-lease-slab br))
         (on?   (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1)))
    (cond
      ((not on?)
       (coherent-lease-inc-boot-blocks! lease)
       (values 'boot-barrier-not-ready #f -1 0 0))
      ((##fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 0)
       (coherent-lease-inc-http-misses! lease)
       (values 'short-circuit-disabled #f -1
               (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
               (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
      ((not spec-complete?)
       (coherent-lease-inc-http-misses! lease)
       (values 'intent-open-gpu-fallback #f -1
               (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
               (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
      (else
       (let* ((wd    (post-bandwidth-live-bridge-world-drift br))
              (im    (##fxand cone-mask (##fx- (##fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
              (dmask (world-drift-dirty-mask wd))
              (wep   (world-drift-epoch wd))
              (gen   (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
         (if (not (%pb-cone-clean? br im dmask seal-world-epoch))
           (begin
             (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed))
             (values 'dirty-cone-reverify-required #f -1 wep gen))
           (let* ((bh   (mask-unboxed-lane (##fxmax 1 prompt-hash)))
                  (ch   (##fxand contract-hash #xFFFFF))
                  (slab (epistemic-serving-plane-slab sp))
                  (cand (gambit-emmu-slab-dir-lookup slab (##fxxor (##fxxor bh (##fxarithmetic-shift ch 20)) ch))))
             (if (##fx< cand 0)
               (begin (coherent-lease-inc-http-misses! lease) (values 'l2-gpu-fallback #f -1 wep gen))
               (let* ((cap     (post-bandwidth-live-bridge-slot-cap br))
                      (slot-cm (if (##fx< cand cap) (s64vector-ref (post-bandwidth-live-bridge-slot-cone-masks br) cand) 0))
                      (slot-pe (if (##fx< cand cap) (s64vector-ref (post-bandwidth-live-bridge-slot-policy-epochs br) cand) 0))
                      (verdict (coherent-lease-check-serve! lease im slot-cm dmask slot-pe)))
                 (cond
                   ((eq? verdict 'dirty-cone-blocked)
                    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed))
                    (values 'dirty-cone-reverify-required #f cand wep gen))
                   ((eq? verdict 'config-epoch-stale)
                    (coherent-lease-inc-http-misses! lease)
                    (values 'config-epoch-stale #f cand wep gen))
                   (else
                    (let-values (((status slot val)
                                  (epistemic-serving-plane-handle-fast!
                                    sp bh ch ch im +pb-zero-fwht+ #f ctx dfa-bytes #f 120)))
                      (if (eq? status 'l0-short-circuit)
                        (begin (padded-cpu-stripe-inc! (post-bandwidth-live-bridge-http-hit-stripes br))
                               (values 'l0-short-circuit val slot wep gen))
                        (begin (coherent-lease-inc-http-misses! lease)
                               (values (if (eq? status 'perm-dfa-rejected) 'perm-dfa-rejected 'l2-gpu-fallback)
                                       #f slot wep gen)))))))))))))))

;; Compact wrapper returning `(values status answer-or-#f telemetry-alist)`.
(def (post-bandwidth-try-http-short-circuit! (br : post-bandwidth-live-bridge)
                                             (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                             (cone-mask : :fixnum) (spec-complete? : :boolean)
                                             (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f))
  (let-values (((status val slot wep gen)
                (post-bandwidth-try-http-short-circuit-fast!
                  br prompt-hash contract-hash cone-mask spec-complete? ctx seal-world-epoch dfa-bytes)))
    (let ((lease (post-bandwidth-live-bridge-lease-slab br)))
      (cond
        ((eq? status 'l0-short-circuit)
         (let ((slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
           (values status val
                   `((slot . ,slot) (graduated . ,(and (fx>= slot 0) (gambit-emmu-slab-graduated? slab slot)))
                     (dram-bytes-avoided . ,+pb-default-est-weight-bytes+) (world-epoch . ,wep)
                     (policy-epoch . ,(coherent-lease-policy-epoch lease)) (slab-generation . ,gen)))))
        ((eq? status 'boot-barrier-not-ready) (values status #f '((boot-barrier-online . #f))))
        ((eq? status 'intent-open-gpu-fallback) (values status #f '((reason . intent-open))))
        ((eq? status 'dirty-cone-reverify-required) (values status #f `((cone-mask . ,cone-mask) (world-epoch . ,wep))))
        ((eq? status 'config-epoch-stale)
         (values status #f `((policy-epoch . ,(coherent-lease-policy-epoch lease)) (world-epoch . ,wep))))
        (else (values status #f `((status . ,status) (world-epoch . ,wep))))))))

(def (post-bandwidth-set-auto-seal-every! (br : post-bandwidth-live-bridge) (every-n : :fixnum)) => :fixnum
  (probationary-distiller-set-auto-seal-every! (post-bandwidth-live-bridge-distiller br) every-n))

;; Wave-13/14 Pillar B: Live L2 -> L0 Automatic Probationary Distillation (`k >= 3`) + Auto-Seal.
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
                          rule-id guard-ir-digest)))
             (if (fx< slot 0)
               (values 'dirty-cone-rejected cnt -1)
               (let ((slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
                 (let lp ((i 0))
                   (when (fx< i +emmu-probation-hits-required+)
                     (gambit-emmu-slab-record-clean-hit! slab slot)
                     (lp (fx+ i 1))))
                 (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-auto-promotions br) 1 (memory-order relaxed))
                 (when (probationary-distiller-note-promotion-and-check-seal! (post-bandwidth-live-bridge-distiller br))
                   (post-bandwidth-seal-and-persist! br #t 2048 '()))
                 (values 'promoted cnt slot))))))))))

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
            (let-values (((mw en? sl-us k-val _fmode) (serving-config-proto->bridge-params proto))
                         ((eth pcode gdn-lim) (serving-config-proto->semantic-params proto)))
              (set! (post-bandwidth-live-bridge-thermal-cap-mw br) mw)
              (atomic-fxbox-set! (post-bandwidth-live-bridge-short-circuit-enabled-box br) (if en? 1 0) (memory-order release))
              (atomic-fxbox-set! (post-bandwidth-live-bridge-active-slice-us-box br) sl-us (memory-order release))
              (probationary-distiller-set-k! (post-bandwidth-live-bridge-distiller br) k-val)
              (post-bandwidth-hot-reload-config! br eth pcode gdn-lim)
              (atomic-fxbox-set! (post-bandwidth-live-bridge-dynamic-config-gen-box br) cur-gen (memory-order release))
              (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dynamic-config-syncs br) 1 (memory-order relaxed))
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
      (coherent-lease-inc-slab-commits! (post-bandwidth-live-bridge-lease-slab br))
      (mutex-unlock! mu)
      res)))

;; Ceiling XXIII/XXXI Defect M8/M23a speculative branch isolation & cold-miss liveness.
(def (post-bandwidth-spec-branch-fork! (br : post-bandwidth-live-bridge)
                                       (n-branches : :fixnum)) => :fixnum
  (let* ((mu    (post-bandwidth-live-bridge-mu br))
         (bg    (post-bandwidth-live-bridge-branch-gov br))
         (lease (post-bandwidth-live-bridge-lease-slab br))
         (n     (fxmax 1 (fxmin +SLBI-DEFAULT-MAX-BRANCHES+ n-branches))))
    (mutex-lock! mu)
    (coherent-lease-inc-spec-waves! lease)
    (let* ((ok? (branch-gov-fork! bg n))
           (ep  (branch-gov-committed-epoch bg)))
      (mutex-unlock! mu)
      (if ok? ep -1))))

;; Defect M23a wave-scoped finish: commits verified winner on `branch-epoch`, or
;; releases exact `wave-count` branches strictly when still on `branch-epoch`.
(def (post-bandwidth-spec-branch-finish! (br : post-bandwidth-live-bridge)
                                         (branch-epoch : :fixnum)
                                         (wave-count : :fixnum)
                                         (verified? : :boolean)
                                         (delta-mask : :fixnum := 1)) => :boolean
  (let ((mu    (post-bandwidth-live-bridge-mu br))
        (bg    (post-bandwidth-live-bridge-branch-gov br))
        (lease (post-bandwidth-live-bridge-lease-slab br)))
    (mutex-lock! mu)
    (let ((ok?
            (if verified?
              (branch-gov-commit-winner! bg branch-epoch #t delta-mask)
              (let ((st (branch-gov-release-wave! bg branch-epoch wave-count)))
                (cond
                  ((eq? st 'released-current-epoch)
                   (coherent-lease-record-cold-miss-release! lease))
                  ((eq? st 'stale-epoch-already-excised)
                   (coherent-lease-record-stale-epoch-noop! lease)))
                #f))))
      (mutex-unlock! mu)
      ok?)))

(def (post-bandwidth-spec-branch-commit! (br : post-bandwidth-live-bridge)
                                         (branch-epoch : :fixnum)
                                         (verified? : :boolean)
                                         (delta-mask : :fixnum := 1)) => :boolean
  (post-bandwidth-spec-branch-finish! br branch-epoch 1 verified? delta-mask))

;; Live per-wave hook invoked by `Server.scheduler-plane/scheduler-core.ss`.
(def (post-bandwidth-scheduler-tick! (br : post-bandwidth-live-bridge)
                                     (step-gpu-ms : :flonum)
                                     (active-reqs : :fixnum)
                                     (pending-reqs : :fixnum)) => :void
  (post-bandwidth-sync-dynamic-config! br)
  (let* ((tick-n (fx+ (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-scheduler-ticks br) 1
                                               (memory-order relaxed))
                      1))
         (gpu-us (if (> step-gpu-ms 0.0) (inexact->exact (round (* step-gpu-ms 1000.0))) 0))
         (k-ops  (fxmax 1 (fx+ (fx* (fxmax 1 active-reqs) 16) (fxquotient gpu-us 32))))
         (island (asymmetric-island-route
                   k-ops (post-bandwidth-live-bridge-thermal-cap-mw br)
                   10 4 5 2 6000 45 2 18 1 18000 120 1 40 1 28000))
         (fg-wait (if (fx> (fx+ active-reqs pending-reqs) 0) 1 0))
         (press   (if (fx> gpu-us 3000) 1 0))
         (mu      (post-bandwidth-live-bridge-mu br)))
    (atomic-fxbox-set! (post-bandwidth-live-bridge-last-island-code br) island (memory-order release))
    (epistemic-scheduler-begin-vsync-frame! (post-bandwidth-live-bridge-frame-sched br) fg-wait press)
    (epistemic-serving-plane-reset-vsync-frame! (post-bandwidth-live-bridge-serving-plane br) tick-n fg-wait press)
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

(def %pb-fact-observers-mu (make-mutex 'pb-fact-observers))
(def %pb-fact-observers '())
(def (post-bandwidth-register-fact-observer! (id : :symbol) (fn : :procedure))
  (mutex-lock! %pb-fact-observers-mu) (set! %pb-fact-observers (cons (cons id fn) (filter (lambda (p) (not (eq? (car p) id))) %pb-fact-observers))) (mutex-unlock! %pb-fact-observers-mu) (void))
(def (post-bandwidth-unregister-fact-observer! (id : :symbol))
  (mutex-lock! %pb-fact-observers-mu) (set! %pb-fact-observers (filter (lambda (p) (not (eq? (car p) id))) %pb-fact-observers)) (mutex-unlock! %pb-fact-observers-mu) (void))
(def (%pb-notify-fact-observers! op mask fact-id world-epoch)
  (mutex-lock! %pb-fact-observers-mu)
  (let ((obs %pb-fact-observers)) (mutex-unlock! %pb-fact-observers-mu)
    (for-each (lambda (p) (with-catch (lambda (_e) #f) (lambda () ((cdr p) op mask fact-id world-epoch)))) obs)))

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
    (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-fact-mutations-seen br) 1 (memory-order relaxed))
    (let ((tlb-inv (epistemic-scheduler-invalidate-cone! fs mask)))
      (probationary-distiller-purge-cone! (post-bandwidth-live-bridge-distiller br) mask)
      (mutex-lock! mu)
      (let ((dirty-slots
              (let lp ((s 0) (acc '()))
                (if (fx>= s cap)
                  acc
                  (let ((sm (s64vector-ref cm s)))
                    (if (and (not (fx= sm 0)) (not (fx= (fxand sm mask) 0)))
                      (begin (s64vector-set! cm s 0) (lp (fx+ s 1) (cons s acc)))
                      (lp (fx+ s 1) acc)))))))
        (when (pair? dirty-slots)
          (.call (epistemic-serving-plane-emmu sp) subsumption-gc! dirty-slots)
          (coherent-lease-inc-slab-revocations!
            (post-bandwidth-live-bridge-lease-slab br) (length dirty-slots))))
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
        (%pb-notify-fact-observers! 'retract mask fact-id new-ep)
        (values mask tlb-inv new-ep)))))

(def (post-bandwidth-reverify-cone! (br : post-bandwidth-live-bridge)
                                    (cone-mask : :fixnum)
                                    (verified? : :boolean)
                                    (mutated? : :boolean := #f)) => :boolean
  (let ((mu (post-bandwidth-live-bridge-mu br)) (wd (post-bandwidth-live-bridge-world-drift br)))
    (mutex-lock! mu)
    (let ((ok? (world-drift-surgical-reverify! wd cone-mask verified?))
          (ep  (world-drift-epoch wd)))
      (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br) (world-drift-dirty-mask wd) (memory-order release))
      (mutex-unlock! mu)
      (when ok? (%pb-notify-fact-observers! (if mutated? 'reverify-mutated 'reverify) cone-mask "" ep))
      ok?)))

;; Unified live Post-Bandwidth request dispatch with Ceiling XXIV Defect M9 guard.
(def (post-bandwidth-dispatch-request! (br : post-bandwidth-live-bridge) (req : epistemic-request-desc) (seal-world-epoch : :fixnum := 0))
  (let* ((wd (post-bandwidth-live-bridge-world-drift br)) (req-mask (epistemic-request-desc-inv-mask req))
         (clean? (%pb-cone-clean? br req-mask (world-drift-dirty-mask wd) seal-world-epoch)))
    (if (not clean?)
      (begin (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed))
             (make-epistemic-dispatch-verdict 'dirty-cone-reverify-required 0 #t -1 8333 #t))
      (epistemic-scheduler-admit-request! (post-bandwidth-live-bridge-frame-sched br) req))))

(def (%pb-total-http-hits (br : post-bandwidth-live-bridge)) => :fixnum
  (fx+ (coherent-lease-http-hits (post-bandwidth-live-bridge-lease-slab br))
       (padded-cpu-stripe-sum (post-bandwidth-live-bridge-http-hit-stripes br))))

;; Compact `/health` Boot Barrier & Epistemic Convergence readiness payload.
(def (post-bandwidth-health-summary (br : post-bandwidth-live-bridge))
  (let* ((sp (post-bandwidth-live-bridge-serving-plane br)) (lease (post-bandwidth-live-bridge-lease-slab br))
         (online? (epistemic-serving-plane-online? sp)) (emmu-st (.call (epistemic-serving-plane-emmu sp) stats))
         (gen-p (assq 'hydrated-gen emmu-st)))
    (hash ("boot_barrier_online" online?)
          ("short_circuit_enabled" (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
          ("slab_generation" (if gen-p (cdr gen-p) 0))
          ("http_short_circuit_hits" (%pb-total-http-hits br))
          ("l2_auto_promotions" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
          ("dynamic_config_gen" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
          ("config_policy_epoch" (coherent-lease-policy-epoch lease))
          ("world_drift_epoch" (world-drift-epoch (post-bandwidth-live-bridge-world-drift br))))))

;; Ceiling XXX/XXXI (M22a-M22c x M23c): Turn-quiescent live config reload bridge hook.
(def (post-bandwidth-hot-reload-config! (br : post-bandwidth-live-bridge) (enable-thinking? : :boolean)
                                        (proj-mode : :fixnum) (gdn-target : :fixnum))
  (let ((mu (post-bandwidth-live-bridge-mu br)) (cf (post-bandwidth-live-bridge-config-fence br))
        (lease (post-bandwidth-live-bridge-lease-slab br)))
    (mutex-lock! mu)
    (let* ((old-pe (coherent-lease-policy-epoch lease))
           (st     (turn-config-fence-apply-reload! cf enable-thinking? proj-mode gdn-target))
           (sem?   (and (eq? st 'applied)
                        (begin (coherent-lease-apply-config! lease enable-thinking? proj-mode gdn-target)
                               (not (fx= (coherent-lease-policy-epoch lease) old-pe))))))
      (mutex-unlock! mu)
      (when sem?
        (probationary-distiller-purge-all! (post-bandwidth-live-bridge-distiller br))
        (%pb-notify-fact-observers! 'policy-bump 0 "config-reload" (coherent-lease-policy-epoch lease)))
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
         (mu    (post-bandwidth-live-bridge-mu br))
         (lh    (post-bandwidth-live-bridge-long-horizon br))
         (rr    (post-bandwidth-live-bridge-resume-ring br))
         (bg    (post-bandwidth-live-bridge-branch-gov br))
         (wd    (post-bandwidth-live-bridge-world-drift br))
         (el    (post-bandwidth-live-bridge-effect-ledger br))
         (hf    (post-bandwidth-live-bridge-handoff-firewall br))
         (cf    (post-bandwidth-live-bridge-config-fence br))
         (lease (post-bandwidth-live-bridge-lease-slab br)))
    (mutex-lock! mu)
    (let ((lh-ep (lh-coord-epoch lh)) (lh-st (lh-coord-total-steps lh))
          (lh-dr (lh-coord-peak-drift lh)) (lh-by (lh-coord-peak-bytes lh))
          (lh-m6 (lh-coord-m6-blocked lh)) (lh-m7 (lh-coord-m7-rejected lh))
          (rr-dur (resume-ring-durable-milestones rr)) (rr-by (resume-ring-active-bytes rr))
          (bg-act (branch-gov-active-branches bg)) (bg-lk (branch-gov-cross-branch-leaks bg))
          (wd-ep (world-drift-epoch wd)) (wd-dty (world-drift-dirty-mask wd))
          (wd-stl (world-drift-stale-commits wd)) (wd-blk (world-drift-blocked-stale wd))
          (wd-wst (world-drift-clean-cone-wasted wd))
          (cl-pe (coherent-lease-policy-epoch lease)) (cl-di (coherent-lease-blocked-dirty-installs lease))
          (cl-cs (coherent-lease-blocked-config-stale lease)) (cl-cb (coherent-lease-blocked-constraints lease))
          (cl-cm (coherent-lease-cold-miss-releases lease)) (cl-sn (coherent-lease-stale-epoch-noops lease))
          (cl-hm (coherent-lease-http-misses lease)) (cl-bb (coherent-lease-boot-blocks lease))
          (cl-sc (coherent-lease-slab-commits lease)) (cl-sr (coherent-lease-slab-revocations lease))
          (cl-sw (coherent-lease-spec-waves lease)) (cl-uw (coherent-lease-unnecessary-wipes lease)))
      (mutex-unlock! mu)
      (hash
        ("paradigm" "post_bandwidth_epistemic_convergence")
        ("epistemic_boot_barrier_online" (.@ spm online?))
        ("epistemic_slab_generation" (al emst 'hydrated-gen 0))
        ("short_circuit_enabled" (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
        ("http_short_circuit_hits" hhit)
        ("http_short_circuit_misses" cl-hm)
        ("http_boot_barrier_blocks" cl-bb)
        ("l2_auto_promotions" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
        ("probation_k_threshold" (al dtel 'k-threshold 3))
        ("probation_candidates" (al dtel 'candidates 0))
        ("probation_drift_resets" (al dtel 'drift-resets 0))
        ("probation_cone_purges" (al dtel 'cone-purges 0))
        ("probation_auto_seals" (al dtel 'auto-seals 0))
        ("perm_dfa_mounted" (perm-byte-dfa? (epistemic-serving-plane-perm-dfa sp)))
        ("handoff_safe" (.@ spm handoff-safe?))
        ("dynamic_config_gen" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
        ("dynamic_config_syncs" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-syncs br) (memory-order acquire)))
        ("active_slice_us" (atomic-fxbox-ref (post-bandwidth-live-bridge-active-slice-us-box br) (memory-order acquire)))
        ("slab_commits" cl-sc)
        ("slab_revocations" cl-sr)
        ("spec_tree_scratch_waves" cl-sw)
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
        ("config_gdn_draining_pinned" (turn-config-fence-draining-pinned-count cf))
        ("config_policy_epoch" cl-pe)
        ("blocked_dirty_installs" cl-di)
        ("blocked_config_stale" cl-cs)
        ("blocked_constraint_mismatches" cl-cb)
        ("cold_miss_branch_releases" cl-cm)
        ("stale_epoch_branch_noops" cl-sn)
        ("unnecessary_config_wipes" cl-uw)
        ("coherent_lease_safe" (coherent-lease-safe? lease))))))
