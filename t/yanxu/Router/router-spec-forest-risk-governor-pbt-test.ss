;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Router.spec-forest-risk-governor`
;;; (`t/yanxu/Router/router-spec-forest-risk-governor-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types wfo-t.)
        :tao3k/kontinuum/router/spec-forest-risk-governor/types
        :tao3k/kontinuum/router/spec-forest-risk-governor/objects
        :tao3k/kontinuum/router/spec-forest-risk-governor/interface)

(export router-spec-forest-risk-governor-pbt-test)

(def (%mk-vq)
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

(def (%mk-pages)
  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)))

(def (%mk-peers tenant dep)
  (list
    (efs.make-fabric-peer-transfer "tb5-host" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma 14 64 32768 dred-epoch: dep)
    (efs.make-fabric-peer-transfer "roce-host" 'rocev2 tenant 'gqa-moe 'bucket1-lemma 0 64 32768 dred-epoch: dep)
    (efs.make-fabric-peer-transfer "hixl-host" 'hixl tenant 'mla-moe 'bucket3-failover-cut 0 2048 131072 dred-epoch: dep)))

(def (%mk-branches dep)
  ;; Live risks: 20 + 35 + 40 = 95 <= 105; branch 5 (risk 30 > rem 10) must demote to exact 0-risk fallback!
  ;; Branch 3 (DRed refuted) and descendant 4 must be pruned pre-emit (0 risk spent, 0 waves emitted).
  (list
    (stw-t.make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 20)
    (stw-t.make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 35)
    (stw-t.make-spec-tree-branch-node 2  0 1 #f dep 102 65536 4096 40)
    (stw-t.make-spec-tree-branch-node 3  0 1 #t dep 103 65536 4096 15)
    (stw-t.make-spec-tree-branch-node 4  3 2 #f dep 104 65536 4096 10)
    (stw-t.make-spec-tree-branch-node 5  1 2 #f dep 105 65536 4096 30)))

(def router-spec-forest-risk-governor-pbt-test
  (test-suite "Router.spec-forest-risk-governor PBT"
    (test-case "Conformal risk ledger conservation, exact 0-risk fallback, multi-tenant isolation, and TB5 coupling"
      (reset-router-spec-forest-risk-governor-metrics!)
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring  (create-command-ring 64))
               (brs   (%mk-branches 5))
               (reqs  (list (make-spec-forest-tenant-request "tenant-alpha" 1 105 5 brs)
                            (make-spec-forest-tenant-request "tenant-rogue" 1 105 5 brs)
                            (make-spec-forest-tenant-request "tenant-alpha" 99 105 5 brs)))
               (tp    (wfo-t.make-thermal-pressure-telemetry 85 82 65 80 92 0 'champ-a 'champ-b #f 900 600))
               (rc    (router-govern-spec-forest-risk!
                        ring 'metal "tenant-alpha" 1 5 105 reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5)
                        vq-idx w-flat hq)))
          (check (spec-forest-risk-receipt-admitted? rc) => #t)
          (check (spec-forest-risk-receipt-verdict-tag rc) => 'admitted-conformal-risk-spec-forest)
          ;; Risk ledger conservation: 20 + 35 + 40 = 95 spent, 10 remaining, 95 + 10 == 105
          (check (spec-forest-risk-receipt-admitted-risk-mnats rc) => 95)
          (check (spec-forest-risk-receipt-remaining-risk-mnats rc) => 10)
          (check (spec-forest-risk-receipt-risk-ledger-conserved? rc) => #t)
          (check (spec-forest-risk-receipt-exact-fallback-branches rc) => 1)
          ;; Multi-tenant cryptographic isolation: 2 cross-tenant/domain requests blocked, 0 leaks
          (check (spec-forest-risk-receipt-cross-tenant-blocked rc) => 2)
          (check (spec-forest-risk-receipt-cross-tenant-branch-leaks rc) => 0)
          ;; Kernel pre-emit pruning & thermal/TB5 coupling
          (check (spec-forest-risk-receipt-emitted-branches rc) => 4)
          (check (spec-forest-risk-receipt-pruned-refuted-branches rc) => 2)
          (check (spec-forest-risk-receipt-refuted-branch-waves-emitted rc) => 0)
          (check (spec-forest-risk-receipt-topo-order-violations rc) => 0)
          (check (spec-forest-risk-receipt-effective-tier rc) => 'S1)
          (check (spec-forest-risk-receipt-zone0-local-pin-preserved? rc) => #t)
          (check (spec-forest-risk-receipt-tb5-active-uc-qps rc) => 10)
          (check (spec-forest-risk-receipt-tb5-deflected-qps rc) => 4)
          (check (spec-forest-risk-receipt-honest-false-slashes rc) => 0)
          (check (fl> (spec-forest-risk-receipt-shannon-forest-gain rc) 4.0) => #t))))

    (test-case "Red-team fail-closed: risk overdraft, cross-tenant merge, negative risk, Zone-0 evict, topo violation"
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring  (create-command-ring 64))
               (brs   (%mk-branches 5))
               (reqs  (list (make-spec-forest-tenant-request "tenant-alpha" 1 105 5 brs)))
               (tp    (wfo-t.make-thermal-pressure-telemetry 68 82 60 80 92 0 'champ-a 'champ-b #f 900 600))
               (r-od  (router-govern-spec-forest-risk! ring 'metal "tenant-alpha" 1 5 105 reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq allow-risk-overdraft?: #t))
               (r-xt  (router-govern-spec-forest-risk! ring 'metal "tenant-alpha" 1 5 105 reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq allow-cross-tenant-merge?: #t))
               (r-z0  (router-govern-spec-forest-risk! ring 'metal "tenant-alpha" 1 5 105 reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq allow-zone0-evict?: #t))
               (neg-r (list (make-spec-forest-tenant-request "tenant-alpha" 1 105 5 (list (stw-t.make-spec-tree-branch-node 0 -1 0 #f 5 100 65536 4096 -5)))))
               (r-neg (router-govern-spec-forest-risk! ring 'metal "tenant-alpha" 1 5 105 neg-r tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq)))
          (check (spec-forest-risk-receipt-admitted? r-od) => #f)
          (check (spec-forest-risk-receipt-verdict-tag r-od) => 'rejected-risk-budget-overdraft)
          (check (spec-forest-risk-receipt-verdict-tag r-xt) => 'rejected-cross-tenant-branch-leak)
          (check (spec-forest-risk-receipt-admitted? r-z0) => #f)
          (check (spec-forest-risk-receipt-verdict-tag r-neg) => 'rejected-negative-branch-risk))))

    (test-case "Sealed ScopeType and 1/5 LeanPoo selective policy recertification"
      (check (element? RouterSpecForestRiskGovernorScopeType (.@ SpecForestRiskGovernor core exports)) => #t)
      (check (engine-contract-admissible? RouterSpecForestRiskGovernorProto. 'test) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (router-recertify-spec-forest-risk-policy! obl 120 10))
                         ((bad1? _p1 _c1)   (router-recertify-spec-forest-risk-policy! obl 600 10))
                         ((bad2? _p2 _c2)   (router-recertify-spec-forest-risk-policy! obl 105 12)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
