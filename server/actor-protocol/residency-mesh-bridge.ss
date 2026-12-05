;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cluster Actor-Protocol Residency Mesh Bridge
;;; (`server/actor-protocol/residency-mesh-bridge.ss`, ADR-0074 Phase 21).
;;;
;;; Cleanly bridges standalone runtime residency/causality engines:
;;;   - `runtime/residency/c4-lazy-loader`
;;;   - `runtime/residency/host-load-balancer` (`CausalAscentGovernorProto.`)
;;;   - `runtime/residency/cluster-overclock-planner` (`:gerbil-ascent` offload planner)
;;; with the cluster P2P Bit-30 `EXPERT_HINT` gossip directory:
;;;   - `server/actor-protocol/expert-mesh-directory`
;;; preserving strict layering (`RUNTIME_IMPORTS_SERVER=0`, zero flat files in `server/`).

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/residency/c4-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
        :tao3k/kontinuum/server/actor-protocol/expert-mesh-directory)

(export ClusterResidencyMeshBridgeProto.
        make-cluster-residency-mesh-bridge)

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
  model-id:            "default-moe"
  expert-bytes:        4194304
  peer-bandwidth-mbps: 10000
  peer-rtt-us:         40
  nvme-bandwidth-mbps: 3500
  nvme-lat-us:         120
  ehost:               #f
  peer-dids:           '()
  mesh-actor-name:     "expert-mesh-directory"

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

  ;; Full Phase 21 closed-loop cluster cycle:
  ;;   1. Query local OS host headroom + `:gerbil-ascent` causal trigger plan.
  ;;   2. Inspect `expert-mesh-directory` for warm peers & evaluate Lean Thm 10 ROI gate.
  ;;   3. Run `:gerbil-ascent` `ascent-plan-cluster-offload` (Lean Thms 17–18).
  ;;   4. Execute local `CausalAscentGovernorProto.` host-yield / causal-evict / rebalance.
  ;;   5. Record offloaded `EXPORTED_WARM` peers & updated local 6-state residency in mesh.
  .reconcile-cluster-cycle!:
    (lambda (cpu-ep gpu-ep pinned-ids causal-edges active-seeds retracted-seeds
             stable-hot-ids workload-scores peer-capacities (min-pk +lazy-no-parked-epoch+))
      (let-values (((host-avail host-pressure) (.call (.@ self governor) .probe-host)))
        (let* ((gov       (.@ self governor))
               (h         (.@ gov handle))
               (d         (:- (.@ self mesh-dir) expert-mesh-directory))
               (mid       (:- (.@ self model-id) :string))
               (exp-b     (:- (.@ self expert-bytes) :integer))
               (p-mbps    (:- (.@ self peer-bandwidth-mbps) :integer))
               (p-rtt     (:- (.@ self peer-rtt-us) :integer))
               (n-mbps    (:- (.@ self nvme-bandwidth-mbps) :integer))
               (n-lat     (:- (.@ self nvme-lat-us) :integer))
               (ehost     (.@ self ehost))
               (pdids     (:- (.@ self peer-dids) :list))
               (aname     (:- (.@ self mesh-actor-name) :string))
               (tel0      (c4-lazy-handle-telemetry h))
               (usable    (hash-get tel0 "usable_bytes"))
               (floor-b   (hash-get tel0 "floor_bytes"))
               (reserve-b (:- (.@ gov host-reserve-bytes) :integer))
               (h-safe    (compute-host-safe-headroom-bytes
                            usable floor-b host-avail reserve-b host-pressure))
               (trig      (.call gov .analyze-causal-triggers
                                 pinned-ids causal-edges active-seeds retracted-seeds stable-hot-ids))
               (pref-ids  (causal-expert-trigger-report-trigger-prefetch trig))
               (evict-ids (causal-expert-trigger-report-safe-evict trig))
               (pin-ids   (causal-expert-trigger-report-must-pin trig))
               (roi-ok?   (should-pull-peer-expert-bytes? exp-b p-mbps p-rtt n-mbps n-lat))
               (warm-prs  '())
               (roi-prs   '()))
          ;; Query wait-free `expert-mesh-directory` for warm peers of every prefetch candidate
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
          (let* ((plan     (ascent-plan-cluster-offload
                             h-safe exp-b evict-ids pref-ids pin-ids
                             peer-capacities (reverse warm-prs) (reverse roi-prs)))
                 ;; Execute local Three-Cadence governor cycle (physical MADV_DONTNEED + prefetch + Tier-1 sync)
                 (local-r  (.call gov .reconcile-causal-cycle!
                                  cpu-ep gpu-ep pinned-ids causal-edges active-seeds
                                  retracted-seeds stable-hot-ids workload-scores min-pk))
                 (evicted  (hash-get local-r "early_evicted_ids"))
                 (loaded   (hash-get local-r "prefetched_ids"))
                 (tel1     (c4-lazy-handle-telemetry h))
                 (ep1      (+ 1 (hash-get tel1 "epoch_clock")))
                 (off-map  (make-hash-table-eq))
                 (pull-map (make-hash-table-eq))
                 (offloaded-live '())
                 (pulled-live    '()))
            (for-each (lambda (pr) (hash-put! off-map (car pr) (cdr pr)))
                      (cluster-offload-plan-offload-to-peer plan))
            (for-each (lambda (pr) (hash-put! pull-map (car pr) (cdr pr)))
                      (cluster-offload-plan-pull-from-warm-peer plan))
            ;; Record warm-exported peers in `expert-mesh-directory` for every locally yielding evicted expert
            (for-each
              (lambda (eid)
                (let ((peer-nid (and (symbol? eid) (hash-get off-map eid))))
                  (when (and peer-nid (c4-lazy-handle-has-node? h eid))
                    (let* ((coords (c4-lazy-handle-node-coords h eid))
                           (l      (:- (car coords) :fixnum))
                           (e      (:- (cdr coords) :fixnum)))
                      (expert-mesh-update! d mid l e +adr74-exported-warm+ ep1 peer-nid)
                      (%broadcast-hint-if-attached!
                        ehost pdids aname mid l e +adr74-exported-warm+ ep1 peer-nid)
                      (set! offloaded-live (cons (cons eid peer-nid) offloaded-live))))))
              evicted)
            ;; Track which prefetched experts were backed by ROI-positive warm peers
            (for-each
              (lambda (eid)
                (let ((peer-nid (and (symbol? eid) (hash-get pull-map eid))))
                  (when peer-nid
                    (set! pulled-live (cons (cons eid peer-nid) pulled-live)))))
              loaded)
            ;; Sync all updated local ADR-0074 6-state residency entries into `expert-mesh-directory`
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
                  ("mesh_stats"                  (expert-mesh-stats d))))))))

(def (make-cluster-residency-mesh-bridge gov
                                         (dir : expert-mesh-directory)
                                         (model-name : :string := "default-moe")
                                         (exp-bytes : :integer := 4194304)
                                         (peer-mbps : :integer := 10000)
                                         (peer-rtt : :integer := 40)
                                         (nvme-mbps : :integer := 3500)
                                         (nvme-lat : :integer := 120)
                                         (ensemble-host #f)
                                         (target-peer-dids : :list := '()))
  (.mix (.o governor: gov
            mesh-dir: dir
            model-id: model-name
            expert-bytes: exp-bytes
            peer-bandwidth-mbps: peer-mbps
            peer-rtt-us: peer-rtt
            nvme-bandwidth-mbps: nvme-mbps
            nvme-lat-us: nvme-lat
            ehost: ensemble-host
            peer-dids: target-peer-dids)
        ClusterResidencyMeshBridgeProto.))
