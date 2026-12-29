;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Top-Level `Kernel.bitplane-dma` `+multi-layer-superblock-stitcher`
;;; (`t/yanxu/Kernel/kernel-multi-layer-superblock-stitcher-pbt-test.ss`, `< 400 LOC`).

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
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects stb.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/interface mls-i.))

(export kernel-multi-layer-superblock-stitcher-pbt-test)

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

(def (%mk-layer-plans ring backend wdom dep n-layers)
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
      (let lp ((k 0) (acc '()))
        (if (fx>= k n-layers)
          (reverse acc)
          (lp (fx+ k 1)
              (cons (stb.compile-superblock-command-tape! ring backend wdom dep wf-fr stw-fr) acc)))))))

(def kernel-multi-layer-superblock-stitcher-pbt-test
  (test-suite "Kernel.bitplane-dma +multi-layer-superblock-stitcher PBT"
    (test-case "Tri-silicon 4-layer 1-CB zero-bounce slice-exit-flushed GpuTapeOps superblock stitching"
      (reset-multilayer-superblock-stitcher-metrics!)
      (let* ((ring (create-command-ring 64))
             (lpm  (%mk-layer-plans ring 'metal  1 5 4))
             (lpc  (%mk-layer-plans ring 'cuda   2 5 4))
             (lpa  (%mk-layer-plans ring 'ascend 3 5 4))
             (pm   (stitch-multilayer-superblock-tape! ring 'metal  1 5 lpm))
             (pc   (stitch-multilayer-superblock-tape! ring 'cuda   2 5 lpc))
             (pa   (stitch-multilayer-superblock-tape! ring 'ascend 3 5 lpa)))
        (check (multilayer-superblock-tape-plan-admitted? pm) => #t)
        (check (multilayer-superblock-tape-plan-admitted? pc) => #t)
        (check (multilayer-superblock-tape-plan-admitted? pa) => #t)
        (check (verify-multilayer-superblock-tape pm ring 1 5) => #t)
        (check (verify-multilayer-superblock-tape pc ring 2 5) => #t)
        (check (verify-multilayer-superblock-tape pa ring 3 5) => #t)
        (check (multilayer-superblock-tape-plan-stitched-layers pm) => 4)
        (check (multilayer-superblock-tape-plan-command-buffers-emitted pm) => 1)
        (check (multilayer-superblock-tape-plan-interlayer-host-bounces pm) => 0)
        (check (multilayer-superblock-tape-plan-host-sync-barriers pm) => 0)
        (check (multilayer-superblock-tape-plan-interstage-hbm-spill-bytes pm) => 0)
        (check (multilayer-superblock-tape-plan-slice-exit-flush-emitted? pm) => #t)
        ;; 2 * 4 trunk dispatches + 1 terminal slice-exit flush = 9 records = 2304 bytes
        (check (multilayer-superblock-tape-plan-tape-record-count pm) => 9)
        (check (multilayer-superblock-tape-plan-tape-byte-length pm) => 2304)
        (check (fl> (multilayer-superblock-tape-plan-shannon-multilayer-tape-gain pm) 5.0) => #t)))

    (test-case "Red-team fail-closed: inter-layer host bounce, missing slice-exit flush, multi-CB, SRAM, binary tape & seal tamper"
      (let* ((ring   (create-command-ring 64))
             (lplans (%mk-layer-plans ring 'metal 1 5 4))
             (r-1l   (stitch-multilayer-superblock-tape! ring 'metal 1 5 (list (car lplans))))
             (r-bnc  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans requested-interlayer-bounces: 1))
             (r-fls  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans emit-slice-exit-flush?: #f))
             (r-mcb  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans requested-command-buffers: 4))
             (r-bar  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans requested-sync-barriers: 1))
             (r-srm  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans hardware-sram-cap-bytes: 32768))
             (r-be   (stitch-multilayer-superblock-tape! ring 'cuda  1 5 lplans))
             (ok-pl  (stitch-multilayer-superblock-tape! ring 'metal 1 5 lplans)))
        (check (multilayer-superblock-tape-plan-admitted? r-1l) => #f)
        (check (multilayer-superblock-tape-plan-verdict-tag r-1l) => 'rejected-invalid-layer-count)
        (check (multilayer-superblock-tape-plan-verdict-tag r-bnc) => 'rejected-interlayer-host-bounce)
        (check (multilayer-superblock-tape-plan-verdict-tag r-fls) => 'rejected-missing-slice-exit-flush)
        (check (multilayer-superblock-tape-plan-verdict-tag r-mcb) => 'rejected-multi-cb-split)
        (check (multilayer-superblock-tape-plan-verdict-tag r-bar) => 'rejected-host-sync-barrier-leak)
        (check (multilayer-superblock-tape-plan-verdict-tag r-srm) => 'rejected-sram-budget-overflow)
        (check (multilayer-superblock-tape-plan-verdict-tag r-be) => 'rejected-unverified-layer-tape)
        ;; 1-bit tamper in stitched 2304B binary u8vector tape fails verification!
        (let ((tu8 (multilayer-superblock-tape-plan-tape-u8 ok-pl)))
          (u8vector-set! tu8 2052 (fxior (u8vector-ref tu8 2052) 64))
          (check (verify-multilayer-superblock-tape ok-pl ring 1 5) => #f)
          (u8vector-set! tu8 2052 (fxand (u8vector-ref tu8 2052) 191))
          (check (verify-multilayer-superblock-tape ok-pl ring 1 5) => #t))
        ;; 1-bit tamper on 256B u64 descriptor fails GF(2) rotl60 seal!
        (let ((buf (multilayer-superblock-tape-plan-descriptor-u64 ok-pl)))
          (u64vector-set! buf 8 1)
          (check (verify-multilayer-superblock-tape ok-pl ring 1 5) => #f)
          (u64vector-set! buf 8 0)
          (check (verify-multilayer-superblock-tape ok-pl ring 1 5) => #t))
        (ring-epoch-fence! ring)
        (check (verify-multilayer-superblock-tape ok-pl ring 1 5) => #f)))

    (test-case "FeatureContract and 1/5 LeanPoo selective policy recertification"
      (let* ((core-exports (.@ BitplaneDma core exports))
             (refined      (EnableMultiLayerSuperblockStitcherFeature core-exports)))
        (check (element? BitplaneDmaScopeType core-exports) => #t)
        (check (element? (.@ mls-i.Feature contract) refined) => #t)
        (check (and (memq 'multi-layer-superblock-stitcher (bitplane-dma-supported-features)) #t) => #t)
        (check (engine-contract-admissible? MultiLayerSuperblockStitcherProto. 'test) => #t))
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (recertify-multilayer-superblock-policy! obl 524288 1 0))
                         ((bad1? _p1 _c1)   (recertify-multilayer-superblock-policy! obl 524288 2 0))
                         ((bad2? _p2 _c2)   (recertify-multilayer-superblock-policy! obl 524288 1 1)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
