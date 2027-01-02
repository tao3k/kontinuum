;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Top-Level `Kernel.bitplane-dma (+vocab-centroid-epilogue)`
;;; (`t/yanxu/Kernel/kernel-vocab-centroid-epilogue-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 with-formal-proof-kernel-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 make-native-leanpoo-proof-kernel-capability
                 leanpoo-make-u64-table)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-quotient-index
                 vocab-quotient-build-index
                 vocab-quotient-full-argmax-f32)
        :tao3k/kontinuum/kernel/ring-buffer/objects
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/types bdma-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/objects bdma.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/interface bdma-i.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/types vce-t.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue vce.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/objects vce-o.)
        (prefix-in :tao3k/kontinuum/kernel/bitplane-dma/features/vocab-centroid-epilogue/interface vce-i.))

(export kernel-vocab-centroid-epilogue-pbt-test)

(def (%build-synthetic-lmhead-fixture (vsz : :fixnum) (hdim : :fixnum) (k-hot : :fixnum) (g-cold : :fixnum))
  (let ((w-flat  (make-f32vector (fx* vsz hdim) 0.0))
        (hot-ids (let lp ((i 0) (acc '()))
                   (if (fx>= i k-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    ;; Populate hot rows strongly on axes 0..3 and cold rows across axes 4..15;
    ;; plant one rare cold token (`v = k-hot + 7`) with a sharp spike on axis 15.
    (let vlp ((v 0))
      (when (fx< v vsz)
        (let ((base (fx* v hdim)))
          (cond
            ((fx< v k-hot)
             (f32vector-set! w-flat (fx+ base (fxmodulo v 4)) (if (fx= v 0) 3.0 2.1)))
            ((fx= v (fx+ k-hot 7))
             (f32vector-set! w-flat (fx+ base 0) 2.5)
             (f32vector-set! w-flat (fx+ base 15) 4.0))
            (else
             (f32vector-set! w-flat (fx+ base (fx+ 4 (fxmodulo v 11))) 0.9)))
          (vlp (fx+ v 1)))))
    (values w-flat (vocab-quotient-build-index w-flat vsz hdim hot-ids g-cold (fx* hdim 2)))))

(def kernel-vocab-centroid-epilogue-pbt-test
  (test-suite "Kernel.bitplane-dma +vocab-centroid-epilogue Outward Cauchy-Schwarz 0-ULP Epilogue PBT"

    (test-case "Yuanxu FeatureContract, hot-hit 0-ULP pruning, rare cold escape, and DFA 0-LMHead coalescing"
      (vce.reset-vocab-centroid-epilogue-metrics!)
      (check (element? bdma-t.BitplaneDmaScopeType (.@ bdma-i.BitplaneDma core exports)) => #t)
      (check (element? vce-t.VocabCentroidEpilogueFeatureContract
                       (vce-o.EnableVocabCentroidEpilogueFeature (.o))) => #t)
      (check (pair? (memq 'vocab-centroid-epilogue (bdma.bitplane-dma-supported-features))) => #t)
      (check (engine-contract-admissible? vce.VocabCentroidEpilogueProto. 'kernel-vce) => #t)
      (check (not (not (.@ vce-i.Feature contract))) => #t)

      (let ((ring (create-command-ring 64))
            (vsz 256) (hdim 16) (k-hot 16) (g-cold 12))
        (let-values (((w-flat vq-idx) (%build-synthetic-lmhead-fixture vsz hdim k-hot g-cold)))
          ;; 1) Hot-hit query on axis 0 -> 100% cold clusters pruned, 0-ULP exact winner == 0
          (let ((h-hot (make-f32vector hdim 0.0)))
            (f32vector-set! h-hot 0 3.0)
            (let* ((pk (vce.pack-vocab-centroid-epilogue-descriptor!
                         ring 'metal 401 3 1 vq-idx w-flat h-hot
                         quant-format-code: 6 verify-0ulp-exact?: #t))
                   (ver (vce.verify-vocab-centroid-epilogue-pack pk ring 401 3)))
              (check (vce-t.vocab-epilogue-descriptor-pack-admitted? pk) => #t)
              (check ver => #t)
              (check (vce-t.vocab-epilogue-descriptor-pack-zero-ulp-argmax-verified? pk) => #t)
              (check (vce-t.vocab-epilogue-descriptor-pack-winner-id pk) => 0)
              (check (vce-t.vocab-epilogue-descriptor-pack-mode pk) => 'maxwell-demon-hot-hit)
              (check (fx> (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-total pk) 0) => #t)
              (check (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-pruned pk)
                     => (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-total pk))
              (check (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-scanned pk) => 0)
              (check (vce-t.vocab-epilogue-descriptor-pack-wave-path pk) => 'asymmetric-vector-or-amx)
              (check (fx< (vce-t.vocab-epilogue-descriptor-pack-epilogue-dram-bytes pk)
                          (vce-t.vocab-epilogue-descriptor-pack-dense-lmhead-bytes pk)) => #t)
              (check (fl> (vce-t.vocab-epilogue-descriptor-pack-shannon-epilogue-gain pk) 3.0) => #t)))

          ;; 2) Adversarial rare cold-token winner (`v = 23`): MUST escape & match exact 0-ULP ref!
          (let ((h-cold (make-f32vector hdim 0.0)))
            (f32vector-set! h-cold 0 1.0)
            (f32vector-set! h-cold 15 2.0)
            (let-values (((ref-id _ref-val) (vocab-quotient-full-argmax-f32 w-flat vsz h-cold hdim)))
              (let* ((pk (vce.pack-vocab-centroid-epilogue-descriptor!
                           ring 'cuda 401 3 16 vq-idx w-flat h-cold verify-0ulp-exact?: #t))
                     (ver (vce.verify-vocab-centroid-epilogue-pack pk ring 401 3)))
                (check ref-id => (fx+ k-hot 7))
                (check (vce-t.vocab-epilogue-descriptor-pack-admitted? pk) => #t)
                (check ver => #t)
                (check (vce-t.vocab-epilogue-descriptor-pack-winner-id pk) => ref-id)
                (check (vce-t.vocab-epilogue-descriptor-pack-mode pk) => 'cold-cluster-escape)
                (check (fx> (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-pruned pk) 0) => #t)
                (check (fx> (vce-t.vocab-epilogue-descriptor-pack-cold-clusters-scanned pk) 0) => #t)
                (check (vce-t.vocab-epilogue-descriptor-pack-wave-path pk) => 'ping-pong-matrix-or-cube)
                (check (fx< (vce-t.vocab-epilogue-descriptor-pack-epilogue-dram-bytes pk)
                            (vce-t.vocab-epilogue-descriptor-pack-dense-lmhead-bytes pk)) => #t))))

          ;; 3) Zero-conditional-entropy DFA multi-token span (0 LM-Head projections!)
          (let* ((h-dfa (make-f32vector hdim 0.0))
                 (pk (vce.pack-vocab-centroid-epilogue-descriptor!
                       ring 'ascend 401 3 8 vq-idx w-flat h-dfa
                       dfa-forced-span-tokens: 4 dfa-cond-entropy-mbits: 0 dfa-winner-id: 11))
                 (ver (vce.verify-vocab-centroid-epilogue-pack pk ring 401 3)))
            (check (vce-t.vocab-epilogue-descriptor-pack-admitted? pk) => #t)
            (check ver => #t)
            (check (vce-t.vocab-epilogue-descriptor-pack-mode pk) => 'dfa-zero-lmhead-coalesced)
            (check (vce-t.vocab-epilogue-descriptor-pack-rows-evaluated pk) => 0)
            (check (vce-t.vocab-epilogue-descriptor-pack-dfa-span-tokens pk) => 4)
            (check (fl> (vce-t.vocab-epilogue-descriptor-pack-shannon-epilogue-gain pk) 100.0) => #t)))))

    (test-case "Fail-closed uncertified outward rounding, 1-bit tamper, ring/DRed epoch fence, and 1/5 closePending"
      (let ((ring (create-command-ring 64))
            (vsz 128) (hdim 16) (k-hot 8) (g-cold 8))
        (let-values (((w-flat vq-idx) (%build-synthetic-lmhead-fixture vsz hdim k-hot g-cold)))
          (let ((h-hot (make-f32vector hdim 0.0)))
            (f32vector-set! h-hot 0 3.0)
            ;; Uncertified outward rounding MUST fail closed
            (let ((rej1 (vce.pack-vocab-centroid-epilogue-descriptor!
                          ring 'metal 501 4 1 vq-idx w-flat h-hot
                          outward-rounding-certified?: #f))
                  (rej2 (vce.pack-vocab-centroid-epilogue-descriptor!
                          ring 'metal 501 4 1 vq-idx w-flat h-hot
                          outward-guard-ppm: 50)))
              (check (vce-t.vocab-epilogue-descriptor-pack-admitted? rej1) => #f)
              (check (vce-t.vocab-epilogue-descriptor-pack-verdict-tag rej1) => 'rejected-uncertified-outward-rounding)
              (check (vce-t.vocab-epilogue-descriptor-pack-admitted? rej2) => #f)
              (check (vce-t.vocab-epilogue-descriptor-pack-verdict-tag rej2) => 'rejected-uncertified-outward-rounding))

            ;; Tamper, cross-domain, stale DRed epoch, and ring-epoch fence MUST fail closed
            (let ((pk (vce.pack-vocab-centroid-epilogue-descriptor!
                        ring 'metal 501 4 1 vq-idx w-flat h-hot)))
              (check (vce.verify-vocab-centroid-epilogue-pack pk ring 501 4) => #t)
              (check (vce.verify-vocab-centroid-epilogue-pack pk ring 999 4) => #f)
              (check (vce.verify-vocab-centroid-epilogue-pack pk ring 501 5) => #f)
              (let ((d (vce-t.vocab-epilogue-descriptor-pack-descriptor-u64 pk)))
                (u64vector-set! d 11 (bitwise-xor (u64vector-ref d 11) 1))
                (check (vce.verify-vocab-centroid-epilogue-pack pk ring 501 4) => #f)
                (u64vector-set! d 11 (bitwise-xor (u64vector-ref d 11) 1))
                (check (vce.verify-vocab-centroid-epilogue-pack pk ring 501 4) => #t))
              (ring-epoch-fence! ring)
              (check (vce.verify-vocab-centroid-epilogue-pack pk ring 501 4) => #f))))

        ;; 1/5 LeanPoo selective closePending recertification
        (let ((cap (make-native-leanpoo-proof-kernel-capability)))
          (with-formal-proof-kernel-capability cap
            (lambda ()
              (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
                (let-values (((ok? pend cached) (vce.recertify-vocab-centroid-epilogue-policy! obl5 150 2))
                             ((bad? _bp _bc)    (vce.recertify-vocab-centroid-epilogue-policy! obl5 40 2)))
                  (check ok? => #t)
                  (check pend => #b00010)
                  (check cached => 4)
                  (check bad? => #f))))))))))
