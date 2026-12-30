;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Modular Live Neural Crucible Execution Suite for `Dev.paper`
;;; (`dev/paper/ablation-crucible-suite.ss`, `< 400 LOC`).
;;; Extracted from `shannon-ablation-matrix.ss` so every `dev/paper/*.ss` stays well `< 400 LOC`.

(import :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/compositional-serving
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
        "./metal-whole-model-1cb-crucible.ss"
        "./metal-deferred-kv-fp16-crucible.ss"
        "./metal-prebaked-tape-and-gpu-argmax-crucible.ss"
        "./metal-whole-model-moe-and-tiled-prefill-crucible.ss"
        "./progressive-cut-pingpong-failover-crucible.ss"
        "./spacetime-thinking-cartridge-crucible.ss"
        "./causal-bitplane-counter-pareto-crucible.ss"
        "./kernel-bitplane-dma-federated-counter-crucible.ss"
        "./cxl-ub-chained-dma-failover-crucible.ss"
        "./vocab-centroid-tri-fabric-crucible.ss"
        "./wavefront-fabric-orchestrator-crucible.ss"
        "./spec-tree-risk-governor-crucible.ss"
        "./superblock-compound-autotuner-crucible.ss"
        "./multilayer-policy-pipeline-crucible.ss"
        "./cuda-blind-tape-and-shannon-probe-crucible.ss"
        "./cuda-tensorcore-oopp-whole-model-crucible.ss"
        "./cuda-whole-model-ceiling-spec-crucible.ss"
        "./cuda-autonomous-spec-prefix-crucible.ss"
        "./cuda-zero-replay-overvram-crucible.ss"
        "./cuda-hybrid-tree-overvram-m16-crucible.ss"
        "./cuda-shannon-feature-compound-crucible.ss"
        "./cuda-pcie-pinned-coop-oopp-crucible.ss")

(export run-all-live-neural-crucibles)

(declare (block) (standard-bindings) (extended-bindings))

(def (%put-pairs! h kvs)
  (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs))

