;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Two-Sided Neural Spacetime (`NTSP-1..3`) & Tri-Architecture
;;; (`HybridSsm -> GqaMoe & MlaMoe`) Byzantine Cartridge Graduation (`HBCG-1..3`)
;;; Empirical Crucible (`dev/paper/spacetime-cartridge-crucible.ss`, < 400 LOC).

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/latent-loop-controller
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation)

(export run-live-spacetime-and-heterogeneous-cartridge-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-spacetime-and-heterogeneous-cartridge-crucible)
  (dock-blind-interconnect-port-capability!)
  ;; 1. Three heterogeneous model families (`HybridSsm` 16D, `GqaMoe` 24D, `MlaMoe` 32D)
  (let* ((m-ssm  (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20261231))
         (m-gqa  (model-create-gqa-moe 2 24 3 1 1 4 2 24 8 128 4 20261232))
         (m-mla  (model-create-mla-moe 2 32 4 8 8 4 4 2 32 8 160 4 20261233))
         (ar-ssm (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-ssm))))
         (ar-gqa (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-gqa))))
         (ar-mla (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-mla))))
         (sq-ssm (emmu-seq-create ar-ssm 8))
         (sq-gqa (emmu-seq-create ar-gqa 8))
         (sq-mla (emmu-seq-create ar-mla 8))
         (mf-ssm (create-edvm-seq-manifold 32 4))
         (mf-gqa (create-edvm-seq-manifold 32 2))
         (mf-mla (create-edvm-seq-manifold 32 2))
         (ctrl   (create-latent-loop-controller
                   trained-adapter?: #t max-steps: 4 calm-floor-mbits: 200 tap-dim: 16)))
    (attach-edvm-manifold! sq-ssm mf-ssm)
    (attach-edvm-manifold! sq-gqa mf-gqa)
    (attach-edvm-manifold! sq-mla mf-mla)
    ;; A. `NTSP-1..3`: Live `gdnRoMode = 1` continuous latent recurrence + spine-preserving sub-depth vs `LayerSkip`
    (let* ((lat-r  (edvm-run-neural-latent-loop!
                     m-ssm sq-ssm ctrl 0 5 accepted-block: 3 exit-layer: 2))
           (audit  (edvm-compare-subdepth-vs-naive-layerskip!
                     m-ssm ar-ssm '(3 7 11 5) 2))
           (ntsp?  (and (neural-latent-spacetime-receipt-coordinates-locked? lat-r)
                        (fx>= (neural-latent-spacetime-receipt-latent-steps lat-r) 1)
                        (fx= (neural-latent-spacetime-receipt-kv-pos-after lat-r) 1)
                        (fx= (neural-latent-spacetime-receipt-gdn-steps-after lat-r) 1)
                        (fx= (neural-latent-spacetime-receipt-rope-pos-after lat-r) 1)
                        (subdepth-vs-layerskip-audit-spine-dominates-layerskip? audit)
                        (fx> (subdepth-vs-layerskip-audit-moe-bytes-saved audit) 0))))
      ;; B. `HBCG-1..3`: Live `HybridSsm` -> `32 MiB` staging ring `64B` `E_univ` cartridge -> `GqaMoe` & `MlaMoe` `L0` TLB
      (let* ((sp-gqa  (sgpt-plasticity-runtime-create 24 4))
             (sp-mla  (sgpt-plasticity-runtime-create 32 4))
             (fed-ssm (epistemic-federation-runtime-create #x1111 101 96 #x55aa))
             (fed-gqa (epistemic-federation-runtime-create #x2222 202 128 #x55aa sgpt-runtime: sp-gqa))
             (fed-mla (epistemic-federation-runtime-create #x3333 303 160 #x55aa sgpt-runtime: sp-mla))
             (eng-gqa (engine-create "cpu" m-gqa ar-gqa 8 32))
             (eng-mla (engine-create "cpu" m-mla ar-mla 8 32))
             (lanes   (vector 1 -1 1 -1 1 -1 1 -1))
             (iso-bad (edvm-attempt-cross-arch-isomorphic-cut!
                        fed-ssm fed-gqa 'hybrid-ssm-node 0 0 1))
             (cart-g  (edvm-emit-neural-lemma-cartridge!
                        m-ssm sq-ssm fed-ssm fed-gqa 'hybrid-ssm-node 0 1 2
                        'lemma-q1 lanes 1 1 9))
             (mnt-gqa (edvm-graduate-cartridge-to-peer!
                        m-gqa mf-gqa sp-gqa fed-gqa cart-g 'hybrid-ssm-node))
             (cart-m  (edvm-emit-neural-lemma-cartridge!
                        m-ssm sq-ssm fed-ssm fed-mla 'hybrid-ssm-node 1 2 3
                        'lemma-q1 lanes 1 2 9))
             (mnt-mla (edvm-graduate-cartridge-to-peer!
                        m-mla mf-mla sp-mla fed-mla cart-m 'hybrid-ssm-node))
             (bc-gqa  (batch-ctx-create m-gqa 4 32))
             (bc-mla  (batch-ctx-create m-mla 4 32)))
        ;; Both `GqaMoe` and `MlaMoe` short-circuit at `0` forward layer evaluations!
        (batch-reset! bc-gqa)
        (batch-push-probe-ex! bc-gqa sq-gqa 0 9 #f 0 #t 'lemma-q1 lanes)
        (engine-batch-exec! eng-gqa bc-gqa 1 0)
        (batch-reset! bc-mla)
        (batch-push-probe-ex! bc-mla sq-mla 0 9 #f 0 #t 'lemma-q1 lanes)
        (engine-batch-exec! eng-mla bc-mla 1 0)
        (let* ((l0-gqa-before (batch-l0-short-circuits bc-gqa))
               (l0-mla-before (batch-l0-short-circuits bc-mla))
               (bank          (oestm-bank-create 8 4))
               (_rev-g        (edvm-revoke-graduated-clause-dred! mf-gqa sp-gqa bank '(0) 1))
               (_rev-m        (edvm-revoke-graduated-clause-dred! mf-mla sp-mla bank '(0) 1)))
          ;; Post-retraction probes MUST fail closed (no new L0 short-circuits)!
          (batch-reset! bc-gqa)
          (batch-push-probe-ex! bc-gqa sq-gqa 0 9 #f 0 #t 'lemma-q1 lanes)
          (engine-batch-exec! eng-gqa bc-gqa 1 0)
          (batch-reset! bc-mla)
          (batch-push-probe-ex! bc-mla sq-mla 0 9 #f 0 #t 'lemma-q1 lanes)
          (engine-batch-exec! eng-mla bc-mla 1 0)
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((rec-ok? _p _c)
                          (edvm-recertify-spacetime-cartridge-policy! obl5 1400 1000)))
              (let ((hbcg? (and (not (fed-ingress-verdict-mounted? iso-bad))
                                (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-gqa)
                                (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-mla)
                                (fx= (graduated-peer-mount-receipt-gpu-waves mnt-gqa) 0)
                                (fx= (graduated-peer-mount-receipt-gpu-waves mnt-mla) 0)
                                (fx= l0-gqa-before 1)
                                (fx= l0-mla-before 1)
                                (fx= (batch-l0-short-circuits bc-gqa) 1)
                                (fx= (batch-l0-short-circuits bc-mla) 1)
                                rec-ok?)))
                (engine-destroy! eng-gqa)
                (engine-destroy! eng-mla)
                (epistemic-federation-runtime-close! fed-ssm)
                (epistemic-federation-runtime-close! fed-gqa)
                (epistemic-federation-runtime-close! fed-mla)
                (emmu-seq-release-all! sq-ssm)
                (emmu-seq-release-all! sq-gqa)
                (emmu-seq-release-all! sq-mla)
                (emmu-arena-destroy! ar-ssm)
                (emmu-arena-destroy! ar-gqa)
                (emmu-arena-destroy! ar-mla)
                (model-destroy! m-ssm)
                (model-destroy! m-gqa)
                (model-destroy! m-mla)
                (values ntsp? hbcg?)))))))))
