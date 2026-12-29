;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cluster Actor-Protocol Residency Mesh Bridge
;;; (`runtime/residency/features/expert-mesh/mesh-sync.ss`, ADR-0074 Phases 21–22).
;;;
;;; Cleanly bridges standalone runtime residency/causality engines:
;;;   - `runtime/residency/stratum-lazy-loader`
;;;   - `runtime/residency/host-load-balancer` (`CausalAscentGovernorProto.`)
;;;   - `runtime/residency/cluster-overclock-planner` (`:gerbil-ascent` offload planner)
;;;   - `runtime/residency/cluster-capacity-gossip` (fail-closed heartbeat capacity mesh)
;;; with cluster actor-protocol zero-copy transport & gossip:
;;;   - `server/actor-protocol/expert-mesh-directory` (Bit-30 `EXPERT_HINT` 6-state mesh)
;;;   - `server/actor-protocol/shm-slab-lane` (off-heap `MAP_SHARED` 0-ULP slab ring)
;;; preserving strict layering (`RUNTIME_IMPORTS_SERVER=0`, zero flat files in `server/`).

(import (only-in :clan/poo/object .def .o .@ .call .mix force-object)
        :std/actor
        :std/encoding/json
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
        :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export ClusterResidencyMeshBridgeProto.
        make-cluster-residency-mesh-bridge
        publish-federated-strategy-over-mesh!
        spawn-federated-strategy-gossip-actor!
        stop-federated-strategy-gossip-actor!
        expert-mesh-gossip-teardown-fault-count
        reset-expert-mesh-gossip-teardown-fault-count! expert-mesh-bridge-fault-count reset-expert-mesh-bridge-fault-count!)