(def (run-all-live-neural-crucibles cfg mq-cfg hsrc hdst)
  (let ((res (make-hash-table-eq)))
    (let-values (((c-ok? s-ok? cg sg) (run-live-neural-cfms-and-split-merkle-crucible cfg mq-cfg hsrc hdst)))
      (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (let-values (((cf-rec? _cp _cc) (cfms-recertify-compositional-policy! obl5 0 64 512))
                     ((em-rec? _ep _ec) (emuu-subsumption-selective-recertify! obl5 32 4096)))
          (%put-pairs! res `((cfms-ok? . ,(and c-ok? cf-rec?)) (sm-ok? . ,(and s-ok? em-rec?))
                             (cfms-gain . ,cg) (sm-gain . ,sg))))))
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
                 ((hb-r-ok? hb-r-g _hb-sw) (run-live-hoisted-batch-spec-tree-crucible!))
                 ((ub-r-ok? ub-r-g _ub-sp) (run-live-unified-batched-spec-tree-crucible!))
                 ((ws-ok? ws-g wf-ok? wf-g) (run-live-weave-subturn-migration-and-pareto-forest-crucible))
                 ((pa-r-ok? pa-r-g _pa-re) (run-live-persistent-spec-tree-arena-crucible!))
                 ((mft-r-ok? mft-r-g _mft-fk) (run-live-mla-flatkv-tombstone-cluster-crucible!))
                 ((qs-ok? qs-g hf-ok? hf-g) (run-live-quiescent-superwave-and-http-weave-forest-crucible))
                 ((tcc-r-ok? tcc-r-g _tcc-bl) (run-live-thinking-convergence-cot-crucible!))
                 ((cpr-r-ok? cpr-r-g _cpr-pm) (run-live-cot-pathology-resolution-crucible!))
                 ((vpa-r-ok? vpa-r-g _vpa-pm) (run-live-virtual-prefix-cot-alignment-crucible!))
                 ((ssm-c-ok? ssm-c-g _ssm-pm) (run-live-ssm-cot-checkpoint-and-disk-span-crucible!))
                 ((ccp-r-ok? ccp-r-g _ccp-sk) (run-live-causal-prefill-and-thinking-throughput-crucible!))
                 ((toa-r-ok? toa-r-g _toa-sv) (run-live-tiled-online-attention-and-smp-m1-crucible!))
                 ((rmu-r-ok? rmu-r-g _rmu-ub) (run-live-metal-resident-uma-dataplane-crucible!))
                 ((sbf-r-ok? sbf-r-g _sbf-el) (run-live-metal-superblock-coalescing-crucible!))
                 ((wm1-r-ok? wm1-r-g _wm1-el) (run-live-metal-whole-model-1cb-crucible!))
                 ((dkf-r-ok? dkf-r-g _dkf-fb) (run-live-metal-deferred-kv-fp16-crucible!))
                 ((ptg-r-ok? ptg-r-g _ptg-sb) (run-live-metal-prebaked-tape-and-gpu-argmax-crucible!))
                 ((wmo-r-ok? wmo-r-g _wmo-md) (run-live-metal-whole-model-moe-and-tiled-prefill-crucible!))
                 ((pc-ok? pc-g pf-ok? pf-g) (run-live-progressive-cut-and-pingpong-failover-crucible))
                 ((st-r-ok? st-r-g cg-r-ok? cg-r-g) (run-live-spacetime-thinking-and-cartridge-crucible))
                 ((cb-r-ok? cb-r-g cp-r-ok? cp-r-g) (run-live-causal-bitplane-and-counter-pareto-crucible))
                 ((kb-r-ok? kb-r-g fc-r-ok? fc-r-g) (run-live-kernel-bitplane-dma-and-federated-counter-crucible))
                 ((cx-r-ok? cx-r-g bf-r-ok? bf-r-g) (run-live-cxl-ub-chained-dma-and-bucket3-failover-crucible))
                 ((vc-r-ok? vc-r-g tf-r-ok? tf-r-g) (run-live-vocab-centroid-epilogue-and-tri-fabric-crucible))
                 ((wl-r-ok? wl-r-g wo-r-ok? wo-r-g) (run-live-wavefront-lowering-and-fabric-orchestrator-crucible))
                 ((sw-r-ok? sw-r-g sf-r-ok? sf-r-g) (run-live-spec-tree-wave-and-risk-governor-crucible))
                 ((sb-r-ok? sb-r-g ca-r-ok? ca-r-g) (run-live-superblock-tape-and-compound-autotuner-crucible))
                 ((ml-r-ok? ml-r-g dp-r-ok? dp-r-g) (run-live-multilayer-superblock-and-policy-pipeline-crucible))
                 ((cbt-r-ok? cbt-r-g dsp-r-ok? dsp-r-g) (run-live-cuda-blind-tape-and-shannon-probe-crucible))
                 ((tcp-r-ok? tcp-r-g wmg-r-ok? wmg-r-g) (run-live-cuda-tensorcore-oopp-and-whole-model-crucible))
                 ((wcs-r-ok? wcs-r-g spe-r-ok? spe-r-g) (run-live-cuda-whole-model-ceiling-and-spec-crucible))
                 ((asv-r-ok? asv-r-g pfx-r-ok? pfx-r-g) (run-live-cuda-autonomous-spec-vce-and-prefix-crucible))
                 ((zrr-r-ok? zrr-r-g ovs-r-ok? ovs-r-g) (run-live-cuda-zero-replay-and-overvram-crucible))
                 ((hst-r-ok? hst-r-g ovm-r-ok? ovm-r-g) (run-live-cuda-hybrid-tree-and-overvram-m16-crucible))
                 ((csf-r-ok? csf-r-g cms-r-ok? cms-r-g) (run-live-cuda-shannon-feature-and-compound-crucible))
                 ((pps-r-ok? pps-r-g cop-r-ok? cop-r-g) (run-live-cuda-pcie-pinned-and-coop-oopp-crucible)))
      (%put-pairs! res
        `((ntsp-ok? . ,n-ok?) (hbcg-ok? . ,h-ok?) (csg-ok? . ,c-sp-ok?) (csg-gain . ,c-sp-g)
          (mesh-ok? . ,a-m-ok?) (mesh-gain . ,a-m-g) (jepa-ok? . ,j-ok?) (jepa-gain . ,j-g)
          (jepa-mh-ok? . ,j-mh?) (jepa-cem-g . ,j-cg) (jepa-cf-ok? . ,j-cf?)
          (ddir-ok? . ,d-ok?) (ddir-gain . ,d-g) (sas-ok? . ,sa-ok?) (sas-gain . ,sa-g)
          (frm-ok? . ,fr-ok?) (eora-pct . ,eo-p) (hjepa-ok? . ,hj-ok?) (hjepa-gain . ,hj-g)
          (jmesh-ok? . ,jm-ok?) (jmesh-gain . ,jm-g) (jspec-ok? . ,jsp-ok?) (jspec-gain . ,jsp-g)
          (jcryst-ok? . ,jcr-ok?) (st-ok? . ,sp-ok?) (st-gain . ,sp-g) (rw-ok? . ,wr-ok?) (wv-gain . ,wr-g)
          (ojp-ok? . ,jp-ok?) (ojp-pct . ,jp-p) (jcroll-ok? . ,jcr-r-ok?) (jcroll-gain . ,jcr-r-g)
          (jpyr-ok? . ,jpd-ok?) (clsp-ok? . ,cl-ok?) (clsp-gain . ,cl-g) (clsp-drop . ,cl-d)
          (wvje-ok? . ,wje-ok?) (wvje-gain . ,wje-g) (adred-ok? . ,ad-ok?)
          (rks-ok? . ,rk-ok?) (rks-gain . ,rk-g) (wgw-ok? . ,wg-ok?) (wgw-gain . ,wg-g)
          (hb-ok? . ,hb-r-ok?) (hb-gain . ,hb-r-g) (ub-ok? . ,ub-r-ok?) (ub-gain . ,ub-r-g)
          (wsm-ok? . ,ws-ok?) (wsm-gain . ,ws-g) (wpf-ok? . ,wf-ok?) (wpf-gain . ,wf-g)
          (pa-ok? . ,pa-r-ok?) (pa-gain . ,pa-r-g) (mft-ok? . ,mft-r-ok?) (mft-gain . ,mft-r-g)
          (qse-ok? . ,qs-ok?) (qse-gain . ,qs-g) (hwf-ok? . ,hf-ok?) (hwf-gain . ,hf-g)
          (tcc-ok? . ,tcc-r-ok?) (tcc-gain . ,tcc-r-g) (cpr-ok? . ,cpr-r-ok?) (cpr-gain . ,cpr-r-g)
          (vpa-ok? . ,vpa-r-ok?) (vpa-gain . ,vpa-r-g) (ssm-cot-ok? . ,ssm-c-ok?) (ssm-cot-gain . ,ssm-c-g)
          (ccp-ok? . ,ccp-r-ok?) (ccp-gain . ,ccp-r-g) (toa-ok? . ,toa-r-ok?) (toa-gain . ,toa-r-g)
          (rmu-ok? . ,rmu-r-ok?) (rmu-gain . ,rmu-r-g) (sbf-ok? . ,sbf-r-ok?) (sbf-gain . ,sbf-r-g)
          (wm1-ok? . ,wm1-r-ok?) (wm1-gain . ,wm1-r-g)
          (dkf-ok? . ,dkf-r-ok?) (dkf-gain . ,dkf-r-g)
          (ptg-ok? . ,ptg-r-ok?) (ptg-gain . ,ptg-r-g)
          (wmo-ok? . ,wmo-r-ok?) (wmo-gain . ,wmo-r-g)
          (pcf-ok? . ,pc-ok?) (pcf-gain . ,pc-g) (wpff-ok? . ,pf-ok?) (wpff-gain . ,pf-g)
          (stg-ok? . ,st-r-ok?) (stg-gain . ,st-r-g) (bcl-ok? . ,cg-r-ok?) (bcl-gain . ,cg-r-g)
          (ccb-ok? . ,cb-r-ok?) (ccb-gain . ,cb-r-g) (hcp-ok? . ,cp-r-ok?) (hcp-gain . ,cp-r-g)
          (kbd-ok? . ,kb-r-ok?) (kbd-gain . ,kb-r-g) (fcg-ok? . ,fc-r-ok?) (fcg-gain . ,fc-r-g)
          (cxl-ok? . ,cx-r-ok?) (cxl-gain . ,cx-r-g) (b3f-ok? . ,bf-r-ok?) (b3f-gain . ,bf-r-g)
          (vce-ok? . ,vc-r-ok?) (vce-gain . ,vc-r-g) (tfs-ok? . ,tf-r-ok?) (tfs-gain . ,tf-r-g)
          (wfl-ok? . ,wl-r-ok?) (wfl-gain . ,wl-r-g) (wfo-ok? . ,wo-r-ok?) (wfo-gain . ,wo-r-g)
          (stw-ok? . ,sw-r-ok?) (stw-gain . ,sw-r-g) (sfr-ok? . ,sf-r-ok?) (sfr-gain . ,sf-r-g)
          (stb-ok? . ,sb-r-ok?) (stb-gain . ,sb-r-g) (csa-ok? . ,ca-r-ok?) (csa-gain . ,ca-r-g)
          (mls-ok? . ,ml-r-ok?) (mls-gain . ,ml-r-g) (dpp-ok? . ,dp-r-ok?) (dpp-gain . ,dp-r-g)
          (cbt-ok? . ,cbt-r-ok?) (cbt-gain . ,cbt-r-g) (dsp-ok? . ,dsp-r-ok?) (dsp-gain . ,dsp-r-g)
          (tcp-ok? . ,tcp-r-ok?) (tcp-gain . ,tcp-r-g) (wmg-ok? . ,wmg-r-ok?) (wmg-gain . ,wmg-r-g)
          (wcs-ok? . ,wcs-r-ok?) (wcs-gain . ,wcs-r-g) (spe-ok? . ,spe-r-ok?) (spe-gain . ,spe-r-g)
          (asv-ok? . ,asv-r-ok?) (asv-gain . ,asv-r-g) (pfx-ok? . ,pfx-r-ok?) (pfx-gain . ,pfx-r-g)
          (zrr-ok? . ,zrr-r-ok?) (zrr-gain . ,zrr-r-g) (ovs-ok? . ,ovs-r-ok?) (ovs-gain . ,ovs-r-g)
          (hst-ok? . ,hst-r-ok?) (hst-gain . ,hst-r-g) (ovm-ok? . ,ovm-r-ok?) (ovm-gain . ,ovm-r-g)
          (csf-ok? . ,csf-r-ok?) (csf-gain . ,csf-r-g) (cms-ok? . ,cms-r-ok?) (cms-gain . ,cms-r-g)
          (pps-ok? . ,pps-r-ok?) (pps-gain . ,pps-r-g) (cop-ok? . ,cop-r-ok?) (cop-gain . ,cop-r-g)))
      (hash-put! res 'all-ok?
        (and (hash-ref res 'cfms-ok? #f) (hash-ref res 'sm-ok? #f)
             n-ok? h-ok? c-sp-ok? a-m-ok? j-ok? j-mh? j-cf? d-ok? sa-ok? fr-ok?
             hj-ok? jm-ok? jsp-ok? jcr-ok? sp-ok? wr-ok? jp-ok? jcr-r-ok? jpd-ok?
             cl-ok? wje-ok? ad-ok? rk-ok? wg-ok? hb-r-ok? ub-r-ok? ws-ok? wf-ok?
             pa-r-ok? mft-r-ok? qs-ok? hf-ok? tcc-r-ok? cpr-r-ok? vpa-r-ok? ssm-c-ok?
             ccp-r-ok? toa-r-ok? rmu-r-ok? sbf-r-ok? wm1-r-ok? dkf-r-ok? ptg-r-ok? wmo-r-ok? pc-ok? pf-ok? st-r-ok? cg-r-ok?
             cb-r-ok? cp-r-ok? kb-r-ok? fc-r-ok? cx-r-ok? bf-r-ok? vc-r-ok? tf-r-ok?
             wl-r-ok? wo-r-ok? sw-r-ok? sf-r-ok? sb-r-ok? ca-r-ok? ml-r-ok? dp-r-ok? cbt-r-ok? dsp-r-ok? tcp-r-ok? wmg-r-ok? wcs-r-ok? spe-r-ok? asv-r-ok? pfx-r-ok? zrr-r-ok? ovs-r-ok? hst-r-ok? ovm-r-ok? csf-r-ok? cms-r-ok? pps-r-ok? cop-r-ok?))
      res)))
