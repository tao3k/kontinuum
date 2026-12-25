;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Disaggregated P/D Staging Handoff & Profile Resolver (`48.02`, `48.04`-`48.07`).
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, ZERO circular imports:
;;; resolves staging profiles, dispatches real EMUU-KV `StagingKvCodec.` frames
;;; (`Audit0ULP`/`Q8_0`/`MXFP4`/`PTQ1`) over `staging-ensemble-wire-transport` with
;;; Law-3 gating, Roofline classification, Bucket-0 gossip, Bucket-3 `Sigma_c`, and VSync harvest.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
                 staging-kv-decode-into!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-file-shm+
                 +interconnect-prov-ibverbs-uc+
                 +interconnect-prov-ascend-p2p+)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 staging-bucket-frame-bytes
                 +staging-kind-probe-256b+
                 +staging-law3-risk-cap-mnats+)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-epistemic-mesh
                 byzantine-epistemic-mesh?
                 byzantine-mesh-revocation-epoch
                 byzantine-mesh-revoke-epoch!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
                 slab-buffer-pool
                 make-slab-pool
                 slab-pool-acquire!
                 slab-pool-release!
                 slab-pool-stats)
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 still-telemetry-sink
                 still-telemetry-sink?
                 make-still-telemetry-sink
                 telemetry-sink-slot-index
                 telemetry-sink-record-slot!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 bucket-zero-gossip-state
                 bucket-zero-gossip-state?
                 bucket-zero-gossip-state-rev-epoch-af
                 bucket-zero-advance-revocation-epoch!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
                 bucket-zero-pack-mesh-bitset-frame!
                 bucket-zero-admit-mesh-bitset-frame!
                 bucket-zero-mesh-bridge-snapshot)
        "./objects.ss"
        "./shannon-roofline-policy.ss"
        "./nm-async-scheduler.ss"
        "./ensemble-wire-adapter.ss")

(export
  (struct-out staging-profile-spec)
  (struct-out pd-staging-handoff-result)
  (struct-out pd-staging-handoff-coordinator)
  resolve-staging-transport-profile
  open-staging-transport-from-env
  make-staging-transport-telemetry-sink
  create-pd-staging-handoff-coordinator
  close-pd-staging-handoff-coordinator!
  pd-staging-handoff-scheduler
  pd-staging-acquire-gossip-scratch!
  pd-staging-release-gossip-scratch!
  pd-staging-dispatch-kv-handoff!
  pd-staging-dispatch-kv-handoff-async!
  pd-staging-decode-kv-capsule!
  pd-staging-cancel-handoff-ticket!
  pd-staging-checkpoint-sigma!
  pd-staging-takeover-peer-sigma!
  pd-staging-admit-gossip-frame!
  pd-staging-coordinator-stats)

