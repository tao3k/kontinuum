;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/holographic-corouting-coupling
;;;
;;; Whole-Architecture Context-Parameter Holographic Co-Routing Bridge
;;; (Constitutional Law 8 — RFC-0006 & ADR-0246).
;;;
;;; Unifies ALL five architectural planes into ONE closed-loop pure-Scheme engine:
;;;   1. `Runtime.InferenceContext` (`OrgContext`, `ISO GQL`, `HolographicCoRouting.`,
;;;      `ContextDecodeResonanceBus.`)
;;;   2. `Runtime.EmmuKv` (`emmu-direct-arena`, `DRed`, `lazy-overclock`,
;;;      `GgufExtentBacking.` real GGUF physical expert extents)
;;;   3. `Runtime.Decode` (`HolographicRouterTap.` 1-CB read-only GPU MoE router tap,
;;;      `CertifiedSuper32AttentionBank.` Law 7 continuous `InformationCertificate.`,
;;;      `ascent-analyze-causal-experts` stratified Datalog)
;;;   4. `Runtime.Residency` (`HolographicLazyLoaderProto.` extending `HeadroomGovernorProto.`
;;;      / `LazyLoaderProto.`, `ComposedStrataMesh.`, `EpistemicChatIcsEmmuKv.`)
;;;   5. `Runtime.SubstrateBridge` (`SparseExpertResidencyGovernor.` tier alignment)
;;;
;;; Formal Proofs: `HolographicContextParameterCoRoutingSafety.lean` (HC-1..HC-8 &
;;; `[RED-NEG-HC-1..5]`) + `ics_holographic_context_parameter_corouting_spec.qnt`.
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 coerce-information-certificate)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
                 lazy-overclock-ctx? lazy-overclock-closed?
                 lazy-overclock-ctx-n-layers lazy-overclock-ctx-n-experts
                 lazy-overclock-ctx-expert-bytes lazy-overclock-ctx-entries
                 lazy-overclock-ctx-epoch-clock lazy-overclock-with-lock
                 lazy-unpack-state lazy-unpack-pins lazy-unpack-c4-rank lazy-unpack-epoch
                 lazy-load-expert! lazy-pin-expert! lazy-unpin-expert! lazy-set-c4-rank!
                 lazy-begin-drain-c4-packed! lazy-complete-drain-qsbr!
                 lazy-advance-epoch! lazy-alloc-overclock! lazy-overclock-stat-field)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
                 gguf-index-model-extents
                 lazy-model-attach-ctx
                 lazy-model-sync-hot-pool!
                 lazy-model-verify-hot-pool-0ulp?
                 lazy-model-record-routed-experts!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-trigger
                 ascent-analyze-causal-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
                 holographic-router-tap?
                 holographic-router-tap-supported?
                 holographic-router-tap-n-moe-layers
                 holographic-router-tap-n-experts
                 holographic-router-tap-top-k
                 holographic-router-tap-model-fingerprint
                 holographic-router-tap-discover!
                 holographic-router-tap-free!
                 with-holographic-router-tap
                 holographic-router-tap-read-coords!
                 holographic-router-tap-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank? certified-super32-bank-set-certificate!
                 certified-super32-bank-set-org-anchors! certified-super32-bank-clear-org-anchors!)
        (only-in :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
                 holographic-moe-corouter? holographic-moe-corouter-set-certificate!
                 holographic-moe-corouter-upload-coords! holographic-moe-corouter-clear-coords!
                 holographic-moe-corouter-clear-slc-ring! holographic-moe-corouter-stats)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack-active-holographic-tap
                 c4-rewriter-stack-set-holographic-tap!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/holographic-corouting
                 holographic-corouting-signature
                 holographic-corouting-signature?
                 holographic-corouting-signature-wire-bytes
                 holographic-corouting-plan
                 holographic-corouting-plan?
                 holographic-corouting-plan-admitted?
                 holographic-corouting-plan-reason
                 holographic-corouting-plan-admitted-section-ids
                 holographic-corouting-plan-prefetch-experts
                 holographic-corouting-plan-pin-experts
                 holographic-corouting-plan-demote-candidates
                 holographic-corouting-plan-super32-anchor-blocks
                 holographic-corouting-plan-effective-certificate
                 holographic-corouting-plan-observer-wire-bytes
                 holographic-corouting-plan-estimated-prefetch-bytes
                 holographic-corouting-plan-tenant-rejects
                 holographic-corouting-plan-dred-rejects
                 holographic-corouting-plan-model-rejects
                 hologram-distill-signature
                 hologram-plan-corouting
                 holographic-signature-store-state-box
                 create-holographic-signature-store
                 hologram-store-publish!
                 hologram-store-lookup-admitted
                 hologram-store-dred-invalidate!
                 hologram-store-stats)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/residency-resonance
                 ics-resonance-bus?
                 ics-resonance-bus-step!)
        (only-in :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
                 +lazy-no-parked-epoch+
                 +oc-lane-amx-pretrans+
                 ResidencyStratum.
                 HeadroomGovernorProto.
                 c4-lazy-handle
                 c4-lazy-handle?
                 c4-lazy-handle-ctx
                 c4-lazy-handle-create
                 c4-lazy-handle-destroy!
                 c4-lazy-handle-telemetry
                 c4-lazy-handle-verify-hot-pool-0ulp?)
        (only-in :tao3k/kontinuum/runtime/residency/composable-residency-mesh
                 ComposedStrataMesh.
                 mesh-classify-expert)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-chat-session
                 epistemic-chat-driver epistemic-chat-driver? epistemic-chat-driver-c4-stack
                 epistemic-chat-driver-jdrv epistemic-chat-driver-sess)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-session
                 epistemic-chat-ics-bridge
                 epistemic-chat-ics-bridge?
                 epistemic-chat-ics-bridge-chat-drv-opt)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
                 ics-tenant-scope
                 ics-org-section-slice
                 ics-org-section-slice-id
                 ics-org-section-slice-content-digest
                 ics-org-section-slice-raw-content-digest
                 ics-emmu-kv-turn-report-plan
                 ics-emmu-kv-turn-plan-canonical-sections
                 ics-emmu-kv-turn-plan-admitted?
                 epistemic-chat-ics-emmu-kv
                 epistemic-chat-ics-emmu-kv?
                 epistemic-chat-ics-emmu-kv-bridge-opt
                 epistemic-chat-ics-emmu-kv-plugin-reg
                 make-default-ics-tenant-scope
                 ics-tenant-domain-tag-u32
                 ics-parse-org-sections-lossless
                 epistemic-chat-emmu-kv-dred-invalidate!
                 epistemic-chat-emmu-kv-stats)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv
                 epistemic-chat-emmu-kv-plan-org-layer
                 epistemic-chat-emmu-kv-run-org-turn!
                 epistemic-chat-emmu-kv-run-org-layer!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-graph))

