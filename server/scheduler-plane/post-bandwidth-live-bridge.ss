;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
;;; Feature:   Unified Live Serving Spine Execution Facade combining
;;;            `post-bandwidth-slot-slab`, `post-bandwidth-bridge-state`, and
;;;            `post-bandwidth-bridge-telemetry` with boot hydration, seqlock
;;;            pre-read & post-lookup TOCTOU fenced HTTP short-circuit serving,
;;;            triple-epoch & frontier-motif fenced L2-to-L0 distillation,
;;;            coupled guarded-rewind invalidation, turn-quiescent lifecycle
;;;            gates, monotonic dynamic config sync, speculative branch
;;;            isolation, and bit-epoch surgical fact-mutation hooks.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/runtime/residency/post-bandwidth-wave-arbiter
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-slot-slab
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        "post-bandwidth-bridge-state.ss"
        "post-bandwidth-bridge-telemetry.ss")

(export
  (struct-out post-bandwidth-live-bridge)
  post-bandwidth-live-bridge-create default-post-bandwidth-live-bridge
  reset-default-post-bandwidth-live-bridge! post-bandwidth-bridge-close!
  post-bandwidth-bridge-closed? post-bandwidth-bridge-epochs
  post-bandwidth-bridge-unified-slabs? fact-id->cone-mask
  post-bandwidth-boot-serving-plane! post-bandwidth-serving-online?
  post-bandwidth-open-turn! post-bandwidth-close-think! post-bandwidth-close-turn!
  post-bandwidth-install-short-circuit!
  post-bandwidth-try-http-short-circuit-val! post-bandwidth-try-http-short-circuit-fast!
  post-bandwidth-try-http-short-circuit! post-bandwidth-observe-l2-completion!
  post-bandwidth-set-auto-seal-every! post-bandwidth-mount-perm-dfa!
  post-bandwidth-stage-tool! post-bandwidth-commit-tools!
  post-bandwidth-guarded-rewind! post-bandwidth-admit-handoff!
  post-bandwidth-attach-dynamic-config! post-bandwidth-sync-dynamic-config!
  post-bandwidth-seal-and-persist!
  post-bandwidth-spec-branch-fork! post-bandwidth-spec-branch-commit!
  post-bandwidth-spec-branch-finish! post-bandwidth-scheduler-tick!
  post-bandwidth-on-fact-mutation! post-bandwidth-reverify-cone!
  post-bandwidth-register-fact-observer! post-bandwidth-unregister-fact-observer!
  post-bandwidth-register-bridge-observer! post-bandwidth-unregister-bridge-observer!
  post-bandwidth-dispatch-request! post-bandwidth-health-summary
  post-bandwidth-hot-reload-config! post-bandwidth-live-metrics-payload)

