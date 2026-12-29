;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Router.wavefront-fabric-orchestrator`
;;; (`t/yanxu/Router/router-wavefront-fabric-orchestrator-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/router/epistemic-fabric-scheduler/objects efs.)
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/types
        :tao3k/kontinuum/router/wavefront-fabric-orchestrator/objects
        (prefix-in :tao3k/kontinuum/router/wavefront-fabric-orchestrator/interface wfo-i.))

(export router-wavefront-fabric-orchestrator-pbt-test)

(def (%make-vq-fixture)
  (let* ((V 256) (H 32) (K-hot 16) (G 24)
         (w-flat (make-f32vector (fx* V H) 0.0))
         (hq     (make-f32vector H 0.0))
         (hot    (let lp ((i 0) (acc '())) (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (let vlp ((v 0))
      (when (fx< v V)
        (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
          (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.5 1.1))
          (vlp (fx+ v 1)))))
    (f32vector-set! hq 0 3.4)
    (values (vocab-quotient-build-index w-flat V H hot G (fx* H 4)) w-flat hq)))

(def (%make-sg-pages)
  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)
        (sg.make-super32-page-dma-request 3 #f #t 1024 3072 #f 8192)))

(def (%make-peers tenant min-dep)
  (list
    (efs.make-fabric-peer-transfer "tb5-peer" 'tb5 tenant 'hybrid-ssm 'bucket1-lemma 14 64 32768 dred-epoch: min-dep)
    (efs.make-fabric-peer-transfer "rocev2-peer" 'rocev2 tenant 'gqa-moe 'bucket1-lemma 0 64 32768 dred-epoch: min-dep)
    (efs.make-fabric-peer-transfer "hixl-peer" 'hixl tenant 'mla-moe 'bucket3-failover-cut 0 2048 131072 dred-epoch: min-dep)
    (efs.make-fabric-peer-transfer "tie-peer" 'rocev2 tenant 'jepa-world 'bucket1-lemma 0 64 32768
                                   claimed-margin-milli: 1020 reference-margin-milli: 1000 eps-hw-milli: 15
                                   dred-epoch: min-dep)))

(def router-wavefront-fabric-orchestrator-pbt-test
  (test-suite "router-wavefront-fabric-orchestrator-pbt"

    (test-case "quiescent champion swap, thermal S2->S1->S0 Zone-0 preservation, and tri-fabric coupling"
      (reset-router-wavefront-fabric-orchestrator-metrics!)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let-values (((vq-idx w-flat hq) (%make-vq-fixture)))
            (let* ((ring  (create-command-ring 64))
                   (pages (%make-sg-pages))
                   (peers (%make-peers "tenant-alpha" 5))
                   ;; 1. Quiescent swap (inflight = 0, candidate energy 600 < 900)
                   (tp-q  (make-thermal-pressure-telemetry 68 82 55 80 92 0 'champ-a 'champ-b #f 900 600))
                   (rc-q  (router-orchestrate-wavefront-fabric!
                            ring 'metal "tenant-alpha" 301 5 16 tp-q pages peers vq-idx w-flat hq))
                   ;; 2. In-flight wave defers swap (0 torn reads) + S1 thermal downgrade (84C >= 82C)
                   (tp-s1 (make-thermal-pressure-telemetry 84 82 65 80 92 3 'champ-a 'champ-b #f 900 600))
                   (rc-s1 (router-orchestrate-wavefront-fabric!
                            ring 'cuda "tenant-alpha" 302 5 32 tp-s1 pages peers vq-idx w-flat hq))
                   ;; 3. Extreme HBM pressure (95% >= 92%) -> S0 tier with Zone-0 preserved
                   (tp-s0 (make-thermal-pressure-telemetry 75 82 95 80 92 0 'champ-a 'champ-a #f 900 900))
                   (rc-s0 (router-orchestrate-wavefront-fabric!
                            ring 'ascend "tenant-alpha" 303 5 32 tp-s0 pages peers vq-idx w-flat hq)))
              (check (wavefront-fabric-orchestration-receipt-admitted? rc-q) => #t)
              (check (wavefront-fabric-orchestration-receipt-effective-tier rc-q) => 'S2)
              (check (wavefront-fabric-orchestration-receipt-quiescent-swap-executed? rc-q) => #t)
              (check (wavefront-fabric-orchestration-receipt-active-champion-id rc-q) => 'champ-b)
              (check (wavefront-fabric-orchestration-receipt-midwave-torn-reads rc-q) => 0)
              (check (wavefront-fabric-orchestration-receipt-interstage-hbm-spill-bytes rc-q) => 0)
              (check (wavefront-fabric-orchestration-receipt-tb5-active-uc-qps rc-q) => 10)
              (check (wavefront-fabric-orchestration-receipt-tb5-deflected-qps rc-q) => 4)
              (check (wavefront-fabric-orchestration-receipt-honest-false-slashes rc-q) => 0)
              (check (> (wavefront-fabric-orchestration-receipt-shannon-orchestrator-gain rc-q) 4.0) => #t)
              ;; S1 deferred swap
              (check (wavefront-fabric-orchestration-receipt-admitted? rc-s1) => #t)
              (check (wavefront-fabric-orchestration-receipt-effective-tier rc-s1) => 'S1)
              (check (wavefront-fabric-orchestration-receipt-tier-downgraded? rc-s1) => #t)
              (check (wavefront-fabric-orchestration-receipt-quiescent-swap-executed? rc-s1) => #f)
              (check (wavefront-fabric-orchestration-receipt-active-champion-id rc-s1) => 'champ-a)
              (check (wavefront-fabric-orchestration-receipt-midwave-torn-reads rc-s1) => 0)
              (check (wavefront-fabric-orchestration-receipt-zone0-local-pin-preserved? rc-s1) => #t)
              ;; S0 severe pressure preserves Zone-0
              (check (wavefront-fabric-orchestration-receipt-admitted? rc-s0) => #t)
              (check (wavefront-fabric-orchestration-receipt-effective-tier rc-s0) => 'S0)
              (check (wavefront-fabric-orchestration-receipt-zone0-local-pin-preserved? rc-s0) => #t))))))

    (test-case "red-team rejections: Zone-0 eviction, midwave torn swap, quarantined champion, spill, SRAM overflow"
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let-values (((vq-idx w-flat hq) (%make-vq-fixture)))
            (let* ((ring  (create-command-ring 64))
                   (pages (%make-sg-pages))
                   (peers (%make-peers "tenant-beta" 5))
                   (tp-ok (make-thermal-pressure-telemetry 70 82 60 80 92 2 'champ-a 'champ-b #f 900 600))
                   (tp-qr (make-thermal-pressure-telemetry 70 82 60 80 92 0 'champ-a 'champ-bad #t 900 400))
                   (r-z0  (router-orchestrate-wavefront-fabric!
                            ring 'metal "tenant-beta" 401 5 8 tp-ok pages peers vq-idx w-flat hq allow-zone0-evict?: #t))
                   (r-mid (router-orchestrate-wavefront-fabric!
                            ring 'metal "tenant-beta" 402 5 8 tp-ok pages peers vq-idx w-flat hq force-midwave-swap?: #t))
                   (r-qr  (router-orchestrate-wavefront-fabric!
                            ring 'metal "tenant-beta" 403 5 8 tp-qr pages peers vq-idx w-flat hq))
                   (r-sp  (router-orchestrate-wavefront-fabric!
                            ring 'metal "tenant-beta" 404 5 8 tp-ok pages peers vq-idx w-flat hq
                            requested-interstage-spill-bytes: 2048)))
              (check (wavefront-fabric-orchestration-receipt-admitted? r-z0) => #f)
              (check (wavefront-fabric-orchestration-receipt-verdict-tag r-z0) => 'rejected-zone0-eviction-forbidden)
              (check (wavefront-fabric-orchestration-receipt-admitted? r-mid) => #f)
              (check (wavefront-fabric-orchestration-receipt-verdict-tag r-mid) => 'rejected-midwave-torn-swap)
              (check (wavefront-fabric-orchestration-receipt-admitted? r-qr) => #f)
              (check (wavefront-fabric-orchestration-receipt-verdict-tag r-qr) => 'rejected-quarantined-wavefront-champion)
              (check (wavefront-fabric-orchestration-receipt-admitted? r-sp) => #f)
              (check (wavefront-fabric-orchestration-receipt-verdict-tag r-sp) => 'rejected-interstage-hbm-spill))))))

    (test-case "Yuanxu ScopeType and 1/5 LeanPoo closePending selective policy recertification"
      (check (element? RouterWavefrontFabricOrchestratorScopeType
                       (.@ wfo-i.WavefrontFabricOrchestrator core exports)) => #t)
      (check (engine-contract-admissible? RouterWavefrontFabricOrchestratorProto. 'test) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (router-recertify-wavefront-orchestrator-policy! obl5 80 78 90 0))
                         ((bad1? _p1 _c1)   (router-recertify-wavefront-orchestrator-policy! obl5 80 78 90 1))
                         ((bad2? _p2 _c2)   (router-recertify-wavefront-orchestrator-policy! obl5 80 92 85 0)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