(export
  HolographicLazyLoaderProto.
  make-holographic-lazy-loader-from-gguf
  make-holographic-lazy-loader-synthetic
  c4-lazy-handle-snapshot-resident-slots
  c4-lazy-handle-apply-holographic-plan!
  c4-lazy-handle-unpin-coords!
  (struct-out holographic-wake-receipt)
  (struct-out holographic-distill-receipt)
  (struct-out holographic-corouting-coupling)
  open-holographic-corouting-coupling
  holographic-bridge-wake-and-prefetch!
  holographic-bridge-distill-turn!
  holographic-bridge-dred-invalidate!
  holographic-bridge-project-ascent-triggers
  holographic-bridge-run-org-turn!
  holographic-bridge-run-org-layer!
  holographic-bridge-close!
  holographic-bridge-stats
  HolographicCoRoutingBridge.)

;; ============================================================================
;; 1. Pure-Scheme `LazyLoaderProto.` / `HeadroomGovernorProto.` Holographic Extension
;; ============================================================================

;; Snapshot all dynamic/resident `(layer expert c4-rank pins loaded-epoch)` entries
;; directly from the pure-Scheme 6-state `lazy-overclock-ctx` residency table.
(def (c4-lazy-handle-snapshot-resident-slots (h : c4-lazy-handle)) => :list
  (let ((ctx (c4-lazy-handle-ctx h)))
    (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
      '()
      (lazy-overclock-with-lock ctx
        (lambda ()
          (let* ((nl   (lazy-overclock-ctx-n-layers ctx))
                 (ne   (lazy-overclock-ctx-n-experts ctx))
                 (ents (lazy-overclock-ctx-entries ctx))
                 (acc  '()))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i (fx* nl ne))
                (let* ((w  (u64vector-ref ents i))
                       (st (lazy-unpack-state w)))
                  (when (or (fx= st 2) (fx= st 3))
                    (set! acc (cons (list (fxquotient i ne) (fxmodulo i ne)
                                          (lazy-unpack-c4-rank w)
                                          (lazy-unpack-pins w)
                                          (lazy-unpack-epoch w))
                                    acc))))
                (lp (fx+ i 1))))
            (reverse acc)))))))

