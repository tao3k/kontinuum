;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Top-Level `Kernel.bitplane-dma` `+spec-tree-wave-lowering`
;;; (`t/yanxu/Kernel/kernel-spec-tree-wave-lowering-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index vocab-quotient-build-index)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        :tao3k/kontinuum/kernel/bitplane-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/objects
        :tao3k/kontinuum/kernel/bitplane-dma/interface
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/interface stw-i.))

(export kernel-spec-tree-wave-lowering-pbt-test)

(def (%mk-vq-fixture)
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

(def (%mk-source-packs ring backend wdom dep m-rows)
  (let-values (((vq-idx w-flat hq) (%mk-vq-fixture)))
    (let* ((pages  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                         (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)))
           (sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 m-rows pages))
           (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep m-rows vq-idx w-flat hq))
           (wf-fr  (wfl.lower-persistent-wavefront-epilogue-frame! ring backend wdom dep m-rows sg-pk vce-pk)))
      (values sg-pk wf-fr))))

(def (%mk-spec-tree dep)
  ;; Root 0 -> live children 1, 2; refuted branch 3 -> descendant 4 (must be transitively pruned!)
  ;; Plus live child 5 under 1, and stale-epoch branch 6 under 2 (pruned!)
  (list
    (make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 5)
    (make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 8)
    (make-spec-tree-branch-node 2  0 1 #f dep 102 65536 4096 10)
    (make-spec-tree-branch-node 3  0 1 #t dep 103 65536 4096 12)
    (make-spec-tree-branch-node 4  3 2 #f dep 104 65536 4096 9)
    (make-spec-tree-branch-node 5  1 2 #f dep 105 65536 4096 7)
    (make-spec-tree-branch-node 6  2 2 #f (fx- dep 1) 106 65536 4096 6)))

(def kernel-spec-tree-wave-lowering-pbt-test
  (test-suite "Kernel.bitplane-dma +spec-tree-wave-lowering PBT"
    (test-case "Weight-shared tri-silicon spec-tree lowering with pre-emit DRed pruning and 0B spill"
      (reset-spec-tree-wave-lowering-metrics!)
      (let ((ring (create-command-ring 64)))
        (let-values (((sg-m wf-m) (%mk-source-packs ring 'metal 1 5 4))
                     ((sg-c wf-c) (%mk-source-packs ring 'cuda  2 5 24))
                     ((sg-a wf-a) (%mk-source-packs ring 'ascend 3 5 8)))
          (let* ((tree ( %mk-spec-tree 5))
                 (fm   (lower-spec-tree-wave-frame! ring 'metal  1 5 sg-m wf-m tree))
                 (fc   (lower-spec-tree-wave-frame! ring 'cuda   2 5 sg-c wf-c tree))
                 (fa   (lower-spec-tree-wave-frame! ring 'ascend 3 5 sg-a wf-a tree)))
            (check (spec-tree-wave-frame-admitted? fm) => #t)
            (check (spec-tree-wave-frame-admitted? fc) => #t)
            (check (spec-tree-wave-frame-admitted? fa) => #t)
            (check (verify-spec-tree-wave-frame fm ring 1 5) => #t)
            (check (verify-spec-tree-wave-frame fc ring 2 5) => #t)
            (check (verify-spec-tree-wave-frame fa ring 3 5) => #t)
            ;; Branches 3 (direct DRed), 4 (child of refuted 3), 6 (stale epoch) pruned pre-emit
            (check (spec-tree-wave-frame-total-branches fm) => 7)
            (check (spec-tree-wave-frame-emitted-branches fm) => 4)
            (check (spec-tree-wave-frame-pruned-refuted-branches fm) => 3)
            (check (spec-tree-wave-frame-refuted-branch-waves-emitted fm) => 0)
            (check (spec-tree-wave-frame-topo-order-violations fm) => 0)
            (check (spec-tree-wave-frame-emitted-branch-ids fm) => '(0 1 2 5))
            (check (spec-tree-wave-frame-interstage-hbm-spill-bytes fm) => 0)
            (check (spec-tree-wave-frame-zero-ulp-lse-certified? fm) => #t)
            (check (fl> (spec-tree-wave-frame-shannon-tree-gain fm) 3.0) => #t)
            (check (fl> (spec-tree-wave-frame-shannon-tree-gain fc) 3.0) => #t)
            (check (fl> (spec-tree-wave-frame-shannon-tree-gain fa) 3.0) => #t)))))

    (test-case "Red-team fail-closed: topo cycle/parent-after-child, refuted leak, spill, SRAM, tamper, epoch"
      (let ((ring (create-command-ring 64)))
        (let-values (((sg-pk wf-fr) (%mk-source-packs ring 'metal 1 5 4)))
          (let* ((bad-topo (list (make-spec-tree-branch-node 2 1 1 #f 5 102 65536 4096 5)
                                 (make-spec-tree-branch-node 1 -1 0 #f 5 101 65536 4096 5)))
                 (r-topo   (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr bad-topo))
                 (r-leak   (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr (%mk-spec-tree 5)
                                                        allow-refuted-branch-emit?: #t))
                 (r-spill  (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr (%mk-spec-tree 5)
                                                        requested-interstage-spill-bytes: 1024))
                 (r-sram   (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr (%mk-spec-tree 5)
                                                        hardware-sram-cap-bytes: 32768))
                 (r-lse    (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr (%mk-spec-tree 5)
                                                        zero-ulp-lse-certified?: #f))
                 (r-be     (lower-spec-tree-wave-frame! ring 'cuda 1 5 sg-pk wf-fr (%mk-spec-tree 5)))
                 (all-ref  (list (make-spec-tree-branch-node 0 -1 0 #t 5 100 65536 4096 5)))
                 (r-empty  (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr all-ref))
                 (ok-fr    (lower-spec-tree-wave-frame! ring 'metal 1 5 sg-pk wf-fr (%mk-spec-tree 5))))
            (check (spec-tree-wave-frame-admitted? r-topo) => #f)
            (check (spec-tree-wave-frame-verdict-tag r-topo) => 'rejected-topo-order-violation)
            (check (spec-tree-wave-frame-verdict-tag r-leak) => 'rejected-refuted-branch-leak)
            (check (spec-tree-wave-frame-verdict-tag r-spill) => 'rejected-interstage-hbm-spill)
            (check (spec-tree-wave-frame-verdict-tag r-sram) => 'rejected-sram-budget-overflow)
            (check (spec-tree-wave-frame-verdict-tag r-lse) => 'rejected-lse-parity-uncertified)
            (check (spec-tree-wave-frame-verdict-tag r-be) => 'rejected-backend-mismatch)
            (check (spec-tree-wave-frame-verdict-tag r-empty) => 'rejected-empty-active-tree)
            ;; Wrong domain & stale DRed epoch fail-closed
            (check (verify-spec-tree-wave-frame ok-fr ring 999 5) => #f)
            (check (verify-spec-tree-wave-frame ok-fr ring 1 9) => #f)
            ;; 1-bit tamper on descriptor word 7 fails GF(2) rotl60 seal
            (let ((buf (spec-tree-wave-frame-descriptor-u64 ok-fr)))
              (u64vector-set! buf 7 (bitwise-xor (u64vector-ref buf 7) 1))
              (check (verify-spec-tree-wave-frame ok-fr ring 1 5) => #f)
              (u64vector-set! buf 7 (bitwise-xor (u64vector-ref buf 7) 1))
              (check (verify-spec-tree-wave-frame ok-fr ring 1 5) => #t))
            ;; Ring epoch fence invalidates previous-epoch frame
            (ring-epoch-fence! ring)
            (check (verify-spec-tree-wave-frame ok-fr ring 1 5) => #f)))))

    (test-case "FeatureContract and 1/5 LeanPoo selective policy recertification"
      (let* ((core-exports (.@ BitplaneDma core exports))
             (refined      (EnableSpecTreeWaveLoweringFeature core-exports)))
        (check (element? BitplaneDmaScopeType core-exports) => #t)
        (check (element? (.@ stw-i.Feature contract) refined) => #t)
        (check (and (memq 'spec-tree-wave-lowering (bitplane-dma-supported-features)) #t) => #t)
        (check (engine-contract-admissible? SpecTreeWaveLoweringProto. 'test) => #t))
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (recertify-spec-tree-lowering-policy! obl 524288 32 0)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4))
            (let-values (((ok-bad _p _c) (recertify-spec-tree-lowering-policy! obl 524288 32 64)))
              (check ok-bad => #f))))))))
