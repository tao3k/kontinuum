;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Engineering Rules & Policies (`FP-1a..1e` + `RED-NEG-FP-1..8`):
;;; Fused Speculative Query-Prefill-Verify (`FPV`), Wide-Linear GDN (`B <= 64`),
;;; Tail-Only LM-Head Slicing, 60% Anti-Swap Hot-Core Envelope & Epoch-Isolated Memoization.

(import :std/test
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure)

(export fused-prefill-verify-and-hotcore-closure-pbt-test)

(def fused-prefill-verify-and-hotcore-closure-pbt-test
  (test-suite "Engineering Rules & Policies: Fused Prefill-Verify, Wide-Linear GDN & Anti-Swap Hot-Core Closure (FP-1a..1e)"
    (test-case "FP-1a: Fused wave admission, zero prompt leak, exact spine & post-EOS purity"
      (check (fp-fused-wave-admissible? 119 24 23 4096) => #t)
      (check (fp-fused-wave-admissible? 119 24 0 4096) => #t)
      (check (fp-forced-prefix-len 24) => 23)
      (check (fp-reply-slice-valid? 24 46 23 23) => #t)
      (check (fp-post-eos-truncated-len 25 #t 18) => 18)
      (check (fp-post-eos-truncated-len 25 #f 18) => 25)
      ;; Spine row b = fpl is unconditionally 0-ULP exact under any alpha!
      (check (fp-fused-effective-row-floor-q16 20000 47 23 23 64 72) => +hr-q16-one+)
      (check (fp-fused-spine-exact? 20000 47 23 64 72 0) => #t)
      ;; ZeroUlpExactCert (alpha = 0) keeps EVERY row exact!
      (check (fp-fused-effective-row-floor-q16 0 47 10 23 64 72) => +hr-q16-one+)
      (check (fp-fused-effective-row-floor-q16 0 47 30 23 64 72) => +hr-q16-one+)
      ;; Live in-place batch pruning keeps spine row b = 2 untouched with 0 cold drops!
      (let* ((pool (create-pre-wired-pool-state 1 16 4 slice-bytes: 1048576
                     dense-and-kv-mib: 128 um2a-wired-budget-mib: 1024 cap-per-layer: 8
                     policy: FusedHotCorePreWiredPoolPolicy.))
             (ids  (u32vector 0 1 2 3  4 5 6 7  8 9 10 11  12 13 14 15))
             (ws   (f32vector 0.6 0.2 0.15 0.05  0.6 0.2 0.15 0.05  0.6 0.2 0.15 0.05  0.6 0.2 0.15 0.05)))
        ;; Put experts 0, 4, 8, 12 in Tier-1? Even with 0 in Tier-1, spine row b=2 MUST stay exact!
        (let-values (((zw cd rp re ren? pfp)
                      (fp-prune-fused-envelope-batch! pool 0 4 4 16 ids ws 20000 8 8 2 2)))
          ;; Spine row b=2 MUST keep all 4 original experts untouched!
          (check (u32vector-ref ids 8) => 8)
          (check (u32vector-ref ids 9) => 9)
          (check (u32vector-ref ids 10) => 10)
          (check (u32vector-ref ids 11) => 11)
          (check (fx>= re 1) => #t)))
      ;; RED-NEG-FP-1..4
      (check (fp-fused-wave-admissible? 100 25 40 4096) => #f)
      (check (fp-reply-slice-valid? 24 45 20 25) => #f)
      (check (fp-fused-spine-exact? 20000 40 23 64 72 1) => #f)
      (check (fx< (fp-post-eos-truncated-len 25 #t 18) 25) => #t))

    (test-case "FP-1b: Register-resident wide-linear GDN (2 <= B <= 64) rejects Tree-WY & B > 64"
      (check (fp-gdn-narrow-linear-admissible? 24 0 128) => #t)
      (check (fp-gdn-narrow-linear-admissible? 48 1 128) => #t)
      (check (fp-gdn-narrow-linear-admissible? 64 0 128) => #t)
      ;; RED-NEG-FP-5
      (check (fp-gdn-narrow-linear-admissible? 8 2 128) => #f)
      (check (fp-gdn-narrow-linear-admissible? 65 0 128) => #f)
      (check (fp-gdn-narrow-linear-admissible? 1 0 128) => #f))

    (test-case "FP-1c: UMA-Headroom Belady Hot-Core Expansion (C_env = 64 <= 10,456 MiB, fail-closed)"
      (check (fp-effective-burst-factor 0 0) => 8)
      (check (fp-effective-burst-factor 1 0) => 6)
      ;; RED-NEG-FP-6
      (check (fp-effective-burst-factor 2 0) => 1)
      (check (fp-effective-burst-factor 0 3) => 1)
      ;; RED-NEG-FP-7: M2 Pro 32 GiB cleanly unlocks 64 slots (8,246 MiB <= 10,456 MiB)
      ;; and strictly clamps on smaller UMA caps!
      (let ((c-m2 (fp-safe-envelope-cap 30 128 8 3375104 1910 154 24000 1638 10456 3600 0 0))
            (c-sm (fp-safe-envelope-cap 30 128 8 3375104 1910 154 6000 1024 4500 2800 0 0))
            (c-cr (fp-safe-envelope-cap 30 128 8 3375104 1910 154 24000 1638 10456 3600 2 0)))
        (check c-m2 => 64)
        (check (<= (belady-total-envelope-mib 30 c-m2 3375104 1910 154) 10456) => #t)
        (check (<= (belady-total-envelope-mib 30 c-sm 3375104 1910 154) 4500) => #t)
        (check (<= c-cr 8) => #t)))

    (test-case "FP-1d & FP-1e: Epoch-isolated memoization & exact wall-clock conservation"
      (let ((k1 (make-fp-memo-key 1 4242 #f))
            (k2 (make-fp-memo-key 2 4242 #f))
            (k3 (make-fp-memo-key 2 9999 #f)))
        (check (fp-memo-hit-admissible? k1 k1 1) => #t)
        ;; RED-NEG-FP-8
        (check (fp-memo-hit-admissible? k1 k1 2) => #f)
        (check (fp-memo-hit-admissible? k2 k3 2) => #f))
      (let* ((fms 205.5)
             (qs  (fp-fused-qpf-share-ms fms 23 22))
             (ds  (fp-fused-dec-share-ms fms 23 22)))
        (check (fl< (flabs (fl- (fl+ qs ds) fms)) 1e-9) => #t)
        (check (and (fl> qs 0.0) (fl> ds 0.0)) => #t)))))
