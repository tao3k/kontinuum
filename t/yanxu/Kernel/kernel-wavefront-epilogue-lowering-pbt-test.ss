;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Kernel.bitplane-dma` `+wavefront-epilogue-lowering`
;;; (`t/yanxu/Kernel/kernel-wavefront-epilogue-lowering-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/types bdma-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/objects bdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/interface bdma-i.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering wfl.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/objects wfl-o.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/interface wfl-i.))

(export kernel-wavefront-epilogue-lowering-pbt-test)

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

(def (%make-remote-optical-pages)
  (list (sg.make-super32-page-dma-request 10 #f #f 1024 3072 #t 0)
        (sg.make-super32-page-dma-request 11 #f #f 1024 3072 #t 4096)
        (sg.make-super32-page-dma-request 12 #f #t 1024 3072 #f 8192)))

(def kernel-wavefront-epilogue-lowering-pbt-test
  (test-suite "kernel-wavefront-epilogue-lowering-pbt"

    (test-case "tri-silicon persistent 256B wavefront lowering achieves 0B interstage spill and Shannon dominance"
      (wfl.reset-wavefront-epilogue-lowering-metrics!)
      (let-values (((vq-idx w-flat hq) (%make-vq-fixture)))
        (let* ((ring  (create-command-ring 64))
               (pages (%make-sg-pages)))
          ;; 1. Apple Metal 3 narrow wave -> 'asymmetric-vector-or-amx
          (let* ((sg-m  (sg.pack-scatter-gather-descriptor! ring 'metal 101 5 2 4 pages))
                 (vce-m (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 101 5 4 vq-idx w-flat hq))
                 (wf-m  (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 101 5 4 sg-m vce-m)))
            (check (wfl.wavefront-epilogue-frame-admitted? wf-m) => #t)
            (check (wfl.wavefront-epilogue-frame-wave-path wf-m) => 'asymmetric-vector-or-amx)
            (check (wfl.wavefront-epilogue-frame-interstage-hbm-spill-bytes wf-m) => 0)
            (check (wfl.wavefront-epilogue-frame-sram-within-budget? wf-m) => #t)
            (check (wfl.wavefront-epilogue-frame-zero-ulp-parity-certified? wf-m) => #t)
            (check (> (wfl.wavefront-epilogue-frame-shannon-wavefront-gain wf-m) 3.0) => #t)
            (check (u64vector-length (wfl.wavefront-epilogue-frame-descriptor-u64 wf-m)) => 32)
            (check (wfl.verify-wavefront-epilogue-frame wf-m ring 101 5) => #t))
          ;; 2. CUDA wide wave + Optical CXL-UB chained DMA -> 'ping-pong-matrix-or-cube
          (let* ((sg-c  (sg.pack-scatter-gather-descriptor! ring 'cuda 102 6 3 64 pages))
                 (rpages (%make-remote-optical-pages))
                 (hops  (list (cxl.make-optical-hop-spec 0 11 701 4 15 5 rpages)
                              (cxl.make-optical-hop-spec 1 12 702 5 15 5 rpages)))
                 (cxl-c (cxl.pack-chained-cxl-ub-descriptors! ring 'cuda 102 6 3 64 hops))
                 (vce-c (vce.pack-vocab-centroid-epilogue-descriptor! ring 'cuda 102 6 64 vq-idx w-flat hq))
                 (wf-c  (wfl.lower-persistent-wavefront-epilogue-frame!
                          ring 'cuda 102 6 64 sg-c vce-c
                          cxl-pack: cxl-c cxl-pool-epoch-alist: '((701 . 4) (702 . 5)))))
            (check (wfl.wavefront-epilogue-frame-admitted? wf-c) => #t)
            (check (wfl.wavefront-epilogue-frame-wave-path wf-c) => 'ping-pong-matrix-or-cube)
            (check (wfl.wavefront-epilogue-frame-interstage-hbm-spill-bytes wf-c) => 0)
            (check (> (wfl.wavefront-epilogue-frame-source-cxl-seal-u60 wf-c) 0) => #t)
            (check (> (wfl.wavefront-epilogue-frame-shannon-wavefront-gain wf-c) 3.0) => #t)
            (check (wfl.verify-wavefront-epilogue-frame wf-c ring 102 6) => #t))
          ;; 3. Ascend NPU DFA 4-token 0-LMHead span coalescing
          (let* ((sg-a  (sg.pack-scatter-gather-descriptor! ring 'ascend 103 7 3 8 pages))
                 (vce-a (vce.pack-vocab-centroid-epilogue-descriptor!
                          ring 'ascend 103 7 8 vq-idx w-flat hq
                          dfa-forced-span-tokens: 4 dfa-cond-entropy-mbits: 0 dfa-winner-id: 42))
                 (wf-a  (wfl.lower-persistent-wavefront-epilogue-frame! ring 'ascend 103 7 8 sg-a vce-a)))
            (check (wfl.wavefront-epilogue-frame-admitted? wf-a) => #t)
            (check (wfl.wavefront-epilogue-frame-epilogue-mode wf-a) => 'dfa-zero-lmhead-coalesced)
            (check (wfl.wavefront-epilogue-frame-dfa-span-tokens wf-a) => 4)
            (check (wfl.verify-wavefront-epilogue-frame wf-a ring 103 7) => #t)))))

    (test-case "red-team fail-closed rejections: SRAM overflow, spill, backend mismatch, tamper, epoch fence"
      (let-values (((vq-idx w-flat hq) (%make-vq-fixture)))
        (let* ((ring  (create-command-ring 64))
               (pages (%make-sg-pages))
               (sg-m  (sg.pack-scatter-gather-descriptor! ring 'metal 201 5 2 8 pages))
               (vce-m (vce.pack-vocab-centroid-epilogue-descriptor! ring 'metal 201 5 8 vq-idx w-flat hq))
               (vce-c (vce.pack-vocab-centroid-epilogue-descriptor! ring 'cuda 201 5 8 vq-idx w-flat hq))
               ;; Reject SRAM overflow
               (wf-sram (wfl.lower-persistent-wavefront-epilogue-frame!
                          ring 'metal 201 5 8 sg-m vce-m hardware-sram-cap-bytes: 32768))
               ;; Reject non-zero inter-stage HBM spill
               (wf-spill (wfl.lower-persistent-wavefront-epilogue-frame!
                           ring 'metal 201 5 8 sg-m vce-m requested-interstage-spill-bytes: 4096))
               ;; Reject backend mismatch (sg=metal, vce=cuda)
               (wf-bmm (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 201 5 8 sg-m vce-c))
               ;; Valid frame for tamper & fence checks
               (wf-ok  (wfl.lower-persistent-wavefront-epilogue-frame! ring 'metal 201 5 8 sg-m vce-m)))
          (check (wfl.wavefront-epilogue-frame-admitted? wf-sram) => #f)
          (check (wfl.wavefront-epilogue-frame-verdict-tag wf-sram) => 'rejected-sram-budget-overflow)
          (check (wfl.wavefront-epilogue-frame-admitted? wf-spill) => #f)
          (check (wfl.wavefront-epilogue-frame-verdict-tag wf-spill) => 'rejected-interstage-hbm-spill)
          (check (wfl.wavefront-epilogue-frame-admitted? wf-bmm) => #f)
          (check (wfl.wavefront-epilogue-frame-verdict-tag wf-bmm) => 'rejected-backend-mismatch)
          ;; 1-bit tamper on word 13
          (let ((buf (wfl.wavefront-epilogue-frame-descriptor-u64 wf-ok)))
            (u64vector-set! buf 13 (bitwise-xor (u64vector-ref buf 13) 1))
            (check (wfl.verify-wavefront-epilogue-frame wf-ok ring 201 5) => #f)
            (u64vector-set! buf 13 (bitwise-xor (u64vector-ref buf 13) 1))
            (check (wfl.verify-wavefront-epilogue-frame wf-ok ring 201 5) => #t))
          ;; Wrong domain & stale DRed epoch
          (check (wfl.verify-wavefront-epilogue-frame wf-ok ring 999 5) => #f)
          (check (wfl.verify-wavefront-epilogue-frame wf-ok ring 201 9) => #f)
          ;; Ring epoch fence
          (ring-epoch-fence! ring)
          (check (wfl.verify-wavefront-epilogue-frame wf-ok ring 201 5) => #f))))

    (test-case "Yuanxu ScopeType, FeatureContract, and 1/5 LeanPoo closePending selective recertification"
      (check (element? bdma-t.BitplaneDmaScopeType (.@ bdma-i.BitplaneDma core exports)) => #t)
      (check (element? (.@ wfl-i.Feature contract)
                       (wfl-o.EnableWavefrontEpilogueLoweringFeature (.@ bdma-i.BitplaneDma core exports))) => #t)
      (check (memq 'wavefront-epilogue-lowering (bdma.bitplane-dma-supported-features)) => '(wavefront-epilogue-lowering))
      (check (engine-contract-admissible? wfl.WavefrontEpilogueLoweringProto. 'test) => #t)
      (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
        (lambda ()
          (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
            (let-values (((ok? pend cached) (wfl.recertify-wavefront-lowering-policy! obl5 524288 8192 0))
                         ((bad1? _p1 _c1)   (wfl.recertify-wavefront-lowering-policy! obl5 524288 8192 64))
                         ((bad2? _p2 _c2)   (wfl.recertify-wavefront-lowering-policy! obl5 4096 1024 0)))
              (check ok? => #t)
              (check pend => #b00010)
              (check cached => 4)
              (check bad1? => #f)
              (check bad2? => #f))))))))
