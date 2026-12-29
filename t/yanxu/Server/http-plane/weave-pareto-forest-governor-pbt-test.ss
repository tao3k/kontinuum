;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & End-to-End Tests for `WEAVE x Server` Multi-Agent Quotient
;;; Speculative Forest Coalescer & Quiescent 4D Pareto Telemetry Self-Tuner:
;;;   1. `K = 4` coherent same-tenant agents coalesce into `1` `SRFI-226` `OESTM`
;;;      single-flight speculative-tree superwave (`followers == 3`, `100% 0-ULP`
;;;      per-agent token & `fnv64` identity, `double_frees == 0`);
;;;   2. Distinct `plasticity-epoch` / `dred-epoch` and cross-tenant requests with
;;;      identical subgoal keys are strictly isolated (`cross_tenant_leaks == 0`,
;;;      `cross_epoch_alias_faults == 0`);
;;;   3. Turn-quiescent 4D Pareto self-tuner rejects mid-wave tearing, single-axis
;;;      risk/latency regressions, IPC marshaling tax, and TOCTOU digest tampering,
;;;      and promotes strictly Pareto-dominant policies with `1/5` `closePending`.

(import :std/test
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-pareto-forest-governor)

(export weave-pareto-forest-governor-pbt-test)

(def weave-pareto-forest-governor-pbt-test
  (test-suite "WEAVE x Server Quotient Speculative Forest & Quiescent 4D Pareto Governor PBT"

    (test-case "Multi-agent quotient speculative forest coalesces K=4 coherent agents at 0-ULP and isolates epochs/tenants"
      (reset-weave-pareto-forest-metrics!)
      (let* ((cap  (make-native-leanpoo-proof-kernel-capability))
             (dcap (make-hermetic-host-block-device-capability))
             (nl 2) (hdim 32) (moed 16) (nexp 4) (vsz 64) (ldim 16))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (with-host-block-device-capability dcap
              (lambda ()
                (let* ((m    (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed 0 vsz 4 20261601))
                       (peng (create-jepa-ascent-provenance-engine))
                       (jrt  (create-jepa-world-runtime ldim 4 provenance-engine: peng))
                       (cal  (create-online-jepa-epistemic-calibrator
                               jrt ldim rank: 4 frobenius-cap: 1.25 learning-rate: 0.65 surprise-threshold: 0.04))
                       (bank (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3
                               expert-bytes: (* 3 hdim moed 4)))
                       (pst  (create-physical-elastic-moe-store
                               nl nexp hdim moed eora-rank: 2 backing-path: "mem://wpf-test.bin"))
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
                  (when (not (fx= (model-ssm-decoupled m) 0))
                    (emmu-arena-attach-ssm-pool! ar 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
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
                         (s-a1 (emmu-seq-create ar 16))
                         (s-ep (emmu-seq-create ar 16))
                         (s-t2 (emmu-seq-create ar 16)))
                    (for-each (lambda (sq)
                                (let ((mf (attach-edvm-manifold! sq (create-edvm-seq-manifold 64 nl))))
                                  (edvm-manifold-set-moe-residency-bank! mf bank)))
                              (list s-a1 s-ep s-t2))
                    (let lp ((xs '(2 4 6 8)) (p 0))
                      (when (pair? xs)
                        (for-each (lambda (sq) (forward-row-step! m sq p (car xs) #f #f 0 nl #f))
                                  (list so s-a1 s-ep s-t2))
                        (lp (cdr xs) (fx+ p 1))))
                    (let-values (((w0 _l0 f0) (forward-row-step! m so 4 12 #f #t 0 nl #f)))
                      (let-values (((w1 _l1 f1) (forward-row-step! m so 5 w0 #f #t 0 nl #f)))
                        (let* ((tree (list (make-speculative-tree-node 0 -1 12 1 10 0 #f)
                                           (make-speculative-tree-node 1 0 (fxmodulo (fx+ w0 7) vsz) 4 10 0 #f)
                                           (make-speculative-tree-node 2 0 w0 2 10 0 #f)))
                               (mk-req (lambda (aid tid dom pep dep sq)
                                         (make-weave-forest-agent-request
                                           aid tid dom 901 pep dep 'shared-lemma 10 sq 4 '(1 2 3)
                                           '(2 4) "多智能体协同商空间投机树推演。" tree z0 zg #f 2)))
                               ;; 4 coherent tenant-alpha agents + 1 newer-epoch tenant-alpha agent + 1 tenant-beta agent
                               (reqs   (list (mk-req 'ag-1 "tenant-alpha" #xBEEF 1 1 s-a1)
                                             (mk-req 'ag-2 "tenant-alpha" #xBEEF 1 1 s-a1)
                                             (mk-req 'ag-3 "tenant-alpha" #xBEEF 1 1 s-a1)
                                             (mk-req 'ag-4 "tenant-alpha" #xBEEF 1 1 s-a1)
                                             (mk-req 'ag-ep2 "tenant-alpha" #xBEEF 2 1 s-ep)
                                             (mk-req 'ag-beta "tenant-beta" #xCAFE 1 1 s-t2)))
                               (brcpt  (weave-forest-serve-multi-agent-batch! fg m reqs)))
                          (check (weave-forest-batch-receipt-admitted-agents brcpt) => 6)
                          (check (weave-forest-batch-receipt-tenant-partitions brcpt) => 2)
                          ;; 1 leader for ag-1..4 + 1 leader for ag-ep2 + 1 leader for ag-beta = 3 leaders, 3 followers!
                          (check (weave-forest-batch-receipt-leader-superwaves brcpt) => 3)
                          (check (weave-forest-batch-receipt-coalesced-follower-agents brcpt) => 3)
                          (check (weave-forest-batch-receipt-cross-tenant-leaks brcpt) => 0)
                          (check (weave-forest-batch-receipt-cross-epoch-alias-faults brcpt) => 0)
                          (check (weave-forest-batch-receipt-linear-dma-double-frees brcpt) => 0)
                          (check (< (weave-forest-batch-receipt-physical-shannon-bytes brcpt)
                                    (weave-forest-batch-receipt-uncoalesced-herd-bytes brcpt)) => #t)
                          (let ((g1 (weave-closed-loop-turn-receipt-closed-loop-shannon-gain
                                      (cdar (weave-forest-batch-receipt-agent-turn-receipts brcpt)))))
                            (check (> (weave-forest-batch-receipt-forest-shannon-gain brcpt) 2.5) => #t)
                            (check (>= (weave-forest-batch-receipt-forest-shannon-gain brcpt)
                                       (* 1.99 g1)) => #t))
                          ;; All 6 agents MUST obtain exact 0-ULP `(list w0 w1)` & `(list f0 f1)` parity!
                          (for-each
                            (lambda (pair)
                              (let ((tr (cdr pair)))
                                (check (weave-closed-loop-turn-receipt-accepted-tokens tr) => (list w0 w1))
                                (check (weave-closed-loop-turn-receipt-accepted-logits-fnv64 tr) => (list f0 f1))))
                            (weave-forest-batch-receipt-agent-turn-receipts brcpt)))))
                    ;; Quiescent 4D Pareto self-tuning tests (mid-wave tearing, regression, IPC tax, TOCTOU, strict promotion)
                    (let ((v-good (make-evolution-cost-vector #t 900 262144 14000 60))
                          (v-reg  (make-evolution-cost-vector #t 700 262144 14000 85)) ;; risk regresses 75 -> 85!
                          (v-next (make-evolution-cost-vector #t 720 196608 11000 52)))
                      (pareto-governor-enter-wave! (weave-pareto-forest-governor-pareto-gov fg))
                      (let ((vmid (weave-pareto-propose-quiescent-self-tune!
                                    fg 'midwave-attempt v-good new-calibrated-fe-cap: 520)))
                        (check (pareto-evolution-verdict-admitted? vmid) => #f)
                        (check (pareto-evolution-verdict-reason vmid) => 'midwave-non-quiescent-rejected))
                      (pareto-governor-exit-wave! (weave-pareto-forest-governor-pareto-gov fg))
                      (let ((vreg (weave-pareto-propose-quiescent-self-tune!
                                    fg 'risk-regression v-reg new-calibrated-fe-cap: 520))
                            (vipc (weave-pareto-propose-quiescent-self-tune!
                                    fg 'ipc-marshaled v-good new-calibrated-fe-cap: 520 proof-marshaled-bytes: 128))
                            (vtoc (weave-pareto-propose-quiescent-self-tune!
                                    fg 'tampered-digest v-good new-calibrated-fe-cap: 520 claimed-digest: "deadbeef"))
                            (vok1 (weave-pareto-propose-quiescent-self-tune!
                                    fg 'pareto-fe-tighten v-good new-calibrated-fe-cap: 520))
                            (vok2 (weave-pareto-propose-quiescent-self-tune!
                                    fg 'pareto-confirm-tune v-next new-confirm-turns: 2)))
                        (check (pareto-evolution-verdict-admitted? vreg) => #f)
                        (check (pareto-evolution-verdict-reason vreg) => 'pareto-or-envelope-rejected)
                        (check (pareto-evolution-verdict-admitted? vipc) => #f)
                        (check (pareto-evolution-verdict-reason vipc) => 'toctou-or-ipc-rejected)
                        (check (pareto-evolution-verdict-admitted? vtoc) => #f)
                        (check (pareto-evolution-verdict-reason vtoc) => 'toctou-or-ipc-rejected)
                        (check (pareto-evolution-verdict-admitted? vok1) => #t)
                        (check (pareto-evolution-verdict-pending-mask vok1) => #b01000)
                        (check (pareto-evolution-verdict-cert-mask vok1) => #b11111)
                        (check (pareto-evolution-verdict-proof-marshaled-bytes vok1) => 0)
                        (check (weave-epistemic-gateway-calibrated-fe-cap gw) => 520)
                        (check (pareto-evolution-verdict-admitted? vok2) => #t)
                        (check (pareto-evolution-verdict-pending-mask vok2) => #b00100)
                        (check (pareto-evolution-verdict-cert-mask vok2) => #b11111)
                        (check (weave-epistemic-gateway-confirm-turns gw) => 2)))
                    (for-each emmu-seq-release-all! (list so s-a1 s-ep s-t2)))
                  (physical-elastic-moe-store-close! pst)
                  (emmu-arena-destroy! ar)
                  (model-destroy! m))))))))))
