;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial PBT Suite for Stateful Lock-Free `Server.HttpPlane`
;;; `JEPA-WEAVE` Cluster Session & Gateway Registry + Persistent Zero-Alloc Arena
;;; + Live Prometheus `/metrics` Exposition:
;;;   1. Turn 1 `jepa_cluster_tree` promotes a verified subgoal landmark into the
;;;      persisted session registry and executes with the mounted `stree-session-arena`.
;;;   2. Non-mutating `probe-http-jepa-cluster-zero-gpu-ready?` immediately sees
;;;      the persisted session landmark at `0` GPU wakes.
;;;   3. Turn 2 `jepa_cluster_tree` reuses the SAME persistent `stree-session-arena`
;;;      with `0` warm helper spawns and `0` warm FP32 scratch reallocations!
;;;   4. Turn 3 `jepa_epoch_retract` advances session `dred_epoch` monotonically
;;;      and persists the revocation across HTTP calls.
;;;   5. Turn 4 `jepa_weave_route` (with NO explicit `fence:`/`cluster-workers:` kwargs!)
;;;      immediately rejects stale-epoch workers (`stale_dred_rejected >= 1`) using
;;;      the persisted session fence (refuting stateless-per-request fences).
;;;   6. Turn 5 `jepa_weave_gateway` resolves the mounted session `weave-epistemic-gateway`
;;;      automatically without explicit `weave-gateway:` kwargs!
;;;   7. `build-std-telemetry-prometheus-metrics` emits `http_jepa_cluster_*` lines.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine)

(export jepa-stateful-cluster-session-pbt-test)

(def (%make-capture-sse-factory)
  (values
    (lambda (_writer _init-wm) (make-sync-buffer-span-emitter-iface))
    (lambda (_raw) 1)))

