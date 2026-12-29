;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
;;; Feature:   Zero-Mutex Server Epistemic Plane for Zero-Authority
;;;            Super-Byzantine Proof-Carrying Capsule Gossip (`48.01` & `01.04`),
;;;            Cross-Silicon Tier-C `2 * eps_hw` Reconciliation, `<= 500 us/frame`
;;;            E-Core Anti-DoS Verification Clamp, Zero-Consensus CRDT Bitset Join,
;;;            Coupled Bi-Temporal Epoch + Causal-Cone Revocation, and 128B
;;;            `still`-Slab Prometheus Telemetry.
;;;
;;; Strictly ZERO raw OS mutexes (`make-mutex` / `mutex-lock!`), ZERO C/FFI
;;; imports, ZERO `Any` / `ObjectContract.`, and ZERO `runtime -> server`
;;; inversion.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/gossip-plane)

(export
  ;; 1. 128B `still`-Slab Prometheus Telemetry & Collector
  default-byzantine-gossip-telemetry-sink
  ByzantineGossipServingCollector.
  reset-byzantine-gossip-serving-telemetry!
  byzantine-gossip-serving-telemetry-snapshot
  byzantine-gossip-serving-telemetry-hash

  ;; 2. Lock-Free Cluster Mesh Node Lifecycle & Spec Registration
  default-byzantine-gossip-mesh-node
  configure-byzantine-gossip-mesh-node!
  reset-default-byzantine-gossip-mesh-node!
  register-byzantine-gossip-spec!
  current-byzantine-gossip-epoch

  ;; 3. Zero-Authority Admission, Peer CRDT Sync & Coupled Revocation
  begin-server-byzantine-gossip-frame!
  admit-server-gossip-capsule!
  sync-server-gossip-from-peer!
  record-server-byzantine-gossip-wire-sync-join!
  pack-server-bucket-zero-gossip-frame!
  admit-server-bucket-zero-gossip-frame!
  revoke-server-byzantine-gossip-epoch!

  ;; 4. Re-exported Wire Envelope & Outcome Accessors
  pack-byzantine-capsule-gossip-envelope
  byzantine-capsule-admit-outcome-admitted?
  byzantine-capsule-admit-outcome-status
  byzantine-capsule-admit-outcome-tier-c-route
  byzantine-capsule-admit-outcome-vsync-headroom-us
  byzantine-capsule-admit-outcome-votes-ignored
  byzantine-capsule-gossip-sync-report-crdt-joined?
  byzantine-capsule-gossip-sync-report-capsules-synced
  byzantine-capsule-gossip-sync-report-capsules-rejected
  byzantine-capsule-gossip-sync-report-bitsets-converged?
  byzantine-capsule-gossip-sync-report-dst-headroom-us)

;; ============================================================================
;; 1. 128B `still`-Slab Telemetry Sink & `ServingPlaneTelemetryMixin.` Collector
;; ============================================================================

;; Slots:
;;   0=admit-ok              1=admit-rejected         2=tier-c-l0-seeded
;;   3=tier-c-tie-reanchors  4=peer-votes-ignored     5=dos-frame-clamps
;;   6=crdt-sync-joins       7=epoch-cone-revocations
(def default-byzantine-gossip-telemetry-sink
  (make-still-telemetry-sink
    8
    '(byzantine-gossip-admit-ok
      byzantine-gossip-admit-rejected
      byzantine-gossip-tier-c-l0-seeded
      byzantine-gossip-tier-c-tie-reanchors
      byzantine-gossip-peer-votes-ignored
      byzantine-gossip-dos-frame-clamps
      byzantine-gossip-crdt-sync-joins
      byzantine-gossip-epoch-cone-revocations)))

(.def (ByzantineGossipServingCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'byzantine-gossip-mesh-serving-telemetry
  implementation-name: 'still-slab-backed-byzantine-gossip-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-byzantine-gossip-telemetry-sink)

(def (reset-byzantine-gossip-serving-telemetry!) => :void
  (telemetry-sink-reset! default-byzantine-gossip-telemetry-sink)
  (void))

(def (%bg-read-slot (idx : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _lst)
                (telemetry-sink-read-slot default-byzantine-gossip-telemetry-sink idx)))
    (:- sum :fixnum)))

(def (%bg-rec! (idx : :fixnum) (delta : :fixnum)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-byzantine-gossip-telemetry-sink idx delta))
  (void))

