;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Adversarial Verification Suite for:
;;;   - `NTSP-1..3` & `NTSP-F1..F2`: Live Two-Sided Spine-Preserving Neural Spacetime
;;;     (`gdnRoMode = 1` continuous latent recurrence on real `HybridSsm` weights,
;;;      atomic tri-epoch `DFlash` handoff, fail-closed `exact-lossless?` & grammar-masked
;;;      spine-preserving MoE sub-depth, and constructive refutation of naive `LayerSkip`
;;;      recurrent spine corruption).
;;;   - `HBCG-1..3` & `HBCG-F1`: Live Tri-Architecture (`HybridSsm` -> `GqaMoe` & `MlaMoe`)
;;;     Byzantine `64B` `E_univ` Lemma-Cartridge Graduation over the `32 MiB` Universal
;;;     Staging Ring, Zero-GPU-Wave `ExecutionEngine` & `CFMS` `L0` Morphism TLB
;;;     Short-Circuit, Fail-Closed `E_iso` Cross-Arch Rejection, Byzantine Slashing,
;;;     `OESTM -> DRed` Premise-Retraction Revocation, and `1/5` `LeanPoo` Selective Recert
;;; (`t/yanxu/Runtime/edvm/edvm-two-sided-spacetime-and-cartridge-graduation-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/latent-loop-controller
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/compositional-serving
        :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-two-sided-spacetime-and-cartridge-graduation-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

(def edvm-two-sided-spacetime-and-cartridge-graduation-pbt-test
  (test-suite "Beyond-Transformer EDVM Two-Sided Neural Spacetime (NTSP) & Tri-Arch Cartridge Graduation (HBCG) PBT"

    (test-case "POO C4 Std.Contracts inheritance on EdvmTwoSidedSpacetimeProto & EdvmHeterogeneousCartridgeProto"
      (check (element? EdvmScopeType (.@ (.@ Edvm core) exports)) => #t)
      (for-each
        (lambda (proto)
          (check (shannon-source-channel-contract-valid? proto) => #t)
          (check (engine-contract-admissible? proto 'ntsp-hbcg-audit) => #t))
        (list EdvmTwoSidedSpacetimeProto.
              EdvmHeterogeneousCartridgeProto.)))

    (test-case "NTSP-1..3 & NTSP-F2: live 4-layer HybridSsm gdnRoMode=1 latent loop, fail-closed sub-depth, & LayerSkip refutation"
      (reset-two-sided-spacetime-metrics!)
      (let* ((m     (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20261241))
             (arena (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
             (seq   (emmu-seq-create arena 12))
             (mf    (create-edvm-seq-manifold 48 4))
             (ctrl  (create-latent-loop-controller
                      trained-adapter?: #t max-steps: 4 calm-floor-mbits: 150 tap-dim: 16)))
        (attach-edvm-manifold! seq mf)
        ;; 1.Randomized multi-step `gdnRoMode = 1` continuous latent recurrence preserves causal coordinates
        (let lp ((pos 0) (seed 7719))
          (when (fx< pos 4)
            (let* ((s1   (%lcg-next seed))
                   (tok  (fxmodulo s1 96))
                   (rcpt (edvm-run-neural-latent-loop!
                           m seq ctrl pos tok accepted-block: 1 exit-layer: 2)))
              (check (neural-latent-spacetime-receipt-coordinates-locked? rcpt) => #t)
              (check (fx>= (neural-latent-spacetime-receipt-latent-steps rcpt) 1) => #t)
              (check (neural-latent-spacetime-receipt-kv-pos-after rcpt) => (fx+ pos 1))
              (check (neural-latent-spacetime-receipt-gdn-steps-after rcpt) => (fx+ pos 1))
              (check (neural-latent-spacetime-receipt-rope-pos-after rcpt) => (fx+ pos 1))
              (lp (fx+ pos 1) s1))))
        ;; 2. Fail-closed under `exact-lossless?` and under `vocab-bitset` grammar mask
        (let ((r-lossless (edvm-step-spine-preserving-subdepth!
                            m seq 4 11 exit-layer: 2 exact-lossless?: #t))
              (bs         (vocab-bitset-create 96)))
          (check (neural-subdepth-step-receipt-subdepth-used? r-lossless) => #f)
          (check (neural-subdepth-step-receipt-effective-moe-layers r-lossless) => 4)
          (vocab-bitset-allow! bs 5)
          (vocab-bitset-allow! bs 9)
          (let ((r-masked (edvm-step-spine-preserving-subdepth!
                            m seq 5 11 exit-layer: 2 mask: bs)))
            (check (neural-subdepth-step-receipt-subdepth-used? r-masked) => #f)
            (check (neural-subdepth-step-receipt-effective-moe-layers r-masked) => 4)))
        ;; 3. Admitted spine-preserving MoE sub-depth under relaxed calm/margin POO policy
        (let* ((wide-proto (.o (:: @ EdvmTwoSidedSpacetimeProto.)
                             subdepth-entropy-mbits: 20000
                             subdepth-margin-milli:  0))
               (r-sub      (edvm-step-spine-preserving-subdepth!
                             m seq 6 15 exit-layer: 2 proto: wide-proto)))
          (check (neural-subdepth-step-receipt-subdepth-used? r-sub) => #t)
          (check (neural-subdepth-step-receipt-effective-moe-layers r-sub) => 2)
          (check (neural-subdepth-step-receipt-total-spine-layers r-sub) => 4)
          (check (> (neural-subdepth-step-receipt-moe-bytes-saved r-sub) 0) => #t))
        ;; 4. Constructive `NTSP-F2` refutation: Spine-Preserving Sub-Depth strictly beats Naive `LayerSkip`
        ;;    across 8 randomized token trajectories!
        (let lp ((trial 0) (seed 31337))
          (when (fx< trial 8)
            (let* ((s1   (%lcg-next seed))
                   (s2   (%lcg-next s1))
                   (s3   (%lcg-next s2))
                   (s4   (%lcg-next s3))
                   (toks (list (fxmodulo s1 96) (fxmodulo s2 96)
                               (fxmodulo s3 96) (fxmodulo s4 96)))
                   (aud  (edvm-compare-subdepth-vs-naive-layerskip! m arena toks 2)))
              (check (subdepth-vs-layerskip-audit-spine-dominates-layerskip? aud) => #t)
              (check (< (subdepth-vs-layerskip-audit-spine-next-logit-max-diff aud)
                        (subdepth-vs-layerskip-audit-naive-next-logit-max-diff aud)) => #t)
              (lp (fx+ trial 1) s4))))
        (emmu-seq-release-all! seq)
        (emmu-arena-destroy! arena)
        (model-destroy! m)))

    (test-case "HBCG-1..3 & HBCG-F1: Tri-Arch HybridSsm -> GqaMoe & MlaMoe cartridge graduation, 0-wave L0, slashing, DRed revocation & 1/5 recert"
      (dock-blind-interconnect-port-capability!)
      (reset-cartridge-graduation-metrics!)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((m-ssm   (model-create-hybrid-ssm 4 16 2 1 0 2 4 4 3 "SGSG" 4 2 24 0 96 4 20261251))
                   (m-gqa   (model-create-gqa-moe 2 24 3 1 1 4 2 24 8 128 4 20261252))
                   (m-mla   (model-create-mla-moe 2 32 4 8 8 4 4 2 32 8 160 4 20261253))
                   (ar-ssm  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-ssm))))
                   (ar-gqa  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-gqa))))
                   (ar-mla  (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m-mla))))
                   (sq-ssm  (emmu-seq-create ar-ssm 8))
                   (sq-gqa  (emmu-seq-create ar-gqa 8))
                   (sq-mla  (emmu-seq-create ar-mla 8))
                   (mf-gqa  (create-edvm-seq-manifold 32 2))
                   (mf-mla  (create-edvm-seq-manifold 32 2))
                   (sp-gqa  (sgpt-plasticity-runtime-create 24 4))
                   (sp-mla  (sgpt-plasticity-runtime-create 32 4))
                   (fed-ssm (epistemic-federation-runtime-create #xaaa1 11 96 #x7733))
                   (fed-gqa (epistemic-federation-runtime-create #xbbb2 22 128 #x7733 sgpt-runtime: sp-gqa))
                   (fed-mla (epistemic-federation-runtime-create #xccc3 33 160 #x7733 sgpt-runtime: sp-mla))
                   (eng-gqa (engine-create "cpu" m-gqa ar-gqa 8 32))
                   (eng-mla (engine-create "cpu" m-mla ar-mla 8 32))
                   (lanes   (vector 1 -1 1 -1 1 -1 1 -1)))
              (attach-edvm-manifold! sq-gqa mf-gqa)
              (attach-edvm-manifold! sq-mla mf-mla)
              ;; 1. `E_iso` raw KV transfer across heterogeneous architectures MUST fail closed
              (let ((v-iso (edvm-attempt-cross-arch-isomorphic-cut!
                             fed-ssm fed-gqa 'ssm-producer 0 0 1)))
                (check (fed-ingress-verdict-mounted? v-iso) => #f))
              ;; 2. Byzantine high-discrepancy Tier-C frame (`diff = 500 > 2 * eps_hw`) MUST slash stake & refuse mount!
              (let* ((cart-byz (edvm-emit-neural-lemma-cartridge!
                                 m-ssm sq-ssm fed-ssm fed-gqa 'byz-peer 0 1 1 'byz-q lanes 2 0 4
                                 tier0-ascent?: #f))
                     (mnt-byz  (edvm-graduate-cartridge-to-peer!
                                 m-gqa mf-gqa sp-gqa fed-gqa cart-byz 'byz-peer
                                 ascent-ok?: #f observed-diff-opt: 500 stake-bond-opt: 400)))
                (check (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-byz) => #f)
                (check (graduated-peer-mount-receipt-verdict mnt-byz) => 'slash-byzantine)
                (check (graduated-peer-mount-receipt-slashed-bond mnt-byz) => 400))
              ;; 3. Honest `E_univ` cartridges graduate at `0` GPU waves into BOTH `GqaMoe` and `MlaMoe`!
              (let* ((cart-g  (edvm-emit-neural-lemma-cartridge!
                                m-ssm sq-ssm fed-ssm fed-gqa 'ssm-producer 0 2 2 'deduce-q7 lanes 1 1 7))
                     (mnt-gqa (edvm-graduate-cartridge-to-peer!
                                m-gqa mf-gqa sp-gqa fed-gqa cart-g 'ssm-producer))
                     (cart-m  (edvm-emit-neural-lemma-cartridge!
                                m-ssm sq-ssm fed-ssm fed-mla 'ssm-producer 1 3 3 'deduce-q7 lanes 1 2 7))
                     (mnt-mla (edvm-graduate-cartridge-to-peer!
                                m-mla mf-mla sp-mla fed-mla cart-m 'ssm-producer))
                     (wtok    (emitted-lemma-cartridge-winner-token cart-g))
                     (bc-g    (batch-ctx-create m-gqa 4 32))
                     (bc-m    (batch-ctx-create m-mla 4 32)))
                (check (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-gqa) => #t)
                (check (graduated-peer-mount-receipt-mounted-zero-gpu? mnt-mla) => #t)
                (check (graduated-peer-mount-receipt-gpu-waves mnt-gqa) => 0)
                (check (graduated-peer-mount-receipt-gpu-waves mnt-mla) => 0)
                ;; A. Both `ExecutionEngine` (`SEEC-1`) AND `cfms-serve-neural-batch!` (`CFMS-3`) short-circuit at `0` layers!
                (batch-reset! bc-g)
                (batch-push-probe-ex! bc-g sq-gqa 1 7 #f 0 #t 'deduce-q7 lanes)
                (check (engine-batch-exec! eng-gqa bc-g 1 0) => 1)
                (check (batch-l0-short-circuits bc-g) => 1)
                (check (batch-result-token bc-g 0) => (fxmodulo wtok 128))
                (batch-reset! bc-m)
                (batch-push-probe-ex! bc-m sq-mla 2 7 #f 0 #t 'deduce-q7 lanes)
                (check (engine-batch-exec! eng-mla bc-m 1 0) => 1)
                (check (batch-l0-short-circuits bc-m) => 1)
                (check (batch-result-token bc-m 0) => (fxmodulo (emitted-lemma-cartridge-winner-token cart-m) 160))
                (let* ((cf-l0  (graduated-peer-mount-receipt-cfms-l0-entry mnt-gqa))
                       (fcalls 0)
                       (row    (make-cfms-batch-row
                                 'gqa-agent (cfms-l0-entry-identity cf-l0)
                                 (lambda (_wl?) (set! fcalls (fx+ fcalls 1)) (values 0 #f 512 512))
                                 2 2048 2048))
                       (pool   (linear-dma-pool-create 2))
                       (mq     (make-micro-quantum-config 250 5 180 500))
                       (hs     (make-f32vector 16 0.0))
                       (hd     (make-f32vector 16 0.0))
                       (rcpt   (cfms-serve-neural-batch!
                                 (list row) (list cf-l0) pool mq hs hd 100)))
                  (check fcalls => 0)
                  (check (cfms-batch-receipt-composed-layer-evals rcpt) => 0))
                ;; B. `HBCG-2`: `OESTM -> DRed` retraction of premise clause 1 immediately revokes BOTH graduated L0 entries!
                (let ((bank (oestm-bank-create 8 4)))
                  (check (oestm-commit-verdict-committed?
                           (edvm-revoke-graduated-clause-dred! mf-gqa sp-gqa bank '(0) 1)) => #t)
                  (check (oestm-commit-verdict-committed?
                           (edvm-revoke-graduated-clause-dred! mf-mla sp-mla bank '(0) 1)) => #t)
                  (batch-reset! bc-g)
                  (batch-push-probe-ex! bc-g sq-gqa 1 7 #f 0 #t 'deduce-q7 lanes)
                  (check (engine-batch-exec! eng-gqa bc-g 1 0) => 1)
                  (check (batch-l0-short-circuits bc-g) => 1) ;; unchanged (0 new short-circuits!)
                  (batch-reset! bc-m)
                  (batch-push-probe-ex! bc-m sq-mla 2 7 #f 0 #t 'deduce-q7 lanes)
                  (check (engine-batch-exec! eng-mla bc-m 1 0) => 1)
                  (check (batch-l0-short-circuits bc-m) => 1)))
              ;; 4. `HBCG-3`: `1/5` (`#b00001`) `LeanPoo` selective recertification
              (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                (let-values (((ok? pend cert)
                              (edvm-recertify-spacetime-cartridge-policy! obl5 1500 1000))
                             ((bad? _p2 cert2)
                              (edvm-recertify-spacetime-cartridge-policy! obl5 400 1000)))
                  (check ok? => #t)
                  (check pend => #b00001)
                  (check cert => #b11111)
                  (check bad? => #f)
                  (check cert2 => 0)))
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
              (model-destroy! m-mla))))))))
