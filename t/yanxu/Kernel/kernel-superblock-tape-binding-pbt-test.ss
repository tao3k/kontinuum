;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Top-Level `Kernel.bitplane-dma` `+superblock-tape-binding`
;;; (`t/yanxu/Kernel/kernel-superblock-tape-binding-pbt-test.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/types stw-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects stw.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/interface stb-i.))

(export kernel-superblock-tape-binding-pbt-test)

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

(def (%mk-frames ring backend wdom dep)
  (let-values (((vq-idx w-flat hq) (%mk-vq)))
    (let* ((pages  (list (sg.make-super32-page-dma-request 1 #t #f 1024 3072 #t 0)
                         (sg.make-super32-page-dma-request 2 #f #f 1024 3072 #t 4096)))
           (tree   (list (stw-t.make-spec-tree-branch-node 0 -1 0 #f dep 100 65536 4096 10)
                         (stw-t.make-spec-tree-branch-node 1  0 1 #f dep 101 65536 4096 15)
                         (stw-t.make-spec-tree-branch-node 2  0 1 #t dep 102 65536 4096 15)
                         (stw-t.make-spec-tree-branch-node 3  1 2 #f dep 103 65536 4096 20)))
           (sg-pk  (sg.pack-scatter-gather-descriptor! ring backend wdom dep 1 4 pages))
           (vce-pk (vce.pack-vocab-centroid-epilogue-descriptor! ring backend wdom dep 4 vq-idx w-flat hq))
           (wf-fr  (wfl.lower-persistent-wavefront-epilogue-frame! ring backend wdom dep 4 sg-pk vce-pk))
           (stw-fr (stw.lower-spec-tree-wave-frame! ring backend wdom dep sg-pk wf-fr tree)))
      (values wf-fr stw-fr))))

(def kernel-superblock-tape-binding-pbt-test
  (test-suite "Kernel.bitplane-dma +superblock-tape-binding PBT"
    (test-case "Tri-silicon 1-CB zero-barrier GpuTapeOps binary superblock tape compilation"
      (reset-superblock-tape-binding-metrics!)
      (let ((ring (create-command-ring 64)))
        (let-values (((wfm stwm) (%mk-frames ring 'metal  1 5))
                     ((wfc stwc) (%mk-frames ring 'cuda   2 5))
                     ((wfa stwa) (%mk-frames ring 'ascend 3 5)))
          (let ((pm (compile-superblock-command-tape! ring 'metal  1 5 wfm stwm))
                (pc (compile-superblock-command-tape! ring 'cuda   2 5 wfc stwc))
                (pa (compile-superblock-command-tape! ring 'ascend 3 5 wfa stwa)))
            (check (superblock-command-tape-plan-admitted? pm) => #t)
            (check (superblock-command-tape-plan-admitted? pc) => #t)
            (check (superblock-command-tape-plan-admitted? pa) => #t)
            (check (verify-superblock-command-tape pm ring 1 5) => #t)
            (check (verify-superblock-command-tape pc ring 2 5) => #t)
            (check (verify-superblock-command-tape pa ring 3 5) => #t)
            (check (superblock-command-tape-plan-command-buffers-emitted pm) => 1)
            (check (superblock-command-tape-plan-host-sync-barriers pm) => 0)
            (check (superblock-command-tape-plan-interstage-hbm-spill-bytes pm) => 0)
            (check (superblock-command-tape-plan-tape-record-count pm) => 3)
            (check (superblock-command-tape-plan-tape-byte-length pm) => 768)
            (check (superblock-command-tape-plan-emitted-rows pm) => 3)
            (check (fl> (superblock-command-tape-plan-shannon-tape-gain pm) 3.5) => #t)))))

    (test-case "Red-team fail-closed: multi-CB split, barrier leak, spill, SRAM, binary tape & seal tamper"
      (let ((ring (create-command-ring 64)))
        (let-values (((wf stw) (%mk-frames ring 'metal 1 5)))
          (let* ((r-mcb   (compile-superblock-command-tape! ring 'metal 1 5 wf stw requested-command-buffers: 3))
                 (r-bar   (compile-superblock-command-tape! ring 'metal 1 5 wf stw requested-sync-barriers: 1))
                 (r-spl   (compile-superblock-command-tape! ring 'metal 1 5 wf stw requested-interstage-spill-bytes: 512))
                 (r-drf   (compile-superblock-command-tape! ring 'metal 1 5 wf stw zero-ulp-batch-invariant?: #f))
                 (r-srm   (compile-superblock-command-tape! ring 'metal 1 5 wf stw hardware-sram-cap-bytes: 32768))
                 (r-badbe (compile-superblock-command-tape! ring 'cuda  1 5 wf stw))
                 (ok-pl   (compile-superblock-command-tape! ring 'metal 1 5 wf stw)))
            (check (superblock-command-tape-plan-admitted? r-mcb) => #f)
            (check (superblock-command-tape-plan-verdict-tag r-mcb) => 'rejected-multi-cb-split)
            (check (superblock-command-tape-plan-verdict-tag r-bar) => 'rejected-host-sync-barrier-leak)
            (check (superblock-command-tape-plan-verdict-tag r-spl) => 'rejected-interstage-hbm-spill)
            (check (superblock-command-tape-plan-verdict-tag r-drf) => 'rejected-batch-reduction-drift)
            (check (superblock-command-tape-plan-verdict-tag r-srm) => 'rejected-sram-budget-overflow)
            (check (superblock-command-tape-plan-verdict-tag r-badbe) => 'rejected-unverified-source-frame)
            ;; 1-bit tamper inside compiled 768B binary GpuTapeOps u8vector fails verification!
            (let ((tu8 (superblock-command-tape-plan-tape-u8 ok-pl)))
              (u8vector-set! tu8 12 (fxior (u8vector-ref tu8 12) 128))
              (check (verify-superblock-command-tape ok-pl ring 1 5) => #f)
              (u8vector-set! tu8 12 (fxand (u8vector-ref tu8 12) 127))
              (check (verify-superblock-command-tape ok-pl ring 1 5) => #t))
            ;; 1-bit tamper on 256B u64 descriptor fails GF(2) rotl60 seal
            (let ((buf (superblock-command-tape-plan-descriptor-u64 ok-pl)))
              (u64vector-set! buf 6 2)
              (check (verify-superblock-command-tape ok-pl ring 1 5) => #f)
              (u64vector-set! buf 6 1)
              (check (verify-superblock-command-tape ok-pl ring 1 5) => #t))
            (check (verify-superblock-command-tape ok-pl ring 999 5) => #f)
            (check (verify-superblock-command-tape ok-pl ring 1 9) => #f)
            (ring-epoch-fence! ring)
            (check (verify-superblock-command-tape ok-pl ring 1 5) => #f)))))

    (test-case "FeatureContract and 1/5 LeanPoo selective policy recertification"
      (let* ((core-exports (.@ BitplaneDma core exports))
             (refined      (EnableSuperblockTapeBridgeFeature core-exports)))
        (check (element? BitplaneDmaScopeType core-exports) => #t)
        (check (element? (.@ stb-i.Feature contract) refined) => #t)
        (check (and (memq 'superblock-tape-binding (bitplane-dma-supported-features)) #t) => #t)
        (check (engine-contract-admissible? SuperblockTapeBridgeProto. 'test) => #t))
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (recertify-superblock-tape-policy! obl 524288 1 0))
                         ((bad1? _p1 _c1)   (recertify-superblock-tape-policy! obl 524288 2 0))
                         ((bad2? _p2 _c2)   (recertify-superblock-tape-policy! obl 524288 1 1)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
