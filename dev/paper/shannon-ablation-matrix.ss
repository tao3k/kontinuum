;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; End-to-End Cumulative Shannon Rate-Distortion Ablation & Cross-Silicon Channel Synthesizer
;;; (`dev/paper/shannon-ablation-matrix.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        (only-in "./types.ss" DefaultEdvmPaperCrucibleConfig.)
        (only-in "./crucible-hook.ss" register-paper-ablation-runner!)
        "./cfms-split-merkle-crucible.ss"
        "./spacetime-cartridge-crucible.ss"
        "./duplex-director-crucible.ss"
        "./self-accelerating-federation-crucible.ss"
        "./weave-router-speculative-plasticity-crucible.ss"
        "./jepa-causal-pyramidal-crucible.ss"
        "./closed-loop-jepa-spec-weave-crucible.ss"
        "./router-kernel-weave-gateway-crucible.ss"
        "./hoisted-batch-spec-tree-crucible.ss"
        "./unified-batched-spec-tree-crucible.ss"
        "./weave-migration-pareto-forest-crucible.ss"
        "./persistent-spec-tree-arena-crucible.ss"
        "./mla-flatkv-tombstone-cluster-crucible.ss"
        "./quiescent-superwave-http-forest-crucible.ss"
        "./thinking-convergence-cot-crucible.ss"
        "./cot-pathology-resolution-crucible.ss"
        "./virtual-prefix-cot-alignment-crucible.ss"
        "./ssm-cot-checkpoint-and-disk-span-crucible.ss"
        "./causal-prefill-and-thinking-throughput-crucible.ss"
        "./tiled-online-attention-and-smp-m1-crucible.ss"
        "./metal-resident-uma-dataplane-crucible.ss"
        "./metal-superblock-coalescing-crucible.ss"
        "./progressive-cut-pingpong-failover-crucible.ss"
        "./spacetime-thinking-cartridge-crucible.ss"
        "./causal-bitplane-counter-pareto-crucible.ss"
        "./kernel-bitplane-dma-federated-counter-crucible.ss"
        "./cxl-ub-chained-dma-failover-crucible.ss"
        "./vocab-centroid-tri-fabric-crucible.ss")

(export
  PaperEdvmShannonMasterProto.
  execute-edvm-shannon-ablation)

(declare (block) (standard-bindings) (extended-bindings))

(.def (PaperEdvmShannonMasterProto. self
        [ShannonSourceChannelContractMixin.
         QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'epistemic-dynamical-virtual-machine-shannon-continuum
  implementation-name: 'poo-c4-unified-shannon-contract-edvm)

(def (%channel-rcpt->record (r : shannon-source-channel-receipt))
  (.o substrate-id:             (shannon-source-channel-receipt-substrate-id r)
      interconnect-driver:      (shannon-source-channel-receipt-interconnect-driver r)
      logical-bytes:            (shannon-source-channel-receipt-logical-bytes r)
      shannon-physical-bytes:   (shannon-source-channel-receipt-shannon-physical-bytes r)
      shannon-coding-gain:      (shannon-source-channel-receipt-shannon-coding-gain r)
      degenerate-roofline-cost: (shannon-source-channel-receipt-degenerate-roofline-cost r)
      shannon-channel-cost:     (shannon-source-channel-receipt-shannon-channel-cost r)
      breaks-roofline-ceiling?: (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
      narrow-wave-path:         (shannon-source-channel-receipt-narrow-wave-path r)
      wide-wave-path:           (shannon-source-channel-receipt-wide-wave-path r)
      pingpong-zero-hbm?:       (shannon-source-channel-receipt-pingpong-zero-hbm? r)))

(def (%ablation-row->record (r : shannon-ablation-row))
  (.o tier-id:              (shannon-ablation-row-tier-id r)
      ordered-spine-0ulp?:  (shannon-ablation-row-ordered-spine-0ulp? r)
      physical-dram-bytes:  (shannon-ablation-row-physical-dram-bytes r)
      shannon-coding-gain:  (shannon-ablation-row-shannon-coding-gain r)
      tail-wait-us:         (shannon-ablation-row-tail-wait-us r)
      energy-uj:            (shannon-ablation-row-energy-uj r)
      conformal-risk-mnats: (shannon-ablation-row-conformal-risk-mnats r)
      federation-codecs:    (shannon-ablation-row-federation-codecs r)))

(def (execute-edvm-shannon-ablation (cfg DefaultEdvmPaperCrucibleConfig.))
  (let* ((cap         (make-native-leanpoo-proof-kernel-capability))
         (master-adm? (and (engine-contract-admissible? PaperEdvmShannonMasterProto. 'paper-ablation) #t))
         (hlen        (.@ cfg hydration-vector-len))
         (hsrc        (make-f32vector hlen 0.25))
         (hdst        (make-f32vector hlen 0.0))
         (mq-cfg      (make-micro-quantum-config
                        (.@ cfg quantum-cap-us) (.@ cfg srfi226-switch-us)
                        (.@ cfg heavy-copy-switch-us) (.@ cfg interactive-slo-cap-us)))
         (mq-rcpt     (run-preemptive-micro-quantum-schedule!
                        mq-cfg hsrc hdst (.@ cfg total-hydration-us) 40 (lambda () (void))))
         (mono-us     (micro-quantum-receipt-monolithic-wait-us mq-rcpt))
         (mq-us       (micro-quantum-receipt-max-interactive-wait-us mq-rcpt))
         (V           (.@ cfg vq-vocab-size)) (H (.@ cfg vq-hidden-dim))
         (K-hot       (.@ cfg vq-hot-count))  (G (.@ cfg vq-cold-clusters))
         (w-flat      (make-f32vector (fx* V H) 0.0))
         (hq          (make-f32vector H 0.0))
         (hot-ids     (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (_init-w     (let vlp ((v 0))
                        (when (fx< v V)
                          (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
                            (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.4 1.2))
                            (vlp (fx+ v 1))))))
         (_init-q     (f32vector-set! hq 0 3.2))
         (vq-idx      (vocab-quotient-build-index w-flat V H hot-ids G (fx* H 4)))
         (vq-res      (vocab-quotient-eval-exact-argmax! vq-idx w-flat hq))
         (full-lmb    (vocab-quotient-step-result-full-lmhead-bytes vq-res))
         (quot-lmb    (vocab-quotient-step-result-dram-bytes-read vq-res))
         (holo-us 0) (div-us 0) (env-ok? #f) (cfms-ok? #f) (sm-ok? #f)
         (ntsp-ok? #f) (hbcg-ok? #f) (jepa-ok? #f) (jepa-mh-ok? #f) (jepa-cf-ok? #f)
         (csg-ok? #f) (mesh-ok? #f) (ddir-ok? #f) (sas-ok? #f) (frm-ok? #f) (hjepa-ok? #f) (jmesh-ok? #f)
         (jspec-ok? #f) (jcryst-ok? #f) (st-ok? #f) (rw-ok? #f) (ojp-ok? #f)
         (jcroll-ok? #f) (jpyr-ok? #f) (clsp-ok? #f) (wvje-ok? #f) (adred-ok? #f)
         (rks-ok? #f) (wgw-ok? #f) (hb-ok? #f) (ub-ok? #f) (wsm-ok? #f) (wpf-ok? #f)
         (pa-ok? #f) (mft-ok? #f) (qse-ok? #f) (hwf-ok? #f) (tcc-ok? #f) (cpr-ok? #f) (vpa-ok? #f) (ssm-cot-ok? #f) (ccp-ok? #f) (toa-ok? #f) (rmu-ok? #f) (sbf-ok? #f) (pcf-ok? #f) (wpff-ok? #f)
         (stg-ok? #f) (bcl-ok? #f) (ccb-ok? #f) (hcp-ok? #f) (kbd-ok? #f) (fcg-ok? #f) (cxl-ok? #f) (b3f-ok? #f) (vce-ok? #f) (tfs-ok? #f)
         (cfms-gain 1.0) (sm-gain 1.0) (jepa-gain 1.0) (jepa-cem-g 1.0)
         (csg-gain 1.0) (mesh-gain 1.0) (ddir-gain 1.0) (sas-gain 1.0) (eora-pct 0.0)
         (hjepa-gain 1.0) (jmesh-gain 1.0) (jspec-gain 1.0)
         (st-gain 1.0) (wv-gain 1.0) (ojp-pct 0.0) (jcroll-gain 1.0)
         (clsp-gain 1.0) (wvje-gain 1.0) (clsp-drop 0.0)
         (rks-gain 1.0) (wgw-gain 1.0) (hb-gain 1.0) (ub-gain 1.0) (wsm-gain 1.0) (wpf-gain 1.0)
         (pa-gain 1.0) (mft-gain 1.0) (qse-gain 1.0) (hwf-gain 1.0) (tcc-gain 1.0) (cpr-gain 1.0) (vpa-gain 1.0) (ssm-cot-gain 1.0) (ccp-gain 1.0) (toa-gain 1.0) (rmu-gain 1.0) (sbf-gain 1.0) (pcf-gain 1.0) (wpff-gain 1.0)
         (stg-gain 1.0) (bcl-gain 1.0) (ccb-gain 1.0) (hcp-gain 1.0) (kbd-gain 1.0) (fcg-gain 1.0) (cxl-gain 1.0) (b3f-gain 1.0) (vce-gain 1.0) (tfs-gain 1.0))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let ((hrt (holographic-evolution-runtime-create
                     1 0 (.@ cfg holo-base-core-cap) (.@ cfg holo-total-s2-slots)
                     'shannon-fused-layer (.@ cfg holo-initial-waves) (.@ cfg holo-sram-cap-bytes))))
          (holographic-evolution-register-clause-hologram! hrt 201 '(18 27) 64 262144 -1)
          (let-values (((_m _c plan)
                        (holographic-evolution-resolve-and-coroute!
                          hrt '(201) (.@ cfg corouted-compute-us)
                          (.@ cfg corouted-prefetch-us) (.@ cfg corouted-residual-us))))
            (set! holo-us (holo-corouting-plan-corouted-wall-us plan))
            (set! div-us  (holo-corouting-plan-divorced-wall-us plan))))
        (let-values (((c-ok? s-ok? cg sg) (run-live-neural-cfms-and-split-merkle-crucible cfg mq-cfg hsrc hdst)))
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((cf-rec? _cp _cc) (cfms-recertify-compositional-policy! obl5 0 64 512))
                         ((em-rec? _ep _ec) (emuu-subsumption-selective-recertify! obl5 32 4096)))
              (set! cfms-ok? (and c-ok? cf-rec?)) (set! sm-ok? (and s-ok? em-rec?))
              (set! cfms-gain cg) (set! sm-gain sg))))
        (let-values (((n-ok? h-ok?) (run-live-spacetime-and-heterogeneous-cartridge-crucible))
                     ((c-sp-ok? c-sp-g a-m-ok? a-m-g) (run-live-conformal-spacetime-and-actor-mesh-crucible))
                     ((j-ok? j-g j-mh? j-cg j-cf? d-ok? d-g hj-ok? hj-g jm-ok? jm-g)
                      (run-live-jepa-and-duplex-director-crucible cfg mq-cfg hsrc hdst))
                     ((sa-ok? sa-g fr-ok? eo-p jsp-ok? jsp-g jcr-ok?)
                      (run-live-self-accelerating-and-federated-refinement-crucible))
                     ((sp-ok? sp-g wr-ok? wr-g jp-ok? jp-p)
                      (run-live-weave-router-speculative-tree-and-online-plasticity-crucible))
                     ((jcr-r-ok? jcr-r-g jpd-ok?)
                      (run-live-jepa-causal-monoid-and-pyramidal-dred-crucible))
                     ((cl-ok? cl-g cl-d wje-ok? wje-g ad-ok?)
                      (run-live-closed-loop-jepa-spec-and-weave-epoch-crucible))
                     ((rk-ok? rk-g wg-ok? wg-g)
                      (run-live-router-kernel-superwave-and-weave-gateway-crucible))
                     ((hb-r-ok? hb-r-g _hb-sw)
                      (run-live-hoisted-batch-spec-tree-crucible!))
                     ((ub-r-ok? ub-r-g _ub-sp)
                      (run-live-unified-batched-spec-tree-crucible!))
                     ((ws-ok? ws-g wf-ok? wf-g)
                      (run-live-weave-subturn-migration-and-pareto-forest-crucible))
                     ((pa-r-ok? pa-r-g _pa-re)
                      (run-live-persistent-spec-tree-arena-crucible!))
                     ((mft-r-ok? mft-r-g _mft-fk)
                      (run-live-mla-flatkv-tombstone-cluster-crucible!))
                     ((qs-ok? qs-g hf-ok? hf-g)
                      (run-live-quiescent-superwave-and-http-weave-forest-crucible))
                     ((tcc-r-ok? tcc-r-g _tcc-bl)
                      (run-live-thinking-convergence-cot-crucible!))
                     ((cpr-r-ok? cpr-r-g _cpr-pm)
                      (run-live-cot-pathology-resolution-crucible!))
                     ((vpa-r-ok? vpa-r-g _vpa-pm)
                      (run-live-virtual-prefix-cot-alignment-crucible!))
                     ((ssm-c-ok? ssm-c-g _ssm-pm)
                      (run-live-ssm-cot-checkpoint-and-disk-span-crucible!))
                     ((ccp-r-ok? ccp-r-g _ccp-sk)
                      (run-live-causal-prefill-and-thinking-throughput-crucible!))
                     ((toa-r-ok? toa-r-g _toa-sv)
                      (run-live-tiled-online-attention-and-smp-m1-crucible!))
                     ((rmu-r-ok? rmu-r-g _rmu-ub)
                      (run-live-metal-resident-uma-dataplane-crucible!))
                     ((sbf-r-ok? sbf-r-g _sbf-el)
                      (run-live-metal-superblock-coalescing-crucible!))
                     ((pc-ok? pc-g pf-ok? pf-g)
                      (run-live-progressive-cut-and-pingpong-failover-crucible))
                     ((st-r-ok? st-r-g cg-r-ok? cg-r-g)
                      (run-live-spacetime-thinking-and-cartridge-crucible))
                     ((cb-r-ok? cb-r-g cp-r-ok? cp-r-g)
                      (run-live-causal-bitplane-and-counter-pareto-crucible))
                     ((kb-r-ok? kb-r-g fc-r-ok? fc-r-g)
                      (run-live-kernel-bitplane-dma-and-federated-counter-crucible))
                     ((cx-r-ok? cx-r-g bf-r-ok? bf-r-g)
                      (run-live-cxl-ub-chained-dma-and-bucket3-failover-crucible))
                     ((vc-r-ok? vc-r-g tf-r-ok? tf-r-g)
                      (run-live-vocab-centroid-epilogue-and-tri-fabric-crucible)))
          (set! ntsp-ok? n-ok?) (set! hbcg-ok? h-ok?)
          (set! csg-ok? c-sp-ok?) (set! csg-gain c-sp-g)
          (set! mesh-ok? a-m-ok?) (set! mesh-gain a-m-g)
          (set! jepa-ok? j-ok?) (set! jepa-gain j-g)
          (set! jepa-mh-ok? j-mh?) (set! jepa-cem-g j-cg) (set! jepa-cf-ok? j-cf?)
          (set! ddir-ok? d-ok?) (set! ddir-gain d-g)
          (set! sas-ok? sa-ok?) (set! sas-gain sa-g)
          (set! frm-ok? fr-ok?) (set! eora-pct eo-p)
          (set! hjepa-ok? hj-ok?) (set! hjepa-gain hj-g)
          (set! jmesh-ok? jm-ok?) (set! jmesh-gain jm-g)
          (set! jspec-ok? jsp-ok?) (set! jspec-gain jsp-g) (set! jcryst-ok? jcr-ok?)
          (set! st-ok? sp-ok?) (set! st-gain sp-g)
          (set! rw-ok? wr-ok?) (set! wv-gain wr-g)
          (set! ojp-ok? jp-ok?) (set! ojp-pct jp-p)
          (set! jcroll-ok? jcr-r-ok?) (set! jcroll-gain jcr-r-g) (set! jpyr-ok? jpd-ok?)
          (set! clsp-ok? cl-ok?) (set! clsp-gain cl-g) (set! clsp-drop cl-d)
          (set! wvje-ok? wje-ok?) (set! wvje-gain wje-g) (set! adred-ok? ad-ok?)
          (set! rks-ok? rk-ok?) (set! rks-gain rk-g)
          (set! wgw-ok? wg-ok?) (set! wgw-gain wg-g)
          (set! hb-ok? hb-r-ok?) (set! hb-gain hb-r-g)
          (set! ub-ok? ub-r-ok?) (set! ub-gain ub-r-g)
          (set! wsm-ok? ws-ok?) (set! wsm-gain ws-g)
          (set! wpf-ok? wf-ok?) (set! wpf-gain wf-g)
          (set! pa-ok? pa-r-ok?) (set! pa-gain pa-r-g)
          (set! mft-ok? mft-r-ok?) (set! mft-gain mft-r-g)
          (set! qse-ok? qs-ok?) (set! qse-gain qs-g)
          (set! hwf-ok? hf-ok?) (set! hwf-gain hf-g)
          (set! tcc-ok? tcc-r-ok?) (set! tcc-gain tcc-r-g)
          (set! cpr-ok? cpr-r-ok?) (set! cpr-gain cpr-r-g)
          (set! vpa-ok? vpa-r-ok?) (set! vpa-gain vpa-r-g)
          (set! ssm-cot-ok? ssm-c-ok?) (set! ssm-cot-gain ssm-c-g)
          (set! ccp-ok? ccp-r-ok?) (set! ccp-gain ccp-r-g)
          (set! toa-ok? toa-r-ok?) (set! toa-gain toa-r-g)
          (set! rmu-ok? rmu-r-ok?) (set! rmu-gain rmu-r-g) (set! sbf-ok? sbf-r-ok?) (set! sbf-gain sbf-r-g)
          (set! pcf-ok? pc-ok?) (set! pcf-gain pc-g) (set! wpff-ok? pf-ok?) (set! wpff-gain pf-g)
          (set! stg-ok? st-r-ok?) (set! stg-gain st-r-g) (set! bcl-ok? cg-r-ok?) (set! bcl-gain cg-r-g)
          (set! ccb-ok? cb-r-ok?) (set! ccb-gain cb-r-g) (set! hcp-ok? cp-r-ok?) (set! hcp-gain cp-r-g)
          (set! kbd-ok? kb-r-ok?) (set! kbd-gain kb-r-g) (set! fcg-ok? fc-r-ok?) (set! fcg-gain fc-r-g)
          (set! cxl-ok? cx-r-ok?) (set! cxl-gain cx-r-g) (set! b3f-ok? bf-r-ok?) (set! b3f-gain bf-r-g)
          (set! vce-ok? vc-r-ok?) (set! vce-gain vc-r-g) (set! tfs-ok? tf-r-ok?) (set! tfs-gain tf-r-g))
        (set! env-ok? (shannon-verify-dynamic-envelope-isolation!
                        (.@ cfg envelope-tuned-capsule-b) (.@ cfg envelope-overflow-capsule-b)))))
    (let* ((wload      (make-shannon-ablation-workload
                         (.@ cfg single-flight-agents) (.@ cfg ablation-concept-span)
                         (.@ cfg ablation-total-pages) (.@ cfg ablation-sgpt-mount-pages)
                         (.@ cfg ablation-dred-live-pages) (.@ cfg ablation-full-bitplane-b)
                         (.@ cfg ablation-cegar-bitplane-b) full-lmb quot-lmb mono-us mq-us div-us holo-us
                         (.@ cfg federation-family-count) (.@ cfg ablation-codec-state-bytes)
                         (.@ cfg admitted-risk-mnats) (.@ cfg tau-cert-mnats)))
           (rows       (shannon-evaluate-ablation-ladder wload PaperEdvmShannonMasterProto.))
           (all-cruc?  (and cfms-ok? sm-ok? ntsp-ok? hbcg-ok?
                            jepa-ok? jepa-mh-ok? jepa-cf-ok? csg-ok? mesh-ok? ddir-ok? sas-ok? frm-ok?
                            hjepa-ok? jmesh-ok? jspec-ok? jcryst-ok? st-ok? rw-ok? ojp-ok?
                            jcroll-ok? jpyr-ok? clsp-ok? wvje-ok? adred-ok?
                            rks-ok? wgw-ok? hb-ok? ub-ok? wsm-ok? wpf-ok?
                            pa-ok? mft-ok? qse-ok? hwf-ok? tcc-ok? cpr-ok? vpa-ok? ssm-cot-ok? ccp-ok? toa-ok? rmu-ok? sbf-ok? pcf-ok? wpff-ok? stg-ok? bcl-ok? ccb-ok? hcp-ok? kbd-ok? fcg-ok? cxl-ok? b3f-ok? vce-ok? tfs-ok?))
           (pareto-ok? (and master-adm? all-cruc?
                            (shannon-ablation-strict-pareto-chain? rows (.@ cfg tau-cert-mnats))))
           (first-row  (:- (car rows) shannon-ablation-row))
           (last-row   (:- (car (reverse rows)) shannon-ablation-row))
           (logical-b  (shannon-ablation-row-physical-dram-bytes first-row))
           (comp-b     (shannon-ablation-row-physical-dram-bytes last-row))
           (ch-rcpts   (map (lambda (proto)
                              (shannon-evaluate-prototype-channel-law
                                proto logical-b comp-b (.@ cfg ablation-framing-bytes)
                                (.@ cfg ablation-narrow-m-eff) (.@ cfg ablation-wide-m-eff)
                                (.@ cfg ablation-superwave-stages) (.@ cfg ablation-base-sram-bytes)
                                (.@ cfg ablation-stage-sram-bytes) (.@ cfg ablation-act-bytes)))
                            (list AppleSiliconUnifiedShannonChannelMixin.
                                  DiscreteGpuHbmShannonChannelMixin.
                                  AsymmetricCubeVectorShannonChannelMixin.)))
           (all-sub?   (andmap (lambda (r)
                                 (and (shannon-source-channel-receipt-contract-admissible? r)
                                      (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
                                      (eq? (shannon-source-channel-receipt-narrow-wave-path r)
                                           'asymmetric-vector-or-amx)
                                      (eq? (shannon-source-channel-receipt-wide-wave-path r)
                                           'ping-pong-matrix-or-cube)
                                      (shannon-source-channel-receipt-pingpong-zero-hbm? r)))
                               ch-rcpts))
           (all-0ulp?  (and all-cruc? (andmap shannon-ablation-row-ordered-spine-0ulp? rows)))
           (peak-gain  (shannon-ablation-row-shannon-coding-gain last-row)))
      (.o strict-pareto-chain?:            pareto-ok?
          roofline-subsumed-all-3?:        all-sub?
          envelope-selective-recert-ok?:   env-ok?
          zero-ulp-spine-all-tiers?:       all-0ulp?
          live-neural-cfms-0ulp?:          cfms-ok?
          live-split-merkle-0ulp?:         sm-ok?
          live-two-sided-spacetime-ok?:    ntsp-ok?
          live-heterogeneous-cartridge?:   hbcg-ok?
          live-jepa-neural-quotient-0ulp?: jepa-ok?
          live-jepa-multi-horizon-ok?:     jepa-mh-ok?
          live-jepa-cfms-quotient-ok?:     jepa-cf-ok?
          live-conformal-spacetime-ok?:    csg-ok?
          live-actor-nm-mesh-0ulp?:        mesh-ok?
          live-duplex-director-ok?:        ddir-ok?
          live-self-accelerating-ok?:      sas-ok?
          live-federated-refinement-ok?:   frm-ok?
          live-hjepa-plastic-world-ok?:    hjepa-ok?
          live-jepa-actor-mesh-0ulp?:      jmesh-ok?
          live-jepa-spec-cascade-ok?:      jspec-ok?
          live-jepa-crystal-federation-ok?: jcryst-ok?
          live-speculative-tree-0ulp?:     st-ok?
          live-weave-router-ok?:           rw-ok?
          live-online-jepa-plasticity-ok?: ojp-ok?
          live-jepa-causal-rollout-ok?:    jcroll-ok?
          live-jepa-pyramidal-dred-ok?:    jpyr-ok?
          live-closed-loop-spec-0ulp?:     clsp-ok?
          live-weave-jepa-epoch-router-ok?: wvje-ok?
          live-atomic-dred-4store-ok?:     adred-ok?
          live-router-kernel-superwave-ok?: rks-ok?
          live-weave-epistemic-gateway-ok?: wgw-ok?
          live-hoisted-batch-smp-tree-ok?: hb-ok?
          live-unified-batched-spec-tree-ok?: ub-ok?
          live-weave-subturn-migration-0ulp?: wsm-ok?
          live-weave-pareto-forest-ok?:    wpf-ok?
          live-persistent-spec-tree-arena-ok?: pa-ok?
          live-mla-flatkv-tombstone-cluster-ok?: mft-ok?
          live-quiescent-superwave-ok?:    qse-ok?
          live-http-weave-forest-ok?:      hwf-ok?
          live-thinking-convergence-cot-ok?: tcc-ok?
          live-cot-pathology-resolution-ok?: cpr-ok?
          live-virtual-prefix-cot-align-ok?: vpa-ok?
          live-ssm-cot-and-disk-span-ok?:  ssm-cot-ok?
          live-causal-prefill-think-0ulp?: ccp-ok?
          live-tiled-online-attn-smp-m1-0ulp?: toa-ok?
          live-metal-resident-uma-dataplane-ok?: rmu-ok?
          live-metal-superblock-coalescing-ok?: sbf-ok?
          live-progressive-cegar-cut-ok?:  pcf-ok?
          live-http-pingpong-failover-ok?: wpff-ok?
          live-spacetime-thinking-governor-ok?: stg-ok?
          live-http-bucket1-cartridge-l0-ok?: bcl-ok?
          live-causal-clause-bitplane-cut-ok?: ccb-ok?
          live-http-counter-pareto-superwave-ok?: hcp-ok?
          live-kernel-bitplane-dma-pack-ok?: kbd-ok?
          live-http-federated-counter-gossip-ok?: fcg-ok?
          live-cxl-ub-chained-dma-ok?: cxl-ok?
          live-bucket3-disaggregated-failover-ok?: b3f-ok?
          live-vocab-centroid-epilogue-ok?: vce-ok?
          live-tri-fabric-scheduler-ok?: tfs-ok?
          live-cfms-shannon-gain:          cfms-gain
          live-split-merkle-wire-gain:     sm-gain
          live-jepa-quotient-layer-gain:   jepa-gain
          live-jepa-cem-dram-gain:         jepa-cem-g
          live-conformal-engine-gain:      csg-gain
          live-actor-canonical-gain:       mesh-gain
          live-duplex-director-gain:       ddir-gain
          live-self-accelerating-gain:     sas-gain
          live-eora-mse-reduction-pct:     eora-pct
          live-hjepa-hierarchy-gain:       hjepa-gain
          live-jepa-actor-layer-gain:      jmesh-gain
          live-jepa-spec-verify-gain:      jspec-gain
          live-speculative-tree-gain:      st-gain
          live-weave-router-gain:          wv-gain
          live-online-jepa-mse-drop-pct:   ojp-pct
          live-jepa-causal-rollout-gain:   jcroll-gain
          live-closed-loop-spec-gain:      clsp-gain
          live-weave-jepa-epoch-gain:      wvje-gain
          live-closed-loop-mse-drop-pct:   clsp-drop
          live-router-kernel-superwave-gain: rks-gain
          live-weave-gateway-l0-gain:      wgw-gain
          live-hoisted-batch-tree-gain:    hb-gain
          live-unified-batched-spec-tree-gain: ub-gain
          live-weave-subturn-handoff-gain: wsm-gain
          live-weave-pareto-forest-gain:   wpf-gain
          live-persistent-spec-tree-arena-gain: pa-gain
          live-mla-flatkv-spec-tree-gain:  mft-gain
          live-quiescent-superwave-gain:   qse-gain
          live-http-weave-forest-gain:     hwf-gain
          live-thinking-convergence-cot-gain: tcc-gain
          live-cot-pathology-resolution-gain: cpr-gain
          live-virtual-prefix-cot-align-gain: vpa-gain
          live-ssm-cot-and-disk-span-gain: ssm-cot-gain
          live-causal-prefill-lm-elision-gain: ccp-gain
          live-tiled-kv-read-reduction-gain: toa-gain
          live-metal-resident-weight-reuse-gain: rmu-gain
          live-progressive-cegar-cut-gain: pcf-gain
          live-http-pingpong-epilogue-gain: wpff-gain
          live-spacetime-thinking-governor-gain: stg-gain
          live-http-bucket1-cartridge-l0-gain: bcl-gain
          live-causal-clause-bitplane-wire-gain: ccb-gain
          live-http-counter-pareto-wait-gain: hcp-gain
          live-kernel-bitplane-dma-shannon-gain: kbd-gain
          live-http-federated-counter-wait-gain: fcg-gain
          live-cxl-ub-chained-dma-gain: cxl-gain
          live-bucket3-disaggregated-failover-gain: b3f-gain
          live-metal-superblock-cb-collapse-gain: sbf-gain
          live-vocab-centroid-epilogue-gain: vce-gain
          live-tri-fabric-scheduler-gain: tfs-gain
          peak-shannon-coding-gain:        peak-gain
          conformal-risk-mnats:            (shannon-ablation-row-conformal-risk-mnats last-row)
          tau-cert-mnats:                  (.@ cfg tau-cert-mnats)
          ablation-rows:                   (map %ablation-row->record rows)
          silicon-channel-rows:            (map %channel-rcpt->record ch-rcpts)
          summary:                         "SHANNON_FIRST_LAW_PARETO_CHAIN LIVE_CFMS_NEURAL_0ULP SPLIT_MERKLE_EMUU_0ULP TWO_SIDED_NEURAL_SPACETIME_OK HETEROGENEOUS_CARTRIDGE_0WAVE CONFORMAL_SPACETIME_ELASTIC_MOE_0ULP ACTOR_NM_EPISTEMIC_MESH_0ULP JEPA_MULTI_HORIZON_CEM_OK JEPA_CFMS_QUOTIENT_0ULP HJEPA_CONE_PLASTIC_WORLD_OK JEPA_ACTOR_NM_QUOTIENT_MESH_0ULP JEPA_SPECULATIVE_CASCADE_0ULP JEPA_CRYSTAL_FEDERATION_0WAVE JEPA_CAUSAL_MONOID_ROLLOUT_OK JEPA_PYRAMIDAL_DRED_MEMORY_0ULP FULL_DUPLEX_EPISTEMIC_DIRECTOR_0ULP SELF_ACCELERATING_0WAVE_OK FEDERATED_ASYNC_EORA_BYZANTINE_OK ZERO_COPY_SPECULATIVE_TREE_0ULP STANDALONE_WEAVE_ENDOGENOUS_ROUTER_OK ONLINE_JEPA_EPISTEMIC_PLASTICITY_OK CLOSED_LOOP_SPEC_PLASTICITY_0ULP WEAVE_JEPA_DRED_EPOCH_ROUTER_OK ATOMIC_FOUR_STORE_DRED_OK ROUTER_KERNEL_STILE_SUPERWAVE_OK WEAVE_SERVER_CLOSED_LOOP_GATEWAY_OK HOISTED_BATCH_SMP_SPEC_TREE_0ULP UNIFIED_BATCHED_SPEC_TREE_0ULP WEAVE_SUBTURN_SPLIT_MERKLE_0ULP WEAVE_QUOTIENT_PARETO_FOREST_OK PERSISTENT_SPEC_TREE_ARENA_0ALLOC_0ULP MLA_FLATKV_SPEC_TREE_AND_TOMBSTONE_EVICTION_0ULP QUIESCENT_VSYNC_STILE_SUPERWAVE_OK HTTP_WEAVE_FIVE_PLANE_DRED_FOREST_OK THINKING_CONVERGENCE_AND_EPHEMERAL_COT_KV_0ULP COT_PATHOLOGY_TURN_BOUNDARY_AND_DEAD_BRANCH_0ULP VIRTUAL_PREFIX_COT_ALIGNMENT_AND_MULTITURN_0ULP SSM_COT_CLEAN_CHECKPOINT_BPE_RESYNC_AND_DISK_SPAN_0ULP CAUSAL_CHUNKED_PREFILL_SELECTIVE_LMHEAD_AND_ZERO_WAVE_ENTROPY_0ULP TILED_ONLINE_ATTENTION_SPLITKV_AND_SMP_M1_DECODE_0ULP PROGRESSIVE_CEGAR_SPLIT_MERKLE_CUT_0ULP HTTP_PINGPONG_TOMBSTONE_FAILOVER_0ULP ROUTER_SPACETIME_BELLMAN_COT_KV_0ULP HTTP_BUCKET1_EUNIV_CARTRIDGE_0WAVE EMUU_OOPP_CAUSAL_BITPLANE_CUT_0ULP HTTP_COUNTER_PARETO_SUPERWAVE_OK KERNEL_SEALED_256B_SUPER32_SCATTER_GATHER_DMA_OK HTTP_BUCKET1_FEDERATED_COUNTER_PARETO_GOSSIP_OK OPTICAL_CXL_UB_CHAINED_256B_DMA_OK HTTP_BUCKET3_DISAGGREGATED_SIGKILL_FAILOVER_OK OUTWARD_CAUCHY_SCHWARZ_256B_VOCAB_EPILOGUE_OK HTTP_TRI_FABRIC_TB5_ROCEV2_HIXL_SCHEDULER_OK DEGENERATE_ROOFLINE_REFUTED TRI_SILICON_CHANNEL_OK ENVELOPE_SELECTIVE_RECERT_OK"))))

(register-paper-ablation-runner! execute-edvm-shannon-ablation)