;; Cold-Start Boot Barrier: hydrates A/B PackStore & synchronizes seqlock slot slab.
(def (post-bandwidth-boot-serving-plane! (br : post-bandwidth-live-bridge)
                                         (policy-epoch : :fixnum := 1)
                                         (resolve-morphism #f))
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let* ((sp  (post-bandwidth-live-bridge-serving-plane br))
           (fg  (post-bandwidth-live-bridge-frontier br))
           (cap (post-bandwidth-live-bridge-slot-cap br))
           (ss  (post-bandwidth-live-bridge-slot-slab br)))
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (if (post-bandwidth-bridge-closed? br)
          #f
          (let ((res (epistemic-serving-plane-boot! sp policy-epoch resolve-morphism)))
            (let* ((emmu  (epistemic-serving-plane-emmu sp))
                   (st    (.@ emmu state))
                   (slab  (hash-ref st 'slab))
                   (est   (.call emmu stats))
                   (gen-p (assq 'hydrated-gen est))
                   (words (gambit-emmu-slab-snapshot-words slab))
                   (lim   (fxmin cap (gambit-emmu-slab-capacity slab)))
                   (sre   (post-bandwidth-live-bridge-slot-rewind-epochs br))
                   (smi   (post-bandwidth-live-bridge-slot-motif-ids br))
                   (cur-p (coherent-lease-policy-epoch (post-bandwidth-live-bridge-lease-slab br)))
                   (cur-w (world-drift-epoch (post-bandwidth-live-bridge-world-drift br)))
                   (cur-r (frontier-rewind-epoch fg)))
              (atomic-fxbox-set! (post-bandwidth-live-bridge-cached-slab-gen-box br)
                                 (if gen-p (cdr gen-p) 0) (memory-order release))
              (atomic-fxbox-set! (post-bandwidth-live-bridge-rewind-epoch-box br)
                                 cur-r (memory-order release))
              (let lp ((s 0))
                (when (fx< s lim)
                  (let* ((base (fx* s +emmu-slab-cell-words+))
                         (bh   (:- (##u64vector-ref words base) :fixnum))
                         (im   (:- (##u64vector-ref words (fx+ base 1)) :fixnum)))
                    (if (fx= bh 0)
                      (begin (s64vector-set! sre s 0) (s64vector-set! smi s 0) (pb-slot-slab-clear-seqlock! ss s))
                      (begin (s64vector-set! sre s cur-r) (s64vector-set! smi s 0) (pb-slot-slab-write-seqlock! ss s im cur-p cur-w))))
                  (lp (fx+ s 1)))))
            res))))))

(def (post-bandwidth-serving-online? (br : post-bandwidth-live-bridge)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-online? (post-bandwidth-live-bridge-serving-plane br))))

;; Turn lifecycle forwarding on the single shared `config-fence` & `handoff-firewall`.
(def (post-bandwidth-open-turn! (br : post-bandwidth-live-bridge)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-open-turn! (post-bandwidth-live-bridge-serving-plane br))))
(def (post-bandwidth-close-think! (br : post-bandwidth-live-bridge)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-close-think! (post-bandwidth-live-bridge-serving-plane br))))
(def (post-bandwidth-close-turn! (br : post-bandwidth-live-bridge)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-close-turn! (post-bandwidth-live-bridge-serving-plane br))))

;; Install a verified deterministic `SpecComplete` short-circuit morphism into BOTH
;; `EpistemicServingPlane` flat `still` L0 TLB and `EpistemicFrameScheduler`.
;; Fails closed (`-1`) on closed bridge, refuted motif, dirty cone, stale
;; `(compile-world-epoch, compile-policy-epoch)`, or post-mutation bit-epoch staleness.
(def (post-bandwidth-install-short-circuit! (br : post-bandwidth-live-bridge) (prompt-hash : :fixnum)
                                            (contract-hash : :fixnum) (cone-mask : :fixnum) (handler-fn : :procedure)
                                            (rule-id : :fixnum := 1) (guard-ir-digest : :fixnum := 1)
                                            (explicit-slot : :fixnum := -1) (compile-world-epoch : :fixnum := 0)
                                            (motif-id : :fixnum := 0) (compile-policy-epoch : :fixnum := 0)
                                            (graduate? : :boolean := #f))
  (let ((fg (post-bandwidth-live-bridge-frontier br)))
    (if (or (post-bandwidth-bridge-closed? br)
            (and (fx> motif-id 0) (frontier-motif-refuted? fg motif-id)))
      (begin
        (when (and (fx> motif-id 0) (frontier-motif-refuted? fg motif-id))
          (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed)))
        -1)
      (let* ((cap (post-bandwidth-live-bridge-slot-cap br)) (bh (mask-unboxed-lane (fxmax 1 prompt-hash)))
             (ch (fxand contract-hash #xFFFFF)) (im (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
             (sp (post-bandwidth-live-bridge-serving-plane br)) (fs (post-bandwidth-live-bridge-frame-sched br))
             (wd (post-bandwidth-live-bridge-world-drift br)) (lease (post-bandwidth-live-bridge-lease-slab br))
             (ss (post-bandwidth-live-bridge-slot-slab br)))
        (with-bridge-lock (post-bandwidth-live-bridge-mu br)
          (let ((cur-pe (coherent-lease-policy-epoch lease))
                (cur-we (world-drift-epoch wd)))
            (if (or (post-bandwidth-bridge-closed? br)
                    (and (fx> compile-policy-epoch 0) (not (fx= compile-policy-epoch cur-pe)))
                    (and (fx> compile-world-epoch 0)
                         (not (pb-slot-slab-cone-fresh? ss im compile-world-epoch)))
                    (not (coherent-lease-check-install! lease im (world-drift-dirty-mask wd) compile-world-epoch cur-we)))
              -1
              (let* ((slot (if (and (fx>= explicit-slot 0) (fx< explicit-slot cap))
                             explicit-slot
                             (fxremainder (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-slot-next br) 1 (memory-order relaxed)) cap)))
                     (eva  (make-eva bh ch ch im +pb-zero-fwht+ 1 #f)))
                (.call (epistemic-serving-plane-emmu sp) install-l0! slot eva handler-fn #f +emmu-default-trust-radius+ rule-id guard-ir-digest)
                (s64vector-set! (post-bandwidth-live-bridge-slot-rewind-epochs br) slot (frontier-rewind-epoch fg))
                (s64vector-set! (post-bandwidth-live-bridge-slot-motif-ids br) slot (fxmax 0 motif-id))
                (pb-slot-slab-write-seqlock! ss slot im cur-pe cur-we)
                (when graduate?
                  (let ((slab (epistemic-serving-plane-slab sp)))
                    (let lp ((i 0))
                      (when (fx< i +emmu-probation-hits-required+)
                        (gambit-emmu-slab-record-clean-hit! slab slot)
                        (lp (fx+ i 1))))))
                (epistemic-scheduler-install-morphism! fs bh im ch 0 0 0 0 0 rule-id guard-ir-digest im #t handler-fn 2 #t)
                slot))))))))

(def (%pb-cone-clean? (br : post-bandwidth-live-bridge) (im : :fixnum)
                      (dmask : :fixnum) (seal-world-epoch : :fixnum)) => :boolean
  (if (and (fx= seal-world-epoch 0) (fx= (fxand im dmask) 0))
    #t
    (let ((wd (post-bandwidth-live-bridge-world-drift br)))
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (let ((eff-ep (if (fx> seal-world-epoch 0) seal-world-epoch (world-drift-epoch wd))))
          (world-drift-attempt-commit! wd eff-ep im))))))

;; Zero-Alloc Single-Value Live HTTP Short-Circuit Core with seqlock pre-read,
;; bit-epoch freshness, frontier-motif, triple-epoch, and post-lookup TOCTOU fences.
(def (post-bandwidth-try-http-short-circuit-val! (br : post-bandwidth-live-bridge)
                                                 (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                                 (cone-mask : :fixnum) (spec-complete? : :boolean)
                                                 (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f)
                                                 (motif-id : :fixnum := 0))
  (let ((sp (post-bandwidth-live-bridge-serving-plane br))
        (fg (post-bandwidth-live-bridge-frontier br))
        (lease (post-bandwidth-live-bridge-lease-slab br)))
    (cond
      ((post-bandwidth-bridge-closed? br)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed)) #f)
      ((not (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1))
       (coherent-lease-inc-boot-blocks! lease) #f)
      ((and (##fx> motif-id 0) (frontier-motif-refuted? fg motif-id))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed)) #f)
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
               (let ((ss  (post-bandwidth-live-bridge-slot-slab br))
                     (cap (post-bandwidth-live-bridge-slot-cap br)))
                 (let-values (((ok? seq-pre slot-cm slot-pe slot-we)
                               (pb-slot-slab-read-seqlock ss cand)))
                   (let* ((in-cap?  (##fx< cand cap))
                          (slot-re  (if in-cap? (s64vector-ref (post-bandwidth-live-bridge-slot-rewind-epochs br) cand) 0))
                          (slot-mid (if in-cap? (s64vector-ref (post-bandwidth-live-bridge-slot-motif-ids br) cand) 0))
                          (cur-re   (frontier-rewind-epoch fg))
                          (verdict  (coherent-lease-check-serve! lease im slot-cm dmask slot-pe)))
                     (cond
                       ((not ok?)
                        (coherent-lease-inc-http-misses! lease) #f)
                       ((or (and (##fx> slot-mid 0) (frontier-motif-refuted? fg slot-mid))
                            (##fx< slot-re cur-re))
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed)) #f)
                       ((or (and (##fx> seal-world-epoch 0) (##fx< slot-we seal-world-epoch))
                            (not (pb-slot-slab-cone-fresh? ss slot-cm slot-we)))
                        (pb-slot-slab-inc-zombie-blocks! ss)
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed)) #f)
                       ((eq? verdict 'dirty-cone-blocked)
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed)) #f)
                       ((eq? verdict 'config-epoch-stale)
                        (coherent-lease-inc-http-misses! lease) #f)
                       (else
                        (let ((val (epistemic-serving-plane-handle-fast-val! sp bh ch ch im +pb-zero-fwht+ #f ctx dfa-bytes #f 120)))
                          (if (and val
                                   (not (post-bandwidth-bridge-closed? br))
                                   (##fx= (frontier-rewind-epoch fg) cur-re)
                                   (or (##fx<= slot-mid 0) (not (frontier-motif-refuted? fg slot-mid)))
                                   (pb-slot-slab-seq-unchanged? ss cand seq-pre)
                                   (##fx= (##fxand (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-mask-box br) (memory-order acquire))
                                                   (##fxior im slot-cm))
                                          0)
                                   (##fx= (coherent-lease-policy-epoch lease) slot-pe)
                                   (pb-slot-slab-cone-fresh? ss slot-cm slot-we))
                            (begin (padded-cpu-stripe-inc! (post-bandwidth-live-bridge-http-hit-stripes br)) val)
                            (begin
                              (when val (pb-slot-slab-inc-post-fence-blocks! ss))
                              (coherent-lease-inc-http-misses! lease) #f))))))))))))))))

;; Zero-Lock, Zero-Alloc Live HTTP Short-Circuit Fast Core with seqlock pre-read,
;; bit-epoch freshness, frontier-motif, triple-epoch, and post-lookup TOCTOU fences.
(def (post-bandwidth-try-http-short-circuit-fast! (br : post-bandwidth-live-bridge)
                                                  (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                                  (cone-mask : :fixnum) (spec-complete? : :boolean)
                                                  (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f)
                                                  (motif-id : :fixnum := 0))
  (let* ((sp    (post-bandwidth-live-bridge-serving-plane br))
         (fg    (post-bandwidth-live-bridge-frontier br))
         (lease (post-bandwidth-live-bridge-lease-slab br))
         (on?   (##fx= (atomic-fxbox-ref (epistemic-serving-plane-online-flag sp) (memory-order acquire)) 1)))
    (cond
      ((post-bandwidth-bridge-closed? br)
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed))
       (values 'bridge-closed #f -1 0 0))
      ((not on?)
       (coherent-lease-inc-boot-blocks! lease)
       (values 'boot-barrier-not-ready #f -1 0 0))
      ((and (##fx> motif-id 0) (frontier-motif-refuted? fg motif-id))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed))
       (values 'frontier-refuted-blocked #f -1
               (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire))
               (atomic-fxbox-ref (post-bandwidth-live-bridge-cached-slab-gen-box br) (memory-order acquire))))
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
               (let ((ss  (post-bandwidth-live-bridge-slot-slab br))
                     (cap (post-bandwidth-live-bridge-slot-cap br)))
                 (let-values (((ok? seq-pre slot-cm slot-pe slot-we)
                               (pb-slot-slab-read-seqlock ss cand)))
                   (let* ((in-cap?  (##fx< cand cap))
                          (slot-re  (if in-cap? (s64vector-ref (post-bandwidth-live-bridge-slot-rewind-epochs br) cand) 0))
                          (slot-mid (if in-cap? (s64vector-ref (post-bandwidth-live-bridge-slot-motif-ids br) cand) 0))
                          (cur-re   (frontier-rewind-epoch fg))
                          (verdict  (coherent-lease-check-serve! lease im slot-cm dmask slot-pe)))
                     (cond
                       ((not ok?)
                        (coherent-lease-inc-http-misses! lease)
                        (values 'l2-gpu-fallback #f cand wep gen))
                       ((and (##fx> slot-mid 0) (frontier-motif-refuted? fg slot-mid))
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed))
                        (values 'frontier-refuted-blocked #f cand wep gen))
                       ((##fx< slot-re cur-re)
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed))
                        (values 'rewind-epoch-stale #f cand wep gen))
                       ((or (and (##fx> seal-world-epoch 0) (##fx< slot-we seal-world-epoch))
                            (not (pb-slot-slab-cone-fresh? ss slot-cm slot-we)))
                        (pb-slot-slab-inc-zombie-blocks! ss)
                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed))
                        (values 'dirty-cone-reverify-required #f cand wep gen))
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
                          (if (and (eq? status 'l0-short-circuit)
                                   (not (post-bandwidth-bridge-closed? br))
                                   (##fx= (frontier-rewind-epoch fg) cur-re)
                                   (or (##fx<= slot-mid 0) (not (frontier-motif-refuted? fg slot-mid)))
                                   (pb-slot-slab-seq-unchanged? ss cand seq-pre)
                                   (##fx= (##fxand (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-mask-box br) (memory-order acquire))
                                                   (##fxior im slot-cm))
                                          0)
                                   (##fx= (coherent-lease-policy-epoch lease) slot-pe)
                                   (pb-slot-slab-cone-fresh? ss slot-cm slot-we))
                            (begin (padded-cpu-stripe-inc! (post-bandwidth-live-bridge-http-hit-stripes br))
                                   (values 'l0-short-circuit val slot wep gen))
                            (begin
                              (when (eq? status 'l0-short-circuit) (pb-slot-slab-inc-post-fence-blocks! ss))
                              (coherent-lease-inc-http-misses! lease)
                              (values (if (eq? status 'perm-dfa-rejected) 'perm-dfa-rejected 'l2-gpu-fallback)
                                      #f slot wep gen)))))))))))))))))

;; Compact wrapper returning `(values status answer-or-#f telemetry-alist)`.
(def (post-bandwidth-try-http-short-circuit! (br : post-bandwidth-live-bridge)
                                             (prompt-hash : :fixnum) (contract-hash : :fixnum)
                                             (cone-mask : :fixnum) (spec-complete? : :boolean)
                                             (ctx #f) (seal-world-epoch : :fixnum := 0) (dfa-bytes #f)
                                             (motif-id : :fixnum := 0))
  (let-values (((status val slot wep gen)
                (post-bandwidth-try-http-short-circuit-fast!
                  br prompt-hash contract-hash cone-mask spec-complete? ctx seal-world-epoch dfa-bytes motif-id)))
    (let ((lease (post-bandwidth-live-bridge-lease-slab br)))
      (cond
        ((eq? status 'l0-short-circuit)
         (let ((slab (epistemic-serving-plane-slab (post-bandwidth-live-bridge-serving-plane br))))
           (values status val
                   `((slot . ,slot) (dram-bytes-avoided . ,+pb-default-est-weight-bytes+)
                     (gpu-invoked . #f) (world-epoch . ,wep)
                     (policy-epoch . ,(coherent-lease-policy-epoch lease))
                     (slab-generation . ,gen) (graduated . ,(and (fx>= slot 0) (gambit-emmu-slab-graduated? slab slot)))))))
        ((eq? status 'boot-barrier-not-ready) (values status #f '((boot-barrier-online . #f))))
        ((eq? status 'intent-open-gpu-fallback) (values status #f '((reason . intent-open))))
        ((eq? status 'dirty-cone-reverify-required) (values status #f `((cone-mask . ,cone-mask) (world-epoch . ,wep))))
        ((eq? status 'config-epoch-stale)
         (values status #f `((policy-epoch . ,(coherent-lease-policy-epoch lease)) (world-epoch . ,wep))))
        (else (values status #f `((status . ,status) (world-epoch . ,wep))))))))

(def (post-bandwidth-set-auto-seal-every! (br : post-bandwidth-live-bridge) (every-n : :fixnum)) => :fixnum
  (probationary-distiller-set-auto-seal-every! (post-bandwidth-live-bridge-distiller br) every-n))

;; Epoch-captured L2 -> L0 Probationary Distillation (`k >= 3`) + atomic locked graduation + Auto-Seal.
(def (post-bandwidth-observe-l2-completion! (br : post-bandwidth-live-bridge)
                                            (prompt-hash : :fixnum)
                                            (contract-hash : :fixnum)
                                            (cone-mask : :fixnum)
                                            (answer-text : :string)
                                            (spec-complete? : :boolean := #t)
                                            (rule-id : :fixnum := 9001)
                                            (guard-ir-digest : :fixnum := 9001)
                                            (start-world-epoch : :fixnum := 0)
                                            (start-policy-epoch : :fixnum := 0)
                                            (start-rewind-epoch : :fixnum := 0)
                                            (motif-id : :fixnum := 0))
  (let* ((fg    (post-bandwidth-live-bridge-frontier br))
         (ss    (post-bandwidth-live-bridge-slot-slab br))
         (dist  (post-bandwidth-live-bridge-distiller br))
         (pe0   (probationary-distiller-purge-epoch dist))
         (im    (fxand cone-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
         (dmask (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-mask-box br) (memory-order acquire)))
         (cur-w (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire)))
         (cur-p (coherent-lease-policy-epoch (post-bandwidth-live-bridge-lease-slab br)))
         (cur-r (frontier-rewind-epoch fg)))
    (cond
      ((post-bandwidth-bridge-closed? br)
       (values 'bridge-closed 0 -1))
      ((or (not spec-complete?)
           (not (post-bandwidth-serving-online? br))
           (fx= (string-length answer-text) 0))
       (values 'ignored 0 -1))
      ((and (fx> motif-id 0) (frontier-motif-refuted? fg motif-id))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-frontier-blocks-seen br) 1 (memory-order relaxed))
       (values 'frontier-refuted-rejected 0 -1))
      ((and (fx> start-world-epoch 0)
            (or (not (fx= start-world-epoch cur-w))
                (not (pb-slot-slab-cone-fresh? ss im start-world-epoch))))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-stale-epoch-blocks br) 1 (memory-order relaxed))
       (values 'stale-world-epoch-rejected 0 -1))
      ((and (fx> start-policy-epoch 0) (not (fx= start-policy-epoch cur-p)))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-stale-epoch-blocks br) 1 (memory-order relaxed))
       (values 'stale-policy-epoch-rejected 0 -1))
      ((and (fx> start-rewind-epoch 0) (not (fx= start-rewind-epoch cur-r)))
       (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-stale-epoch-blocks br) 1 (memory-order relaxed))
       (values 'stale-rewind-epoch-rejected 0 -1))
      ((and (not (fx= im 0)) (not (fx= (fxand dmask im) 0)))
       (values 'dirty-cone-rejected 0 -1))
      (else
       (let-values (((verdict cnt)
                     (probationary-distiller-observe!
                       dist prompt-hash contract-hash im answer-text pe0)))
         (if (not (eq? verdict 'promote))
           (values verdict cnt -1)
           (let* ((captured answer-text)
                  (eff-wep  (if (fx> start-world-epoch 0) start-world-epoch cur-w))
                  (eff-pol  (if (fx> start-policy-epoch 0) start-policy-epoch cur-p))
                  (slot (post-bandwidth-install-short-circuit!
                          br prompt-hash contract-hash im
                          (lambda (_ctx) captured)
                          rule-id guard-ir-digest -1 eff-wep motif-id eff-pol #t)))
             (if (fx< slot 0)
               (values 'dirty-cone-rejected cnt -1)
               (begin
                 (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-l2-auto-promotions br) 1 (memory-order relaxed))
                 (when (probationary-distiller-note-promotion-and-check-seal! (post-bandwidth-live-bridge-distiller br))
                   (post-bandwidth-seal-and-persist! br #t 2048 '()))
                 (values 'promoted cnt slot))))))))))

;; Mount read-only `___PERM` Byte DFA & unified tool-effect / handoff forwarding.
(def (post-bandwidth-mount-perm-dfa! (br : post-bandwidth-live-bridge) (dfa : perm-byte-dfa)) => :void
  (unless (post-bandwidth-bridge-closed? br)
    (epistemic-serving-plane-mount-perm-dfa! (post-bandwidth-live-bridge-serving-plane br) dfa))
  (void))

(def (post-bandwidth-stage-tool! (br : post-bandwidth-live-bridge) (eff-bit : :fixnum)
                                 (irreversible? : :boolean := #f)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-stage-tool! (post-bandwidth-live-bridge-serving-plane br) eff-bit irreversible?)))

(def (post-bandwidth-commit-tools! (br : post-bandwidth-live-bridge) (branch-epoch : :fixnum)
                                   (verified? : :boolean) (tool-pos : :fixnum := 0)) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-commit-tools! (post-bandwidth-live-bridge-serving-plane br) branch-epoch verified? tool-pos)))

;; Coupled guarded rewind: compensates ToolEffectLedger, advances FrontierGovernance
;; rewindEpoch & silicon fence, and invalidates overlapping L0/scheduler/distiller cones.
(def (post-bandwidth-guarded-rewind! (br : post-bandwidth-live-bridge) (target-pos : :fixnum)
                                     (sse-flushed-pos : :fixnum) (rewind-mask : :fixnum)) => :boolean
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let ((ok? (epistemic-serving-plane-guarded-rewind!
                 (post-bandwidth-live-bridge-serving-plane br) target-pos sse-flushed-pos rewind-mask)))
      (when ok?
        (let* ((fg   (post-bandwidth-live-bridge-frontier br))
               (fs   (post-bandwidth-live-bridge-frame-sched br))
               (sp   (post-bandwidth-live-bridge-serving-plane br))
               (wd   (post-bandwidth-live-bridge-world-drift br))
               (ss   (post-bandwidth-live-bridge-slot-slab br))
               (sre  (post-bandwidth-live-bridge-slot-rewind-epochs br))
               (smi  (post-bandwidth-live-bridge-slot-motif-ids br))
               (cap  (post-bandwidth-live-bridge-slot-cap br))
               (mask (fxand rewind-mask (fx- (fxarithmetic-shift-left 1 +pb-cone-bits+) 1)))
               (cid  (if (fx> mask 0)
                       (let lp ((b 0))
                         (if (or (fx>= b 63) (not (fx= (fxand mask (fxarithmetic-shift-left 1 b)) 0)))
                           (fxmin 63 b)
                           (lp (fx+ b 1))))
                       0))
               (undone (frontier-rewind-causal-cone! fg cid)))
          (when (fx= undone 0)
            (frontier-fence-rewind-epoch! fg))
          (atomic-fxbox-set! (post-bandwidth-live-bridge-rewind-epoch-box br)
                             (frontier-rewind-epoch fg) (memory-order release))
          (when (fx> mask 0)
            (epistemic-scheduler-invalidate-cone! fs mask)
            (probationary-distiller-purge-cone! (post-bandwidth-live-bridge-distiller br) mask)
            (with-bridge-lock (post-bandwidth-live-bridge-mu br)
              (let ((dirty-slots
                      (let lp ((s 0) (acc '()))
                        (if (fx>= s cap)
                          acc
                          (let ((sm (pb-slot-slab-slot-cone-mask ss s)))
                            (if (and (not (fx= sm 0)) (not (fx= (fxand sm mask) 0)))
                              (begin
                                (s64vector-set! sre s 0)
                                (s64vector-set! smi s 0)
                                (pb-slot-slab-clear-seqlock! ss s)
                                (lp (fx+ s 1) (cons s acc)))
                              (lp (fx+ s 1) acc)))))))
                (when (pair? dirty-slots)
                  (.call (epistemic-serving-plane-emmu sp) subsumption-gc! dirty-slots)
                  (coherent-lease-inc-slab-revocations!
                    (post-bandwidth-live-bridge-lease-slab br) (length dirty-slots))))
              (world-drift-external-shift! wd mask)
              (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br)
                                 (world-drift-dirty-mask wd) (memory-order release))
              (atomic-fxbox-set! (post-bandwidth-live-bridge-world-epoch-box br)
                                 (world-drift-epoch wd) (memory-order release))))))
      ok?)))

(def (post-bandwidth-admit-handoff! (br : post-bandwidth-live-bridge) env) => :boolean
  (and (not (post-bandwidth-bridge-closed? br))
       (epistemic-serving-plane-admit-handoff! (post-bandwidth-live-bridge-serving-plane br) env)))

;; Attach & serialized monotonic Hot-Sync of `Runtime.config` POO runtime (Zero-Restart, Zero-FFI).
(def (post-bandwidth-attach-dynamic-config! (br : post-bandwidth-live-bridge) rt) => :boolean
  (if (post-bandwidth-bridge-closed? br)
    #f
    (begin
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (set! (post-bandwidth-live-bridge-dynamic-config-rt br) rt)
        (atomic-fxbox-set! (post-bandwidth-live-bridge-dynamic-config-gen-box br) -1 (memory-order release)))
      (post-bandwidth-sync-dynamic-config! br))))

(def (post-bandwidth-sync-dynamic-config! (br : post-bandwidth-live-bridge)) => :boolean
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let ((rt (or (post-bandwidth-live-bridge-dynamic-config-rt br)
                  (unbox *active-serve-dynamic-config*))))
      (if (not rt)
        #f
        (let ((cur-gen (dynamic-config-active-gen rt 'serving))
              (old-gen (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br)
                                         (memory-order acquire))))
          (if (fx<= cur-gen old-gen)
            #f
            (let-values (((applied? sem? new-pe)
                          (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                            (let ((cg (dynamic-config-active-gen rt 'serving))
                                  (og (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br)
                                                        (memory-order acquire))))
                              (if (or (post-bandwidth-bridge-closed? br) (fx<= cg og))
                                (values #f #f 0)
                                (let ((proto (dynamic-config-active-proto rt 'serving))
                                      (cf    (post-bandwidth-live-bridge-config-fence br))
                                      (lease (post-bandwidth-live-bridge-lease-slab br)))
                                  (let-values (((mw en? sl-us k-val _fmode) (serving-config-proto->bridge-params proto))
                                               ((eth pcode gdn-lim) (serving-config-proto->semantic-params proto)))
                                    (let* ((old-pe (coherent-lease-policy-epoch lease))
                                           (res    (turn-config-fence-apply-reload! cf eth pcode gdn-lim))
                                           (flip?  (and (eq? res 'applied)
                                                        (begin
                                                          (coherent-lease-apply-config! lease eth pcode gdn-lim)
                                                          (not (fx= (coherent-lease-policy-epoch lease) old-pe))))))
                                      (set! (post-bandwidth-live-bridge-thermal-cap-mw br) mw)
                                      (atomic-fxbox-set! (post-bandwidth-live-bridge-short-circuit-enabled-box br)
                                                         (if en? 1 0) (memory-order release))
                                      (atomic-fxbox-set! (post-bandwidth-live-bridge-active-slice-us-box br)
                                                         sl-us (memory-order release))
                                      (probationary-distiller-set-k! (post-bandwidth-live-bridge-distiller br) k-val)
                                      (when (eq? res 'applied)
                                        (atomic-fxbox-set! (post-bandwidth-live-bridge-dynamic-config-gen-box br)
                                                           cg (memory-order release))
                                        (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dynamic-config-syncs br)
                                                                 1 (memory-order relaxed)))
                                      (values (eq? res 'applied) flip? (coherent-lease-policy-epoch lease))))))))))
              (when sem?
                (probationary-distiller-purge-all! (post-bandwidth-live-bridge-distiller br))
                (%pb-notify-fact-observers! 'policy-bump 0 "config-reload" new-pe br))
              applied?)))))))

;; Durable lock-step milestone seal + Subsumption GC + alternating A/B PackStore commit.
(def (post-bandwidth-seal-and-persist! (br : post-bandwidth-live-bridge)
                                       (verified? : :boolean := #t)
                                       (folded-bytes : :fixnum := 2048)
                                       (subsumed-slots : :list := '())
                                       (simulate-crash-stage 'none))
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let* ((sp  (post-bandwidth-live-bridge-serving-plane br))
           (ss  (post-bandwidth-live-bridge-slot-slab br))
           (sre (post-bandwidth-live-bridge-slot-rewind-epochs br))
           (smi (post-bandwidth-live-bridge-slot-motif-ids br))
           (cap (post-bandwidth-live-bridge-slot-cap br)))
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (if (post-bandwidth-bridge-closed? br)
          #f
          (begin
            (for-each
              (lambda (s)
                (when (and (fixnum? s) (fx>= s 0) (fx< s cap))
                  (s64vector-set! sre s 0)
                  (s64vector-set! smi s 0)
                  (pb-slot-slab-clear-seqlock! ss s)))
              subsumed-slots)
            (let ((res (epistemic-serving-plane-seal-checkpoint!
                         sp verified? folded-bytes subsumed-slots simulate-crash-stage)))
              (let* ((est   (.call (epistemic-serving-plane-emmu sp) stats))
                     (gen-p (assq 'hydrated-gen est)))
                (when gen-p
                  (atomic-fxbox-set! (post-bandwidth-live-bridge-cached-slab-gen-box br)
                                     (cdr gen-p) (memory-order release))))
              (coherent-lease-inc-slab-commits! (post-bandwidth-live-bridge-lease-slab br))
              res)))))))

;; Speculative branch isolation & wave-scoped cold-miss liveness.
(def (post-bandwidth-spec-branch-fork! (br : post-bandwidth-live-bridge)
                                       (n-branches : :fixnum))
  (if (post-bandwidth-bridge-closed? br)
    -1
    (let* ((bg    (post-bandwidth-live-bridge-branch-gov br))
           (lease (post-bandwidth-live-bridge-lease-slab br))
           (n     (fxmax 1 (fxmin +SLBI-DEFAULT-MAX-BRANCHES+ n-branches))))
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (if (post-bandwidth-bridge-closed? br)
          -1
          (begin
            (coherent-lease-inc-spec-waves! lease)
            (let* ((ok? (branch-gov-fork! bg n))
                   (ep  (branch-gov-committed-epoch bg)))
              (if ok? ep -1))))))))

(def (post-bandwidth-spec-branch-finish! (br : post-bandwidth-live-bridge)
                                         (branch-epoch : :fixnum)
                                         (wave-count : :fixnum)
                                         (verified? : :boolean)
                                         (delta-mask : :fixnum := 1))
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let ((bg    (post-bandwidth-live-bridge-branch-gov br))
          (lease (post-bandwidth-live-bridge-lease-slab br)))
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (if (post-bandwidth-bridge-closed? br)
          #f
          (if verified?
            (branch-gov-commit-winner! bg branch-epoch #t delta-mask)
            (let ((st (branch-gov-release-wave! bg branch-epoch wave-count)))
              (cond
                ((eq? st 'released-current-epoch)
                 (coherent-lease-record-cold-miss-release! lease))
                ((eq? st 'stale-epoch-already-excised)
                 (coherent-lease-record-stale-epoch-noop! lease)))
              #f)))))))

(def (post-bandwidth-spec-branch-commit! (br : post-bandwidth-live-bridge)
                                         (branch-epoch : :fixnum)
                                         (verified? : :boolean)
                                         (delta-mask : :fixnum := 1))
  (post-bandwidth-spec-branch-finish! br branch-epoch 1 verified? delta-mask))

;; Live per-wave hook invoked by `Server.scheduler-plane/scheduler-core.ss`.
(def (post-bandwidth-scheduler-tick! (br : post-bandwidth-live-bridge)
                                     (step-gpu-ms : :flonum)
                                     (active-reqs : :fixnum)
                                     (pending-reqs : :fixnum)) => :void
  (unless (post-bandwidth-bridge-closed? br)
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
           (vcap-us (.call (default-post-bandwidth-wave-arbiter) last-vsync-cap-us))
           (press   (post-bandwidth-arbiter-vsync-pressure-flag gpu-us vcap-us 0)))
      (atomic-fxbox-set! (post-bandwidth-live-bridge-last-island-code br) island (memory-order release))
      (epistemic-scheduler-begin-vsync-frame! (post-bandwidth-live-bridge-frame-sched br) fg-wait press)
      (epistemic-serving-plane-reset-vsync-frame! (post-bandwidth-live-bridge-serving-plane br) tick-n fg-wait press)
      (with-bridge-lock (post-bandwidth-live-bridge-mu br)
        (let* ((lh (post-bandwidth-live-bridge-long-horizon br))
               (rr (post-bandwidth-live-bridge-resume-ring br))
               (ep (lh-coord-epoch lh))
               (drift (fxmin 10 (fxmax 1 (fxquotient gpu-us 500))))
               (bit   (fxarithmetic-shift-left 1 (fxremainder tick-n 16)))
               (ok?   (lh-coord-step! lh drift bit ep #t)))
          (unless ok?
            (lh-coord-seal-milestone! lh #t 1024)
            (resume-ring-append-commit! rr bit))))))
  (void))

;; Bi-temporal surgical fact-mutation hook across ALL serving planes.
(def (post-bandwidth-on-fact-mutation! (br : post-bandwidth-live-bridge) (fact-id : :string)
                                       (valid? : :boolean) (lineage-key : :fixnum := 0))
  (if (post-bandwidth-bridge-closed? br)
    (values 0 0 (atomic-fxbox-ref (post-bandwidth-live-bridge-world-epoch-box br) (memory-order acquire)))
    (begin
      (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-fact-mutations-seen br) 1 (memory-order relaxed))
      (let* ((mask (fact-id->cone-mask fact-id))
             (fs   (post-bandwidth-live-bridge-frame-sched br))
             (sp   (post-bandwidth-live-bridge-serving-plane br))
             (fg   (post-bandwidth-live-bridge-frontier br))
             (wd   (post-bandwidth-live-bridge-world-drift br))
             (ss   (post-bandwidth-live-bridge-slot-slab br))
             (sre  (post-bandwidth-live-bridge-slot-rewind-epochs br))
             (smi  (post-bandwidth-live-bridge-slot-motif-ids br))
             (cap  (post-bandwidth-live-bridge-slot-cap br))
             (tlb-inv (epistemic-scheduler-invalidate-cone! fs mask)))
        (probationary-distiller-purge-cone! (post-bandwidth-live-bridge-distiller br) mask)
        (let ((new-ep
                (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                  (let ((dirty-slots
                          (let lp ((s 0) (acc '()))
                            (if (fx>= s cap)
                              acc
                              (let ((sm (pb-slot-slab-slot-cone-mask ss s)))
                                (if (and (not (fx= sm 0)) (not (fx= (fxand sm mask) 0)))
                                  (begin
                                    (s64vector-set! sre s 0)
                                    (s64vector-set! smi s 0)
                                    (pb-slot-slab-clear-seqlock! ss s)
                                    (lp (fx+ s 1) (cons s acc)))
                                  (lp (fx+ s 1) acc)))))))
                    (when (pair? dirty-slots)
                      (.call (epistemic-serving-plane-emmu sp) subsumption-gc! dirty-slots)
                      (coherent-lease-inc-slab-revocations!
                        (post-bandwidth-live-bridge-lease-slab br) (length dirty-slots))))
                  (world-drift-external-shift! wd mask)
                  (let ((ep (world-drift-epoch wd)))
                    (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br)
                                       (world-drift-dirty-mask wd) (memory-order release))
                    (atomic-fxbox-set! (post-bandwidth-live-bridge-world-epoch-box br)
                                       ep (memory-order release))
                    ep))))
          (when (not valid?)
            (frontier-refute-and-quarantine!
              fg (if (fx> lineage-key 0) lineage-key mask) #t #t #t #t))
          (%pb-notify-fact-observers! 'retract mask fact-id new-ep br)
          (values mask tlb-inv new-ep))))))

;; Surgical cone re-verification: when `mutated?` is `#t`, stamps per-bit causal
;; epochs BEFORE clearing dirty bits so pre-mutation slots cannot resurrect as zombies.
(def (post-bandwidth-reverify-cone! (br : post-bandwidth-live-bridge)
                                    (cone-mask : :fixnum)
                                    (verified? : :boolean)
                                    (mutated? : :boolean := #f))
  (if (post-bandwidth-bridge-closed? br)
    #f
    (let ((wd (post-bandwidth-live-bridge-world-drift br))
          (ss (post-bandwidth-live-bridge-slot-slab br)))
      (let-values (((ok? ep)
                    (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                      (when (and verified? mutated?)
                        (world-drift-external-shift! wd cone-mask))
                      (let ((wep (world-drift-epoch wd)))
                        (when (and verified? mutated?)
                          (pb-slot-slab-stamp-bit-epochs! ss cone-mask wep)
                          (atomic-fxbox-set! (post-bandwidth-live-bridge-world-epoch-box br)
                                             wep (memory-order release)))
                        (let ((res (world-drift-surgical-reverify! wd cone-mask verified?)))
                          (atomic-fxbox-set! (post-bandwidth-live-bridge-dirty-mask-box br)
                                             (world-drift-dirty-mask wd) (memory-order release))
                          (values res wep))))))
        (when ok? (%pb-notify-fact-observers! (if mutated? 'reverify-mutated 'reverify) cone-mask "" ep br))
        ok?))))

;; Unified live request dispatch with closed & dirty-cone guards.
(def (post-bandwidth-dispatch-request! (br : post-bandwidth-live-bridge) (req : epistemic-request-desc) (seal-world-epoch : :fixnum := 0))
  (if (post-bandwidth-bridge-closed? br)
    (make-epistemic-dispatch-verdict 'bridge-closed 0 #t -1 8333 #t)
    (let* ((wd (post-bandwidth-live-bridge-world-drift br)) (req-mask (epistemic-request-desc-inv-mask req))
           (clean? (%pb-cone-clean? br req-mask (world-drift-dirty-mask wd) seal-world-epoch)))
      (if (not clean?)
        (begin (atomic-fxbox-fetch-add! (post-bandwidth-live-bridge-dirty-blocks-seen br) 1 (memory-order relaxed))
               (make-epistemic-dispatch-verdict 'dirty-cone-reverify-required 0 #t -1 8333 #t))
        (epistemic-scheduler-admit-request! (post-bandwidth-live-bridge-frame-sched br) req)))))

;; Turn-quiescent live config reload bridge hook (shared single `config-fence` with `sp`).
(def (post-bandwidth-hot-reload-config! (br : post-bandwidth-live-bridge) (enable-thinking? : :boolean)
                                        (proj-mode : :fixnum) (gdn-target : :fixnum))
  (if (post-bandwidth-bridge-closed? br)
    'bridge-closed
    (let ((cf (post-bandwidth-live-bridge-config-fence br))
          (lease (post-bandwidth-live-bridge-lease-slab br)))
      (let-values (((st sem? new-pe)
                    (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                      (let* ((old-pe (coherent-lease-policy-epoch lease))
                             (res    (turn-config-fence-apply-reload! cf enable-thinking? proj-mode gdn-target))
                             (flip?  (and (eq? res 'applied)
                                          (begin (coherent-lease-apply-config! lease enable-thinking? proj-mode gdn-target)
                                                 (not (fx= (coherent-lease-policy-epoch lease) old-pe))))))
                        (values res flip? (coherent-lease-policy-epoch lease))))))
        (when sem?
          (probationary-distiller-purge-all! (post-bandwidth-live-bridge-distiller br))
          (%pb-notify-fact-observers! 'policy-bump 0 "config-reload" new-pe br))
        st))))
