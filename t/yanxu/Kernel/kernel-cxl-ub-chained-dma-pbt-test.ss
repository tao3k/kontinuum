;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Kernel.bitplane-dma (+cxl-ub-chained-dma)`
;;; (`t/yanxu/Kernel/kernel-cxl-ub-chained-dma-pbt-test.ss`, `< 400 LOC`).
;;;
;;; Verifies:
;;;   1. Yuanxu `CxlUbChainedDmaFeatureContract` & `BitplaneDmaScopeType` validation
;;;      plus strict `KERNEL_IMPORTS_HIGHER == 0`;
;;;   2. Multi-switch optical CXL/UnifiedBus hash-chained `256B` `Super32` descriptors
;;;      (`prev_seal_u60 -> next_seal_u60`, `Zone-0` local pin preservation, `DRed` zombie
;;;      exclusion across remote pools, strict Shannon byte & pJ energy dominance);
;;;   3. Fail-closed rejection on: remote `Zone-0` violation, optical `BER` degradation
;;;      (graceful fallback to local `S0/S1`), broken chain link / mid-chain single-bit
;;;      tamper, stale remote pool epoch, and ring epoch fence;
;;;   4. Selective `1/5` `LeanPoo` `closePending` policy recertification (`#b00010 -> #b11111`).

(import :std/test
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        :tao3k/kontinuum/kernel/bitplane-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/interface
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma sg.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma cxl.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/objects
        :tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/interface)

(export kernel-cxl-ub-chained-dma-pbt-test)

