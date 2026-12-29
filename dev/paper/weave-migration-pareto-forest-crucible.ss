;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `Router.weave-handoff` (`Router x Runtime.Edvm` Physical Zero-Copy `Split-Merkle`
;;; Sub-Turn State Migration & Heterogeneous `Two-Sort` Cartridge Relay, `REQ-EDVM-35`)
;;; and `WEAVE x Server` Multi-Agent Quotient Speculative Forest & Quiescent 4D Pareto
;;; Telemetry Self-Tuner (`REQ-EDVM-36`) Paper Crucible (`< 400 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-handoff/objects
        :tao3k/kontinuum/router/weave-handoff/interface
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor)

(export run-live-weave-subturn-migration-and-pareto-forest-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%prefill-seq! m seq toks) => :fixnum
  (:- (let lp ((xs toks) (p 0))
        (if (null? xs) p
          (begin
            (forward-row-step! m seq p (car xs) #f #f 0 (model-n-layers m) #f)
            (lp (cdr xs) (fx+ p 1)))))
      :fixnum))

(def (run-live-weave-subturn-migration-and-pareto-forest-crucible)
  (dock-blind-interconnect-port-capability!)
  (let* ((dcap    (make-hermetic-host-block-device-capability))
         (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
         (wsm-ok? #f) (wsm-gain 1.0)
         (wpf-ok? #f) (wpf-gain 1.0))
    ;; 1. `Router.weave-handoff` (`REQ-EDVM-35`): Yuanxu ScopeContract + E_iso 0-ULP + E_univ 0-Wave
    (let* ((scope-ok? (eq? (.@ (validate RouterWeaveHandoffScopeType (.@ (.@ WeaveHandoff core) exports))
                               RouterWeavePhysicalHandoffProto.)
                           RouterWeavePhysicalHandoffProto.))
           (nl 2) (hdim 32) (nexp 6) (vsz 64) (tpb 4)
           (mk-m  (lambda ()
                    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 16 0 vsz tpb 20261701)))
           (ms    (mk-m)) (md (mk-m))
           (mgqa  (model-create-gqa-moe nl hdim 4 2 1 nexp 2 16 0 vsz tpb 20261702))
           (bpb   (max 1024 (model-kv-block-bytes ms)))
           (ars   (emmu-arena-create 28 bpb))
           (ard   (emmu-arena-create 28 bpb))
           (arg   (emmu-arena-create 20 (max 1024 (model-kv-block-bytes mgqa))))
           (ssmb  (max 512 (* nl (max 64 (model-ssm-snapshot-bytes ms))))))
      (emmu-arena-attach-ssm-pool! ars 12 ssmb)
      (emmu-arena-attach-ssm-pool! ard 12 ssmb)
      (let* ((sqs   (emmu-seq-create ars 12))
             (sqg   (emmu-seq-create arg 12))
             (mfs   (attach-edvm-manifold! sqs (create-edvm-seq-manifold 48 nl)))
             (mfg   (attach-edvm-manifold! sqg (create-edvm-seq-manifold 48 nl)))
             (spg   (sgpt-plasticity-runtime-create hdim 4))
             (feds  (epistemic-federation-runtime-create #x1111 101 vsz #x55aa))
             (fedg  (epistemic-federation-runtime-create #x2222 202 vsz #x55aa sgpt-runtime: spg))
             (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 4 expert-bytes: 65536))
             (_bm   (edvm-manifold-set-moe-residency-bank! mfs bank))
             (rtr   (create-endogenous-substrate-router bank seq-manifold: mfs))
             (p0    (%prefill-seq! ms sqs '(3 5 7 9 11 13 15 17 19 21 23 25 27 29 31 33)))
             (poold (emuu-canonical-pool-create))
             (_seed (router-preseed-peer-canonical-slabs! ars sqs poold '(2 0 1) tokens-per-block: tpb))
             (h0    (make-f32vector hdim 0.70))
             (h1    (let ((v (make-f32vector hdim 0.0)))
                      (let lp ((i 0))
                        (when (fx< i hdim) (f32vector-set! v i (if (even? i) -0.86 0.89)) (lp (fx+ i 1)))) v))
             (sig0  (router-compute-centered-spectral-sig256 h0)))
        (let-values (((e1 sig1 _h _d) (router-infer-endogenous-experts rtr ms h1))
                     ((rec-ok? _p _c) (router-recertify-weave-handoff-policy! obl5 240 350)))
          (let* ((epl  (make-weave-peer-handoff-endpoint
                         (make-weave-worker-node 'w-loc "tenant-p" #xBEEF 'hybrid-ssm-moe 1
                           '(301) '(301) (vector '() '()) sig0 2 8 #t) ars #f feds ms #f mfs))
                 (epi  (make-weave-peer-handoff-endpoint
                         (make-weave-worker-node 'w-iso "tenant-p" #xBEEF 'hybrid-ssm-moe 1
                           '(303 301 302) '(301 302 303) e1 sig1 0 8 #t) ard poold #f md #f #f))
                 (epg  (make-weave-peer-handoff-endpoint
                         (make-weave-worker-node 'w-gqa "tenant-p" #xBEEF 'gqa-moe 1
                           '() '() e1 sig1 0 8 #t) arg #f fedg mgqa spg mfg))
                 (riso (router-execute-subturn-weave-physical-handoff!
                         rtr ms ars sqs h1 sig0 8 (list epl epi)
                         piece-text: "亚轮次谱漂移触发远端零拷贝非前缀迁移。"
                         current-worker-id: 'w-loc weave-tenant-id: "tenant-p" weave-domain-u64: #xBEEF
                         source-arch-sort: 'hybrid-ssm-moe model-epoch: 1 plasticity-epoch: 1
                         split-merkle-blks: '(302 303 301 304)))
                 (sqd  (router-weave-subturn-handoff-receipt-hydrated-seq riso)))
            (let-values (((ts0 _ls0 fs0) (forward-row-step! ms sqs p0 37 #f #t 0 nl #f))
                         ((td0 _ld0 fd0) (forward-row-step! md sqd p0 37 #f #t 0 nl #f)))
              (let-values (((ts1 _ls1 fs1) (forward-row-step! ms sqs (fx+ p0 1) ts0 #f #t 0 nl #f))
                           ((td1 _ld1 fd1) (forward-row-step! md sqd (fx+ p0 1) td0 #f #t 0 nl #f)))
                (let ((rhet (router-execute-subturn-weave-physical-handoff!
                              rtr ms ars sqs h1 sig0 8 (list epl epg)
                              piece-text: "Heterogeneous GQA-MoE peer E_univ zero-wave relay."
                              clause-id: 2 current-worker-id: 'w-loc weave-tenant-id: "tenant-p" weave-domain-u64: #xBEEF
                              source-arch-sort: 'hybrid-ssm-moe model-epoch: 1 tx-federation-rt: feds
                              cartridge-query-pos: (fx+ p0 2) cartridge-query-tok: 21)))
                  (set! wsm-gain (router-weave-subturn-handoff-receipt-shannon-handoff-gain riso))
                  (set! wsm-ok?
                    (and scope-ok? rec-ok?
                         (router-weave-subturn-handoff-receipt-admitted? riso)
                         (router-weave-subturn-handoff-receipt-hydrated-bit-identical? riso)
                         (fx= (router-weave-subturn-handoff-receipt-preempt-copied-bytes riso) 0)
                         (router-weave-subturn-handoff-receipt-meets-interactive-slo? riso)
                         (fx= ts0 td0) (= fs0 fd0) (fx= ts1 td1) (= fs1 fd1)
                         (router-weave-subturn-handoff-receipt-admitted? rhet)
                         (router-weave-subturn-handoff-receipt-cross-arch-iso-blocked? rhet)
                         (graduated-peer-mount-receipt-mounted-zero-gpu?
                           (router-weave-subturn-handoff-receipt-graduated-mount-receipt rhet))))
                  (when (emmu-seq? sqd) (emmu-seq-release-all! sqd)))))))
        (epistemic-federation-runtime-close! feds)
        (epistemic-federation-runtime-close! fedg)
        (for-each emmu-seq-release-all! (list sqs sqg)))
      (for-each emmu-arena-destroy! (list ars ard arg))
      (for-each model-destroy! (list ms md mgqa)))
    ;; 2. `WEAVE x Server` Multi-Agent Quotient Forest & Quiescent 4D Pareto Governor (`REQ-EDVM-36`)
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((nl 2) (hdim 32) (moed 16) (nexp 4) (vsz 64) (ldim 16)
               (m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz 4 20261751))
               (peng (create-jepa-ascent-provenance-engine))
               (jrt  (create-jepa-world-runtime ldim 4 provenance-engine: peng))
               (cal  (create-online-jepa-epistemic-calibrator jrt ldim rank: 4))
               (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3 expert-bytes: (* 3 hdim moed 4)))
               (pst  (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2 backing-path: "mem://paper-wpf.bin"))
               (rtr  (create-endogenous-substrate-router bank))
               (ar   (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
               (sig0 (make-u64vector 4 #x7788))
               (z0   (make-f32vector ldim 0.25))
               (zg   (jepa-world-predict-next-latent jrt z0 2))
               (gw   (create-weave-epistemic-gateway rtr cal backend: 'metal confirm-turns: 3 calibrated-fe-cap: 800))
               (c3-h (leanpoo-make-c3-graph
                       '(("BaseProto") ("ShannonChannelMixin" "BaseProto")
                         ("EpistemicEnvelopeMixin" "BaseProto")
                         ("WeaveParetoForestNode" "ShannonChannelMixin" "EpistemicEnvelopeMixin"))))
               (fg   (create-weave-pareto-forest-governor gw c3-graph: c3-h obl-table: obl5)))
          (when (not (fx= (model-ssm-decoupled m) 0))
            (emmu-arena-attach-ssm-pool! ar 24 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
          (physical-elastic-moe-bind-model-weights!
            pst bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          (weave-gateway-register-or-update-worker!
            gw (make-weave-worker-node 'w-a "tenant-a" #xBEEF 'hybrid-ssm-moe 1 '(1 2) '(1 2) (vector '(1) '(1)) sig0 0 8 #t))
          (weave-gateway-register-or-update-worker!
            gw (make-weave-worker-node 'w-b "tenant-b" #xCAFE 'hybrid-ssm-moe 1 '(1 2) '(1 2) (vector '(1) '(1)) sig0 0 8 #t))
          (let ((so (emmu-seq-create ar 12)) (sa (emmu-seq-create ar 12)) (sb (emmu-seq-create ar 12)))
            (for-each (lambda (sq)
                        (edvm-manifold-set-moe-residency-bank!
                          (attach-edvm-manifold! sq (create-edvm-seq-manifold 48 nl)) bank)
                        (%prefill-seq! m sq '(2 4 6 8)))
                      (list so sa sb))
            (let-values (((w0 _l0 f0) (forward-row-step! m so 4 12 #f #t 0 nl #f)))
              (let-values (((w1 _l1 f1) (forward-row-step! m so 5 w0 #f #t 0 nl #f)))
                (let* ((tree (list (make-speculative-tree-node 0 -1 12 1 10 0 #f)
                                   (make-speculative-tree-node 1 0 (fxmodulo (fx+ w0 5) vsz) 4 10 0 #f)
                                   (make-speculative-tree-node 2 0 w0 2 10 0 #f)))
                       (mkr  (lambda (aid tid dom sq)
                               (make-weave-forest-agent-request
                                 aid tid dom 901 1 1 'shared-subgoal 10 sq 4 '(1 2)
                                 '(2 4) "多智能体商空间投机树单飞聚簇。" tree z0 zg #f 2)))
                       (brc  (weave-forest-serve-multi-agent-batch!
                               fg m (list (mkr 'a1 "tenant-a" #xBEEF sa)
                                          (mkr 'a2 "tenant-a" #xBEEF sa)
                                          (mkr 'a3 "tenant-a" #xBEEF sa)
                                          (mkr 'a4 "tenant-a" #xBEEF sa)
                                          (mkr 'b1 "tenant-b" #xCAFE sb))))
                       (vg   (make-evolution-cost-vector #t 900 262144 14000 60))
                       (vr   (make-evolution-cost-vector #t 700 262144 14000 85)))
                  (pareto-governor-enter-wave! (weave-pareto-forest-governor-pareto-gov fg))
                  (let ((vmid (weave-pareto-propose-quiescent-self-tune! fg 'mid vg new-calibrated-fe-cap: 520)))
                    (pareto-governor-exit-wave! (weave-pareto-forest-governor-pareto-gov fg))
                    (let ((vreg (weave-pareto-propose-quiescent-self-tune! fg 'reg vr new-calibrated-fe-cap: 520))
                          (vok  (weave-pareto-propose-quiescent-self-tune! fg 'ok  vg new-calibrated-fe-cap: 520)))
                      (set! wpf-gain (weave-forest-batch-receipt-forest-shannon-gain brc))
                      (set! wpf-ok?
                        (and (fx= (weave-forest-batch-receipt-admitted-agents brc) 5)
                             (fx= (weave-forest-batch-receipt-tenant-partitions brc) 2)
                             (fx= (weave-forest-batch-receipt-leader-superwaves brc) 2)
                             (fx= (weave-forest-batch-receipt-coalesced-follower-agents brc) 3)
                             (fx= (weave-forest-batch-receipt-cross-tenant-leaks brc) 0)
                             (fx= (weave-forest-batch-receipt-linear-dma-double-frees brc) 0)
                             (andmap (lambda (p)
                                       (and (equal? (weave-closed-loop-turn-receipt-accepted-tokens (cdr p))
                                                    (list w0 w1))
                                            (equal? (weave-closed-loop-turn-receipt-accepted-logits-fnv64 (cdr p))
                                                    (list f0 f1))))
                                     (weave-forest-batch-receipt-agent-turn-receipts brc))
                             (not (pareto-evolution-verdict-admitted? vmid))
                             (not (pareto-evolution-verdict-admitted? vreg))
                             (pareto-evolution-verdict-admitted? vok)
                             (fx= (pareto-evolution-verdict-proof-marshaled-bytes vok) 0)
                             (fx= (weave-epistemic-gateway-calibrated-fe-cap gw) 520))))))))
            (for-each emmu-seq-release-all! (list so sa sb)))
          (physical-elastic-moe-store-close! pst)
          (emmu-arena-destroy! ar)
          (model-destroy! m))))
    (values wsm-ok? wsm-gain wpf-ok? wpf-gain)))
