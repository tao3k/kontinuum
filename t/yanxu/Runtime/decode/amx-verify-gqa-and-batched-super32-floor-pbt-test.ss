;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for AMX Split-K Verify GQA Admissibility, Zero-Leak
;;; `mtmp` Scratch Partitioning, 3-Tier Position Bucketing, and Batched
;;; Certified Super32 Short-Context Floor
;;; (`AmxVerifyGqaAndBatchedSuper32FloorLaw.lean` +
;;;  `amx_verify_gqa_and_batched_super32_floor_spec.qnt`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate)

(export amx-verify-gqa-and-batched-super32-floor-pbt-test)

(def amx-verify-gqa-and-batched-super32-floor-pbt-test
  (test-suite "AMX Split-K Verify GQA & Batched Certified Super32 Floor PBT"
    (test-case "Section 1: AMX Verify GQA admissibility fail-closed guards"
      ;; Narrow B <= 4 and wide B > 32 rejected
      (for-each
        (lambda (B)
          (check (amx-verify-gqa-admissible? B 256 8 2 960 #f #f) => #f)
          (check (amx-verify-gqa-admissible? B 512 2 8 960 #f #f) => #f))
        '(0 1 2 3 4 33 64))
      ;; cb-mode and oopp-compacted fail-closed
      (check (amx-verify-gqa-admissible? 8 256 8 2 960 #t #f) => #f)
      (check (amx-verify-gqa-admissible? 8 256 8 2 960 #f #t) => #f)
      (check (amx-verify-gqa-admissible? 8 512 2 8 960 #t #f) => #f)
      (check (amx-verify-gqa-admissible? 8 512 2 8 960 #f #t) => #f)
      ;; Unsupported head-dim and short spans rejected
      (check (amx-verify-gqa-admissible? 8 128 8 2 960 #f #f) => #f)
      (check (amx-verify-gqa-admissible? 8 256 8 2 128 #f #f) => #f)
      (check (amx-verify-gqa-admissible? 8 256 8 2 383 #f #f) => #f)
      ;; Admitted on target D=256 and D=512 verify waves
      (check (amx-verify-gqa-admissible? 5 256 8 2 384 #f #f) => #t)
      (check (amx-verify-gqa-admissible? 8 256 8 2 960 #f #f) => #t)
      (check (amx-verify-gqa-admissible? 16 256 8 2 1024 #f #f) => #t)
      (check (amx-verify-gqa-admissible? 8 512 2 8 960 #f #f) => #t)
      (check (amx-verify-gqa-admissible? 16 512 2 8 2048 #f #f) => #t)
      ;; Effective span SWA clamping
      (check (amx-verify-gqa-eff-span 128 8 1024) => 136)
      (check (amx-verify-gqa-eff-span 960 8 1024) => 968)
      (check (amx-verify-gqa-eff-span 2048 8 1024) => 1024)
      (check (amx-verify-gqa-eff-span 2048 8 0) => 2056))

    (test-case "Section 2: Monotone 3-tier position bucketing"
      (for-each
        (lambda (B)
          (let ((prev 0))
            (for-each
              (lambda (pos)
                (let ((t (amx-verify-gqa-pos-tier B pos)))
                  (check (and (fx>= t 0) (fx<= t 2)) => #t)
                  (check (fx>= t prev) => #t)
                  (set! prev t)))
              '(0 128 256 383 384 520 960 1024 1535 1536 2048 4096))))
        '(1 4 5 8 12 16 24 32 40))
      (check (amx-verify-gqa-pos-tier 1 2048) => 0)
      (check (amx-verify-gqa-pos-tier 4 2048) => 0)
      (check (amx-verify-gqa-pos-tier 8 128) => 0)
      (check (amx-verify-gqa-pos-tier 8 384) => 1)
      (check (amx-verify-gqa-pos-tier 8 960) => 1)
      (check (amx-verify-gqa-pos-tier 8 1536) => 2)
      (check (amx-verify-gqa-pos-tier 16 2048) => 2))

    (test-case "Section 3: Dyadic Split-K partition & zero-overrun mtmp scratch"
      ;; Exact silicon-optimal split counts
      (check (amx-verify-gqa-splits 256 8 2 8 960 16 4194304) => 4)
      (check (amx-verify-gqa-splits 256 8 2 16 960 16 4194304) => 2)
      (check (amx-verify-gqa-splits 512 2 8 8 960 16 4194304) => 4)
      (check (amx-verify-gqa-splits 512 2 8 8 2048 16 4194304) => 8)
      (check (amx-verify-gqa-splits 512 2 8 16 2048 16 4194304) => 4)
      ;; Exhaustive disjointness, 256B alignment, dyadic closure, and cap boundedness
      (for-each
        (lambda (hd)
          (for-each
            (lambda (B)
              (for-each
                (lambda (span)
                  (for-each
                    (lambda (cap)
                      (let* ((n-kv  (if (= hd 512) 2 8))
                             (gsize (if (= hd 512) 8 2))
                             (n-q   (* n-kv gsize))
                             (b-cap (amx-verify-gqa-dyadic-batch-cap B))
                             (P     (amx-verify-gqa-splits hd n-kv gsize B span n-q cap))
                             (po    (* b-cap n-q P hd 4))
                             (ml-o  (amx-verify-gqa-part-ml-off b-cap n-q P hd))
                             (tot   (amx-verify-gqa-scratch-total-bytes b-cap n-q P hd)))
                        (check (and (memv P '(1 2 4 8)) #t) => #t)
                        (check (fx>= b-cap B) => #t)
                        (check (fx>= ml-o po) => #t)
                        (check (fx= (bitwise-and ml-o 255) 0) => #t)
                        (check (<= tot cap) => #t)))
                    '(262144 524288 2097152 4194304)))
                '(384 512 960 1536 2048)))
            '(5 8 12 16 24 32)))
        '(256 512)))

    (test-case "Section 4: Batched Certified Super32 short-context floor"
      ;; B=1 preserved for pos0 >= 224 (histBlks >= 7 > 2 + 2 + 2)
      (check (batched-certified-super32-seq-admissible? 1 192 2 2) => #f)
      (check (batched-certified-super32-seq-admissible? 1 224 2 2) => #t)
      (check (batched-certified-super32-seq-admissible? 1 960 2 2) => #t)
      ;; B >= 2 strictly blocked below seq-len = 1024, admitted at >= 1024
      (check (batched-certified-super32-seq-admissible? 8 224 2 2) => #f)
      (check (batched-certified-super32-seq-admissible? 8 960 2 2) => #f)
      (check (batched-certified-super32-seq-admissible? 8 1015 2 2) => #f)
      (check (batched-certified-super32-seq-admissible? 8 1016 2 2) => #t)
      (check (batched-certified-super32-seq-admissible? 16 1024 2 2) => #t)
      ;; Live `cert-admit-batched-certified-super32?` integration check
      (check (cert-admit-batched-certified-super32?
               ArgmaxInvariantCert. 0 8 960 4096 2 2 1 1 0 0 960 131072 4096)
             => #f)
      (check (cert-admit-batched-certified-super32?
               ArgmaxInvariantCert. 0 1 960 4096 2 2 1 1 0 0 960 131072 4096)
             => #t)
      (check (cert-admit-batched-certified-super32?
               ArgmaxInvariantCert. 0 8 1024 4096 2 2 1 1 0 0 1024 131072 4096)
             => #t))))
