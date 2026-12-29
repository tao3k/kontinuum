;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Router.quiescent-superwave` (`Router x Kernel.tile-schedule x Kernel.tile-crucible`
;;; `120Hz VSync` 7-Gate Persistent Layer-Superwave Co-Scheduling, Turn-Quiescent Zero-Tear
;;; 4D Pareto `S-Tile-Lang` Champion Hot-Bind & Circuit-Breaker Digest Quarantine, `REQ-EDVM-37`)
;;; and `Server.HttpPlane` Live `WEAVE` Sub-Turn Migration, Multi-Agent Quotient Forest &
;;; 5-Plane Atomic `DRed` + Superwave Dispatch-Cache Fence (`REQ-EDVM-38`) Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@ .call .o .mix)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-crystallize
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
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
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/router/quiescent-superwave/types
        :tao3k/kontinuum/router/quiescent-superwave/objects
        :tao3k/kontinuum/router/quiescent-superwave/interface
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-quiescent-superwave-and-http-weave-forest-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%prefill! m seq toks) => :fixnum
  (:- (let lp ((xs toks) (p 0))
        (if (null? xs) p
          (begin
            (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
            (lp (cdr xs) (fx+ p 1)))))
      :fixnum))

(def (run-live-quiescent-superwave-and-http-weave-forest-crucible)
  (dock-blind-interconnect-port-capability!)
  (let* ((dcap    (make-hermetic-host-block-device-capability))
         (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (qse-ok? #f) (qse-gain 1.0)
         (hwf-ok? #f) (hwf-gain 1.0))
    ;; 1. `Router.quiescent-superwave` (`REQ-EDVM-37`): Yuanxu ScopeType + 7-Gate VSync + Zero-Tear Hot-Bind
    (let* ((scope-ok? (eq? (.@ (validate RouterQuiescentSuperwaveScopeType
                                         (.@ (.@ QuiescentSuperwave core) exports))
                               RouterQuiescentSuperwaveProto.)
                           RouterQuiescentSuperwaveProto.))
           (c3-qse    (leanpoo-make-c3-graph
                        '(("ShannonSourceChannelContractMixin.")
                          ("ThermodynamicContinuumMixin.")
                          ("EpistemicEnvelopeContractMixin.")
                          ("RouterQuiescentSuperwaveProto."
                           "ShannonSourceChannelContractMixin."
                           "ThermodynamicContinuumMixin."
                           "EpistemicEnvelopeContractMixin."))))
           (coord     (create-router-quiescent-superwave-coordinator c3-qse obl5))
           (spec      (.mix (.o .emit-kernel-source:
                                (lambda (cfg)
                                  (list (cons 'language 'ascendc-bare-cce)
                                        (cons 'entry-name "kont_rmsnorm_swiglu_cce")
                                        (cons 'source-code
                                              (call-with-output-string
                                                (lambda (p) (display "/* AscendC */ " p) (write cfg p))))
                                        (cons 'audit-0ulp-ok? #t)
                                        (cons 'audit-pipe-ok? #t)
                                        (cons 'audit-sram-ok? #t))))
                            STileRmsNormSwiGluAscendSpec.))
           (op-nm     (.@ spec operator-name))
           (bk-nm     (.@ spec backend))
           (base-rep  (.call spec .evaluate-candidate
                        '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))))
           (mid-rep   (.call spec .evaluate-candidate
                        '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))))
           (fast-rep  (.call spec .evaluate-candidate
                        '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))))
           (art-v1    (crystallize-s-tile-lang-champion
                        spec '((fusion-mode . fused) (trans-mode . vexp) (double-buffer . 1))
                        mid-rep base-rep constraint-rev: 1 proto-name: 'PaperChampV1.))
           (art-v2    (crystallize-s-tile-lang-champion
                        spec '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2))
                        fast-rep base-rep constraint-rev: 2 proto-name: 'PaperChampV2.))
           (rec1      "paper:quiescent-champ:v1")
           (ev1       (router-propose-pareto-champion-hotbind!
                        coord spec art-v1 (make-evolution-cost-vector #t 1250 6291456 20500 72)
                        rec1 (formal-proof-kernel-attest-digest rec1)))
           (t-wide    (router-begin-vsync-persistent-superwave-turn!
                        coord 'ascend-910c 'hybrid-gdn-moe 'q4_0 32 1024 1024
                        operator-spec: spec
                        n-layers: 32 requested-slice-us: 2400 shannon-compression-x: 6.0))
           (gen-mid   (superwave-dispatch-cache-generation))
           (rec2      "paper:quiescent-champ:v2")
           (ev2       (router-propose-pareto-champion-hotbind!
                        coord spec art-v2 (make-evolution-cost-vector #t 1020 5242880 17200 66)
                        rec2 (formal-proof-kernel-attest-digest rec2)))
           (mid-snap  (.@ (dispatcher-active-champion
                            (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                            op-nm bk-nm)
                          proto-name))
           (drain-res (router-end-quiescent-superwave-turn! coord))
           (post-snap (.@ (dispatcher-active-champion
                            (router-quiescent-superwave-coordinator-champion-dispatcher coord)
                            op-nm bk-nm)
                          proto-name))
           (cb-res    (router-record-superwave-silicon-telemetry!
                        coord op-nm bk-nm 50.0
                        parity-ok?: #f nan-inf-count: 2))
           (re-ev2    (router-propose-pareto-champion-hotbind!
                        coord spec art-v2 (make-evolution-cost-vector #t 960 4800000 16000 60)
                        "paper:repromote-v2" (formal-proof-kernel-attest-digest "paper:repromote-v2"))))
      (set! qse-gain (router-vsync-superwave-turn-receipt-compound-superwave-shannon-gain t-wide))
      (set! qse-ok?
        (and scope-ok?
             (router-champion-evolution-receipt-admitted? ev1)
             (router-vsync-superwave-turn-receipt-admitted-persistent-superwave? t-wide)
             (fx= (router-vsync-superwave-turn-receipt-eliminated-launches t-wide) 64)
             (router-champion-evolution-receipt-staged-for-quiescence? ev2)
             (eq? mid-snap 'PaperChampV1.)
             (cdr (assq 'quiescent-drained? drain-res))
             (fx> (cdr (assq 'superwave-cache-generation drain-res)) gen-mid)
             (eq? post-snap 'PaperChampV2.)
             (cdr (assq 'tripped? cb-res))
             (not (router-champion-evolution-receipt-admitted? re-ev2)))))

    ;; 2. `Server.HttpPlane x WEAVE` (`REQ-EDVM-38`): Live HTTP Migration, Multi-Agent Forest & 5-Plane DRed
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((nl 2) (hdim 32) (moed 16) (nexp 6) (vsz 64) (tpb 4) (ldim 16)
               (mk-m  (lambda ()
                        (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz tpb 20261881)))
               (ms    (mk-m)) (md (mk-m))
               (bpb   (max 1024 (model-kv-block-bytes ms)))
               (ars   (emmu-arena-create 48 bpb))
               (ard   (emmu-arena-create 32 bpb))
               (ssmb  (max 512 (* nl (max 64 (model-ssm-snapshot-bytes ms))))))
          (emmu-arena-attach-ssm-pool! ars 24 ssmb)
          (emmu-arena-attach-ssm-pool! ard 16 ssmb)
          (let* ((sqs   (emmu-seq-create ars 16))
                 (sqr   (emmu-seq-create ars 16))
                 (sqf   (emmu-seq-create ars 16))
                 (mfs   (attach-edvm-manifold! sqs (create-edvm-seq-manifold 48 nl)))
                 (_mff  (attach-edvm-manifold! sqf (create-edvm-seq-manifold 48 nl)))
                 (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4
                          expert-bytes: (* 3 hdim moed 4)))
                 (pst   (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                          backing-path: "mem://paper-hwf.bin"))
                 (_bm   (begin (edvm-manifold-set-moe-residency-bank! mfs bank)
                               (edvm-manifold-set-moe-residency-bank! (seq-edvm-manifold sqf) bank)))
                 (rtr   (create-endogenous-substrate-router bank seq-manifold: mfs))
                 (peng  (create-jepa-ascent-provenance-engine))
                 (jrt   (create-jepa-world-runtime ldim 4 provenance-engine: peng))
                 (cal   (create-online-jepa-epistemic-calibrator jrt ldim rank: 4))
                 (fnc   (create-jepa-causal-epoch-fence))
                 (gw    (create-weave-epistemic-gateway rtr cal backend: 'metal confirm-turns: 3 calibrated-fe-cap: 800))
                 (c3-h  (leanpoo-make-c3-graph
                          '(("BaseProto") ("ShannonChannelMixin" "BaseProto")
                            ("EpistemicEnvelopeMixin" "BaseProto")
                            ("WeaveParetoForestNode" "ShannonChannelMixin" "EpistemicEnvelopeMixin"))))
                 (fg    (create-weave-pareto-forest-governor
                          gw c3-graph: c3-h target-class: "WeaveParetoForestNode" obl-table: obl5)))
            (physical-elastic-moe-bind-model-weights!
              pst bank (model-prop ms 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (let* ((toks0 '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33))
                   (p0    (%prefill! ms sqs toks0))
                   (_pr   (%prefill! ms sqr toks0))
                   (_pf   (%prefill! ms sqf '(2 4 6 8)))
                   (poold (emuu-canonical-pool-create))
                   (_seed (router-preseed-peer-canonical-slabs! ars sqs poold '(2 0 1) tokens-per-block: tpb))
                   (h0    (make-f32vector hdim 0.72))
                   (h1-ls (let lp ((i 0) (acc '()))
                            (if (fx>= i hdim) (reverse acc) (lp (fx+ i 1) (cons (if (even? i) -0.88 0.91) acc)))))
                   (sig0  (router-compute-centered-spectral-sig256 h0))
                   (z0    (make-f32vector ldim 0.25))
                   (zg    (jepa-world-predict-next-latent jrt z0 2)))
              (weave-gateway-register-or-update-worker!
                gw (make-weave-worker-node 'w-alpha "tenant-p" #xBEEF 'hybrid-ssm-moe 1
                     '(1 2 3) '(1 2 3) (vector '(1 2) '(1 2)) sig0 0 8 #t))
              (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr ms (list->f32vector h1-ls)))
                           ((rw0 _rl0 rf0)  (forward-row-step! ms sqr p0 19 #f #t 0 nl #f)))
                (let* ((epi (make-weave-peer-handoff-endpoint
                              (make-weave-worker-node 'w-http-iso "tenant-p" #xBEEF 'hybrid-ssm-moe 1
                                '(203 201 202) '(201 202 203) e1 sig1 0 8 #t) ard poold #f md #f #f))
                       (req-mig
                         (hash ("weave_subturn_handoff"
                                (hash ("tenant_id" "tenant-p") ("domain_u64" #xBEEF)
                                      ("current_worker_id" "w-loc") ("source_arch_sort" "hybrid-ssm-moe")
                                      ("current_hidden" h1-ls) ("anchor_sig256" (u64vector->list sig0))
                                      ("subturn_tokens" 6) ("split_merkle_blks" '(201 202 203 204))
                                      ("continuation_tokens" '(19))))))
                       (brs (list (hash ("node_id" 0) ("parent_id" -1) ("draft_token" 12) ("action_code" 1) ("clause_id" 10))
                                  (hash ("node_id" 1) ("parent_id" 0) ("draft_token" 17) ("action_code" 2) ("clause_id" 10))))
                       (mk-a (lambda (aid)
                               (hash ("agent_id" aid) ("tenant_id" "tenant-p") ("domain_u64" #xBEEF)
                                     ("spine_digest" 901) ("plasticity_epoch" 1) ("dred_epoch" 1)
                                     ("subgoal_key" "paper-http-forest") ("clause_id" 10)
                                     ("seq" sqf) ("base_pos" 4) ("branches" brs)
                                     ("initial_latent" (f32vector->list z0))
                                     ("goal_latent" (f32vector->list zg)))))
                       (req-for
                         (hash ("weave_pareto_forest"
                                (hash ("agents" (list (mk-a "a1") (mk-a "a2") (mk-a "a3")))))))
                       (pyr1 (jepa-landmark-pyramid-build
                               jrt (list (jepa-make-subgoal-landmark jrt "paper-lm10" z0 clause-id: 10))))
                       (req-ret (hash ("weave_five_plane_retract" (hash ("culprit_clause_id" 10))))))
                  (let-values (((_t1 fin1 _w1 _p1 _s1 m1)
                                (execute-http-jepa-cluster-ingress!
                                  req-mig model: ms src-arena: ars base-seq: sqs base-pos: p0
                                  endogenous-router: rtr peer-endpoints: (list epi)))
                               ((_t2 fin2 w2 _p2 _s2 m2)
                                (execute-http-jepa-cluster-ingress!
                                  req-for model: ms base-seq: sqf base-pos: 4 forest-governor: fg))
                               ((_t3 fin3 w3 _p3 _s3 m3)
                                (execute-http-jepa-cluster-ingress!
                                  req-ret base-seq: sqf jepa-runtime: jrt calibrator: cal
                                  fence: fnc landmark-pyramid: pyr1)))
                    (set! hwf-gain (hash-ref m2 "forest_shannon_gain"))
                    (set! hwf-ok?
                      (and (equal? fin1 "stop")
                           (equal? (hash-ref m1 "continuation_tokens") (list rw0))
                           (equal? (hash-ref m1 "continuation_fnv64") (list rf0))
                           (fx= (hash-ref m1 "preempt_copied_bytes") 0)
                           (equal? fin2 "stop") (fx= w2 1)
                           (fx= (hash-ref m2 "coalesced_followers") 2)
                           (fx= (hash-ref m2 "cross_tenant_leaks") 0)
                           (equal? fin3 "retracted") (fx= w3 0)
                           (hash-ref m3 "five_plane_fenced")
                           (fx= (hash-ref m3 "zombie_entries_remaining") 0)))
                    (let ((hd (hash-ref m1 "hydrated_seq")))
                      (when (emmu-seq? hd) (emmu-seq-release-all! hd)))))))
            (for-each emmu-seq-release-all! (list sqs sqr sqf)))
          (for-each emmu-arena-destroy! (list ars ard))
          (for-each model-destroy! (list ms md)))))
    (values qse-ok? qse-gain hwf-ok? hwf-gain)))
