;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Cold Property-Based & End-to-End Suite for `Server.HttpPlane` Live `WEAVE`
;;; Sub-Turn `Split-Merkle` Migration, Multi-Agent Quotient Speculative Forest,
;;; and 5-Plane Atomic `DRed` + `Kernel` Superwave Cache Fence (`REQ-EDVM-38`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export weave-subturn-pareto-forest-http-pbt-test)

(def (%prefill-seq! m seq toks)
  (let lp ((xs toks) (p 0))
    (if (null? xs) p
      (begin
        (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
        (lp (cdr xs) (fx+ p 1))))))

(def (%alt-hidden-list hdim)
  (let lp ((i 0) (acc '()))
    (if (fx>= i hdim)
      (reverse acc)
      (lp (fx+ i 1) (cons (if (even? i) -0.88 0.91) acc)))))

(def weave-subturn-pareto-forest-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Sub-Turn Migration, Pareto Forest & 5-Plane DRed Fence PBT (REQ-EDVM-38)"

    (test-case "Live HTTP isomorphic sub-turn Split-Merkle + SSM 0-ULP continuation & heterogeneous 0-Wave E_univ relay"
      (reset-http-jepa-cluster-ingress-metrics!)
      (reset-http-weave-subturn-forest-metrics!)
      (dock-blind-interconnect-port-capability!)
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (nl 2) (hdim 32) (nexp 6) (vsz 64) (tpb 4)
             (mk-m  (lambda ()
                      (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261811)))
             (m-src (mk-m))
             (m-dst (mk-m))
             (m-gqa (model-create-gqa-moe nl hdim 4 2 1 nexp 2 16 0 vsz tpb 20261812))
             (bpb   (max 1024 (model-kv-block-bytes m-src)))
             (ar-s  (emmu-arena-create 32 bpb))
             (ar-d  (emmu-arena-create 32 bpb))
             (ar-g  (emmu-arena-create 24 (max 1024 (model-kv-block-bytes m-gqa))))
             (ssm-b (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m-src))))))
        (emmu-arena-attach-ssm-pool! ar-s 16 ssm-b)
        (emmu-arena-attach-ssm-pool! ar-d 16 ssm-b)
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (begin
                (let* ((sq-s   (emmu-seq-create ar-s 16))
                       (sq-ref (emmu-seq-create ar-s 16))
                       (mf-s   (attach-edvm-manifold! sq-s (create-edvm-seq-manifold 64 nl)))
                       (bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
                       (_bm    (edvm-manifold-set-moe-residency-bank! mf-s bank))
                       (rtr    (create-endogenous-substrate-router bank seq-manifold: mf-s))
                       (toks0  '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33))
                       (p0     (%prefill-seq! m-src sq-s toks0))
                       (_p0r   (%prefill-seq! m-src sq-ref toks0))
                       (pool-d (emuu-canonical-pool-create))
                       (_seed  (router-preseed-peer-canonical-slabs!
                                 ar-s sq-s pool-d '(2 0 1) model-epoch: 1 plasticity-epoch: 1 tokens-per-block: tpb))
                       (h0     (make-f32vector hdim 0.72))
                       (h1-ls  (%alt-hidden-list hdim))
                       (h1-vec (list->f32vector h1-ls))
                       (sig0   (router-compute-centered-spectral-sig256 h0)))
                  ;; 1. Refuted premise short-circuits at 0 GPU wakes
                  (let ((req-refuted
                          (hash ("weave_subturn_handoff"
                                 (hash ("premise_refuted" #t))))))
                    (check (jepa-cluster-ingress-request-enabled? req-refuted) => #t)
                    (check (probe-http-jepa-cluster-zero-gpu-ready? req-refuted) => #t)
                    (let-values (((txt fin wakes _phys _saved meta)
                                  (execute-http-jepa-cluster-ingress! req-refuted)))
                      (check txt => "[]")
                      (check fin => "premise_refuted_short_circuit")
                      (check wakes => 0)
                      (check (hash-ref meta "premise_short_circuited") => #t)))

                  ;; 2. Live HTTP Isomorphic `E_iso` sub-turn migration + 2-step `0-ULP` continuation parity!
                  (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr m-src h1-vec)))
                    (let* ((ep-evil (make-weave-peer-handoff-endpoint
                                      (make-weave-worker-node 'worker-evil "tenant-evil" #xDEAD 'hybrid-ssm-moe 1
                                        '(201 202 203 204) '(201 202 203 204) e1 sig1 0 8 #t)
                                      ar-d pool-d #f m-dst #f #f))
                           (ep-peer (make-weave-peer-handoff-endpoint
                                      (make-weave-worker-node 'worker-iso-http "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                                        '(203 201 202) '(201 202 203) e1 sig1 0 8 #t)
                                      ar-d pool-d #f m-dst #f #f))
                           (req-iso
                             (hash ("weave_subturn_handoff"
                                    (hash ("tenant_id" "tenant-alpha")
                                          ("domain_u64" #xBEEF)
                                          ("current_worker_id" "worker-local")
                                          ("source_arch_sort" "hybrid-ssm-moe")
                                          ("current_hidden" h1-ls)
                                          ("anchor_sig256" (u64vector->list sig0))
                                          ("subturn_tokens" 6)
                                          ("piece_text" "。")
                                          ("split_merkle_blks" '(201 202 203 204))
                                          ("continuation_tokens" '(19 23)))))))
                      ;; Reference local 2-step decode on `sq-ref`
                      (let-values (((rw0 _rl0 rf0) (forward-row-step! m-src sq-ref p0 19 #f #t 0 nl #f)))
                        (let-values (((rw1 _rl1 rf1) (forward-row-step! m-src sq-ref (fx+ p0 1) 23 #f #t 0 nl #f)))
                          (let-values (((_txt fin _wakes phys saved meta)
                                        (execute-http-jepa-cluster-ingress!
                                          req-iso
                                          model: m-src src-arena: ar-s base-seq: sq-s base-pos: p0
                                          endogenous-router: rtr
                                          peer-endpoints: (list ep-evil ep-peer))))
                            (check fin => "stop")
                            (check (hash-ref meta "admitted") => #t)
                            (check (hash-ref meta "selected_worker") => "worker-iso-http")
                            (check (hash-ref meta "reused_merkle_slabs") => 3)
                            (check (hash-ref meta "delta_shipped_slabs") => 1)
                            (check (hash-ref meta "preempt_copied_bytes") => 0)
                            (check (hash-ref meta "hydrated_bit_identical") => #t)
                            (check (> saved phys) => #t)
                            (check (hash-ref meta "continuation_tokens") => (list rw0 rw1))
                            (check (hash-ref meta "continuation_fnv64") => (list rf0 rf1)))))))

                  ;; 3. Live HTTP Heterogeneous `HybridSsm -> GqaMoe`: blocks `E_iso`, mounts `E_univ` at `0` GPU wakes!
                  (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr m-src h1-vec)))
                    (let* ((sq-g   (emmu-seq-create ar-g 12))
                           (cmf    (attach-edvm-manifold! sq-g (create-edvm-seq-manifold 64 nl)))
                           (csgpt  (sgpt-plasticity-runtime-create hdim 4))
                           (tx-fed (epistemic-federation-runtime-create #x1111 101 vsz #x55aa))
                           (rx-fed (epistemic-federation-runtime-create #x2222 202 vsz #x55aa sgpt-runtime: csgpt))
                           (ep-loc (make-weave-peer-handoff-endpoint
                                     (make-weave-worker-node 'worker-local "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                                       '(201) '(201) (vector '() '()) sig0 2 8 #t)
                                     ar-s #f tx-fed m-src #f mf-s))
                           (ep-het (make-weave-peer-handoff-endpoint
                                     (make-weave-worker-node 'worker-gqa-http "tenant-alpha" #xBEEF 'gqa-moe 1
                                       '() '() e1 sig1 0 8 #t)
                                     ar-g #f rx-fed m-gqa csgpt cmf))
                           (req-het
                             (hash ("weave_subturn_handoff"
                                    (hash ("tenant_id" "tenant-alpha")
                                          ("domain_u64" #xBEEF)
                                          ("current_worker_id" "worker-local")
                                          ("source_arch_sort" "hybrid-ssm-moe")
                                          ("expected_sort" "e-univ")
                                          ("current_hidden" h1-ls)
                                          ("anchor_sig256" (u64vector->list sig0))
                                          ("subturn_tokens" 6)
                                          ("clause_id" 7)
                                          ("split_merkle_blks" '(201 202 203 204))
                                          ("cartridge_query_pos" p0)
                                          ("cartridge_query_tok" 11))))))
                      (let-values (((_txt fin wakes _phys _saved meta)
                                    (execute-http-jepa-cluster-ingress!
                                      req-het
                                      model: m-src src-arena: ar-s base-seq: sq-s base-pos: p0
                                      endogenous-router: rtr
                                      peer-endpoints: (list ep-loc ep-het)
                                      tx-federation-rt: tx-fed)))
                        (epistemic-federation-runtime-close! tx-fed)
                        (epistemic-federation-runtime-close! rx-fed)
                        (check fin => "zero_wave_e_univ_cartridge")
                        (check wakes => 0)
                        (check (hash-ref meta "admitted") => #t)
                        (check (hash-ref meta "cross_arch_iso_blocked") => #t))))))))))

    (test-case "Live HTTP multi-agent quotient Pareto forest single-flight, quiescent self-tune, and 5-plane atomic DRed fence"
      (let* ((cap  (make-native-leanpoo-proof-kernel-capability))
             (dcap (make-hermetic-host-block-device-capability))
             (nl 2) (hdim 32) (moed 16) (nexp 4) (vsz 64) (ldim 16))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (with-host-block-device-capability dcap
              (lambda ()
                (let* ((m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz 4 20261821))
                       (peng (create-jepa-ascent-provenance-engine))
                       (jrt  (create-jepa-world-runtime ldim 4 provenance-engine: peng))
                       (cal  (create-online-jepa-epistemic-calibrator
                               jrt ldim rank: 4 frobenius-cap: 1.25 learning-rate: 0.65 surprise-threshold: 0.04))
                       (fnc  (create-jepa-causal-epoch-fence))
                       (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3
                               expert-bytes: (* 3 hdim moed 4)))
                       (pst  (create-physical-elastic-moe-store
                               nl nexp hdim moed eora-rank: 2 backing-path: "mem://http-wpf.bin"))
                       (rtr  (create-endogenous-substrate-router bank))
                       (ar   (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
                       (sig0 (make-u64vector 4 #x3456))
                       (z0   (make-f32vector ldim 0.25))
                       (zg   (jepa-world-predict-next-latent jrt z0 2))
                       (gw   (create-weave-epistemic-gateway rtr cal backend: 'metal confirm-turns: 3 calibrated-fe-cap: 800))
                       (c3-h (leanpoo-make-c3-graph
                               '(("BaseProto")
                                 ("ShannonChannelMixin" "BaseProto")
                                 ("EpistemicEnvelopeMixin" "BaseProto")
                                 ("WeaveParetoForestNode" "ShannonChannelMixin" "EpistemicEnvelopeMixin"))))
                       (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                       (fg   (create-weave-pareto-forest-governor
                               gw c3-graph: c3-h target-class: "WeaveParetoForestNode" obl-table: obl5)))
                  (emmu-arena-attach-ssm-pool! ar 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m)))))
                  (physical-elastic-moe-bind-model-weights!
                    pst bank (model-prop m 'layers)
                    layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                  (weave-gateway-register-or-update-worker!
                    gw (make-weave-worker-node 'worker-alpha "tenant-alpha" #xBEEF 'hybrid-ssm-moe 1
                         '(1 2 3) '(1 2 3) (vector '(1 2) '(1 2)) sig0 0 8 #t))
                  (weave-gateway-register-or-update-worker!
                    gw (make-weave-worker-node 'worker-beta "tenant-beta" #xCAFE 'hybrid-ssm-moe 1
                         '(1 2 3) '(1 2 3) (vector '(1 2) '(1 2)) sig0 0 8 #t))
                  (let* ((so (emmu-seq-create ar 16))
                         (s1 (emmu-seq-create ar 16))
                         (s2 (emmu-seq-create ar 16)))
                    (for-each (lambda (sq)
                                (let ((mf (attach-edvm-manifold! sq (create-edvm-seq-manifold 64 nl))))
                                  (edvm-manifold-set-moe-residency-bank! mf bank)))
                              (list s1 s2))
                    (%prefill-seq! m so '(2 4 6 8))
                    (%prefill-seq! m s1 '(2 4 6 8))
                    (%prefill-seq! m s2 '(2 4 6 8))
                    (let-values (((w0 _l0 _f0) (forward-row-step! m so 4 12 #f #t 0 nl #f)))
                      (let* ((br-list
                               (list (hash ("node_id" 0) ("parent_id" -1) ("draft_token" 12) ("action_code" 1) ("clause_id" 10))
                                     (hash ("node_id" 1) ("parent_id" 0) ("draft_token" (fxmodulo (fx+ w0 7) vsz)) ("action_code" 4) ("clause_id" 10))
                                     (hash ("node_id" 2) ("parent_id" 0) ("draft_token" w0) ("action_code" 2) ("clause_id" 10))))
                             (z0-ls (f32vector->list z0))
                             (zg-ls (f32vector->list zg))
                             (mk-ag (lambda (aid tid dom sq)
                                      (hash ("agent_id" aid)
                                            ("tenant_id" tid)
                                            ("domain_u64" dom)
                                            ("spine_digest" 901)
                                            ("plasticity_epoch" 1)
                                            ("dred_epoch" 1)
                                            ("subgoal_key" "http-shared-lemma")
                                            ("clause_id" 10)
                                            ("seq" sq)
                                            ("base_pos" 4)
                                            ("branches" br-list)
                                            ("initial_latent" z0-ls)
                                            ("goal_latent" zg-ls)
                                            ("feedback_action_code" 2))))
                             ;; 3 coherent tenant-alpha agents + 1 tenant-beta agent + quiescent 4D Pareto self-tune!
                             (req-forest
                               (hash ("weave_pareto_forest"
                                      (hash ("agents"
                                             (list (mk-ag "ag-1" "tenant-alpha" #xBEEF s1)
                                                   (mk-ag "ag-2" "tenant-alpha" #xBEEF s1)
                                                   (mk-ag "ag-3" "tenant-alpha" #xBEEF s1)
                                                   (mk-ag "ag-evil" "tenant-beta" #xCAFE s2)))
                                            ("quiescent_self_tune"
                                             (hash ("candidate_tag" "http-pareto-v2")
                                                   ("tail_wait_us" 880)
                                                   ("dram_bytes" 360448)
                                                   ("energy_uj" 13500)
                                                   ("risk_mnats" 65)
                                                   ("new_calibrated_fe_cap" 720))))))))
                        (let-values (((_txt fin wakes _phys _saved meta)
                                      (execute-http-jepa-cluster-ingress!
                                        req-forest model: m base-seq: s1 base-pos: 4
                                        forest-governor: fg)))
                          (check fin => "stop")
                          (check wakes => 2)
                          (check (hash-ref meta "admitted_agents") => 4)
                          (check (hash-ref meta "tenant_partitions") => 2)
                          (check (hash-ref meta "leader_superwaves") => 2)
                          (check (hash-ref meta "coalesced_followers") => 2)
                          (check (hash-ref meta "cross_tenant_leaks") => 0)
                          (check (hash-ref meta "linear_dma_double_frees") => 0)
                          (check (> (hash-ref meta "forest_shannon_gain") 2.5) => #t)
                          (check (hash-ref meta "self_tune_admitted") => #t)
                          (check (hash-ref meta "self_tune_pending_mask") => #b01000)
                          (check (hash-ref meta "self_tune_cert_mask") => #b11111))

                        ;; 5-Plane Atomic `DRed` + `Kernel` Superwave Dispatch Cache Fence
                        (let* ((pyr1 (jepa-landmark-pyramid-build
                                       jrt (list (jepa-make-subgoal-landmark jrt "http-lm-c10" z0 clause-id: 10))))
                               (req-retract
                                 (hash ("weave_five_plane_retract"
                                        (hash ("culprit_clause_id" 10))))))
                          (let-values (((txt fin wakes _phys _saved meta)
                                        (execute-http-jepa-cluster-ingress!
                                          req-retract base-seq: s1 jepa-runtime: jrt
                                          calibrator: cal fence: fnc landmark-pyramid: pyr1)))
                            (check txt => "five_plane_epoch_retracted")
                            (check fin => "retracted")
                            (check wakes => 0)
                            (check (hash-ref meta "five_plane_fenced") => #t)
                            (check (hash-ref meta "zombie_entries_remaining") => 0)
                            (check (> (hash-ref meta "superwave_cache_gen_after")
                                      (hash-ref meta "superwave_cache_gen_before"))
                                   => #t)))))))))))))))
