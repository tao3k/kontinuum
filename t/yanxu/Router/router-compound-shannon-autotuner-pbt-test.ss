;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Router.compound-shannon-autotuner`
;;; (`t/yanxu/Router/router-compound-shannon-autotuner-pbt-test.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/router/spec-forest-risk-governor/types sfr-t.)
        :tao3k/kontinuum/router/compound-shannon-autotuner/types
        :tao3k/kontinuum/router/compound-shannon-autotuner/objects
        :tao3k/kontinuum/router/compound-shannon-autotuner/interface)

(export router-compound-shannon-autotuner-pbt-test)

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
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #f 4096)
        (sg.make-super32-page-dma-request 3 #f #f 1024 3072 #f 8192)))

(def (%mk-peers tenant dep)
  (list
    (efs.make-fabric-peer-transfer "tb5-host" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma 14 64 32768 dred-epoch: dep)
    (efs.make-fabric-peer-transfer "roce-host" 'rocev2 tenant 'gqa-moe 'bucket1-lemma 0 64 32768 dred-epoch: dep)
    (efs.make-fabric-peer-transfer "hixl-host" 'hixl tenant 'mla-moe 'bucket3-failover-cut 0 2048 131072 dred-epoch: dep)))

(def (%mk-branches dep)
  (list
    (stw-t.make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 15)
    (stw-t.make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 25)
    (stw-t.make-spec-tree-branch-node 2  0 1 #f dep 102 65536 4096 30)
    (stw-t.make-spec-tree-branch-node 3  0 1 #t dep 103 65536 4096 15)
    (stw-t.make-spec-tree-branch-node 4  3 2 #f dep 104 65536 4096 10)
    (stw-t.make-spec-tree-branch-node 5  1 2 #f dep 105 65536 4096 15)))

(def router-compound-shannon-autotuner-pbt-test
  (test-suite "Router.compound-shannon-autotuner PBT"
    (test-case "Data-driven compound 4D-Pareto operating points: >35x compound gain & exact 0-risk fallback"
      (reset-router-compound-shannon-autotuner-metrics!)
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring    (create-command-ring 64))
               (brs     (%mk-branches 5))
               (reqs    (list (sfr-t.make-spec-forest-tenant-request "tenant-alpha" 1 120 5 brs)
                              (sfr-t.make-spec-forest-tenant-request "tenant-rogue" 99 120 5 brs)))
               (tp      (wfo-t.make-thermal-pressure-telemetry 85 82 65 80 92 0 'champ-a 'champ-b #f 900 600))
               (obs-lo  (make-compound-telemetry-observation 1400 320000 36 262144 #t #f))
               (obs-md  (make-compound-telemetry-observation 3200 140000 36 262144 #t #f))
               (obs-hi  (make-compound-telemetry-observation 6400 25000  36 262144 #t #f))
               (rc-lo   (router-autotune-compound-shannon-operating-point!
                          ring 'metal "tenant-alpha" 1 5 120 obs-lo reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (rc-md   (router-autotune-compound-shannon-operating-point!
                          ring 'metal "tenant-alpha" 1 5 120 obs-md reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (rc-hi   (router-autotune-compound-shannon-operating-point!
                          ring 'metal "tenant-alpha" 1 5 120 obs-hi reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq)))
          (check (compound-shannon-autotune-receipt-admitted? rc-lo) => #t)
          (check (compound-shannon-autotune-receipt-cegar-bitplane-regime rc-lo) => 'msb-8bit-cegar)
          (check (compound-shannon-autotune-receipt-bitplane-active-planes rc-lo) => 8)
          (check (compound-shannon-autotune-receipt-exact-lossless-fallback? rc-lo) => #f)
          (check (compound-shannon-autotune-receipt-risk-ledger-conserved? rc-lo) => #t)
          (check (fx+ (compound-shannon-autotune-receipt-admitted-risk-mnats rc-lo)
                      (compound-shannon-autotune-receipt-remaining-risk-mnats rc-lo)) => 120)
          (check (compound-shannon-autotune-receipt-command-buffers-emitted rc-lo) => 1)
          (check (compound-shannon-autotune-receipt-host-sync-barriers rc-lo) => 0)
          (check (compound-shannon-autotune-receipt-interstage-hbm-spill-bytes rc-lo) => 0)
          (check (compound-shannon-autotune-receipt-cross-tenant-branch-leaks rc-lo) => 0)
          (check (compound-shannon-autotune-receipt-zone0-local-pin-preserved? rc-lo) => #t)
          (check (compound-shannon-autotune-receipt-tb5-active-uc-qps rc-lo) => 10)
          (check (compound-shannon-autotune-receipt-tb5-deflected-qps rc-lo) => 4)
          (check (fl> (compound-shannon-autotune-receipt-compound-shannon-gain rc-lo) 35.0) => #t)
          ;; Moderate regime -> msb-16bit-cegar
          (check (compound-shannon-autotune-receipt-cegar-bitplane-regime rc-md) => 'msb-16bit-cegar)
          (check (compound-shannon-autotune-receipt-risk-ledger-conserved? rc-md) => #t)
          ;; High-entropy / low-margin -> automatic exact 32-bit 0-quant-risk fallback!
          (check (compound-shannon-autotune-receipt-cegar-bitplane-regime rc-hi) => 'exact-full-32bit)
          (check (compound-shannon-autotune-receipt-exact-lossless-fallback? rc-hi) => #t)
          (check (compound-shannon-autotune-receipt-risk-ledger-conserved? rc-hi) => #t))))

    (test-case "Red-team fail-closed: sub-Shannon spoof, 0-ULP drift, risk overdraft, multi-CB split"
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring    (create-command-ring 64))
               (brs     (%mk-branches 5))
               (reqs    (list (sfr-t.make-spec-forest-tenant-request "tenant-alpha" 1 120 5 brs)))
               (tp      (wfo-t.make-thermal-pressure-telemetry 68 82 60 80 92 0 'champ-a 'champ-b #f 900 600))
               (obs-sp  (make-compound-telemetry-observation 1400 320000 36 262144 #t #t))
               (obs-dr  (make-compound-telemetry-observation 1400 320000 36 262144 #f #f))
               (obs-ok  (make-compound-telemetry-observation 1400 320000 36 262144 #t #f))
               (r-sp    (router-autotune-compound-shannon-operating-point! ring 'metal "tenant-alpha" 1 5 120 obs-sp reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (r-dr    (router-autotune-compound-shannon-operating-point! ring 'metal "tenant-alpha" 1 5 120 obs-dr reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (r-od    (router-autotune-compound-shannon-operating-point! ring 'metal "tenant-alpha" 1 5 120 obs-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq allow-risk-overdraft?: #t))
               (r-mcb   (router-autotune-compound-shannon-operating-point! ring 'metal "tenant-alpha" 1 5 120 obs-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq requested-command-buffers: 2)))
          (check (compound-shannon-autotune-receipt-admitted? r-sp) => #f)
          (check (compound-shannon-autotune-receipt-verdict-tag r-sp) => 'rejected-sub-shannon-telemetry-spoof)
          (check (compound-shannon-autotune-receipt-verdict-tag r-dr) => 'rejected-zero-ulp-parity-drift)
          (check (compound-shannon-autotune-receipt-verdict-tag r-od) => 'rejected-risk-budget-overdraft)
          (check (compound-shannon-autotune-receipt-verdict-tag r-mcb) => 'rejected-multi-cb-split))))

    (test-case "Sealed ScopeType and 1/5 LeanPoo selective policy recertification"
      (check (element? RouterCompoundShannonAutotunerScopeType (.@ CompoundShannonAutotuner core exports)) => #t)
      (check (engine-contract-admissible? RouterCompoundShannonAutotunerProto. 'test) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (router-recertify-compound-autotuner-policy! obl 140 10 1))
                         ((bad1? _p1 _c1)   (router-recertify-compound-autotuner-policy! obl 140 12 1))
                         ((bad2? _p2 _c2)   (router-recertify-compound-autotuner-policy! obl 140 10 2)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