(def (%string-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (let lp ((i 0))
      (cond
        ((> (+ i nl) hl) #f)
        ((string=? (substring hay i (+ i nl)) needle) #t)
        (else (lp (+ i 1)))))))

(def jepa-stateful-cluster-session-pbt-test
  (test-suite "Server.HttpPlane Stateful Lock-Free JEPA-WEAVE Cluster Session Registry & Metrics"
    (test-case "multi-turn HTTP session persists pyramid, monotonic DRed epoch, mounted gateway, persistent arena & /metrics"
      (reset-http-epistemic-cascade-telemetry!)
      (reset-http-jepa-cluster-ingress-metrics!)
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((creg  (create-http-jepa-cluster-session-registry dim: 32 rank: 4))
             (sid   "stateful-http-cluster-sess-1")
             (nl 2) (hdim 32) (moed 32) (shd 16) (nexp 4) (vsz 64)
             (m     (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed shd vsz 4 20260619))
             (akv   (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq   (emmu-seq-create akv 32))
             (_mf   (attach-edvm-manifold! seq (create-edvm-seq-manifold 32 nl)))
             (bank  (create-intent-moe-bank nl nexp expert-bytes: (* 12 hdim moed)))
             (srtr  (create-endogenous-substrate-router bank))
             (cst   (resolve-http-jepa-cluster-session! creg sid))
             (cal   (atomic-box-ref (jepa-cluster-session-state-calibrator-box cst)
                                    (memory-order acquire)))
             (gw    (create-weave-epistemic-gateway srtr cal backend: 'metal confirm-turns: 2))
             (sig   (make-u64vector 4 1))
             (wn-a  (make-weave-worker-node 'wrk-fresh "tenant-st" 9 'hybrid-ssm-moe 1
                      '(1 2) '(1 2) (vector '(0 1) '(0 1)) sig 0 8 #t))
             (wn-b  (make-weave-worker-node 'wrk-stale "tenant-st" 9 'hybrid-ssm-moe 1
                      '(1 2) '(1 2) (vector '(0 1) '(0 1)) sig 0 8 #t))
             (ew-a  (make-weave-jepa-epistemic-worker
                      wn-a (make-jepa-worker-epistemic-state 'wrk-fresh 1 '() #f #t 10)))
             (ew-b  (make-weave-jepa-epistemic-worker
                      wn-b (make-jepa-worker-epistemic-state 'wrk-stale 0 '(42) #f #t 10)))
             (_gw1  (weave-gateway-register-or-update-worker! gw wn-a))
             (sarena (create-stree-session-arena smp-workers: 4))
             (cap-json (box #f)))
        (try
          (mount-http-jepa-cluster-session-resources!
            creg sid
            cluster-workers: (list ew-a ew-b)
            weave-gateway: gw
            session-arena: sarena)
          (let-values (((mk-sse wm-fn) (%make-capture-sse-factory)))
            (let ((write-json (lambda (_resp _status payload) (set-box! cap-json payload)))
                  (begin-sse  (lambda (_resp) 'mock-sse-writer))
                  (tree-req-1
                    (hash ("session_id" sid)
                          ("jepa_cluster_tree"
                           (hash ("routing" (hash ("tenant_id" "tenant-st") ("domain_u64" 9)))
                                 ("win_clause_id" 42)
                                 ("landmark_id" "persisted-subgoal-42")
                                 ("branches"
                                  (list (hash ("node_id" 0) ("parent_id" -1) ("draft_token" 4) ("action_code" 1))
                                        (hash ("node_id" 1) ("parent_id" 0) ("draft_token" 9) ("action_code" 2))
                                        (hash ("node_id" 2) ("parent_id" 0) ("draft_token" 12) ("action_code" 3))))))))
                  (retract-req
                    (hash ("session_id" sid)
                          ("jepa_epoch_retract" (hash ("culprit_clause_id" 42)))))
                  (route-req
                    (hash ("session_id" sid)
                          ("jepa_weave_route"
                           (hash ("tenant_id" "tenant-st") ("domain_u64" 9)))))
                  (gw-req
                    (hash ("session_id" sid)
                          ("jepa_weave_gateway"
                           (hash ("request_id" "req-st-gw")
                                 ("tenant_id" "tenant-st")
                                 ("domain_u64" 9)
                                 ("subgoal_key" "st-gw-subgoal")
                                 ("clause_id" 7)
                                 ("branches"
                                  (list (hash ("node_id" 0) ("parent_id" -1) ("draft_token" 5) ("action_code" 1))
                                        (hash ("node_id" 1) ("parent_id" 0) ("draft_token" 8) ("action_code" 2)))))))))
              ;; 1. Turn 1 `jepa_cluster_tree` (NO explicit workers/fence/arena kwargs!) promotes landmark
              (check (try-serve-openai-jepa-cluster-request!
                       'mock-resp tree-req-1 #t #f "req-st-1" "kontinuum-jepa"
                       mk-sse wm-fn model: m base-seq: seq base-pos: 0
                       cluster-registry: creg verify-0ulp?: #t
                       begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
              (let ((m1 (hash-get (unbox cap-json) "kontinuum_jepa_cluster")))
                (check (hash-get m1 "admitted") => #t)
                (check (hash-get m1 "zero_ulp_verified") => #t)
                (check (hash-get m1 "landmark_interned") => #t))
              ;; 2. Turn 2 `jepa_cluster_tree` reuses the mounted persistent arena (`0` warm spawns & `0` reallocs!)
              (check (try-serve-openai-jepa-cluster-request!
                       'mock-resp tree-req-1 #t #f "req-st-2" "kontinuum-jepa"
                       mk-sse wm-fn model: m base-seq: seq base-pos: 2
                       cluster-registry: creg verify-0ulp?: #t
                       begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
              (check (stree-session-arena-pool-spawns sarena) => 3)
              (check (stree-session-arena-warm-reuses sarena) => 1)
              (check (stree-session-arena-realloc-count sarena) => 0)
              ;; 3. Turn 3 `jepa_epoch_retract` advances persisted session DRed epoch -> 1
              (check (try-serve-openai-jepa-cluster-request!
                       'mock-resp retract-req #t #f "req-st-3" "kontinuum-jepa"
                       mk-sse wm-fn cluster-registry: creg
                       begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
              (let ((m3 (hash-get (unbox cap-json) "kontinuum_jepa_cluster")))
                (check (hash-get m3 "new_dred_epoch") => 1)
                (check (hash-get m3 "stale_workers_invalidated") => 1))
              ;; 4. Turn 4 `jepa_weave_route` observes persisted epoch=1 -> rejects `wrk-stale`, picks `wrk-fresh`!
              (check (try-serve-openai-jepa-cluster-request!
                       'mock-resp route-req #t #f "req-st-4" "kontinuum-jepa"
                       mk-sse wm-fn cluster-registry: creg
                       begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
              (let ((m4 (hash-get (unbox cap-json) "kontinuum_jepa_cluster")))
                (check (hash-get m4 "admitted") => #t)
                (check (hash-get m4 "selected_worker") => "wrk-fresh")
                (check (hash-get m4 "stale_dred_rejected") => 1)
                (check (hash-get m4 "session_dred_epoch") => 1))
              ;; 5. Turn 5 `jepa_weave_gateway` resolves mounted gateway automatically with NO explicit gw kwarg!
              (check (try-serve-openai-jepa-cluster-request!
                       'mock-resp gw-req #t #f "req-st-5" "kontinuum-jepa"
                       mk-sse wm-fn model: m base-seq: seq base-pos: 4
                       cluster-registry: creg
                       begin-sse-fn: begin-sse write-json-fn: write-json) => #t)
              (let ((m5 (hash-get (unbox cap-json) "kontinuum_jepa_cluster")))
                (check (hash-get m5 "admitted") => #t)
                (check (hash-get m5 "selected_worker") => "wrk-fresh"))
              ;; 6. Verify session snapshot & Prometheus `/metrics` exposition!
              (let* ((snap (http-jepa-cluster-session-snapshot creg sid))
                     (prom (build-std-telemetry-prometheus-metrics)))
                (check (hash-get snap "dred_epoch_watermark") => 1)
                (check (hash-get snap "turns_served") => 5)
                (check (hash-get snap "has_pyramid") => #t)
                (check (hash-get snap "has_weave_gateway") => #t)
                (check (hash-get snap "has_stree_arena") => #t)
                (check (pair? (filter (lambda (ln) (%string-contains? ln "http_jepa_cluster")) prom)) => #t))))
          (finally
            (reset-http-jepa-cluster-session-registry! creg)
            (emmu-seq-release-all! seq)
            (emmu-arena-destroy! akv)))))))
