;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP Adversarial PBT Suite for Live Zero-Bridge `Server.SpeculativePlane`
;;; Closed-Loop Hoisted-Batch SMP Speculative Tree Serving and `Server.HttpPlane`
;;; Epoch-Fenced `JEPA-WEAVE` Cluster Ingress & Atomic AGM `DRed` Retraction.

(import :std/test
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/closed-loop-jepa-tree-serving
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export jepa-closed-loop-tree-and-cluster-ingress-pbt-test)

(def (%mk-sig v0 v1 v2 v3)
  (let ((u (make-u64vector 4 0)))
    (u64vector-set! u 0 v0) (u64vector-set! u 1 v1)
    (u64vector-set! u 2 v2) (u64vector-set! u 3 v3)
    u))

(def (%mk-lat dim phase)
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0))
      (when (fx< i dim)
        (f32vector-set! v i (flsin (fl+ phase (fl* 0.17 (exact->inexact i)))))
        (lp (fx+ i 1))))
    v))

(def (%f32->list v)
  (let lp ((i (fx- (f32vector-length v) 1)) (acc '()))
    (if (fx< i 0) acc (lp (fx- i 1) (cons (f32vector-ref v i) acc)))))

(def (%h . kvs)
  (let ((t (make-hash-table)))
    (let lp ((rest kvs))
      (when (and (pair? rest) (pair? (cdr rest)))
        (hash-put! t (car rest) (cadr rest))
        (lp (cddr rest))))
    t))

(def jepa-closed-loop-tree-and-cluster-ingress-pbt-test
  (test-suite "Live Server.SpeculativePlane & Server.HttpPlane Closed-Loop JEPA-WEAVE Serving"

    (test-case "POO contract admissibility and 1/5 LeanPoo.FFI selective policy recertification"
      (check (engine-contract-admissible? SpecPlaneClosedLoopJepaServingProto. #f) => #t)
      (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (let-values (((ok pend cert)
                      (spec-plane-recertify-closed-loop-serving-policy! obl5 8)))
          (check ok => #t)
          (check pend => #b01000)
          (check cert => #b11111))))

    (test-case "end-to-end live HTTP cluster ingress: WEAVE epoch routing, 0-ULP hoisted-batch SMP tree, online calibration, atomic DRed retraction, and 0-GPU refuted short-circuit"
      (reset-spec-plane-closed-loop-jepa-metrics!)
      (reset-http-jepa-cluster-ingress-metrics!)
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 2) (hdim 64) (moed 32) (shd 32) (nexp 4) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed shd vsz 4 20261307))
             (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (_ssm  (emmu-arena-attach-ssm-pool!
                      arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
             (seq-ref (emmu-seq-create arena 16))
             (seq-srv (emmu-seq-create arena 16))
             (mf-srv  (attach-edvm-manifold! seq-srv (create-edvm-seq-manifold 64 nl)))
             (peng    (create-jepa-ascent-provenance-engine))
             (jrt     (create-jepa-world-runtime 32 4 provenance-engine: peng))
             (cal     (create-online-jepa-epistemic-calibrator jrt 32 frobenius-cap: 4.5))
             (fence   (create-jepa-causal-epoch-fence initial-epoch: 1))
             (z-in    (%mk-lat 32 0.3))
             (z-goal  (%mk-lat 32 0.35))
             (lm-orth (jepa-make-subgoal-landmark jrt "lm-orth-15" (%mk-lat 32 1.7) clause-id: 15 payload: '(1)))
             (lm-culp (jepa-make-subgoal-landmark jrt "lm-culp-28" z-in clause-id: 28 payload: '(2)))
             (pyr0    (jepa-landmark-pyramid-build jrt (list lm-orth lm-culp)))
             (_as1    (jepa-ascent-record-fact! peng 8828 'authenticated-user-intent))
             (_as2    (jepa-ascent-bind-clause-fact! peng 28 8828))
             ;; Build 3 cluster workers: cross-tenant, stale-epoch, and fresh landmark-warm valid worker
             (w-xten
               (make-weave-jepa-epistemic-worker
                 (make-weave-worker-node 'wrk-xten "tenant-B" 42 'hybrid-ssm-moe 1
                   '(10 20 30) '(10 20 30) (vector '(0 1) '(0 1)) (%mk-sig 1 2 3 4) 0 8 #t)
                 (make-jepa-worker-epistemic-state 'wrk-xten 1 '(28) pyr0 #t 120)))
             (w-stale
               (make-weave-jepa-epistemic-worker
                 (make-weave-worker-node 'wrk-stale "tenant-A" 42 'hybrid-ssm-moe 1
                   '(10 20 30) '(10 20 30) (vector '(0 1) '(0 1)) (%mk-sig 1 2 3 4) 0 8 #t)
                 (make-jepa-worker-epistemic-state 'wrk-stale 0 '(28) pyr0 #t 120)))
             (w-fresh
               (make-weave-jepa-epistemic-worker
                 (make-weave-worker-node 'wrk-fresh "tenant-A" 42 'hybrid-ssm-moe 1
                   '(99) '(99) (vector '(0 1) '(0 1)) (%mk-sig 1 2 3 4) 0 8 #t)
                 (make-jepa-worker-epistemic-state 'wrk-fresh 1 '(15 28) pyr0 #t 100)))
             (workers (list w-xten w-stale w-fresh)))
        (try
          ;; Compute exact serial 3-step trajectory from prompt token 7.
          (let-values (((t0 _l0 f0) (forward-row-step! m seq-ref 0 7 #f #t 0 nl #f)))
            (let-values (((t1 _l1 f1) (forward-row-step! m seq-ref 1 t0 #f #t 0 nl #f)))
              (let-values (((t2 _l2 f2) (forward-row-step! m seq-ref 2 t1 #f #t 0 nl #f)))
                ;; 1. Live HTTP `jepa_cluster_tree` turn with refuted premise branch + valid branches
                (let* ((tree-req
                         (%h "jepa_cluster_tree"
                             (%h "session_id" "sess-live-1"
                                 "routing" (%h "request_id" "req-tree-1"
                                               "tenant_id" "tenant-A"
                                               "domain_u64" 42
                                               "arch_sort" "hybrid-ssm-moe"
                                               "model_epoch" 1
                                               "split_merkle_blks" '(10 20 30)
                                               "spectral_sig256" '(1 2 3 4)
                                               "inferred_experts" '((0 1) (0 1))
                                               "query_latent" (%f32->list z-in)
                                               "landmark_radius_milli" 350)
                                 "covered_scopes" '("fs")
                                 "observed_predicates" '("file_exists")
                                 "initial_latent" (%f32->list z-in)
                                 "goal_latent" (%f32->list z-goal)
                                 "win_clause_id" 28
                                 "win_action_code" 2
                                 "landmark_id" "lm-live-promoted"
                                 "branches"
                                 (list (%h "node_id" 0 "parent_id" -1 "draft_token" 7 "action_code" 1 "clause_id" 0)
                                       (%h "node_id" 1 "parent_id" 0 "draft_token" t0 "action_code" 2 "clause_id" 15
                                           "scope_atoms" '("fs") "required_predicates" '("file_exists"))
                                       (%h "node_id" 2 "parent_id" 0 "draft_token" (fxmodulo (fx+ t0 5) vsz)
                                           "action_code" 3 "clause_id" 28
                                           "scope_atoms" '("fs") "required_predicates" '("missing_secret_key"))
                                       (%h "node_id" 3 "parent_id" 1 "draft_token" t1 "action_code" 4 "clause_id" 15
                                           "scope_atoms" '("fs") "required_predicates" '("file_exists")))))))
                  (check (jepa-cluster-ingress-request-enabled? tree-req) => #t)
                  (check (probe-http-jepa-cluster-zero-gpu-ready?
                           tree-req jepa-runtime: jrt landmark-pyramid: pyr0) => #t)
                  (let-values (((txt fin wakes phys saved meta)
                                (execute-http-jepa-cluster-ingress!
                                  tree-req
                                  model: m base-seq: seq-srv base-pos: 0
                                  jepa-runtime: jrt calibrator: cal fence: fence
                                  landmark-pyramid: pyr0 cluster-workers: workers
                                  smp-workers: 4 verify-0ulp?: #t)))
                    (check fin => "stop")
                    (check wakes => 1)
                    (check (hash-get meta "admitted") => #t)
                    (check (hash-get meta "selected_worker") => "wrk-fresh")
                    (check (hash-get meta "zero_ulp_verified") => #t)
                    (check (>= (hash-get meta "premise_refuted_pruned") 1) => #t)
                    (check (> (hash-get meta "shannon_compound_gain") 2.0) => #t)
                    (check (> saved 0) => #t)
                    (check (if (string-contains txt (number->string t0)) #t #f) => #t)
                    (check (if (string-contains txt (number->string t2)) #t #f) => #t)
                    ;; 2. Live HTTP `jepa_epoch_retract` atomic 4-store AGM DRed retraction on clause 28
                    (let* ((pyr1 (hash-get meta "updated_pyramid"))
                           (ret-req (%h "jepa_epoch_retract"
                                        (%h "culprit_clause_id" 28 "ascent_fact_key" 8828))))
                      (let-values (((rtxt rfin rwakes rphys rsaved rmeta)
                                    (execute-http-jepa-cluster-ingress!
                                      ret-req
                                      base-seq: seq-srv jepa-runtime: jrt calibrator: cal
                                      fence: fence landmark-pyramid: pyr1 cluster-workers: workers)))
                        (check rfin => "retracted")
                        (check rwakes => 0)
                        (check (hash-get rmeta "new_dred_epoch") => 2)
                        (check (hash-get rmeta "zombie_entries_remaining") => 0)
                        (check (>= (hash-get rmeta "stale_workers_invalidated") 2) => #t)
                        (check (edvm-manifold-clause-retracted? (seq-edvm-manifold seq-srv) 28) => #t)
                        ;; 3. Post-retraction HTTP `jepa_weave_route` MUST reject ALL epoch-1 workers (`0` stale routes)
                        (let ((route-req (%h "jepa_weave_route"
                                             (%h "tenant_id" "tenant-A" "domain_u64" 42
                                                 "arch_sort" "hybrid-ssm-moe" "model_epoch" 1
                                                 "query_latent" (%f32->list z-in)))))
                          (let-values (((wt wf ww wp ws wmeta)
                                        (execute-http-jepa-cluster-ingress!
                                          route-req jepa-runtime: jrt fence: fence cluster-workers: workers)))
                            (check wf => "cluster_rejected")
                            (check ww => 0)
                            (check (hash-get wmeta "admitted") => #f)
                            (check (>= (hash-get wmeta "stale_dred_rejected") 2) => #t)
                            (check (hash-get wmeta "cross_tenant_rejected") => 1)))
                        ;; 4. Closed-world refuted-premise HTTP ingress short-circuits at `0` GPU wakes & `0` DRAM bytes
                        (let ((ref-req (%h "jepa_cluster_tree"
                                           (%h "routing" (%h "tenant_id" "tenant-A" "domain_u64" 42
                                                             "premise_refuted" #t)
                                               "branches" '()))))
                          (check (probe-http-jepa-cluster-zero-gpu-ready? ref-req) => #t)
                          (let-values (((ft ff fw fp fs fmeta)
                                        (execute-http-jepa-cluster-ingress!
                                          ref-req model: m base-seq: seq-srv base-pos: 3
                                          jepa-runtime: jrt calibrator: cal fence: fence
                                          cluster-workers: workers)))
                            (check ff => "premise_refuted_short_circuit")
                            (check fw => 0)
                            (check fp => 0)
                            (check (hash-get fmeta "premise_short_circuited") => #t))))))))))
          (let ((sp-m (spec-plane-closed-loop-jepa-metrics))
                (ht-m (http-jepa-cluster-ingress-metrics)))
            (check (> (cdr (assq 'superwaves-executed sp-m)) 0) => #t)
            (check (> (cdr (assq 'zero-ulp-audits-passed sp-m)) 0) => #t)
            (check (> (cdr (assq 'atomic-dred-retractions sp-m)) 0) => #t)
            (check (> (cdr (assq 'premise-short-circuits sp-m)) 0) => #t)
            (check (> (cdr (assq 'stale-epoch-rejections ht-m)) 0) => #t))
          (finally
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-srv)))))))