(def *expert-mesh-bridge-fault-count* (make-atomic-fxbox 0)) (def (expert-mesh-bridge-fault-count) => :fixnum (atomic-fxbox-ref *expert-mesh-bridge-fault-count* (memory-order acquire))) (def (reset-expert-mesh-bridge-fault-count!) => :void (atomic-fxbox-set! *expert-mesh-bridge-fault-count* 0 (memory-order release)) (void)) (def (%expert-mesh-bridge-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *expert-mesh-bridge-fault-count* 1 (memory-order relaxed)) #f)

(def (%broadcast-hint-if-attached! ehost peer-dids actor-name model-id layer expert state epoch node-id)
  (when (and ehost (pair? peer-dids))
    (for-each
      (lambda (peer-did)
        (expert-mesh-publish-hint!
          ehost peer-did actor-name model-id layer expert state epoch node-id))
      peer-dids)))

(def (%sync-node-to-mesh! d ehost peer-dids actor-name model-id h id epoch local-node-id)
  (let* ((coords (c4-lazy-handle-node-coords h id))
         (layer  (:- (car coords) :fixnum))
         (expert (:- (cdr coords) :fixnum))
         (st     (c4-lazy-handle-node-state h id)))
    (expert-mesh-update! d model-id layer expert st epoch local-node-id)
    (%broadcast-hint-if-attached! ehost peer-dids actor-name model-id layer expert st epoch local-node-id)
    st))

(.def (ClusterResidencyMeshBridgeProto. self [])
  governor:            #f
  mesh-dir:            #f
  capacity-dir:        #f
  shm-ring:            #f
  warm-shm-slabs:      #f
  model-id:            "default-moe"
  expert-bytes:        4194304
  peer-bandwidth-mbps: 10000
  peer-rtt-us:         40
  nvme-bandwidth-mbps: 3500
  nvme-lat-us:         120
  max-stale-epochs:    5
  ehost:               #f
  peer-dids:           '()
  mesh-actor-name:     "expert-mesh-directory"
  shm-slab-actor-name: "expert-slab-sink"

  ;; Publish local OS host headroom + VM pressure heartbeat into `capacity-dir`.
  .publish-local-heartbeat!:
    (lambda (now-epoch)
      (let-values (((host-avail host-pressure) (.call (.@ self governor) .probe-host)))
        (let* ((gov      (.@ self governor))
               (h        (.@ gov handle))
               (d        (:- (.@ self mesh-dir) expert-mesh-directory))
               (cap-dir  (.@ self capacity-dir))
               (tel      (c4-lazy-handle-telemetry h))
               (usable   (hash-get tel "usable_bytes"))
               (floor-b  (hash-get tel "floor_bytes"))
               (res-b    (:- (.@ gov host-reserve-bytes) :integer))
               (local-id (:- (cdr (assq 'local-node-id (expert-mesh-stats d))) :string))
               (h-safe   (compute-host-safe-headroom-bytes
                           usable floor-b host-avail res-b host-pressure)))
          (when cap-dir
            (cluster-capacity-update!
              (:- cap-dir cluster-capacity-directory)
              local-id usable floor-b host-avail res-b host-pressure now-epoch))
          (cons h-safe host-pressure))))

  ;; Zero-Scheme-copy push of contiguous `(gate|up|down)` expert slab into `MAP_SHARED` SHM
  ;; with hardware CRC32C-64 `Audit0ULP` seal and optional mTLS 40-byte `SHM_SLAB_DESC` notify.
  ;; Returns `#(desc nbytes fnv64)` on success, `#f` on failure.
  .push-expert-slab-shm!:
    (lambda (id (target-peer-did #f))
      (let ((ring (.@ self shm-ring)))
        (if (not ring)
          #f
          (let* ((r      (:- ring shm-slab-ring))
                 (gov    (.@ self governor))
                 (h      (.@ gov handle))
                 (coords (c4-lazy-handle-node-coords h id))
                 (layer  (:- (car coords) :fixnum))
                 (expert (:- (cdr coords) :fixnum))
                 (ehost  (.@ self ehost))
                 (pdids  (:- (.@ self peer-dids) :list))
                 (pdid   (or target-peer-did (and (pair? pdids) (car pdids))))
                 (sact   (:- (.@ self shm-slab-actor-name) :string)))
            (let-values (((sl ep) (shm-ring-acquire-write! r)))
              (if (not sl)
                #f
                (let ((addr (shm-ring-slot-ptr-addr r sl))
                      (cap  (shm-slab-ring-slot-bytes r)))
                  (let-values (((nbytes fnv64)
                                (c4-lazy-handle-export-expert-to-addr! h id addr cap)))
                    (if (<= nbytes 0)
                      (begin (shm-ring-abort-write! r sl ep) #f)
                      (let ((desc (if (and ehost pdid)
                                    (shm-ring-seal-raw-and-notify!
                                      r ehost pdid sact sl ep nbytes
                                      stream-id: layer block-idx: expert audit-0ulp?: #t)
                                    (shm-ring-seal-raw!
                                      r sl ep nbytes
                                      stream-id: layer block-idx: expert audit-0ulp?: #t))))
                        (and desc (vector desc nbytes fnv64))))))))))))

  ;; Zero-Scheme-copy verified 0-ULP pull from `MAP_SHARED` SHM directly into 16 KiB-aligned
  ;; Tier-1 `oc_amx_pretrans` hot-expert slab (hardware CRC32C-64 + FNV-64 + `memcmp == 0`).
  ;; Returns `2` (imported into Tier-1 hot pool), `1` (verified HOT_RESIDENT), or `0` (rejected).
  .pull-expert-slab-shm!:
    (lambda (id desc expected-fnv64 (recycle? #t))
      (let ((ring (.@ self shm-ring)))
        (if (not ring)
          0
          (let* ((r   (:- ring shm-slab-ring))
                 (gov (.@ self governor))
                 (h   (.@ gov handle)))
            (let-values (((ok? res)
                          (shm-ring-with-pinned-desc
                            r (:- desc :vector)
                            (lambda (rr sl _ep blen)
                              (c4-lazy-handle-import-expert-from-addr!
                                h id (shm-ring-slot-ptr-addr rr sl) blen expected-fnv64))
                            audit-0ulp?: #t
                            auto-recycle?: recycle?)))
              (if ok? (:- res :fixnum) 0))))))

  ;; Publish every managed C4 stratum's exact Plane-3 6-state ADR-0074 residency
  ;; into `expert-mesh-directory` (and optional Bit-30 `EXPERT_HINT` mTLS peers).
  .sync-local-residency!:
    (lambda ((override-epoch #f))
      (let* ((gov      (.@ self governor))
             (h        (.@ gov handle))
             (d        (:- (.@ self mesh-dir) expert-mesh-directory))
             (mid      (:- (.@ self model-id) :string))
             (ehost    (.@ self ehost))
             (pdids    (:- (.@ self peer-dids) :list))
             (aname    (:- (.@ self mesh-actor-name) :string))
             (tel      (c4-lazy-handle-telemetry h))
             (epoch    (or override-epoch (hash-get tel "epoch_clock")))
             (local-id (:- (cdr (assq 'local-node-id (expert-mesh-stats d))) :string))
             (synced   0))
        (for-each
          (lambda (id)
            (%sync-node-to-mesh! d ehost pdids aname mid h id epoch local-id)
            (set! synced (fx+ synced 1)))
          (c4-lazy-handle-load-order h))
        synced))

  ;; Full Phases 21–22 closed-loop cluster cycle:
  ;;   1. Resolve fresh peer capacities (from `peer-capacities` OR fail-closed `capacity-dir`).
  ;;   2. Inspect `expert-mesh-directory` for warm peers + Lean Thm 10 ROI gate + Datalog plan.
  ;;   3. If `shm-ring` attached, stage offloaded experts' contiguous slabs into off-heap SHM
  ;;      BEFORE local 3-segment `MADV_DONTNEED` drain (zero cold disk read!).
  ;;   4. Execute local `CausalAscentGovernorProto.` host-yield / causal-evict / rebalance.
  ;;   5. Record `EXPORTED_WARM` peers (recycling any un-evicted staged SHM slots -> 0 leaks)
  ;;      and zero-Scheme-copy import pulled warm SHM slabs directly into Tier-1 AMX hot pool!
  .reconcile-cluster-cycle!:
    (lambda (cpu-ep gpu-ep pinned-ids causal-edges active-seeds retracted-seeds
             stable-hot-ids workload-scores (peer-capacities #f)
             (min-pk +lazy-no-parked-epoch+) (now-epoch #f))
      (let-values (((host-avail host-pressure) (.call (.@ self governor) .probe-host)))
        (let* ((gov       (.@ self governor))
               (h         (.@ gov handle))
               (d         (:- (.@ self mesh-dir) expert-mesh-directory))
               (cap-dir   (.@ self capacity-dir))
               (ring      (.@ self shm-ring))
               (slab-tbl  (.@ self warm-shm-slabs))
               (mid       (:- (.@ self model-id) :string))
               (exp-b     (:- (.@ self expert-bytes) :integer))
               (p-mbps    (:- (.@ self peer-bandwidth-mbps) :integer))
               (p-rtt     (:- (.@ self peer-rtt-us) :integer))
               (n-mbps    (:- (.@ self nvme-bandwidth-mbps) :integer))
               (n-lat     (:- (.@ self nvme-lat-us) :integer))
               (max-stale (:- (.@ self max-stale-epochs) :integer))
               (ehost     (.@ self ehost))
               (pdids     (:- (.@ self peer-dids) :list))
               (aname     (:- (.@ self mesh-actor-name) :string))
               (tel0      (c4-lazy-handle-telemetry h))
               (cur-ep    (or now-epoch (hash-get tel0 "epoch_clock")))
               (usable    (hash-get tel0 "usable_bytes"))
               (floor-b   (hash-get tel0 "floor_bytes"))
               (reserve-b (:- (.@ gov host-reserve-bytes) :integer))
               (h-safe    (compute-host-safe-headroom-bytes
                            usable floor-b host-avail reserve-b host-pressure))
               (eff-peers (cond
                           ((list? peer-capacities) peer-capacities)
                           (cap-dir
                            (.call self .publish-local-heartbeat! cur-ep)
                            (cluster-capacity-fresh-peers
                              (:- cap-dir cluster-capacity-directory) cur-ep max-stale))
                           (else '())))
               (trig      (.call gov .analyze-causal-triggers
                                 pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids))
               (pref-ids  (causal-expert-trigger-report-trigger-prefetch trig))
               (evict-ids (causal-expert-trigger-report-safe-evict trig))
               (pin-ids   (causal-expert-trigger-report-must-pin trig))
               (roi-ok?   (should-pull-peer-expert-bytes? exp-b p-mbps p-rtt n-mbps n-lat))
               (warm-prs  '())
               (roi-prs   '()))
          (for-each
            (lambda (eid)
              (when (c4-lazy-handle-has-node? h eid)
                (let* ((coords (c4-lazy-handle-node-coords h eid))
                       (peers  (expert-mesh-find-warm-peers
                                 d mid (:- (car coords) :fixnum) (:- (cdr coords) :fixnum))))
                  (for-each
                    (lambda (pv)
                      (let ((pair (cons eid (:- (vector-ref pv 0) :string))))
                        (set! warm-prs (cons pair warm-prs))
                        (when roi-ok?
                          (set! roi-prs (cons pair roi-prs)))))
                    peers))))
            pref-ids)
          (let* ((plan       (ascent-plan-cluster-offload
                               h-safe exp-b evict-ids pref-ids pin-ids
                               eff-peers (reverse warm-prs) (reverse roi-prs)))
                 (off-map    (make-hash-table-eq))
                 (pull-map   (make-hash-table-eq))
                 (staged-shm (make-hash-table-eq))
                 (shm-imported '())
                 (pulled-live  '())
                 (will-evict? (or (pair? retracted-seeds)
                                  (> (+ (hash-get tel0 "hot_expert_bytes")
                                        (hash-get tel0 "overclock_total_bytes"))
                                     h-safe))))
            (for-each (lambda (pr) (hash-put! off-map (car pr) (cdr pr)))
                      (cluster-offload-plan-offload-to-peer plan))
            (for-each (lambda (pr) (hash-put! pull-map (car pr) (cdr pr)))
                      (cluster-offload-plan-pull-from-warm-peer plan))
            ;; Pre-gov zero-Scheme-copy SHM pull for ROI-positive warm peers (skips cold NVMe fault!)
            (when (and ring slab-tbl (> h-safe 0) (fx= host-pressure 0))
              (for-each
                (lambda (pr)
                  (let* ((eid      (car pr))
                         (peer-nid (cdr pr))
                         (entry    (hash-get slab-tbl eid)))
                    (when (and entry
                               (c4-lazy-handle-has-node? h eid)
                               (not (fx= (c4-lazy-handle-node-state h eid) +lazy-state-hot-resident+)))
                      (let* ((tc     (c4-lazy-handle-telemetry h))
                             (uh     (+ (hash-get tc "hot_expert_bytes")
                                        (hash-get tc "overclock_total_bytes")))
                             (oc-amx (hash-get tc "oc_amx_pretrans_bytes"))
                             (hp-b   (hash-get tc "hot_pool_bytes"))
                             (need   (max 0 (- (+ hp-b exp-b) oc-amx))))
                        ;; Reserve Tier-1 AMX lane headroom inside `h-safe` so import lands straight in Tier-1!
                        (when (and (> need 0) (<= (+ uh exp-b need) h-safe))
                          (c4-lazy-handle-alloc-overclock! h +oc-lane-amx-pretrans+ need))
                        (when (<= (+ uh exp-b) h-safe)
                          (let ((rc (.call self .pull-expert-slab-shm!
                                           eid (vector-ref entry 0) (vector-ref entry 1) #t)))
                            (when (> rc 0)
                              (hash-remove! slab-tbl eid)
                              (set! shm-imported (cons (cons eid rc) shm-imported))
                              (set! pulled-live  (cons (cons eid peer-nid) pulled-live)))))))))
                (cluster-offload-plan-pull-from-warm-peer plan)))
            ;; Pre-drain zero-Scheme-copy SHM export while experts are still hot in local RAM!
            (when (and ring will-evict?)
              (for-each
                (lambda (pr)
                  (let ((eid (car pr)))
                    (when (and (c4-lazy-handle-has-node? h eid)
                               (fx= (c4-lazy-handle-node-state h eid) +lazy-state-hot-resident+))
                      (let ((res (.call self .push-expert-slab-shm! eid)))
                        (when res
                          (hash-put! staged-shm eid res))))))
                (cluster-offload-plan-offload-to-peer plan)))
            (let* ((local-r        (.call gov .reconcile-causal-cycle!
                                          cpu-ep gpu-ep pinned-ids causal-edges active-seeds
                                          retracted-seeds stable-hot-ids workload-scores min-pk))
                   (evicted        (hash-get local-r "early_evicted_ids"))
                   (loaded         (hash-get local-r "prefetched_ids"))
                   (tel1           (c4-lazy-handle-telemetry h))
                   (ep1            (+ 1 (hash-get tel1 "epoch_clock")))
                   (evicted-set    (make-hash-table-eq))
                   (offloaded-live '())
                   (shm-pushed     '()))
              (for-each
                (lambda (eid)
                  (when (symbol? eid) (hash-put! evicted-set eid #t))
                  (let ((peer-nid (and (symbol? eid) (hash-get off-map eid))))
                    (when (and peer-nid (c4-lazy-handle-has-node? h eid))
                      (let* ((coords (c4-lazy-handle-node-coords h eid))
                             (l      (:- (car coords) :fixnum))
                             (e      (:- (cdr coords) :fixnum))
                             (st-v   (hash-get staged-shm eid)))
                        (expert-mesh-update! d mid l e +adr74-exported-warm+ ep1 peer-nid)
                        (%broadcast-hint-if-attached!
                          ehost pdids aname mid l e +adr74-exported-warm+ ep1 peer-nid)
                        (when (and st-v slab-tbl)
                          (hash-put! slab-tbl eid (vector (vector-ref st-v 0) (vector-ref st-v 2) peer-nid))
                          (set! shm-pushed (cons (cons eid (vector-ref st-v 1)) shm-pushed)))
                        (set! offloaded-live (cons (cons eid peer-nid) offloaded-live))))))
                evicted)
              ;; Recycle any speculatively staged SHM slot that was NOT evicted (0 leaks!)
              (when ring
                (hash-for-each
                  (lambda (eid st-v)
                    (unless (hash-key? evicted-set eid)
                      (shm-ring-try-recycle! (:- ring shm-slab-ring)
                                             (shm-desc-slot-idx (:- (vector-ref st-v 0) :vector)))))
                  staged-shm))
              ;; Record any remaining ROI-positive warm peer pulls satisfied during local prefetch
              (for-each
                (lambda (eid)
                  (let ((peer-nid (and (symbol? eid) (hash-get pull-map eid))))
                    (when (and peer-nid (not (assq eid pulled-live)))
                      (set! pulled-live (cons (cons eid peer-nid) pulled-live)))))
                loaded)
              (.call self .sync-local-residency! ep1)
              (hash ("local_report"                local-r)
                    ("action"                      (hash-get local-r "action"))
                    ("local_safe_headroom"         h-safe)
                    ("cluster_safe_headroom"       (cluster-offload-plan-cluster-safe-headroom-bytes plan))
                    ("healthy_peer_count"          (cluster-offload-plan-healthy-peer-count plan))
                    ("peer_pull_roi_ok"            roi-ok?)
                    ("offload_plan"                (cluster-offload-plan-offload-to-peer plan))
                    ("offloaded_to_peers"          (reverse offloaded-live))
                    ("pull_from_warm_peer_plan"    (cluster-offload-plan-pull-from-warm-peer plan))
                    ("pulled_from_warm_peers"      (reverse pulled-live))
                    ("reclaim_cold_local_plan"     (cluster-offload-plan-reclaim-cold-local plan))
                    ("shm_slabs_pushed"            (reverse shm-pushed))
                    ("shm_slabs_imported"          (reverse shm-imported))
                    ("mesh_stats"                  (expert-mesh-stats d)))))))))

(def (make-cluster-residency-mesh-bridge gov
                                         (dir : expert-mesh-directory)
                                         (model-name : :string := "default-moe")
                                         (exp-bytes : :integer := 4194304)
                                         (peer-mbps : :integer := 10000)
                                         (peer-rtt : :integer := 40)
                                         (nvme-mbps : :integer := 3500)
                                         (nvme-lat : :integer := 120)
                                         (ensemble-host #f)
                                         (target-peer-dids : :list := '())
                                         (cap-dir #f)
                                         (ring #f)
                                         (stale-limit : :integer := 5))
  (let* ((slab-tbl (make-hash-table-eq))
         (o (.mix (.o governor: gov
              mesh-dir: dir
              capacity-dir: cap-dir
              shm-ring: ring
              warm-shm-slabs: slab-tbl
              model-id: model-name
              expert-bytes: exp-bytes
              peer-bandwidth-mbps: peer-mbps
              peer-rtt-us: peer-rtt
              nvme-bandwidth-mbps: nvme-mbps
              nvme-lat-us: nvme-lat
              max-stale-epochs: stale-limit
              ehost: ensemble-host
              peer-dids: target-peer-dids)
           ClusterResidencyMeshBridgeProto.)))
    (force-object o)
    o))

;;; =========================================================================
;;; Encrypted mTLS Federated Strategy Gossip Transport (ADR-0074 )
;;; =========================================================================

(def %fed-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%proposal->json-bytes (prop : federated-strategy-proposal)) => :u8vector
  (let ((sp (open-output-string)))
    (write-json sp (proposal->wire-hash prop))
    (string->bytes (get-output-string sp))))

(def (%json-bytes->proposal (raw : :u8vector))
  (with-catch %expert-mesh-bridge-record-fault-false!
    (lambda ()
      (let* ((s  (bytes->string raw))
             (ip (open-input-string s))
             (h  (read-json ip %fed-json-read-opts)))
        (wire-hash->proposal h)))))

;; Broadcast a canonically sealed FNV-64 `federated-strategy-proposal` to every
;; target peer over authenticated mTLS Bit-31 raw-slab transport (`evo-strategy-v1`).
(def (publish-federated-strategy-over-mesh! (ehost : ensemble-actor-host)
                                            (peer-dids : :list)
                                            (actor-name : :string)
                                            (prop : federated-strategy-proposal))
  => :fixnum
  (let ((raw  (%proposal->json-bytes prop))
        (sent 0))
    (for-each
      (lambda (pdid)
        (when (string? pdid)
          (ensemble-host-send-raw-slab! ehost pdid actor-name "evo-strategy-v1" 0 0 raw)
          (set! sent (fx+ sent 1))))
      peer-dids)
    sent))

;; Spawn an mTLS gossip receiver actor registering `actor-name` on `ehost` and
;; funneling verified proposals into `inbox` using native `spawn-actor`,
;; event-driven `mailbox-take-deadline! #f` + `mailbox-take-nonblocking!` burst
;; draining, and immediate `thread-send-fast!` stop sentinel (zero 50ms poll sleep).
(def (spawn-federated-strategy-gossip-actor! (ehost : ensemble-actor-host)
                                             (actor-name : :string)
                                             (inbox : federated-strategy-inbox)
                                             (on-ingested! #f))
  (let* ((ah  (ensemble-host-actor-host ehost))
         (act (spawn-event-burst-actor!
                'kont-fed-strat-gossip
                (lambda (msg)
                  (when (and msg (raw-slab-message? msg)
                             (string=? (raw-slab-tag msg) "evo-strategy-v1"))
                    (let ((prop (%json-bytes->proposal (raw-slab-bytes msg))))
                      (when prop
                        (let ((ok? (inbox-ingest-proposal! inbox prop)))
                          (when (procedure? on-ingested!) (on-ingested! prop ok?)))))))
                actor-host: ah
                register-name: actor-name)))
    (vector (event-burst-actor-thread act)
            (event-burst-actor-stop-flag act)
            act)))

(def %expert-mesh-gossip-teardown-faults (make-atomic-fxbox 0))
(def (expert-mesh-gossip-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %expert-mesh-gossip-teardown-faults (memory-order acquire)))
(def (reset-expert-mesh-gossip-teardown-fault-count!) => :void
  (atomic-fxbox-set! %expert-mesh-gossip-teardown-faults 0 (memory-order release)) (void))

(def (stop-federated-strategy-gossip-actor! hdl) => :void
  (cond
   ((and (vector? hdl) (fx>= (vector-length hdl) 3)
         (event-burst-actor? (vector-ref hdl 2)))
    (stop-event-burst-actor! (:- (vector-ref hdl 2) event-burst-actor)))
   ((and (vector? hdl) (fx>= (vector-length hdl) 2))
    (atomic-fxbox-set! (vector-ref hdl 1) 1 (memory-order release))
    (with-catch
      (lambda (_e)
        (atomic-fxbox-fetch-add! %expert-mesh-gossip-teardown-faults 1 (memory-order relaxed))
        (void))
      (lambda () (host-thread-join! (vector-ref hdl 0))))))
  (void))
