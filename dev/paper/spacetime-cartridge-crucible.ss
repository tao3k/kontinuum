;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Two-Sided Neural Spacetime (`NTSP-1..3`), Tri-Architecture
;;; (`HybridSsm -> GqaMoe & MlaMoe`) Byzantine Cartridge Graduation (`HBCG-1..3`),
;;; Conformal Risk-Governed Physical Elastic MoE Engine (`CSAM-1`), and
;;; Multi-Core `N:M` Actor Epistemic Wave Mesh (`CSAM-2`) Empirical Crucibles
;;; (`dev/paper/spacetime-cartridge-crucible.ss`, strictly < 400 LOC).

(import :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/latent-loop-controller
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
        :tao3k/kontinuum/runtime/edvm/actor-epistemic-mesh
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/reasoning-lifecycle/objects)

(export run-live-spacetime-and-heterogeneous-cartridge-crucible
        run-live-conformal-spacetime-and-actor-mesh-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-spacetime-and-heterogeneous-cartridge-crucible)
  (dock-blind-interconnect-port-capability!)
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
                (engine-destroy! eng-gqa) (engine-destroy! eng-mla)
                (epistemic-federation-runtime-close! fed-ssm)
                (epistemic-federation-runtime-close! fed-gqa)
                (epistemic-federation-runtime-close! fed-mla)
                (for-each emmu-seq-release-all! (list sq-ssm sq-gqa sq-mla))
                (for-each emmu-arena-destroy! (list ar-ssm ar-gqa ar-mla))
                (for-each model-destroy! (list m-ssm m-gqa m-mla))
                (values ntsp? hbcg?)))))))))

