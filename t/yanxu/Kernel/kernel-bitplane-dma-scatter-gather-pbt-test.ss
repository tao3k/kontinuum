;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for Top-Level `Kernel.bitplane-dma`
;;; (`+super32-scatter-gather`, `< 400 LOC`, standard `just test`).

(import :std/test
        (only-in :clan/poo/object .@ .o object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/kernel/ring-buffer/objects
        :tao3k/kontinuum/kernel/bitplane-dma/types
        :tao3k/kontinuum/kernel/bitplane-dma/objects
        :tao3k/kontinuum/kernel/bitplane-dma/interface
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma kbdma.)
        :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/types
        :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/interface feat.))

(export kernel-bitplane-dma-scatter-gather-pbt-test)

(def (%sample-page-requests)
  (list (kbdma.make-page-request 0  #t #f 512 512 #t 0)
        (kbdma.make-page-request 3  #f #t 512 512 #t 1024)
        (kbdma.make-page-request 7  #f #f 512 512 #t 2048)
        (kbdma.make-page-request 11 #f #f 512 512 #f 3072)
        (kbdma.make-page-request 15 #f #t 512 512 #f 4096)))

(def kernel-bitplane-dma-scatter-gather-pbt-test
  (test-suite "Kernel.bitplane-dma (+super32-scatter-gather) Sealed 256B Scatter-Gather & Shannon Dominance"

    (test-case "Yuanxu BitplaneDmaScopeType, FeatureContract, and Shannon First Law inheritance"
      (kbdma.reset-bitplane-dma-metrics!)
      (check (object? BitplaneDma) => #t)
      (check (element? BitplaneDmaScopeType (.@ (.@ BitplaneDma core) exports)) => #t)
      (check (object? feat.Feature) => #t)
      (let ((refined (EnableSuper32ScatterGatherFeature (.o))))
        (check (element? Super32ScatterGatherFeatureContract refined) => #t))
      (check (bitplane-dma-engine-admissible?) => #t)
      (check (engine-contract-admissible? kbdma.Super32ScatterGatherProto. 'pbt) => #t)
      (check (shannon-source-channel-contract-valid? kbdma.Super32ScatterGatherProto.) => #t))

    (test-case "KBD-1: Tri-silicon 256B sealed scatter-gather packing, Zone-0 pin, DRed zombie exclusion, and narrow/wide routing"
      (let* ((ring (create-command-ring 64))
             (reqs (%sample-page-requests))
             (pk-narrow (kbdma.pack-scatter-gather-descriptor!
                          ring 'metal 5 3 2 2 reqs total-context-pages: 16))
             (pk-wide   (kbdma.pack-scatter-gather-descriptor!
                          ring 'ascend 7 4 2 32 reqs total-context-pages: 16))
             (pk-0ulp   (kbdma.pack-scatter-gather-descriptor!
                          ring 'cuda 9 4 2 16 reqs total-context-pages: 16 require-exact-0ulp?: #t)))
        (check (kbdma.super32-sealed-dma-pack-admitted? pk-narrow) => #t)
        (check (kbdma.super32-sealed-dma-pack-descriptor-bytes pk-narrow) => 256)
        (check (u64vector-length (kbdma.super32-sealed-dma-pack-descriptor-u64 pk-narrow)) => 32)
        (check (kbdma.super32-sealed-dma-pack-compute-wave-path pk-narrow) => 'asymmetric-vector-or-amx)
        (check (kbdma.super32-sealed-dma-pack-zone0-pinned-preserved? pk-narrow) => #t)
        (check (kbdma.super32-sealed-dma-pack-dred-zombies-excluded pk-narrow) => 2)
        (check (kbdma.super32-sealed-dma-pack-msb-only-segments pk-narrow) => 2)
        (check (kbdma.super32-sealed-dma-pack-lsb-escalated-segments pk-narrow) => 1)
        (check (kbdma.super32-sealed-dma-pack-live-segments pk-narrow) => 3)
        (check (< (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk-narrow)
                  (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk-narrow)) => #t)
        (check (> (kbdma.super32-sealed-dma-pack-dma-shannon-gain pk-narrow) 6.0) => #t)
        (check (kbdma.super32-sealed-dma-pack-breaks-roofline-ceiling? pk-narrow) => #t)
        (check (kbdma.super32-sealed-dma-pack-pingpong-zero-hbm? pk-narrow) => #t)
        (check (kbdma.verify-sealed-dma-pack pk-narrow ring 5 3) => #t)

        ;; Wide wave on Ascend routes to Ping-Pong Matrix/Cube with 0 interstage HBM spill:
        (check (kbdma.super32-sealed-dma-pack-admitted? pk-wide) => #t)
        (check (kbdma.super32-sealed-dma-pack-compute-wave-path pk-wide) => 'ping-pong-matrix-or-cube)
        (check (kbdma.super32-sealed-dma-pack-pingpong-zero-hbm? pk-wide) => #t)
        (check (kbdma.verify-sealed-dma-pack pk-wide ring 7 4) => #t)

        ;; `require-exact-0ulp?: #t` escalates all 3 live segments to MSB+LSB:
        (check (kbdma.super32-sealed-dma-pack-admitted? pk-0ulp) => #t)
        (check (kbdma.super32-sealed-dma-pack-msb-only-segments pk-0ulp) => 0)
        (check (kbdma.super32-sealed-dma-pack-lsb-escalated-segments pk-0ulp) => 3)
        (check (kbdma.verify-sealed-dma-pack pk-0ulp ring 9 4) => #t)))

    (test-case "KBD-2: Fail-closed invalid domain, descriptor word tampering, stale DRed epoch, and ring epoch fence"
      (let* ((ring (create-command-ring 64))
             (reqs (%sample-page-requests))
             (bad-dom (kbdma.pack-scatter-gather-descriptor! ring 'cuda 0 1 1 8 reqs))
             (pk      (kbdma.pack-scatter-gather-descriptor! ring 'cuda 12 5 1 8 reqs)))
        (check (kbdma.super32-sealed-dma-pack-admitted? bad-dom) => #f)
        (check (kbdma.verify-sealed-dma-pack pk ring 12 5) => #t)
        ;; Cross-domain & newer DRed watermark fail closed:
        (check (kbdma.verify-sealed-dma-pack pk ring 99 5) => #f)
        (check (kbdma.verify-sealed-dma-pack pk ring 12 6) => #f)
        ;; Single-word tampering in payload word 6 fails FNV-60 seal check:
        (let* ((d (kbdma.super32-sealed-dma-pack-descriptor-u64 pk))
               (orig (u64vector-ref d 6)))
          (u64vector-set! d 6 (bitwise-xor orig 1))
          (check (kbdma.verify-sealed-dma-pack pk ring 12 5) => #f)
          (u64vector-set! d 6 orig)
          (check (kbdma.verify-sealed-dma-pack pk ring 12 5) => #t))
        ;; Advancing ring epoch invalidates in-flight descriptor immediately:
        (ring-epoch-fence! ring)
        (check (kbdma.verify-sealed-dma-pack pk ring 12 5) => #f)))

    (test-case "KBD-3: Deterministic randomized PBT over Super32 page populations & 1/5 LeanPoo selective recertification"
      (let ((ring (create-command-ring 256)))
        (let trial-lp ((seed 17) (k 0))
          (when (fx< k 32)
            (let* ((s1   (fxand (fx+ (fx* (fxand seed #xFFFF) 25173) 13849) #xFFFF))
                   (npg  (fx+ 4 (fxmodulo s1 12)))
                   (m-ef (fx+ 1 (fxmodulo s1 40)))
                   (reqs (let plp ((i 0) (st s1) (acc '()))
                           (if (fx>= i npg) (reverse acc)
                             (let* ((nx   (fxand (fx+ (fx* st 25173) 13849) #xFFFF))
                                    (z0?  (fx= i 0))
                                    (ret? (and (not z0?) (fx= (fxmodulo nx 4) 0)))
                                    (mc?  (fx= (fxmodulo nx 2) 0)))
                               (plp (fx+ i 1) nx
                                    (cons (kbdma.make-page-request i z0? ret? 256 256 mc? (fx* i 512)) acc))))))
                   (pk   (kbdma.pack-scatter-gather-descriptor!
                           ring 'metal (fx+ k 1) 2 1 m-ef reqs total-context-pages: (fx+ npg 4))))
              (check (kbdma.super32-sealed-dma-pack-admitted? pk) => #t)
              (check (kbdma.super32-sealed-dma-pack-zone0-pinned-preserved? pk) => #t)
              (check (< (kbdma.super32-sealed-dma-pack-scatter-gather-dma-bytes pk)
                        (kbdma.super32-sealed-dma-pack-dense-full-dma-bytes pk)) => #t)
              (check (kbdma.verify-sealed-dma-pack pk ring (fx+ k 1) 2) => #t)
              (trial-lp s1 (fx+ k 1))))))
      (let ((cap  (make-native-leanpoo-proof-kernel-capability))
            (deps (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let-values (((ok? pend closed cached) (kbdma.recertify-bitplane-dma-policy! deps 64)))
              (check ok? => #t)
              (check pend => #b00010)
              (check closed => #b11111)
              (check cached => 4))))))))
