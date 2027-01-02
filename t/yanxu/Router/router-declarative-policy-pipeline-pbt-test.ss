;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Router.declarative-policy-pipeline`
;;; (`t/yanxu/Router/router-declarative-policy-pipeline-pbt-test.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/router/compound-shannon-autotuner/types csa-t.)
        :tao3k/kontinuum/router/declarative-policy-pipeline/types
        :tao3k/kontinuum/router/declarative-policy-pipeline/objects
        :tao3k/kontinuum/router/declarative-policy-pipeline/interface)

(export router-declarative-policy-pipeline-pbt-test)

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
    (stw-t.make-spec-tree-branch-node 4  1 2 #f dep 104 65536 4096 15)))

(def router-declarative-policy-pipeline-pbt-test
  (test-suite "Router.declarative-policy-pipeline PBT"
    (test-case "Rank-ordered 4-stage pipeline: >55x 4-layer compound gain & monotone residual tightening"
      (reset-router-declarative-policy-pipeline-metrics!)
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring    (create-command-ring 64))
               (brs     (%mk-branches 5))
               (reqs    (list (sfr-t.make-spec-forest-tenant-request "tenant-alpha" 1 120 5 brs)
                              (sfr-t.make-spec-forest-tenant-request "tenant-rogue" 99 120 5 brs)))
               (tp      (wfo-t.make-thermal-pressure-telemetry 68 82 60 80 92 0 'champ-a 'champ-b #f 900 600))
               (base-lo (csa-t.make-compound-telemetry-observation 1400 320000 36 262144 #t #f))
               ;; Clean residual (20 ppm < 100 ppm half-guard): keeps msb-8bit-cegar (>55x across 4 layers!)
               (rf-ok   (make-residual-feedback-observation base-lo 20 200 4))
               ;; Near-guard residual (130 ppm >= 100 ppm): monotonically tightens 8-bit -> msb-16bit-cegar!
               (rf-mid  (make-residual-feedback-observation base-lo 130 200 4))
               ;; Guard-breaching residual (220 ppm >= 200 ppm): escalates monotonically -> exact-full-32bit!
               (rf-hi   (make-residual-feedback-observation base-lo 220 200 4))
               (rc-ok   (router-execute-declarative-policy-pipeline!
                          ring 'metal "tenant-alpha" 1 5 120 rf-ok reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (rc-mid  (router-execute-declarative-policy-pipeline!
                          ring 'metal "tenant-alpha" 1 5 120 rf-mid reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq))
               (rc-hi   (router-execute-declarative-policy-pipeline!
                          ring 'metal "tenant-alpha" 1 5 120 rf-hi reqs tp
                          (%mk-pages) (%mk-peers "tenant-alpha" 5) vq-idx w-flat hq)))
          (check (declarative-policy-pipeline-receipt-admitted? rc-ok) => #t)
          (check (declarative-policy-pipeline-receipt-stage-order-monotone? rc-ok) => #t)
          (check (declarative-policy-pipeline-receipt-residual-tightened? rc-ok) => #f)
          (check (declarative-policy-pipeline-receipt-effective-bitplane-regime rc-ok) => 'msb-8bit-cegar)
          (check (declarative-policy-pipeline-receipt-stitched-layers rc-ok) => 4)
          (check (declarative-policy-pipeline-receipt-command-buffers-emitted rc-ok) => 1)
          (check (declarative-policy-pipeline-receipt-interlayer-host-bounces rc-ok) => 0)
          (check (declarative-policy-pipeline-receipt-slice-exit-flush-emitted? rc-ok) => #t)
          (check (declarative-policy-pipeline-receipt-risk-ledger-conserved? rc-ok) => #t)
          (check (declarative-policy-pipeline-receipt-zone0-local-pin-preserved? rc-ok) => #t)
          (check (declarative-policy-pipeline-receipt-tb5-active-uc-qps rc-ok) => 10)
          (check (fl> (declarative-policy-pipeline-receipt-pipeline-compound-shannon-gain rc-ok) 55.0) => #t)
          ;; Monotone residual tightening checks: 8 -> 16 -> 32 active bitplanes!
          (check (declarative-policy-pipeline-receipt-admitted? rc-mid) => #t)
          (check (declarative-policy-pipeline-receipt-residual-tightened? rc-mid) => #t)
          (check (declarative-policy-pipeline-receipt-effective-bitplane-regime rc-mid) => 'msb-16bit-cegar)
          (check (declarative-policy-pipeline-receipt-effective-active-planes rc-mid) => 16)
          (check (declarative-policy-pipeline-receipt-admitted? rc-hi) => #t)
          (check (declarative-policy-pipeline-receipt-residual-tightened? rc-hi) => #t)
          (check (declarative-policy-pipeline-receipt-effective-bitplane-regime rc-hi) => 'exact-full-32bit)
          (check (declarative-policy-pipeline-receipt-exact-lossless-fallback? rc-hi) => #t))))

    (test-case "Red-team fail-closed: out-of-order stages, disabled stage, inter-layer bounce, missing slice-exit flush"
      (let-values (((vq-idx w-flat hq) (%mk-vq)))
        (let* ((ring     (create-command-ring 64))
               (brs      (%mk-branches 5))
               (reqs     (list (sfr-t.make-spec-forest-tenant-request "tenant-alpha" 1 120 5 brs)))
               (tp       (wfo-t.make-thermal-pressure-telemetry 68 82 60 80 92 0 'champ-a 'champ-b #f 900 600))
               (base-lo  (csa-t.make-compound-telemetry-observation 1400 320000 36 262144 #t #f))
               (rf-ok    (make-residual-feedback-observation base-lo 20 200 4))
               (bad-st1  (reverse (make-default-router-declarative-policy-stages)))
               (bad-st2  (cdr (make-default-router-declarative-policy-stages)))
               (r-ord    (router-execute-declarative-policy-pipeline!
                           ring 'metal "tenant-alpha" 1 5 120 rf-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5)
                           vq-idx w-flat hq stages: bad-st1))
               (r-inc    (router-execute-declarative-policy-pipeline!
                           ring 'metal "tenant-alpha" 1 5 120 rf-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5)
                           vq-idx w-flat hq stages: bad-st2))
               (r-bnc    (router-execute-declarative-policy-pipeline!
                           ring 'metal "tenant-alpha" 1 5 120 rf-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5)
                           vq-idx w-flat hq requested-interlayer-bounces: 1))
               (r-fls    (router-execute-declarative-policy-pipeline!
                           ring 'metal "tenant-alpha" 1 5 120 rf-ok reqs tp (%mk-pages) (%mk-peers "tenant-alpha" 5)
                           vq-idx w-flat hq emit-slice-exit-flush?: #f)))
          (check (declarative-policy-pipeline-receipt-admitted? r-ord) => #f)
          (check (declarative-policy-pipeline-receipt-verdict-tag r-ord) => 'rejected-nonmonotone-or-incomplete-stage-pipeline)
          (check (declarative-policy-pipeline-receipt-verdict-tag r-inc) => 'rejected-nonmonotone-or-incomplete-stage-pipeline)
          (check (declarative-policy-pipeline-receipt-verdict-tag r-bnc) => 'rejected-interlayer-host-bounce)
          (check (declarative-policy-pipeline-receipt-verdict-tag r-fls) => 'rejected-missing-slice-exit-flush))))

    (test-case "Sealed ScopeType and 1/5 LeanPoo selective policy recertification"
      (check (element? RouterDeclarativePolicyPipelineScopeType (.@ DeclarativePolicyPipeline core exports)) => #t)
      (check (engine-contract-admissible? RouterDeclarativePolicyPipelineProto. 'test) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (router-recertify-declarative-policy-pipeline! obl 140 150 0))
                         ((bad1? _p1 _c1)   (router-recertify-declarative-policy-pipeline! obl 140 50  0))
                         ((bad2? _p2 _c2)   (router-recertify-declarative-policy-pipeline! obl 140 150 1)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