(defstruct staging-profile-spec
  ((profile-name  : :symbol)
   (policy        : :t)
   (provider-kind : :fixnum)
   (qp-limit      : :fixnum))
  id: tao3k/kontinuum#staging-profile-spec
  final: #t)

(defstruct pd-staging-handoff-result
  ((status              : :symbol)  ; 'ok | 'fail-closed-law3 | 'fail-closed-oversize
   (framing-plan        : staging-framing-plan)
   (roofline-decision   : staging-roofline-decision)
   (wire-receipt        : :t)       ; `staging-tx-receipt` or `#f`
   (shannon-bytes-saved : :fixnum)
   (gossip-piggybacked? : :boolean)
   (harvested-count     : :fixnum))
  id: tao3k/kontinuum#pd-staging-handoff-result
  final: #t)

(defstruct pd-staging-handoff-coordinator
  ((transport           : staging-ensemble-wire-transport)
   (wire-tx             : :t)       ; cached `(EnsembleWireTransport transport)` wrapper
   (gossip-state        : :t)       ; optional `bucket-zero-gossip-state` or `#f`
   (epistemic-mesh      : :t)       ; optional `byzantine-epistemic-mesh` or `#f`
   (telemetry-sink      : :t)       ; optional 128B `still-telemetry-sink` or `#f`
   (telemetry-slots     : :s8vector) ; pre-resolved O(1) slot indices (`-1` if absent)
   (vsync-guard         : :t)       ; optional `vsync-pre-wave-guard` or `#f`
   (gossip-scratch-pool : slab-buffer-pool) ; lock-free N:M 4 KiB Bucket-0 scratch pool
   (stream-id-af        : AtomicFxBox)
   (handoffs-ok-af      : AtomicFxBox)
   (law3-rejects-af     : AtomicFxBox)
   (bytes-saved-af      : AtomicFxBox)
   (gossip-piggyback-af : AtomicFxBox)
   (sigma-ckpts-af      : AtomicFxBox)
   (sigma-takeovers-af  : AtomicFxBox)
   (treerace-wins-af    : AtomicFxBox)
   (treerace-cancels-af : AtomicFxBox))
  id: tao3k/kontinuum#pd-staging-handoff-coordinator
  final: #t)

(def (%normalize-profile-sym raw) => :symbol
  (cond
    ((symbol? raw) raw)
    ((and (string? raw) (fx> (string-length raw) 0)) (string->symbol raw))
    (else 'local-shm)))

;; Resolve a staging transport profile into its POO C4 policy + blind interconnect provider.
(def (resolve-staging-transport-profile
       (profile : :t := 'local-shm) (path : :t := #f)) => staging-profile-spec
  (let ((sym (%normalize-profile-sym profile))
        (has-path? (and (string? path) (fx> (string-length path) 0))))
    (case sym
      ((apple-tb5)
       (make-staging-profile-spec 'apple-tb5 StagingAppleTb5Policy.
         +interconnect-prov-ibverbs-uc+ (:- (.@ StagingAppleTb5Policy. qp-limit) :fixnum)))
      ((linux-rocev2)
       (make-staging-profile-spec 'linux-rocev2 StagingLinuxRocev2Policy.
         +interconnect-prov-ibverbs-uc+ (:- (.@ StagingLinuxRocev2Policy. qp-limit) :fixnum)))
      ((ascend-hixl)
       (make-staging-profile-spec 'ascend-hixl StagingAscendHixlPolicy.
         +interconnect-prov-ascend-p2p+ (:- (.@ StagingAscendHixlPolicy. qp-limit) :fixnum)))
      ((file-shm)
       (make-staging-profile-spec 'file-shm StagingLocalShmPolicy.
         (if has-path? +interconnect-prov-file-shm+ +interconnect-prov-still-loopback+)
         +interconnect-max-uc-qps+))
      (else
       (make-staging-profile-spec 'local-shm StagingLocalShmPolicy.
         (if has-path? +interconnect-prov-file-shm+ +interconnect-prov-still-loopback+)
         +interconnect-max-uc-qps+)))))

;; Opt-in bootstrap from `KONTINUUM_STAGING_PROFILE` and/or `KONTINUUM_STAGING_TRANSPORT_PATH`.
;; Returns `#f` when neither is configured so existing callers incur zero overhead.
(def (open-staging-transport-from-env
       (did : :string)
       fallback-host: (fallback-host : :t := #f)
       profile-override: (profile-override : :t := #f)
       path-override: (path-override : :t := #f))
  (let* ((env-prof (or profile-override (host-env-get "KONTINUUM_STAGING_PROFILE" #f)))
         (env-path (or path-override (host-env-get "KONTINUUM_STAGING_TRANSPORT_PATH" #f)))
         (has-prof? (or (symbol? env-prof)
                        (and (string? env-prof) (fx> (string-length env-prof) 0))))
         (has-path? (and (string? env-path) (fx> (string-length env-path) 0))))
    (if (not (or has-prof? has-path?))
      #f
      (let ((spec (resolve-staging-transport-profile
                    (if has-prof? env-prof 'local-shm)
                    (if has-path? env-path #f))))
        (create-staging-ensemble-wire-transport
          did
          (staging-profile-spec-provider-kind spec)
          (if has-path? env-path #f)
          (staging-profile-spec-qp-limit spec)
          fallback-host
          (staging-profile-spec-policy spec))))))

(def +staging-telemetry-slot-tags+
  '(staging-handoffs-ok
    staging-law3-rejects
    staging-shannon-bytes-saved
    staging-roofline-coalesce
    staging-roofline-direct
    staging-wire-bytes-sent
    staging-sigma-checkpoints
    staging-sigma-takeovers))

;; Canonical 16-slot 128B `still-telemetry-sink`: slots 0..7 match `byzantine-gossip-plane`
;; and slots 8..15 record zero-alloc Shannon/Roofline/Sigma staging transport counters.
(def (make-staging-transport-telemetry-sink) => still-telemetry-sink
  (make-still-telemetry-sink
    16
    (append '(admit-ok admit-rejected tier-c-l0 tier-c-tie
              peer-votes-ignored dos-clamps crdt-sync-joins revocations)
            +staging-telemetry-slot-tags+)))

(def (%resolve-staging-telemetry-slots sink-opt) => :s8vector
  (let ((sv (make-s8vector 8 -1)))
    (when (still-telemetry-sink? sink-opt)
      (let ((s (:- sink-opt still-telemetry-sink)))
        (let lp ((i 0) (tags +staging-telemetry-slot-tags+))
          (when (pair? tags)
            (let ((idx (telemetry-sink-slot-index s (car tags))))
              (when (and (fx>= idx 0) (fx< idx 127))
                (s8vector-set! sv i idx)))
            (lp (fx+ i 1) (cdr tags))))))
    sv))

(def (%record-staging-metric!
       (c : pd-staging-handoff-coordinator)
       (slot-k : :fixnum)
       (val : :fixnum)) => :void
  (let ((idx (s8vector-ref (pd-staging-handoff-coordinator-telemetry-slots c) slot-k)))
    (when (fx>= idx 0)
      (telemetry-sink-record-slot!
        (:- (pd-staging-handoff-coordinator-telemetry-sink c) still-telemetry-sink)
        idx val)))
  (void))

(def (create-pd-staging-handoff-coordinator
       (transport : staging-ensemble-wire-transport)
       gossip-state: (gossip-state : :t := #f) epistemic-mesh: (epistemic-mesh : :t := #f)
       telemetry-sink: (telemetry-sink : :t := #f) vsync-guard: (vsync-guard : :t := #f)) => pd-staging-handoff-coordinator
  (make-pd-staging-handoff-coordinator
    transport (EnsembleWireTransport transport)
    gossip-state epistemic-mesh telemetry-sink (%resolve-staging-telemetry-slots telemetry-sink) vsync-guard
    (make-slab-pool (staging-bucket-frame-bytes 0) 32 prewarm: 4)
    (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (close-pd-staging-handoff-coordinator! (coord : pd-staging-handoff-coordinator)) => :void
  (using (c coord :- pd-staging-handoff-coordinator)
    (close-staging-ensemble-wire-transport! c.transport))
  (void))

(def (pd-staging-handoff-scheduler (coord : pd-staging-handoff-coordinator)) => staging-nm-async-scheduler
  (staging-ensemble-wire-transport-nm-scheduler (pd-staging-handoff-coordinator-transport coord)))

;; Lock-free per-fiber 4 KiB Bucket-0 gossip scratch lease (0 cross-core tearing under N:M SMP).
(def (pd-staging-acquire-gossip-scratch! (coord : pd-staging-handoff-coordinator))
  (using (c coord :- pd-staging-handoff-coordinator)
    (slab-pool-acquire! c.gossip-scratch-pool (staging-bucket-frame-bytes 0))))

(def (pd-staging-release-gossip-scratch!
       (coord : pd-staging-handoff-coordinator) (buf : :u8vector)) => :boolean
  (using (c coord :- pd-staging-handoff-coordinator)
    (slab-pool-release! c.gossip-scratch-pool buf)))

;; Shared Shannon x Roofline pre-flight gate & telemetry commit helpers.
(def (%staging-prepare-handoff
       (c : pd-staging-handoff-coordinator)
       (raw-len : :fixnum) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer) (latency-us : :flonum) (achieved-gb-s : :flonum)
       (congestion-level : :fixnum))
  (let* ((pol     (staging-ensemble-wire-transport-policy (pd-staging-handoff-coordinator-transport c)))
         (plan    (staging-shannon-select-plan
                    pol raw-floor-q16 fresh? live-h-mbits margin-milli raw-len risk-mnats
                    congestion-level: congestion-level))
         (eff-len (staging-framing-plan-effective-payload-bytes plan))
         (roof    (staging-roofline-evaluate pol flops eff-len latency-us achieved-gb-s)))
    (cond
      ((fx< (staging-framing-plan-bucket-class plan) 0)
       (values plan roof 'fail-closed-oversize))
      ((not (staging-framing-plan-admitted-by-law3? plan))
       (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-law3-rejects-af c) 1 (memory-order acquire-release))
       (%record-staging-metric! c 1 1)
       (values plan roof 'fail-closed-law3))
      (else
       (values plan roof #f)))))

(def (%staging-record-handoff-ok!
       (c : pd-staging-handoff-coordinator)
       (roof : staging-roofline-decision)
       (eff-len : :fixnum)
       (saved : :fixnum)) => :void
  (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-handoffs-ok-af c) 1 (memory-order acquire-release))
  (%record-staging-metric! c 0 1)
  (%record-staging-metric! c (if (eq? (staging-roofline-decision-dispatch-mode roof) 'coalesce-batch) 3 4) 1)
  (%record-staging-metric! c 5 eff-len)
  (when (fx> saved 0)
    (atomic-fxbox-fetch-add! (pd-staging-handoff-coordinator-bytes-saved-af c) saved (memory-order acquire-release))
    (%record-staging-metric! c 2 saved))
  (void))

(def (%staging-gossip-peer-meta
       (c : pd-staging-handoff-coordinator) (peer-did : :string) (peer-slot-override : :t))
  (let* ((tr     (pd-staging-handoff-coordinator-transport c))
         (pslot  (if (and (fixnum? peer-slot-override) (fx>= (:- peer-slot-override :fixnum) 0))
                   (:- peer-slot-override :fixnum)
                   (staging-wire-transport-peer-slot tr peer-did)))
         (eseq   (atomic-fxbox-fetch-add!
                   (staging-ensemble-wire-transport-epoch-seq-af tr) 1 (memory-order acquire-release)))
         (gs     (pd-staging-handoff-coordinator-gossip-state c))
         (min-ep (if (bucket-zero-gossip-state? gs)
                   (atomic-fxbox-ref
                     (bucket-zero-gossip-state-rev-epoch-af (:- gs bucket-zero-gossip-state))
                     (memory-order acquire))
                   0)))
    (values pslot eseq min-ep)))

;; Prefill -> Decode Shannon-Roofline KV slab handoff over live `EnsembleWireTransport`.
(def (pd-staging-dispatch-kv-handoff!
       (coord : pd-staging-handoff-coordinator) (peer-did : :string) (actor-name : :string)
       (block-idx : :fixnum) (slab-u8 : :u8vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer := 1000000) (latency-us : :flonum := 10.0) (achieved-gb-s : :flonum := 4.0)
       (piggyback-gossip? : :boolean := #f) (peer-slot-override : :t := #f)
       (congestion-level : :fixnum := 0)) => pd-staging-handoff-result
  (using (c coord :- pd-staging-handoff-coordinator)
    (let ((raw-len (u8vector-length slab-u8)))
      (let-values (((plan roof err-st)
                    (%staging-prepare-handoff
                      c raw-len raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                      flops latency-us achieved-gb-s congestion-level)))
        (if err-st
          (make-pd-staging-handoff-result err-st plan roof #f 0 #f 0)
          (let* ((tr      c.transport)
                 (stratum (staging-framing-plan-stratum plan))
                 (sid     (atomic-fxbox-fetch-add! c.stream-id-af 1 (memory-order acquire-release))))
            (let-values (((rcpt wire-len)
                          (staging-wire-transport-send-encoded-kv-receipt!
                            tr peer-did actor-name "pd-delta-kv" sid block-idx
                            stratum slab-u8 peer-slot-override)))
              (let ((saved   (fxmax 0 (fx- raw-len wire-len)))
                    (gossip? #f))
                (when (and piggyback-gossip? (byzantine-epistemic-mesh? c.epistemic-mesh))
                  (let-values (((pslot eseq min-ep) (%staging-gossip-peer-meta c peer-did peer-slot-override)))
                    (let-values (((gbuf gpooled?) (pd-staging-acquire-gossip-scratch! coord)))
                      (with-cleanup-fast
                        (when gpooled? (pd-staging-release-gossip-scratch! coord gbuf))
                        (bucket-zero-pack-mesh-bitset-frame!
                          gbuf 0 (:- c.epistemic-mesh byzantine-epistemic-mesh) pslot 1 eseq risk-mnats min-ep)
                        (staging-transport-send-capsule!
                          (staging-ensemble-wire-transport-staging-ep tr)
                          +staging-kind-probe-256b+ pslot 1 eseq risk-mnats gbuf 256 0 0)
                        (atomic-fxbox-fetch-add! c.gossip-piggyback-af 1 (memory-order acquire-release))
                        (set! gossip? #t)))))
                (let ((harv (staging-vsync-harvest-quantum!
                              (staging-ensemble-wire-transport-staging-ep tr) c.vsync-guard)))
                  (%staging-record-handoff-ok! c roof wire-len saved)
                  (make-pd-staging-handoff-result 'ok plan roof rcpt saved gossip? harv))))))))))

;; Zero-pinned-carrier SRFI-226 async Prefill -> Decode KV slab handoff.
;; Parks the caller's one-shot fiber cleanly without pinning carriers and recycles all slabs
;; exact-once across normal resume, multi-hop UC->IP escape, or Tree-Race cancellation.
(def (pd-staging-dispatch-kv-handoff-async!
       (coord : pd-staging-handoff-coordinator) (peer-did : :string) (actor-name : :string)
       (block-idx : :fixnum) (slab-u8 : :u8vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (flops : :integer := 1000000) (latency-us : :flonum := 10.0) (achieved-gb-s : :flonum := 4.0)
       (piggyback-gossip? : :boolean := #f) (on-ticket-armed : :t := #f)
       (peer-slot-override : :t := #f) (congestion-level : :fixnum := 0)) => pd-staging-handoff-result
  (using (c coord :- pd-staging-handoff-coordinator)
    (let ((raw-len (u8vector-length slab-u8)))
      (let-values (((plan roof err-st)
                    (%staging-prepare-handoff
                      c raw-len raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                      flops latency-us achieved-gb-s congestion-level)))
        (if err-st
          (make-pd-staging-handoff-result err-st plan roof #f 0 #f 0)
          (let* ((tr      c.transport)
                 (stratum (staging-framing-plan-stratum plan))
                 (sid     (atomic-fxbox-fetch-add! c.stream-id-af 1 (memory-order acquire-release))))
            (let-values (((rcpt wire-len)
                          (staging-wire-transport-send-encoded-kv-async!
                            tr peer-did actor-name "pd-delta-kv" sid block-idx
                            stratum slab-u8 on-ticket-armed peer-slot-override)))
              (let ((saved   (fxmax 0 (fx- raw-len wire-len)))
                    (gossip? #f))
                (if (eq? (staging-tx-receipt-status rcpt) 'cancelled)
                  (make-pd-staging-handoff-result 'cancelled plan roof rcpt 0 #f 0)
                  (begin
                    (when (and piggyback-gossip? (byzantine-epistemic-mesh? c.epistemic-mesh))
                      (let-values (((pslot eseq min-ep) (%staging-gossip-peer-meta c peer-did peer-slot-override)))
                        (let-values (((gbuf gpooled?) (pd-staging-acquire-gossip-scratch! coord)))
                          (let* ((grel-af (and gpooled? (make-atomic-fxbox 0)))
                                 (grelease!
                                   (lambda ()
                                     (when (and grel-af
                                                (fx= (atomic-fxbox-compare-and-swap!
                                                       grel-af 0 1 (memory-order acquire-release)) 0))
                                       (pd-staging-release-gossip-scratch! coord gbuf)))))
                            (with-cleanup-fast
                              (grelease!)
                              (bucket-zero-pack-mesh-bitset-frame!
                                gbuf 0 (:- c.epistemic-mesh byzantine-epistemic-mesh) pslot 1 eseq risk-mnats min-ep)
                              (staging-nm-async-send-capsule!
                                (staging-ensemble-wire-transport-nm-scheduler tr)
                                +staging-kind-probe-256b+ pslot 1 eseq risk-mnats gbuf 256 0 0 #f grelease!)
                              (atomic-fxbox-fetch-add! c.gossip-piggyback-af 1 (memory-order acquire-release))
                              (set! gossip? #t))))))
                    (%staging-record-handoff-ok! c roof wire-len saved)
                    (make-pd-staging-handoff-result 'ok plan roof rcpt saved gossip? 0)))))))))))

;; Decode a received 16B-raw-slab-prefixed `KVC1` EMUU-KV capsule directly into Plane-A `dst-u8` (0 alloc).
(def (pd-staging-decode-kv-capsule!
       (rx-frame-u8 : :u8vector) (rx-off : :fixnum) (rx-len : :fixnum)
       (dst-plane-a-u8 : :u8vector) (dst-off : :fixnum := 0))
  (if (fx< rx-len +staging-raw-slab-prefix-bytes+)
    (values -1 'reject -1)
    (staging-kv-decode-into!
      rx-frame-u8
      (fx+ rx-off +staging-raw-slab-prefix-bytes+)
      (fx- rx-len +staging-raw-slab-prefix-bytes+)
      dst-plane-a-u8
      dst-off)))

;; Atomic Tree-Race ticket cancellation releasing arena slot + pooled scratch slab exact-once.
(def (pd-staging-cancel-handoff-ticket!
       (coord : pd-staging-handoff-coordinator) (ticket : :fixnum)) => :boolean
  (using (c coord :- pd-staging-handoff-coordinator)
    (let ((ok? (staging-nm-scheduler-cancel-ticket! (pd-staging-handoff-scheduler coord) ticket)))
      (when ok?
        (atomic-fxbox-fetch-add! c.treerace-cancels-af 1 (memory-order acquire-release)))
      ok?)))

;; Publish a Bucket-3 8 MiB Ping-Pong `Sigma_c` ternary cut checkpoint for `SIGKILL` failover.
;; Returns monotonic `commit-gen >= 1` on success, or `-1` on fail-closed rejection.
(def (pd-staging-checkpoint-sigma!
       (coord : pd-staging-handoff-coordinator)
       (peer-slot : :fixnum)
       (ucan-slot : :fixnum)
       (epoch-seq : :integer)
       (risk-mnats : :integer)
       (sigma-u8 : :u8vector)
       (sigma-len : :fixnum := -1)) => :integer
  (using (c coord :- pd-staging-handoff-coordinator)
    (let* ((len (if (fx>= sigma-len 0) sigma-len (u8vector-length sigma-u8)))
           (gen (staging-transport-publish-sigma-cut!
                  (staging-ensemble-wire-transport-staging-ep c.transport)
                  peer-slot ucan-slot epoch-seq risk-mnats sigma-u8 len 0 0)))
      (when (> gen 0)
        (atomic-fxbox-fetch-add! c.sigma-ckpts-af 1 (memory-order acquire-release))
        (%record-staging-metric! c 6 1))
      gen)))

;; Peer `SIGKILL` hot-takeover: recover latest intact Bucket-3 `Sigma_c` cut (`memcmp == 0`)
;; AND monotonically advance local Bucket-0 + `byzantine-epistemic-mesh` revocation epoch
;; so zombie frames from the dead worker are deterministically fenced.
(def (pd-staging-takeover-peer-sigma!
       (coord : pd-staging-handoff-coordinator)
       (min-revocation-epoch : :fixnum := 0)) => staging-sigma-recovery
  (using (c coord :- pd-staging-handoff-coordinator)
    (let ((rec (staging-transport-recover-sigma-cut
                 (staging-ensemble-wire-transport-staging-ep c.transport))))
      (when (eq? (staging-sigma-recovery-status rec) 'recovered)
        (atomic-fxbox-fetch-add! c.sigma-takeovers-af 1 (memory-order acquire-release))
        (%record-staging-metric! c 7 1)
        (let ((next-ep min-revocation-epoch))
          (when (bucket-zero-gossip-state? c.gossip-state)
            (let* ((gs  (:- c.gossip-state bucket-zero-gossip-state))
                   (cur (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs)
                                          (memory-order acquire))))
              (set! next-ep (fxmax next-ep (fx+ cur 1)))
              (bucket-zero-advance-revocation-epoch! gs next-ep)))
          (when (byzantine-epistemic-mesh? c.epistemic-mesh)
            (let* ((m   (:- c.epistemic-mesh byzantine-epistemic-mesh))
                   (mep (byzantine-mesh-revoke-epoch! m #f))
                   (tgt (fxmax next-ep mep)))
              (when (bucket-zero-gossip-state? c.gossip-state)
                (bucket-zero-advance-revocation-epoch!
                  (:- c.gossip-state bucket-zero-gossip-state) tgt))))))
      rec)))

;; Admit an incoming Bucket-0 4 KiB Byzantine CRDT gossip frame under Law-3 & revocation fence.
(def (pd-staging-admit-gossip-frame!
       (coord : pd-staging-handoff-coordinator)
       (frame-u8 : :u8vector)
       (base : :fixnum := 0)
       (min-epoch : :fixnum := 0)) => :symbol
  (using (c coord :- pd-staging-handoff-coordinator)
    (if (not (bucket-zero-gossip-state? c.gossip-state))
      'reject-no-gossip-state
      (bucket-zero-admit-mesh-bitset-frame!
        (:- c.gossip-state bucket-zero-gossip-state)
        frame-u8 base c.epistemic-mesh c.telemetry-sink min-epoch))))

(def (pd-staging-coordinator-stats (coord : pd-staging-handoff-coordinator)) => :list
  (using (c coord :- pd-staging-handoff-coordinator)
    (append
      `((handoffs-ok          . ,(atomic-fxbox-ref c.handoffs-ok-af (memory-order acquire)))
        (handoffs-law3-reject . ,(atomic-fxbox-ref c.law3-rejects-af (memory-order acquire)))
        (shannon-bytes-saved  . ,(atomic-fxbox-ref c.bytes-saved-af (memory-order acquire)))
        (gossip-piggybacks    . ,(atomic-fxbox-ref c.gossip-piggyback-af (memory-order acquire)))
        (sigma-checkpoints    . ,(atomic-fxbox-ref c.sigma-ckpts-af (memory-order acquire)))
        (sigma-takeovers      . ,(atomic-fxbox-ref c.sigma-takeovers-af (memory-order acquire)))
        (treerace-wins        . ,(atomic-fxbox-ref c.treerace-wins-af (memory-order acquire)))
        (treerace-cancels     . ,(atomic-fxbox-ref c.treerace-cancels-af (memory-order acquire))))
      `((wire-transport . ,(staging-wire-transport-stats c.transport))
        (gossip-scratch-pool . ,(slab-pool-stats c.gossip-scratch-pool)))
      (if (bucket-zero-gossip-state? c.gossip-state)
        `((bucket-zero-gossip . ,(bucket-zero-mesh-bridge-snapshot
                                   (:- c.gossip-state bucket-zero-gossip-state)
                                   c.epistemic-mesh)))
        '()))))