;; ============================================================================
;; 2. Lock-Free Cluster Mesh Node Lifecycle & Spec Registration
;; ============================================================================

(def %serving-bg-node-ab  (make-atomic-box #f))
(def %serving-bg-epoch-b  (make-atomic-fxbox 1))

(def (current-byzantine-gossip-epoch) => :fixnum
  (:- (atomic-fxbox-ref %serving-bg-epoch-b (memory-order acquire)) :fixnum))

(def (default-byzantine-gossip-mesh-node) => byzantine-capsule-mesh-node
  (let ((cur (atomic-box-ref %serving-bg-node-ab (memory-order acquire))))
    (if (byzantine-capsule-mesh-node? cur)
      (:- cur byzantine-capsule-mesh-node)
      (let* ((ep    (current-byzantine-gossip-epoch))
             (fresh (create-byzantine-capsule-mesh-node
                      "kontinuum-local-server" '()
                      silicon-profile: 'apple-metal-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: ep
                      slot-cap: 256
                      fwht-slots: 64))
             (_fr   (begin-capsule-mesh-vsync-frame! fresh 1200))
             (prev  (atomic-box-compare-and-swap!
                      %serving-bg-node-ab cur fresh (memory-order acquire-release))))
        (if (eq? prev cur)
          fresh
          (if (byzantine-capsule-mesh-node? prev)
            (:- prev byzantine-capsule-mesh-node)
            (default-byzantine-gossip-mesh-node)))))))

(def (configure-byzantine-gossip-mesh-node!
       (node-id          : :string)
       (specs            : :list   := '())
       silicon-profile:  (silicon-profile  : :symbol := 'apple-metal-fp16)
       host-cap-ceiling: (host-cap-ceiling : :fixnum := #b0111)
       min-rev-epoch:    (min-rev-epoch    : :fixnum := 1)
       slot-cap:         (slot-cap         : :fixnum := 256)
       fwht-slots:       (fwht-slots       : :fixnum := 64)
       fg-slice-us:      (fg-slice-us      : :fixnum := 1200))
  => byzantine-capsule-mesh-node
  (let* ((ep    (fxmax 1 min-rev-epoch))
         (fresh (create-byzantine-capsule-mesh-node
                  node-id specs
                  silicon-profile: silicon-profile
                  host-cap-ceiling: host-cap-ceiling
                  min-rev-epoch: ep
                  slot-cap: slot-cap
                  fwht-slots: fwht-slots)))
    (begin-capsule-mesh-vsync-frame! fresh fg-slice-us)
    (atomic-fxbox-set! %serving-bg-epoch-b ep (memory-order release))
    (atomic-box-set! %serving-bg-node-ab fresh (memory-order release))
    fresh))

(def (reset-default-byzantine-gossip-mesh-node! (initial-epoch : :fixnum := 1)) => :void
  (atomic-fxbox-set! %serving-bg-epoch-b (fxmax 1 initial-epoch) (memory-order release))
  (atomic-box-set! %serving-bg-node-ab #f (memory-order release))
  (void))

(def (register-byzantine-gossip-spec! (spec : ascent-think-spec)
                                      node-opt: (node-opt #f))
  => :integer
  (let* ((nd  (if (byzantine-capsule-mesh-node? node-opt)
                (:- node-opt byzantine-capsule-mesh-node)
                (default-byzantine-gossip-mesh-node)))
         (dig (compute-ascent-spec-digest-u60 spec))
         (tbl (byzantine-capsule-mesh-node-spec-registry nd)))
    (hash-put! tbl dig spec)
    dig))

;; ============================================================================
;; 3. Zero-Authority Admission, Peer CRDT Sync & Coupled Revocation
;; ============================================================================

(def (begin-server-byzantine-gossip-frame! (fg-slice-us : :fixnum := 1200)
                                           node-opt: (node-opt #f))
  => :fixnum
  (let ((nd (if (byzantine-capsule-mesh-node? node-opt)
              (:- node-opt byzantine-capsule-mesh-node)
              (default-byzantine-gossip-mesh-node))))
    (begin-capsule-mesh-vsync-frame! nd fg-slice-us)))

(def (%mirror-admitted-capsule-to-serving-pool!
       (nd       : byzantine-capsule-mesh-node)
       (env      : byzantine-capsule-gossip-envelope)
       pool-opt)
  => :fixnum
  (let* ((cap (byzantine-capsule-gossip-envelope-capsule env))
         (sdig (thought-certified-lemma-capsule-spec-digest-u60 cap))
         (sp-opt (hash-get (byzantine-capsule-mesh-node-spec-registry nd) sdig))
         (pool (if (thought-fwht-shared-capsule-pool? pool-opt)
                 (:- pool-opt thought-fwht-shared-capsule-pool)
                 (default-thought-graph-fwht-pool))))
    (if (not (ascent-think-spec? sp-opt))
      -1
      (fwht-capsule-pool-publish!
        pool cap (:- sp-opt ascent-think-spec)
        feature-tokens: (byzantine-capsule-gossip-envelope-feature-tokens env)
        footprint-mask: (byzantine-capsule-gossip-envelope-footprint-mask env)
        spec-complete?: #t))))

;; Admit a peer-supplied proof-carrying lemma capsule into the local server's
;; zero-authority Super-Byzantine mesh node:
;;   - Strictly ignores 100% of peer votes (immune to >51% Sybil collusion).
;;   - Enforces <= 500 us/frame E-core anti-DoS verification budget.
;;   - Reconciles honest cross-silicon FP16/BF16 drift within `2 * eps_hw`.
;;   - Mirrors clear-margin L0-seeded capsules directly into the shared
;;     `ThoughtGraphAST` 5-Lane FWHT pool for zero-GPU-wave OpenAI serving.
(def (admit-server-gossip-capsule!
       (env                 : byzantine-capsule-gossip-envelope)
       node-opt:            (node-opt            #f)
       pool-opt:            (pool-opt            #f)
       local-logit-milli:   (local-logit-milli   : :fixnum  := 18412)
       local-lineage-epoch: (local-lineage-epoch : :fixnum  := 0)
       eps-hw-milli:        (eps-hw-milli        : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       tau-cert-milli:      (tau-cert-milli      : :integer := +ascent-tau-cert-default-milli+)
       hmac-key-u60:        (hmac-key-u60        : :integer := +lemma-capsule-default-hmac-key-u60+))
  => byzantine-capsule-admit-outcome
  (let* ((nd      (if (byzantine-capsule-mesh-node? node-opt)
                    (:- node-opt byzantine-capsule-mesh-node)
                    (default-byzantine-gossip-mesh-node)))
         (eff-ep  (if (fx> local-lineage-epoch 0)
                    local-lineage-epoch
                    (current-byzantine-gossip-epoch)))
         (avec    (byzantine-epistemic-mesh-audit-vec (byzantine-capsule-mesh-node-mesh nd)))
         (ab      (byzantine-epistemic-mesh-audit-base (byzantine-capsule-mesh-node-mesh nd)))
         (v-prev  (byzantine-mesh-audit-cell-byzantine-votes-ignored-ref avec ab))
         (out     (admit-gossip-capsule-into-mesh-node!
                    nd env
                    local-logit-milli: local-logit-milli
                    local-lineage-epoch: eff-ep
                    eps-hw-milli: eps-hw-milli
                    tau-cert-milli: tau-cert-milli
                    hmac-key-u60: hmac-key-u60))
         (v-after (byzantine-capsule-admit-outcome-votes-ignored out))
         (v-delta (fxmax 0 (fx- v-after v-prev)))
         (ok?     (byzantine-capsule-admit-outcome-admitted? out))
         (status  (byzantine-capsule-admit-outcome-status out))
         (route   (byzantine-capsule-admit-outcome-tier-c-route out)))
    (%bg-rec! 4 v-delta)
    (cond
      (ok?
       (%bg-rec! 0 1)
       (cond
         ((eq? route 'tier-c-zero-rereason-l0-seeded)
          (%bg-rec! 2 1)
          (%mirror-admitted-capsule-to-serving-pool! nd env pool-opt)
          (residency-wave-guard-record-zero-gpu-save!))
         ((eq? route 'tier-c-tie-band-1wave-reanchor)
          (%bg-rec! 3 1))))
      (else
       (%bg-rec! 1 1)
       (when (eq? status 'dos-budget-clamped)
         (%bg-rec! 5 1))))
    out))

;; Leaderless zero-consensus CRDT bitset gossip sync from a remote peer mesh node.
;; Each missing slot is locally proof-verified via `admit-server-gossip-capsule!`
;; (mirroring clear-margin L0 hits into the serving FWHT pool), then bitset-joined.
(def (sync-server-gossip-from-peer!
       (peer-node           : byzantine-capsule-mesh-node)
       node-opt:            (node-opt            #f)
       pool-opt:            (pool-opt            #f)
       local-logit-milli:   (local-logit-milli   : :fixnum  := 18412)
       local-lineage-epoch: (local-lineage-epoch : :fixnum  := 0))
  => byzantine-capsule-gossip-sync-report
  (let* ((dst    (if (byzantine-capsule-mesh-node? node-opt)
                   (:- node-opt byzantine-capsule-mesh-node)
                   (default-byzantine-gossip-mesh-node)))
         (d-mesh (byzantine-capsule-mesh-node-mesh dst))
         (s-mesh (byzantine-capsule-mesh-node-mesh peer-node))
         (s-envs (byzantine-capsule-mesh-node-slot->envelope peer-node))
         (cap    (byzantine-epistemic-mesh-slot-cap s-mesh))
         (synced   0)
         (rejected 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i cap))
      (when (and (byzantine-mesh-contains-fast s-mesh i)
                 (not (byzantine-mesh-contains-fast d-mesh i)))
        (let ((env-opt (vector-ref s-envs i)))
          (when (byzantine-capsule-gossip-envelope? env-opt)
            (let ((out (admit-server-gossip-capsule!
                         (:- env-opt byzantine-capsule-gossip-envelope)
                         node-opt: dst
                         pool-opt: pool-opt
                         local-logit-milli: local-logit-milli
                         local-lineage-epoch: local-lineage-epoch)))
              (if (byzantine-capsule-admit-outcome-admitted? out)
                (set! synced (fx+ synced 1))
                (set! rejected (fx+ rejected 1))))))))
    (let ((joined? (and (fx= rejected 0)
                        (byzantine-mesh-crdt-join-fast! d-mesh s-mesh))))
      (when joined?
        (%bg-rec! 6 1))
      (make-byzantine-capsule-gossip-sync-report
        joined?
        synced
        rejected
        (byzantine-mesh-popcount-fast d-mesh)
        (byzantine-mesh-bitset-equal? d-mesh s-mesh)
        (byzantine-mesh-vsync-headroom-us d-mesh)))))

(def (record-server-byzantine-gossip-wire-sync-join!) => :void
  (%bg-rec! 6 1)
  (void))

;; Bucket-0 4 KiB staging frame wire projection for `byzantine-gossip-plane` (`48.04`).
(def (pack-server-bucket-zero-gossip-frame!
       (out-u8 : :u8vector) (base : :fixnum)
       (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       node-opt: (node-opt #f)
       peer-votes-field: (peer-votes-field : :fixnum := 0)) => :fixnum
  (let* ((nd   (if (byzantine-capsule-mesh-node? node-opt)
                 (:- node-opt byzantine-capsule-mesh-node)
                 (default-byzantine-gossip-mesh-node)))
         (mesh (byzantine-capsule-mesh-node-mesh nd)))
    (bucket-zero-pack-mesh-bitset-frame!
      out-u8 base mesh peer-slot ucan-slot epoch-seq risk-mnats
      (current-byzantine-gossip-epoch) peer-votes-field)))

(def (admit-server-bucket-zero-gossip-frame!
       (st : bucket-zero-gossip-state)
       (frame-u8 : :u8vector) (base : :fixnum)
       node-opt: (node-opt #f)) => :symbol
  (let* ((nd   (if (byzantine-capsule-mesh-node? node-opt)
                 (:- node-opt byzantine-capsule-mesh-node)
                 (default-byzantine-gossip-mesh-node)))
         (mesh (byzantine-capsule-mesh-node-mesh nd)))
    (bucket-zero-admit-mesh-bitset-frame!
      st frame-u8 base mesh default-byzantine-gossip-telemetry-sink
      (current-byzantine-gossip-epoch))))

;; Coupled bi-temporal 44-bit revocation epoch + surgical causal-cone purge
;; across BOTH the Byzantine Gossip cluster mesh node AND the shared
;; `ThoughtGraphAST` 5-Lane FWHT serving pool.
;; Returns `(values new-epoch revoked-pool-slots)`.
(def (revoke-server-byzantine-gossip-epoch!
       (dirty-cone-mask : :fixnum := #b1111)
       purge-bitset?:   (purge-bitset? : :boolean := #t)
       node-opt:        (node-opt #f)
       pool-opt:        (pool-opt #f))
  (let* ((nd      (if (byzantine-capsule-mesh-node? node-opt)
                    (:- node-opt byzantine-capsule-mesh-node)
                    (default-byzantine-gossip-mesh-node)))
         (mesh-r  (revoke-capsule-mesh-epoch-and-cone!
                    nd dirty-cone-mask purge-bitset?: purge-bitset?))
         (mesh-ep (:- (car mesh-r) :fixnum)))
    (let-values (((tg-ep tg-rev)
                  (revoke-thought-graph-serving-epoch!
                    dirty-cone-mask pool-opt: pool-opt)))
      (let ((eff-ep (fxmax mesh-ep tg-ep)))
        (atomic-fxbox-set! %serving-bg-epoch-b eff-ep (memory-order release))
        (%bg-rec! 7 1)
        (values eff-ep (fx+ (:- (cdr mesh-r) :fixnum) tg-rev))))))

;; ============================================================================
;; 4. Telemetry Snapshots for `/health` and `/metrics`
;; ============================================================================

(def (byzantine-gossip-serving-telemetry-snapshot) => :list
  (let* ((nd-opt (atomic-box-ref %serving-bg-node-ab (memory-order acquire)))
         (node-id (if (byzantine-capsule-mesh-node? nd-opt)
                    (byzantine-capsule-mesh-node-node-id (:- nd-opt byzantine-capsule-mesh-node))
                    "uninitialized"))
         (silicon (if (byzantine-capsule-mesh-node? nd-opt)
                    (byzantine-capsule-mesh-node-silicon-profile (:- nd-opt byzantine-capsule-mesh-node))
                    'apple-metal-fp16))
         (popcnt  (if (byzantine-capsule-mesh-node? nd-opt)
                    (byzantine-mesh-popcount-fast
                      (byzantine-capsule-mesh-node-mesh (:- nd-opt byzantine-capsule-mesh-node)))
                    0))
         (hr-us   (if (byzantine-capsule-mesh-node? nd-opt)
                    (byzantine-mesh-vsync-headroom-us
                      (byzantine-capsule-mesh-node-mesh (:- nd-opt byzantine-capsule-mesh-node)))
                    8333)))
    `((node-id                . ,node-id)
      (silicon-profile        . ,silicon)
      (gossip-epoch           . ,(current-byzantine-gossip-epoch))
      (admitted-bitset-count  . ,popcnt)
      (vsync-headroom-us      . ,hr-us)
      (admit-ok               . ,(%bg-read-slot 0))
      (admit-rejected         . ,(%bg-read-slot 1))
      (tier-c-l0-seeded       . ,(%bg-read-slot 2))
      (tier-c-tie-reanchors   . ,(%bg-read-slot 3))
      (peer-votes-ignored     . ,(%bg-read-slot 4))
      (dos-frame-clamps       . ,(%bg-read-slot 5))
      (crdt-sync-joins        . ,(%bg-read-slot 6))
      (epoch-cone-revocations . ,(%bg-read-slot 7)))))

(def (byzantine-gossip-serving-telemetry-hash)
  (let ((s (byzantine-gossip-serving-telemetry-snapshot)))
    (hash ("node_id"                (cdr (assq 'node-id s)))
          ("silicon_profile"        (symbol->string (cdr (assq 'silicon-profile s))))
          ("gossip_epoch"           (cdr (assq 'gossip-epoch s)))
          ("admitted_bitset_count"  (cdr (assq 'admitted-bitset-count s)))
          ("vsync_headroom_us"      (cdr (assq 'vsync-headroom-us s)))
          ("admit_ok"               (cdr (assq 'admit-ok s)))
          ("admit_rejected"         (cdr (assq 'admit-rejected s)))
          ("tier_c_l0_seeded"       (cdr (assq 'tier-c-l0-seeded s)))
          ("tier_c_tie_reanchors"   (cdr (assq 'tier-c-tie-reanchors s)))
          ("peer_votes_ignored"     (cdr (assq 'peer-votes-ignored s)))
          ("dos_frame_clamps"       (cdr (assq 'dos-frame-clamps s)))
          ("crdt_sync_joins"        (cdr (assq 'crdt-sync-joins s)))
          ("epoch_cone_revocations" (cdr (assq 'epoch-cone-revocations s))))))
