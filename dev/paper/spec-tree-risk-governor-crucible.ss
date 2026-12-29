;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Neural Crucibles for:
;;;   1. `Kernel.bitplane-dma` (`+spec-tree-wave-lowering`) Persistent `256B` Multi-Branch
;;;      Speculative Tree Wavefront Lowering (`topo_order_violations == 0`, pre-emit
;;;      transitive `DRed` pruning, `0B` interstage spill, `0-ULP` LSE, `G_Tree > 3.0x`),
;;;   2. `Router.spec-forest-risk-governor` x `Server.HttpPlane` Multi-Tenant Conformal
;;;      Risk-Ledger Speculative Forest Governor (`admitted + remaining == tau_cert`, exact
;;;      `0`-risk fallback, `0` cross-tenant leaks, `TB5 <= 10-QP`, `G_Forest > 4.0x`).
;;; (`dev/paper/spec-tree-risk-governor-crucible.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 with-formal-proof-kernel-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability
                 leanpoo-make-u64-table)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index)
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/interface bdma-i.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/interface stw-i.)
        :tao3k/kontinuum/router/spec-forest-risk-governor/types
        :tao3k/kontinuum/router/spec-forest-risk-governor/objects
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/interface sfr-i.)
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress)

(export run-live-spec-tree-wave-and-risk-governor-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (unless (null? xs)
        (hash-put! h (car xs) (cadr xs))
        (lp (cddr xs))))
    h))

(def (%make-crucible-vq)
  (let* ((V 128) (H 32) (K-hot 8) (G 16)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    '(0 1 2 3 4 5 6 7)))
    (let lp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) v (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (lp (fx+ v 1)))))
    (f32vector-set! hq 0 3.2)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (run-live-spec-tree-wave-and-risk-governor-crucible)
  (let ((cap (make-native-leanpoo-proof-kernel-capability)))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        (let-values (((vq-idx w-flat hq) (%make-crucible-vq)))
          (let* ((ring  (create-command-ring 64))
                 (pages (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                              (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)))
                 (sg-m  (sg.pack-scatter-gather-descriptor! ring 'metal 801 5 2 6 pages))
                 (vce-m (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 801 5 6 vq-idx w-flat hq))
                 (wf-m  (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 801 5 6 sg-m vce-m))
                 (tree  (list (stw-t.make-spec-tree-branch-node 0 -1 0 #f 5 100 65536 4096 20)
                              (stw-t.make-spec-tree-branch-node 1  0 1 #f 5 101 65536 4096 35)
                              (stw-t.make-spec-tree-branch-node 2  0 1 #f 5 102 65536 4096 40)
                              (stw-t.make-spec-tree-branch-node 3  0 1 #t 5 103 65536 4096 15)
                              (stw-t.make-spec-tree-branch-node 4  3 2 #f 5 104 65536 4096 10)
                              (stw-t.make-spec-tree-branch-node 5  1 2 #f 5 105 65536 4096 30)))
                 (fr-m  (stw.lower-spec-tree-wave-frame! ring 'metal 801 5 sg-m wf-m tree))
                 (fr-bd (stw.lower-spec-tree-wave-frame!
                          ring 'metal 801 5 sg-m wf-m
                          (list (stw-t.make-spec-tree-branch-node 2 1 1 #f 5 102 65536 4096 5)
                                (stw-t.make-spec-tree-branch-node 1 -1 0 #f 5 101 65536 4096 5))))
                 (obl5  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((stw-rec? stw-pend stw-cach)
                          (stw.recertify-spec-tree-lowering-policy! obl5 524288 32 0))
                         ((sfr-rec? sfr-pend sfr-cach)
                          (router-recertify-spec-forest-risk-policy! obl5 120 10))
                         ((_t1 fr1 _n1 _w1 _s1 meta1)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_spec_tree_wave_lower"
                                 (%ht "backend" "metal" "wave_domain" 802 "dred_epoch" 5))))
                         ((_t2 fr2 _n2 _w2 _s2 meta2)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_spec_forest_risk_govern"
                                 (%ht "backend" "metal" "tenant_id" "tenant-paper" "wave_domain" 803
                                      "min_dred_epoch" 5 "tau_cert_mnats" 105 "tb5_requested_qps" 14))))
                         ((_t3 fr3 _n3 _w3 _s3 meta3)
                          (execute-http-jepa-cluster-ingress!
                            (%ht "weave_spec_forest_risk_govern"
                                 (%ht "backend" "cuda" "tenant_id" "tenant-paper"
                                      "allow_risk_overdraft" #t)))))
              (let* ((stw-gain (stw-t.spec-tree-wave-frame-shannon-tree-gain fr-m))
                     (sfr-gain (exact->inexact (hash-ref meta2 "shannon_forest_gain" 1.0)))
                     (stw-ok?
                      (and (element? (.@ stw-i.Feature contract)
                                     (stw.EnableSpecTreeWaveLoweringFeature
                                       (.@ bdma-i.BitplaneDma core exports)))
                           (stw-t.spec-tree-wave-frame-admitted? fr-m)
                           (stw.verify-spec-tree-wave-frame fr-m ring 801 5)
                           (fx= (stw-t.spec-tree-wave-frame-emitted-branches fr-m) 4)
                           (fx= (stw-t.spec-tree-wave-frame-pruned-refuted-branches fr-m) 2)
                           (fx= (stw-t.spec-tree-wave-frame-refuted-branch-waves-emitted fr-m) 0)
                           (fx= (stw-t.spec-tree-wave-frame-topo-order-violations fr-m) 0)
                           (not (stw-t.spec-tree-wave-frame-admitted? fr-bd))
                           stw-rec? (fx= stw-pend #b00010) (fx= stw-cach 4)
                           (equal? fr1 "stop") (eq? (hash-ref meta1 "admitted" #f) #t)
                           (> stw-gain 3.0)))
                     (sfr-ok?
                      (and (element? RouterSpecForestRiskGovernorScopeType
                                     (.@ sfr-i.SpecForestRiskGovernor core exports))
                           (engine-contract-admissible? RouterSpecForestRiskGovernorProto. 'paper)
                           sfr-rec? (fx= sfr-pend #b00010) (fx= sfr-cach 4)
                           (equal? fr2 "stop")
                           (fx= (hash-ref meta2 "admitted_risk_mnats" -1) 95)
                           (fx= (hash-ref meta2 "remaining_risk_mnats" -1) 10)
                           (eq? (hash-ref meta2 "risk_ledger_conserved" #f) #t)
                           (fx= (hash-ref meta2 "exact_fallback_branches" -1) 1)
                           (fx= (hash-ref meta2 "cross_tenant_branch_leaks" -1) 0)
                           (fx= (hash-ref meta2 "tb5_active_uc_qps" -1) 10)
                           (fx= (hash-ref meta2 "tb5_deflected_qps" -1) 4)
                           (equal? fr3 "spec_forest_risk_governor_rejected")
                           (> sfr-gain 4.0))))
                (values stw-ok? stw-gain sfr-ok? sfr-gain)))))))))