;; Live Conformal Spacetime + Physical Elastic MoE (`CSAM-1`) & Multi-Core `N:M` Actor Mesh (`CSAM-2`)
(def (run-live-conformal-spacetime-and-actor-mesh-crucible)
  (let* ((nl 4) (hdim 64) (moed 32) (nexp 6) (vsz 256)
         (m (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 vsz 4 20261261))
         (lmh (model-prop m 'lm-head))
         (_zipf (let lp ((i (fx* 16 hdim)))
                  (when (fx< i (fx* vsz hdim))
                    (f32vector-set! lmh i (fl* 0.05 (f32vector-ref lmh i)))
                    (lp (fx+ i 1)))))
         (exp-b (* 3 hdim moed 4))
         (q2-b  (* 3 (elastic-slab-q2-bytes (quotient (* hdim moed) 32))))
         (eo-b  (* 3 (elastic-slab-eora-factor-bytes moed hdim 2 4)))
         (ar    (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
         (sq-t  (emmu-seq-create ar 12))
         (sq-d  (emmu-seq-create ar 12))
         (sq-e  (emmu-seq-create ar 12))
         (mf-t  (create-edvm-seq-manifold 48 nl))
         (mf-e  (create-edvm-seq-manifold 48 nl))
         (dcap  (make-hermetic-host-block-device-capability))
         (csg-ok? #f)
         (csg-gain 1.0))
    (model-attach-vocab-quotient! m '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15) 16)
    (with-host-block-device-capability dcap
      (lambda ()
        (let* ((bank   (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 5
                         expert-bytes: exp-b q2-bytes: q2-b eora-bytes: eo-b
                         tau-tail-bps: 800 exact-lossless?: #f))
               (ugov   (create-uma-coexistent-moe-governor ring-cap-bytes: 4096))
               (pstore (create-physical-elastic-moe-store
                         nl nexp hdim moed backing-path: "paper-csg-slab.bin"
                         eora-rank: 2 ring-cap-bytes: 4096)))
          (uma-coexist-attach-bank! ugov bank auto-prewave-sync?: #f)
          (physical-elastic-moe-bind-model-weights!
            pstore bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          (edvm-manifold-set-moe-residency-bank! mf-t bank)
          (edvm-manifold-set-moe-residency-bank! mf-e bank)
          (attach-edvm-manifold! sq-t mf-t)
          (attach-edvm-manifold! sq-e mf-e)
          (let ((rtr (create-endogenous-substrate-router bank seq-manifold: mf-t slab-store: pstore)))
            (router-route-utterance-turn! rtr m sq-t 0 intent-id: 1 utterance-tokens: '(5)
              proposed-act: 'binding-state-update endorsed?: #t)
            (router-plan-and-prestage-think-subgoal!
              rtr m "csg-0" '(("csg-0" . "csg-2")) '() '() '(("csg-2" . 16384))
              2 (make-f32vector hdim 0.35)))
          (let* ((tel-trim (make-host-memory-telemetry
                             24576 11000 11000 4000 1000 2000 6000 0 0
                             0 45 18432 0 0 100 640 12 8 4 #t))
                 (csg (create-conformal-spacetime-governor
                        tau-cert-mnats: 100 subdepth-risk-mnats: 30
                        adaptive-k-risk-mnats: 20 q2-eora-risk-mnats: 20 q2-warm-risk-mnats: 35
                        moe-bank: bank uma-governor: ugov slab-store: pstore))
                 (r0  (conformal-spacetime-step-wave!
                        csg m sq-t 0 5 want-logits?: #f moe-exit-layer: 2 host-telemetry: tel-trim))
                 (r1  (conformal-spacetime-step-wave!
                        csg m sq-t 1 9 want-logits?: #f moe-exit-layer: 2 host-telemetry: tel-trim)))
            (let-values (((td _ld fnv-d) (forward-row-step! m sq-d 0 7 0 #t 0 nl #f)))
              (let* ((r-exh (conformal-spacetime-step-wave!
                              csg m sq-e 0 7 want-logits?: #t moe-exit-layer: 2))
                     (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                (let-values (((rec-ok? _p _c) (conformal-spacetime-recertify-policy! obl5 110)))
                  (set! csg-gain (conformal-spacetime-wave-receipt-shannon-engine-gain r0))
                  (set! csg-ok?
                    (and (conformal-spacetime-wave-receipt-elastic-moe-admitted? r0)
                         (conformal-spacetime-wave-receipt-subdepth-admitted? r0)
                         (not (conformal-spacetime-wave-receipt-elastic-moe-admitted? r1))
                         (conformal-spacetime-wave-receipt-subdepth-admitted? r1)
                         (fx= (conformal-spacetime-wave-receipt-remaining-budget-mnats r1) 0)
                         (conformal-spacetime-wave-receipt-exact-0ulp-mode? r-exh)
                         (fx= td (conformal-spacetime-wave-receipt-winner-token r-exh))
                         (= fnv-d (conformal-spacetime-wave-receipt-logits-fnv64 r-exh))
                         (conformal-spacetime-wave-receipt-base-core-intact? r0)
                         (fl> csg-gain 2.5)
                         rec-ok?))))))
          (physical-elastic-moe-store-close! pstore))))
    (for-each emmu-seq-release-all! (list sq-t sq-d sq-e))
    (emmu-arena-destroy! ar)
    (model-destroy! m)
    ;; Multi-Core `N:M` Actor Epistemic Wave Mesh (`N=4, M=16`)
    (let* ((mm    (model-create-gqa-moe 4 32 4 2 1 4 2 32 0 128 4 20261262))
           (c0    (u8vector 11 22 33 44 55 66 77 88))
           (c1    (u8vector 21 32 43 54 65 76 87 98))
           (c2    (u8vector 31 42 53 64 75 86 97 108))
           (c3    (u8vector 41 52 63 74 85 96 107 118))
           (lanes (vector 1 -1 1 -1 1 -1 1 -1))
           (tlb   (l0-morphism-tlb-create capacity: 16))
           (_i1   (l0-morphism-tlb-install! tlb 'lemma-live lanes 1 0 5 #t (lambda (_a) 42)))
           (_i2   (l0-morphism-tlb-install! tlb 'lemma-defeated lanes 1 0 5 #t (lambda (_a) 77)))
           (tasks (let lp ((i 0) (acc '()))
                    (if (fx>= i 16) (reverse acc)
                      (let ((cls  (case (modulo i 4)
                                    ((0) (list c0 c1 c2)) ((1) (list c2 c0 c3))
                                    ((2) (list c3 c1 c0)) (else (list c1 c3 c2))))
                            (sem  (if (fx< i 8) (fx+ 200 (modulo i 4)) 0))
                            (traj (list (fx+ 2 (modulo i 4)) (fx+ 6 (modulo i 4))))
                            (pcid (if (fx>= i 12) 2 1))
                            (l0k  (if (fx>= i 12) 'lemma-defeated #f))
                            (o-rd (cond ((fx= i 0) '(3)) ((fx= i 1) '(5)) ((fx= i 2) '(2)) (else '())))
                            (o-df (cond ((fx= i 0) '(2)) ((fx= i 1) '(6)) (else '())))
                            (o-rk (cond ((fx= i 0) '(0)) ((fx= i 1) '(1)) ((fx= i 2) '(0)) (else '())))
                            (hyd  (if (fx= (modulo i 4) 0) 256 0)))
                        (lp (fx+ i 1)
                            (cons (make-actor-epistemic-task-spec
                                    i cls traj premise-clause-id: pcid semantic-promise-digest: sem
                                    l0-query-key: l0k l0-fwht-lanes: (and l0k lanes)
                                    oestm-read-clauses: o-rd oestm-defeat-clauses: o-df
                                    oestm-rank-indices: o-rk oestm-rank-delta: (if (null? o-rk) 0 2)
                                    hydration-floats: hyd)
                                  acc)))))))
      (let-values (((eq-0ulp? par-r _ser-r) (edvm-verify-actor-mesh-vs-serial-0ulp! mm tasks 4)))
        (let* ((par-l0 (edvm-run-actor-epistemic-mesh!
                         mm tasks worker-lanes: 4 shared-l0-tlb: tlb
                         l0-plasticity-epoch: 1 l0-base-dred-epoch: 0))
               (cgain  (actor-epistemic-mesh-receipt-canonical-shannon-gain par-r))
               (m-ok?  (and eq-0ulp?
                            (fx= (actor-epistemic-mesh-receipt-sf-leader-waves par-r) 4)
                            (fx= (actor-epistemic-mesh-receipt-sf-coalesced-followers par-r) 4)
                            (fx= (actor-epistemic-mesh-receipt-canonical-physical-slabs par-r) 4)
                            (fl>= cgain 12.0)
                            (fx= (actor-epistemic-mesh-receipt-oestm-committed-count par-r) 2)
                            (fx= (actor-epistemic-mesh-receipt-oestm-rejected-count par-r) 1)
                            (fx= (actor-epistemic-mesh-receipt-stale-l0-hits par-l0) 0)
                            (fx= (actor-epistemic-mesh-receipt-linear-dma-double-frees par-r) 0)
                            (fx= (actor-epistemic-mesh-receipt-preempt-copied-bytes par-r) 0)
                            (actor-epistemic-mesh-receipt-meets-interactive-slo? par-r))))
          (model-destroy! mm)
          (values csg-ok? csg-gain m-ok? cgain))))))