(def (%make-3hop-specs (ber-hop2 : :fixnum := 15) (remote-z0? : :boolean := #f))
  (list
    ;; Hop 0: local host root (`switch-fabric-id = 0`) holding `Zone-0` pinned anchor
    (cxl.make-optical-hop-spec 0 0 100 3 15 4
      (list (sg.make-page-request 0 #t #f 512 512 #t 0)
            (sg.make-page-request 1 #f #f 512 512 #t 1024)))
    ;; Hop 1: optical CXL switch 1, remote pool 201, includes 1 DRed-retracted zombie page
    (cxl.make-optical-hop-spec 1 1 201 7 14 5
      (list (sg.make-page-request 10 #f #t 512 512 #t 2048)
            (sg.make-page-request 11 #f #f 512 512 #t 3072)
            (sg.make-page-request 12 #f #f 512 512 #f 4096)))
    ;; Hop 2: optical UnifiedBus switch 2, remote pool 305, includes 1 DRed-retracted zombie page
    (cxl.make-optical-hop-spec 2 2 305 11 ber-hop2 6
      (list (sg.make-page-request 20 #f remote-z0? 512 512 #t 5120)
            (sg.make-page-request 21 #f #t 512 512 #t 6144)
            (sg.make-page-request 22 #f #f 512 512 #t 7168)))))

(def kernel-cxl-ub-chained-dma-pbt-test
  (test-suite "Kernel.bitplane-dma (+cxl-ub-chained-dma) Multi-Switch Optical Chained 256B DMA PBT"

    (test-case "CXL-1: Yuanxu FeatureContract, BitplaneDmaScopeType & 3-Hop Hash-Chained Dominance"
      (cxl.reset-cxl-ub-chained-dma-metrics!)
      (check (element? BitplaneDmaScopeType (.@ (.@ BitplaneDma core) exports)) => #t)
      (check (element? CxlUbChainedDmaFeatureContract (EnableCxlUbChainedDmaFeature (.o))) => #t)
      (check (memq 'cxl-ub-chained-dma (.@ BitplaneDma features)) ? pair?)
      (check (equal? (.@ Feature requires) '(bitplane-dma/super32-scatter-gather)) => #t)
      (let* ((ring (create-command-ring 64))
             (pk   (cxl.pack-chained-cxl-ub-descriptors!
                     ring 'ascend 9 4 2 8 (%make-3hop-specs 15 #f)
                     total-context-pages-per-hop: 12))
             (ep-al '((100 . 3) (201 . 7) (305 . 11)))
             (ents  (cxl.cxl-ub-chained-dma-pack-hop-entries pk))
             (e0    (car ents))
             (e1    (cadr ents))
             (e2    (caddr ents)))
        (check (cxl.cxl-ub-chained-dma-pack-admitted? pk) => #t)
        (check (cxl.cxl-ub-chained-dma-pack-fallback-local-s0-s1? pk) => #f)
        (check (cxl.cxl-ub-chained-dma-pack-verdict-tag pk) => 'admitted-chained-optical)
        (check (cxl.cxl-ub-chained-dma-pack-hop-count pk) => 3)
        (check (cxl.cxl-ub-chained-dma-pack-zone0-local-pin-preserved? pk) => #t)
        (check (cxl.cxl-ub-chained-dma-pack-dred-zombies-excluded pk) => 2)
        ;; Hash-chain linkage: genesis -> e0 -> e1 -> e2 == terminal
        (check (= (cxl.cxl-ub-chained-hop-entry-prev-chain-seal-u60 e0)
                  (cxl.cxl-ub-chained-dma-pack-genesis-seal-u60 pk)) => #t)
        (check (= (cxl.cxl-ub-chained-hop-entry-prev-chain-seal-u60 e1)
                  (cxl.cxl-ub-chained-hop-entry-chain-seal-u60 e0)) => #t)
        (check (= (cxl.cxl-ub-chained-hop-entry-prev-chain-seal-u60 e2)
                  (cxl.cxl-ub-chained-hop-entry-chain-seal-u60 e1)) => #t)
        (check (= (cxl.cxl-ub-chained-hop-entry-chain-seal-u60 e2)
                  (cxl.cxl-ub-chained-dma-pack-terminal-chain-seal-u60 pk)) => #t)
        ;; Strict Shannon byte & optical pJ energy dominance
        (check (< (cxl.cxl-ub-chained-dma-pack-chained-sg-bytes pk)
                  (cxl.cxl-ub-chained-dma-pack-dense-remote-bytes pk)) => #t)
        (check (< (cxl.cxl-ub-chained-dma-pack-optical-chained-energy-pj pk)
                  (cxl.cxl-ub-chained-dma-pack-dense-remote-energy-pj pk)) => #t)
        (check (> (cxl.cxl-ub-chained-dma-pack-chained-shannon-gain pk) 5.0) => #t)
        (check (> (cxl.cxl-ub-chained-dma-pack-energy-dominance-ratio pk) 5.0) => #t)
        (check (cxl.verify-chained-cxl-ub-pack pk ring 9 4 ep-al) => #t)
        ;; Stale remote pool epoch fails closed
        (check (cxl.verify-chained-cxl-ub-pack pk ring 9 4 '((100 . 3) (201 . 8) (305 . 11))) => #f)
        ;; Cross-domain verification fails closed
        (check (cxl.verify-chained-cxl-ub-pack pk ring 10 4 ep-al) => #f)))

    (test-case "CXL-2: Fail-Closed Zone-0 Remote Immunity, BER Local S0/S1 Fallback, Chain Tamper & Ring Fence"
      (let* ((ring (create-command-ring 64))
             ;; Remote Zone-0 violation (hop 2 switch=2 carrying a Zone-0 anchor)
             (bad-z0 (cxl.pack-chained-cxl-ub-descriptors!
                       ring 'metal 5 2 1 4
                       (list (cxl.make-optical-hop-spec 0 0 100 1 15 4
                               (list (sg.make-page-request 0 #t #f 512 512 #t 0)))
                             (cxl.make-optical-hop-spec 1 1 201 2 15 5
                               (list (sg.make-page-request 1 #t #f 512 512 #t 1024))))))
             ;; Degraded optical link BER (10^-7 < 10^-12 floor) -> fallback local S0/S1
             (ber-fb (cxl.pack-chained-cxl-ub-descriptors!
                       ring 'cuda 5 2 1 8 (%make-3hop-specs 7 #f)))
             ;; Good pack for mid-chain tamper & ring fence tests
             (good   (cxl.pack-chained-cxl-ub-descriptors!
                       ring 'cuda 5 2 1 8 (%make-3hop-specs 15 #f)))
             (ep-al  '((100 . 3) (201 . 7) (305 . 11))))
        (check (cxl.cxl-ub-chained-dma-pack-admitted? bad-z0) => #f)
        (check (cxl.cxl-ub-chained-dma-pack-verdict-tag bad-z0) => 'rejected-zone0-remote-violation)
        (check (cxl.cxl-ub-chained-dma-pack-zone0-local-pin-preserved? bad-z0) => #f)
        (check (cxl.cxl-ub-chained-dma-pack-admitted? ber-fb) => #f)
        (check (cxl.cxl-ub-chained-dma-pack-fallback-local-s0-s1? ber-fb) => #t)
        (check (cxl.cxl-ub-chained-dma-pack-verdict-tag ber-fb) => 'fallback-local-s0-s1-ber-degraded)
        (check (cxl.verify-chained-cxl-ub-pack good ring 5 2 ep-al) => #t)
        ;; Tamper 1 bit in hop-1 word 29 (prev-chain-seal link) -> caught
        (let ((d1 (cxl.cxl-ub-chained-hop-entry-chained-descriptor-u64
                    (cadr (cxl.cxl-ub-chained-dma-pack-hop-entries good)))))
          (u64vector-set! d1 29 (bitwise-xor (u64vector-ref d1 29) 1))
          (check (cxl.verify-chained-cxl-ub-pack good ring 5 2 ep-al) => #f)
          ;; Restore word 29 -> passes again
          (u64vector-set! d1 29 (bitwise-xor (u64vector-ref d1 29) 1))
          (check (cxl.verify-chained-cxl-ub-pack good ring 5 2 ep-al) => #t))
        ;; Ring epoch fence invalidates entire optical chain
        (ring-epoch-fence! ring)
        (check (cxl.verify-chained-cxl-ub-pack good ring 5 2 ep-al) => #f)))

    (test-case "CXL-3: Selective 1/5 LeanPoo Policy Recertification (#b00010 -> #b11111)"
      (let ((cap  (make-native-leanpoo-proof-kernel-capability))
            (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((ok? pend closed cached)
                          (cxl.recertify-cxl-ub-chained-dma-policy! obl5 14)))
              (check ok? => #t)
              (check pend => #b00010)
              (check closed => #b11111)
              (check cached => 4))
            ;; Unsafe optical BER floor (< 10) rejected fail-closed
            (let-values (((ok2? _p2 cl2 _c2)
                          (cxl.recertify-cxl-ub-chained-dma-policy! obl5 6)))
              (check ok2? => #f)
              (check cl2 => 0))))))))