;; Actuate a `holographic-corouting-plan` on Kontinuum's pure-Scheme `LazyLoader`:
;;   1. Evicts hysteresis-eligible cold unreferenced experts ONLY if UMA headroom needs room.
;;   2. Promotes awakened region's hot experts via `lazy-load-expert!`.
;;   3. Pins active-wave experts (`lazy-pin-expert!`) so they cannot be yanked mid-wave.
;;   4. Synchronizes Tier-1 hot-slab pool (`lazy-model-sync-hot-pool!`, real GGUF bytes!).
;; Returns `(values promoted-coords pinned-coords drained-count sync-actions)`.
(def (c4-lazy-handle-apply-holographic-plan!
       (h : c4-lazy-handle)
       (plan : holographic-corouting-plan)
       (pin-active? : :boolean := #t)
       (sync-hot-pool? : :boolean := #t))
  (let ((ctx (c4-lazy-handle-ctx h)))
    (if (or (not (lazy-overclock-ctx? ctx))
            (lazy-overclock-closed? ctx)
            (not (holographic-corouting-plan-admitted? plan)))
      (values '() '() 0 0)
      (let* ((pref   (holographic-corouting-plan-prefetch-experts plan))
             (pins   (holographic-corouting-plan-pin-experts plan))
             (dem    (holographic-corouting-plan-demote-candidates plan))
             (eb     (lazy-overclock-ctx-expert-bytes ctx))
             (need-b (* (length pref) eb))
             (drained 0))
        ;; Step 1: Drain hysteresis-safe cold victims ONLY when free headroom < needed bytes.
        (let drain-lp ((rem dem))
          (let ((free-b (lazy-overclock-stat-field ctx 9)))
            (when (and (pair? rem) (< free-b need-b))
              (let ((packed (lazy-begin-drain-c4-packed! ctx 0)))
                (when (>= packed 0)
                  (let* ((l   (arithmetic-shift packed -32))
                         (e   (bitwise-and packed #xFFFFFFFF))
                         (ep  (+ (lazy-advance-epoch! ctx) 1)))
                    (when (fx= (lazy-complete-drain-qsbr! ctx l e ep ep +lazy-no-parked-epoch+ 0) 1)
                      (set! drained (fx+ drained 1))))))
              (drain-lp (cdr rem)))))
        ;; Step 2: Promote awakened context's hot experts from cold mmap / warm export -> HOT_RESIDENT.
        (let ((promoted '())
              (pinned   '()))
          (for-each
            (lambda (coord)
              (when (fx= (lazy-load-expert! ctx (car coord) (cdr coord)) 1)
                (set! promoted (cons coord promoted))))
            pref)
          ;; Step 3: Pin active-wave experts (`pins > 0`, protected from concurrent eviction).
          (when pin-active?
            (for-each
              (lambda (coord)
                (when (fx= (lazy-pin-expert! ctx (car coord) (cdr coord)) 1)
                  (set! pinned (cons coord pinned))))
              pins))
          ;; Step 4: Materialize Tier-1 hot-slab bytes (`0-ULP` FNV-64 GGUF backing).
          (let ((sync-n (if sync-hot-pool? (lazy-model-sync-hot-pool! ctx) 0)))
            (values (reverse promoted) (reverse pinned) drained sync-n)))))))

(def (c4-lazy-handle-unpin-coords! (h : c4-lazy-handle) (coords : :list)) => :fixnum
  (let ((ctx (c4-lazy-handle-ctx h))
        (cnt 0))
    (when (and (lazy-overclock-ctx? ctx) (not (lazy-overclock-closed? ctx)))
      (for-each
        (lambda (coord)
          (when (fx= (lazy-unpin-expert! ctx (car coord) (cdr coord)) 1)
            (set! cnt (fx+ cnt 1))))
        coords))
    cnt))

;; First-class POO prototype extending Kontinuum's native `HeadroomGovernorProto.`
;; (which inherits `LazyExporterProto.` -> `LazyLoaderProto.`) with Holographic Co-Routing.
(.def (HolographicLazyLoaderProto. self [HeadroomGovernorProto.])
  holographic-corouting-enabled?: #t
  .snapshot-resident-slots:
    (lambda () (c4-lazy-handle-snapshot-resident-slots (.@ self handle)))
  .apply-holographic-plan!:
    (lambda (plan (pin-active? #t) (sync-hot-pool? #t))
      (c4-lazy-handle-apply-holographic-plan! (.@ self handle) plan pin-active? sync-hot-pool?))
  .unpin-holographic-wave!:
    (lambda (coords) (c4-lazy-handle-unpin-coords! (.@ self handle) coords))
  .record-holographic-observations!:
    (lambda (coords (backend "metal"))
      (lazy-model-record-routed-experts! (c4-lazy-handle-ctx (.@ self handle)) coords backend)))

;; Construct a REAL GGUF-backed `HolographicLazyLoaderProto.` directly from any GGUF path
;; (supports BOTH split `ffn_gate/up/down_exps` AND fused `ffn_gate_up_exps` like Gemma-4 MoE!).
(def (make-holographic-lazy-loader-from-gguf
       (gguf-path : :string)
       (n-layers : :fixnum)
       (hidden-dim : :fixnum)
       (vocab-size : :fixnum)
       (n-experts : :fixnum)
       (n-experts-per-tok : :fixnum)
       (usable-bytes : :integer)
       hot-pool-bytes: (hot-pool-bytes : :integer := (* 64 1024 1024))
       cooldown-epochs: (cooldown-epochs : :fixnum := 2)
       floor-experts-per-layer: (floor-k : :fixnum := 0))
  (let* ((gidx (gguf-index-model-extents gguf-path))
         (ctx  (and gidx
                    (lazy-model-attach-ctx
                      gidx n-layers hidden-dim vocab-size n-experts n-experts-per-tok
                      65536 (hash-get gidx "file_size") usable-bytes 0 1 cooldown-epochs))))
    (if (not ctx)
      #f
      (begin
        ;; Mark all non-floor experts as evictable (`c4-rank = 10`), floor experts as `c4-rank = 0`.
        (let llp ((l 0 :- :fixnum))
          (when (fx< l n-layers)
            (let elp ((e 0 :- :fixnum))
              (when (fx< e n-experts)
                (lazy-set-c4-rank! ctx l e (if (fx< e floor-k) 0 10))
                (elp (fx+ e 1))))
            (llp (fx+ l 1))))
        (when (> hot-pool-bytes 0)
          (lazy-alloc-overclock! ctx +oc-lane-amx-pretrans+ hot-pool-bytes))
        (let ((h (c4-lazy-handle ctx #f (make-hash-table) (make-hash-table) '() '())))
          (.mix (.o stratum: ResidencyStratum. handle: h) HolographicLazyLoaderProto.))))))

;; Construct a lightweight standalone `HolographicLazyLoaderProto.` (for PBT / dense / dry-run).
(def (make-holographic-lazy-loader-synthetic
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (expert-bytes : :integer)
       (usable-bytes : :integer)
       (floor-bytes : :integer)
       cooldown-epochs: (cooldown-epochs : :fixnum := 2)
       floor-experts-per-layer: (floor-k : :fixnum := 1))
  (let* ((h   (c4-lazy-handle-create
                ResidencyStratum. n-layers n-experts expert-bytes
                usable-bytes floor-bytes cooldown-epochs))
         (ctx (c4-lazy-handle-ctx h)))
    (let llp ((l 0 :- :fixnum))
      (when (fx< l n-layers)
        (let elp ((e 0 :- :fixnum))
          (when (fx< e n-experts)
            (lazy-set-c4-rank! ctx l e (if (fx< e floor-k) 0 10))
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (.mix (.o stratum: ResidencyStratum. handle: h) HolographicLazyLoaderProto.)))

;; ============================================================================
;; 2. Whole-Architecture `HolographicCoRoutingBridge.`
;; ============================================================================

(defstruct holographic-wake-receipt
  ((plan               : holographic-corouting-plan)
   (promoted-coords    : :list)
   (pinned-coords      : :list)
   (drained-count      : :fixnum)
   (hot-pool-syncs     : :fixnum)
   (super32-synced?    : :boolean)
   (super32-anchors    : :list))
  transparent: #t
  final: #t)

(defstruct holographic-distill-receipt
  ((observed-count     : :fixnum)
   (warm-expert-hits   : :fixnum)
   (cold-lazy-rescues  : :fixnum)
   (dropped-experts    : :fixnum)
   (warm-hit-rate-bps  : :fixnum)
   (unpinned-count     : :fixnum)
   (published-sigs     : :list)
   (max-wire-bytes     : :fixnum)
   (stratum-id         : :fixnum))
  transparent: #t
  final: #t)

(defstruct holographic-corouting-coupling
  ((ekv-opt            : :t)       ;; optional `epistemic-chat-ics-emmu-kv`
   (lazy-loader-opt    : :t)       ;; optional `HolographicLazyLoaderProto.`
   (router-tap-opt     : :t)       ;; optional `holographic-router-tap`
   (super32-bank-opt   : :t)       ;; optional `certified-super32-bank`
   (moe-corouter-opt   : :t)       ;; optional `holographic-moe-corouter` (Law 7 x Law 8)
   (strata-mesh        : :t)       ;; `ComposedStrataMesh.`
   (holo-store         : :t)       ;; `holographic-signature-store`
   (resonance-bus-opt  : :t)       ;; optional `ics-resonance-bus`
   (model-fingerprint  : :integer)
   (usable-uma-bytes   : :integer)
   (floor-bytes        : :integer)
   (per-expert-bytes   : :integer)
   (cooldown-epochs    : :fixnum)
   ;; Wait-free CAS-COW telemetry:
   ;; `(vector wakes admitted-wakes total-promoted total-warm-hits total-cold-rescues total-distills total-dred-invals)`
   (stats-box          : :t))
  final: #t)

(def (%bump-bridge-stats! (br : holographic-corouting-coupling) dw da dp dwh dcr dd di) => :void
  (let ((box (holographic-corouting-coupling-stats-box br)))
    (let lp ()
      (let* ((old (atomic-box-ref box (memory-order acquire)))
             (nxt (vector (fx+ (vector-ref old 0) dw)
                          (fx+ (vector-ref old 1) da)
                          (fx+ (vector-ref old 2) dp)
                          (fx+ (vector-ref old 3) dwh)
                          (fx+ (vector-ref old 4) dcr)
                          (fx+ (vector-ref old 5) dd)
                          (fx+ (vector-ref old 6) di))))
        (unless (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
          (lp)))))
  (void))

(def (open-holographic-corouting-coupling
       ekv-opt: (ekv-opt #f)
       prog-opt: (prog-opt #f)
       lazy-loader-opt: (lazy-loader-opt #f)
       super32-bank-opt: (super32-bank-opt #f)
       moe-corouter-opt: (moe-corouter-opt #f)
       strata-mesh: (strata-mesh ComposedStrataMesh.)
       resonance-bus-opt: (resonance-bus-opt #f)
       model-fingerprint: (model-fp-opt #f)
       usable-uma-bytes: (usable-uma (* 24 1024 1024 1024))
       floor-bytes: (floor-b (* 2 1024 1024 1024))
       per-expert-bytes: (expert-b (* 4 1024 1024))
       cooldown-epochs: (cooldown 2))
  => holographic-corouting-coupling
  (let* ((eff-prog
          (or prog-opt
              (and (epistemic-chat-ics-emmu-kv? ekv-opt)
                   (let ((cb (epistemic-chat-ics-emmu-kv-bridge-opt ekv-opt)))
                     (and (epistemic-chat-ics-bridge? cb)
                          (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt cb)))
                            (and (epistemic-chat-driver? drv)
                                 (model-session-graph (epistemic-chat-driver-sess drv)))))))))
         (tap (and eff-prog (holographic-router-tap-discover! eff-prog)))
         (mfp (or model-fp-opt
                  (and tap (holographic-router-tap-model-fingerprint tap))
                  1))
         (eff-usable usable-uma)
         (eff-floor  floor-b)
         (eff-eb     expert-b))
    (when lazy-loader-opt
      (let* ((tel (.call lazy-loader-opt .telemetry))
             (u   (hash-get tel "usable_bytes"))
             (f   (hash-get tel "floor_bytes"))
             (h   (.@ lazy-loader-opt handle))
             (eb  (lazy-overclock-ctx-expert-bytes (c4-lazy-handle-ctx h))))
        (when (> u 0) (set! eff-usable u))
        (when (> f 0) (set! eff-floor f))
        (when (> eb 0) (set! eff-eb eb))))
    (make-holographic-corouting-coupling
      ekv-opt lazy-loader-opt tap super32-bank-opt moe-corouter-opt strata-mesh
      (create-holographic-signature-store) resonance-bus-opt
      mfp eff-usable eff-floor eff-eb cooldown
      (make-atomic-box (vector 0 0 0 0 0 0 0)))))

;; Pre-Decode Whole-Architecture Wake-Up:
;;   OrgContext / ISO GQL sections -> Holographic Co-Routing Plan ->
;;   (1) Pure-Scheme LazyLoader hot-expert prefetch & pin + Tier-1 GGUF hot-slab sync
;;   (2) CertifiedSuper32AttentionBank continuous InformationCertificate meet + anchor_mask sync!
(def (holographic-bridge-wake-and-prefetch!
       (br : holographic-corouting-coupling)
       (section-digest-alist : :list) ;; `(section-id . content-digest)`
       tenant: (tenant (make-default-ics-tenant-scope))
       caller-cert: (caller-cert ZeroUlpExactCert.)
       pin-active?: (pin-active? #t)
       sync-hot-pool?: (sync-hot-pool? #t))
  => holographic-wake-receipt
  (using (b br :- holographic-corouting-coupling)
    (let* ((dtag  (ics-tenant-domain-tag-u32 tenant))
           (cands '()))
      ;; Collect all store signatures matching requested sections (pass into planner for exact reject accounting).
      (let ((st (atomic-box-ref (holographic-signature-store-state-box b.holo-store) (memory-order acquire))))
        (set! cands (vector-ref st 0)))
      ;; Also run store lookup to maintain wait-free store counters.
      (for-each
        (lambda (sd)
          (hologram-store-lookup-admitted b.holo-store dtag b.model-fingerprint (car sd) (cdr sd)))
        section-digest-alist)
      (let* ((emmu-b (if (epistemic-chat-ics-emmu-kv? b.ekv-opt)
                       (cdr (assq 'used-slab-bytes (epistemic-chat-emmu-kv-stats b.ekv-opt)))
                       0))
             (hot-b  (if b.lazy-loader-opt
                       (hash-get (.call b.lazy-loader-opt .telemetry) "hot_expert_bytes")
                       0))
             (cur-ep (if b.lazy-loader-opt
                       (:- (hash-get (.call b.lazy-loader-opt .telemetry) "epoch_clock") :fixnum)
                       1))
             (rslots (if b.lazy-loader-opt
                       (.call b.lazy-loader-opt .snapshot-resident-slots)
                       '()))
             (plan   (hologram-plan-corouting
                       dtag b.model-fingerprint section-digest-alist cands caller-cert
                       b.usable-uma-bytes b.floor-bytes emmu-b hot-b b.per-expert-bytes
                       resident-slots: rslots cur-epoch: cur-ep cooldown-epochs: b.cooldown-epochs))
             (prom   '())
             (pins   '())
             (drn    0)
             (syncs  0)
             (s32-ok #f))
        (if (holographic-corouting-plan-admitted? plan)
          (begin
            (when b.lazy-loader-opt
              (let-values (((p1 p2 d1 s1)
                            (.call b.lazy-loader-opt .apply-holographic-plan!
                                   plan pin-active? sync-hot-pool?)))
                (set! prom p1) (set! pins p2) (set! drn d1) (set! syncs s1)))
            (when (certified-super32-bank? b.super32-bank-opt)
              (certified-super32-bank-set-certificate!
                b.super32-bank-opt (holographic-corouting-plan-effective-certificate plan))
              (let ((ancs (holographic-corouting-plan-super32-anchor-blocks plan)))
                (if (pair? ancs)
                  (certified-super32-bank-set-org-anchors! b.super32-bank-opt ancs)
                  (certified-super32-bank-clear-org-anchors! b.super32-bank-opt)))
              (set! s32-ok #t))
            (when (holographic-moe-corouter? b.moe-corouter-opt)
              (holographic-moe-corouter-clear-slc-ring! b.moe-corouter-opt)
              (holographic-moe-corouter-set-certificate!
                b.moe-corouter-opt (holographic-corouting-plan-effective-certificate plan))
              (holographic-moe-corouter-upload-coords!
                b.moe-corouter-opt
                (append (holographic-corouting-plan-pin-experts plan)
                        (holographic-corouting-plan-prefetch-experts plan))))
            (when (ics-resonance-bus? b.resonance-bus-opt)
              (for-each
                (lambda (sid)
                  (ics-resonance-bus-step!
                    b.resonance-bus-opt sid 90
                    (holographic-corouting-plan-observer-wire-bytes plan)
                    (max 1024 (holographic-corouting-plan-estimated-prefetch-bytes plan))))
                (holographic-corouting-plan-admitted-section-ids plan))))
          ;; Fail-closed cross-tenant fence (`[RED-NEG-MW-1]`): clear Plane 0 + SLC ring!
          (when (holographic-moe-corouter? b.moe-corouter-opt)
            (holographic-moe-corouter-clear-slc-ring! b.moe-corouter-opt)
            (holographic-moe-corouter-clear-coords! b.moe-corouter-opt)))
        (%bump-bridge-stats!
          br 1 (if (holographic-corouting-plan-admitted? plan) 1 0) (length prom) 0 0 0 0)
        (make-holographic-wake-receipt
          plan prom pins drn syncs s32-ok
          (holographic-corouting-plan-super32-anchor-blocks plan))))))

;; Post-Turn Bidirectional Feedback & Distillation:
;;   Live GPU Router Tap coords -> LazyLoader real hit/cold-rescue accounting (`0` drops!) ->
;;   ComposedStrataMesh classification -> `<= 128 B` FNV-64-sealed Hologram publication -> unpin!
(def (holographic-bridge-distill-turn!
       (br : holographic-corouting-coupling)
       (sections-meta : :list) ;; list of `(section-id anchor-digest content-digest raw-content-digest anchor-blocks)`
       tenant: (tenant (make-default-ics-tenant-scope))
       caller-cert: (caller-cert ZeroUlpExactCert.)
       pinned-coords: (pinned-coords '())
       observed-coords-override: (obs-override #f)
       backend-name: (backend "metal"))
  => holographic-distill-receipt
  (using (b br :- holographic-corouting-coupling)
    (let* ((dtag   (ics-tenant-domain-tag-u32 tenant))
           (coords (cond
                     ((list? obs-override) obs-override)
                     ((and (holographic-router-tap? b.router-tap-opt)
                           (holographic-router-tap-supported? b.router-tap-opt))
                      (holographic-router-tap-read-coords! b.router-tap-opt))
                     (else '())))
           (n-obs  (length coords)))
      (let-values (((warm cold)
                    (if b.lazy-loader-opt
                      (.call b.lazy-loader-opt .record-holographic-observations! coords backend)
                      (values 0 0))))
        (let* ((tot-ev  (fx+ warm cold))
               (hit-bps (if (fx> tot-ev 0) (fxquotient (fx* warm 10000) tot-ev) 0))
               (strat   (mesh-classify-expert b.strata-mesh hit-bps (pair? pinned-coords)))
               (cur-ep  (if b.lazy-loader-opt
                          (:- (hash-get (.call b.lazy-loader-opt .telemetry) "epoch_clock") :fixnum)
                          1))
               (unp     (if (and b.lazy-loader-opt (pair? pinned-coords))
                          (.call b.lazy-loader-opt .unpin-holographic-wave! pinned-coords)
                          0))
               (pub     '())
               (max-wb  0))
          (for-each
            (lambda (sm)
              (let* ((sid   (list-ref sm 0))
                     (adig  (list-ref sm 1))
                     (cdig  (list-ref sm 2))
                     (rdig  (list-ref sm 3))
                     (ablks (list-ref sm 4))
                     (sig   (hologram-distill-signature
                              sid dtag b.model-fingerprint adig cdig rdig
                              coords ablks caller-cert cur-ep)))
                (when (hologram-store-publish! b.holo-store sig)
                  (set! pub (cons sig pub))
                  (set! max-wb (fxmax max-wb (holographic-corouting-signature-wire-bytes sig))))))
            sections-meta)
          (%bump-bridge-stats! br 0 0 0 warm cold (length pub) 0)
          (make-holographic-distill-receipt
            n-obs warm cold 0 hit-bps unp (reverse pub) max-wb strat))))))

;; Atomic Cross-Plane `DRed` Invalidation across BOTH `HolographicSignatureStore` and `EMUU-KV`.
(def (holographic-bridge-dred-invalidate!
       (br : holographic-corouting-coupling)
       (tenant : ics-tenant-scope)
       (blast-section-ids : :list)
       emmu-slot-ids: (emmu-slot-ids '())) => :fixnum
  (using (b br :- holographic-corouting-coupling)
    (let* ((dtag  (ics-tenant-domain-tag-u32 tenant))
           (h-inv (hologram-store-dred-invalidate! b.holo-store dtag blast-section-ids)))
      (when (epistemic-chat-ics-emmu-kv? b.ekv-opt)
        (for-each
          (lambda (slot-id)
            (epistemic-chat-emmu-kv-dred-invalidate! b.ekv-opt slot-id 1))
          emmu-slot-ids))
      (when (and (certified-super32-bank? b.super32-bank-opt) (fx> h-inv 0))
        (certified-super32-bank-clear-org-anchors! b.super32-bank-opt))
      (%bump-bridge-stats! br 0 0 0 0 0 0 h-inv)
      h-inv)))

;; Project a `holographic-corouting-plan` into Kontinuum's stratified `:gerbil-ascent`
;; Datalog causal expert trigger engine (`runtime/wavefront/expert-trigger.ss`).
(def (holographic-bridge-project-ascent-triggers
       (plan : holographic-corouting-plan)
       (all-coords : :list)
       (floor-coords : :list)
       (retracted-coords : :list := '()))
  (let* ((coord->sym
          (lambda (c)
            (string->symbol (string-append "exp-l" (number->string (car c))
                                           "-e" (number->string (cdr c))))))
         (all-ids (map coord->sym all-coords))
         (flr-ids (map coord->sym floor-coords))
         (pin-ids (map coord->sym (holographic-corouting-plan-pin-experts plan)))
         (act-ids (map coord->sym (append (holographic-corouting-plan-prefetch-experts plan)
                                          (holographic-corouting-plan-pin-experts plan))))
         (ret-ids (map coord->sym retracted-coords)))
    (ascent-analyze-causal-experts all-ids flr-ids pin-ids '() act-ids ret-ids pin-ids)))

;; End-to-End Closed-Loop Org Turn Execution bridging `EpistemicChatIcsEmmuKv.`,
;; `HolographicRouterTap.`, `HolographicLazyLoaderProto.`, and `CertifiedSuper32AttentionBank.`:
;;   Pre-Decode Holographic Wake & Prefetch -> 1-CB Live Tap Decode -> Post-Turn Distill & Unpin.
(def (%run-closed-loop-org!
       (br : holographic-corouting-coupling)
       (tenant : ics-tenant-scope)
       (caller-cert : :t)
       (anchor-blocks : :list)
       (pre-wake-alist : :list)
       (exec-turn-fn : :procedure))
  (using (b br :- holographic-corouting-coupling)
    (let* ((wake (if (pair? pre-wake-alist)
                   (holographic-bridge-wake-and-prefetch!
                     br pre-wake-alist tenant: tenant caller-cert: caller-cert)
                   #f))
           (pinned (if (holographic-wake-receipt? wake)
                     (holographic-wake-receipt-pinned-coords wake)
                     '()))
           (cb   (and (epistemic-chat-ics-emmu-kv? b.ekv-opt)
                      (epistemic-chat-ics-emmu-kv-bridge-opt b.ekv-opt)))
           (drv  (and (epistemic-chat-ics-bridge? cb)
                      (epistemic-chat-ics-bridge-chat-drv-opt cb)))
           (tenc (and (epistemic-chat-driver? drv)
                      (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv))))
           (c4s  (and (epistemic-chat-driver? drv) (epistemic-chat-driver-c4-stack drv)))
           (c4tp (and c4s (c4-rewriter-stack-active-holographic-tap c4s)))
           (own? (and (not c4tp) c4s tenc (holographic-router-tap? b.router-tap-opt)
                      (holographic-router-tap-supported? b.router-tap-opt)))
           (run! (lambda ()
                   (if own?
                     (dynamic-wind
                       (lambda () (c4-rewriter-stack-set-holographic-tap! c4s tenc b.router-tap-opt))
                       exec-turn-fn
                       (lambda () (c4-rewriter-stack-set-holographic-tap! c4s tenc #f)))
                     (exec-turn-fn))))
           (rep  (try (run!)
                      (catch (ex)
                        (when (and b.lazy-loader-opt (pair? pinned))
                          (.call b.lazy-loader-opt .unpin-holographic-wave! pinned))
                        (raise ex))))
           (tap-coords (and (holographic-router-tap? c4tp) (holographic-router-tap-read-coords! c4tp)))
           (plan (ics-emmu-kv-turn-report-plan rep))
           (secs (ics-emmu-kv-turn-plan-canonical-sections plan))
           (adig (if (pair? secs) (ics-org-section-slice-content-digest (car secs)) ""))
           (smeta
            (map (lambda (s)
                   (list (ics-org-section-slice-id s) adig
                         (ics-org-section-slice-content-digest s)
                         (ics-org-section-slice-raw-content-digest s)
                         anchor-blocks))
                 secs))
           (dist (if (ics-emmu-kv-turn-plan-admitted? plan)
                   (holographic-bridge-distill-turn!
                     br smeta tenant: tenant caller-cert: caller-cert
                     pinned-coords: pinned observed-coords-override: tap-coords)
                   (begin
                     (when (and b.lazy-loader-opt (pair? pinned))
                       (.call b.lazy-loader-opt .unpin-holographic-wave! pinned))
                     #f))))
      (values rep wake dist))))

(def (holographic-bridge-run-org-turn!
       (br : holographic-corouting-coupling)
       (org-doc-text : :string)
       (query-text : :string)
       (max-tokens : :fixnum)
       tenant: (tenant (make-default-ics-tenant-scope))
       caller-cert: (caller-cert ZeroUlpExactCert.)
       anchor-blocks: (anchor-blocks '())
       source-id: (source-id "session/org-live.org"))
  (using (b br :- holographic-corouting-coupling)
    (unless (epistemic-chat-ics-emmu-kv? b.ekv-opt)
      (error "holographic-bridge-run-org-turn!: requires live EpistemicChatIcsEmmuKv"))
    (let* ((secs (ics-parse-org-sections-lossless
                   (epistemic-chat-ics-emmu-kv-plugin-reg b.ekv-opt) org-doc-text))
           (pre  (map (lambda (s)
                        (cons (ics-org-section-slice-id s)
                              (ics-org-section-slice-content-digest s)))
                      secs)))
      (%run-closed-loop-org!
        br tenant caller-cert anchor-blocks pre
        (lambda ()
          (epistemic-chat-emmu-kv-run-org-turn!
            b.ekv-opt org-doc-text query-text max-tokens
            tenant: tenant source-id: source-id))))))

(def (holographic-bridge-run-org-layer!
       (br : holographic-corouting-coupling)
       entry-spec
       read-source-fn
       (query-text : :string)
       (max-tokens : :fixnum)
       tenant: (tenant (make-default-ics-tenant-scope))
       caller-cert: (caller-cert ZeroUlpExactCert.)
       anchor-blocks: (anchor-blocks '())
       progressive?: (progressive? #f)
       wake-ids: (wake-ids '())
       k-cap: (k-cap 8)
       gql-seed-ids: (gql-seed-ids '())
       gql-relations: (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops: (gql-max-hops 1))
  (using (b br :- holographic-corouting-coupling)
    (unless (epistemic-chat-ics-emmu-kv? b.ekv-opt)
      (error "holographic-bridge-run-org-layer!: requires live EpistemicChatIcsEmmuKv"))
    (let-values (((pre-plan _pre-res)
                  (epistemic-chat-emmu-kv-plan-org-layer
                    b.ekv-opt entry-spec read-source-fn
                    tenant: tenant progressive?: progressive?
                    wake-ids: wake-ids k-cap: k-cap
                    gql-seed-ids: gql-seed-ids gql-relations: gql-relations
                    gql-max-hops: gql-max-hops)))
      (let* ((pre-alist
              (if (ics-emmu-kv-turn-plan-admitted? pre-plan)
                (map (lambda (s)
                       (cons (ics-org-section-slice-id s)
                             (ics-org-section-slice-content-digest s)))
                     (ics-emmu-kv-turn-plan-canonical-sections pre-plan))
                '()))
             (res-box #f))
        (let-values (((rep wake dist)
                      (%run-closed-loop-org!
                        br tenant caller-cert anchor-blocks pre-alist
                        (lambda ()
                          (let-values (((r lres)
                                        (epistemic-chat-emmu-kv-run-org-layer!
                                          b.ekv-opt entry-spec read-source-fn query-text max-tokens
                                          tenant: tenant progressive?: progressive?
                                          wake-ids: wake-ids k-cap: k-cap
                                          gql-seed-ids: gql-seed-ids gql-relations: gql-relations
                                          gql-max-hops: gql-max-hops)))
                            (set! res-box lres)
                            r)))))
          (values rep res-box wake dist))))))

(def (holographic-bridge-close! (br : holographic-corouting-coupling)
                                destroy-lazy-loader?: (destroy-ll? #t)) => :boolean
  (using (b br :- holographic-corouting-coupling)
    (when (holographic-router-tap? b.router-tap-opt)
      (holographic-router-tap-free! b.router-tap-opt))
    (when (and destroy-ll? b.lazy-loader-opt)
      (.call b.lazy-loader-opt .destroy!))
    #t))

(def (holographic-bridge-stats (br : holographic-corouting-coupling)) => :list
  (using (b br :- holographic-corouting-coupling)
    (let ((st (atomic-box-ref b.stats-box (memory-order acquire))))
      `((wakes               . ,(vector-ref st 0))
        (admitted-wakes      . ,(vector-ref st 1))
        (total-promoted      . ,(vector-ref st 2))
        (total-warm-hits     . ,(vector-ref st 3))
        (total-cold-rescues  . ,(vector-ref st 4))
        (dropped-experts     . 0)
        (total-distills      . ,(vector-ref st 5))
        (total-dred-invals   . ,(vector-ref st 6))
        (model-fingerprint   . ,b.model-fingerprint)
        (hologram-store      . ,(hologram-store-stats b.holo-store))
        (router-tap          . ,(and (holographic-router-tap? b.router-tap-opt)
                                     (holographic-router-tap-stats b.router-tap-opt)))
        (moe-corouter        . ,(and (holographic-moe-corouter? b.moe-corouter-opt)
                                     (holographic-moe-corouter-stats b.moe-corouter-opt)))
        (lazy-loader-0ulp?   . ,(if b.lazy-loader-opt
                                  (.call b.lazy-loader-opt .verify-hot-pool-0ulp)
                                  #t))))))

(.def (HolographicCoRoutingBridge. self [AlgorithmEngineBase.])
  feature-name:           'residency-context-parameter-holographic-corouting
  implementation-name:    'org-gql-emmu-kv-lazy-loader-router-tap-and-super32-bridge
  zero-ulp-exact?:        #t
  zero-hardcoded-domains?: #t
  lazy-loader-proto:      HolographicLazyLoaderProto.
  open:                   open-holographic-corouting-coupling
  wake-and-prefetch!:     holographic-bridge-wake-and-prefetch!
  distill-turn!:          holographic-bridge-distill-turn!
  dred-invalidate!:       holographic-bridge-dred-invalidate!
  project-ascent:         holographic-bridge-project-ascent-triggers
  run-org-turn!:          holographic-bridge-run-org-turn!
  run-org-layer!:         holographic-bridge-run-org-layer!
  close!:                 holographic-bridge-close!
  stats:                  holographic-bridge-stats)
