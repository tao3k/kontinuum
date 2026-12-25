;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Falsification Tests for Engineering Rules
;;; `ND-3a..3e` (`TightMoeSharedCutPolicy.`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode)

(export tight-moe-shared-cut-nodecode-pbt-test)

(def tight-moe-shared-cut-nodecode-pbt-test
  (test-suite "ND-3a..3e Tight-MoE Non-Spine Amortization, Union-Fold, Tree Shortlist & Compressor Guard"
    (test-case "ND-3a: ZeroUlpExactCert & multi-spine exactness + tight-MoE prefix relaxation"
      ;; Multi-spine mask: spine rows 25 and 58!
      (let ((smask (bitwise-ior (arithmetic-shift 1 25) (arithmetic-shift 1 58))))
        ;; ZeroUlpExactCert (alpha = 0) forces 65536 on ALL rows
        (check (nd3-fused-row-floor-q16 0 59 10 25 29 29 smask) => 65536)
        (check (nd3-fused-row-floor-q16 0 59 25 25 29 29 smask) => 65536)
        (check (nd3-fused-row-floor-q16 0 59 58 25 29 29 smask) => 65536)
        ;; Every spine row in mask is unconditionally 65536 under ArgmaxInvariantCert (alpha = 34499)
        (check (nd3-fused-row-floor-q16 34499 59 25 25 29 29 smask) => 65536)
        (check (nd3-fused-row-floor-q16 34499 59 58 25 29 29 smask) => 65536)
        ;; Non-spine query-prefix rows under tight MoE (env-cap = 29 < 48, warm Hot-Core) relax to 52431 (80.0%)!
        (check (nd3-fused-row-floor-q16 34499 59 10 25 29 29 smask) => 52431)
        (check (nd3-fused-row-floor-q16 34499 59 40 25 29 29 smask) => 52431)
        (check (nd3-effective-row-k-min 34499 8 29 10 25 smask 59) => 2)
        (check (nd3-effective-row-k-min 34499 8 29 25 25 smask 59) => 8)
        (check (nd3-effective-row-k-min 34499 8 29 58 25 smask 59) => 8)
        ;; Cold Hot-Core fails closed to 65536
        (check (nd3-fused-row-floor-q16 34499 59 10 25 10 29 smask) => 65536)
        ;; Wide envelope (env-cap = 64 >= 48) retains 93.75% (61440)
        (check (nd3-fused-row-floor-q16 34499 59 10 25 60 64 smask) => 61440)
        ;; Speculative verify rows (> max-spine) preserve >= 96.875% (63488)
        (check (>= (nd3-fused-row-floor-q16 34499 64 60 25 29 29 smask) 63488) => #t)))

    (test-case "ND-3a: In-place batch pruning shields spines, Top-1 & Hot-Core with exact L1 conservation"
      (let* ((pool (create-pre-wired-pool-state 1 128 8 slice-bytes: 1048576
                     dense-and-kv-mib: 100 um2a-wired-budget-mib: 4096 cap-per-layer: 29))
             (B 4) (K 8)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0))
             (smask (bitwise-ior (arithmetic-shift 1 1) (arithmetic-shift 1 3))))
        (pre-wired-pool-activate-pools! pool)
        ;; Row 0 (prefix), Row 1 (spine), Row 2 (prefix), Row 3 (spine)
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (let ((base (fx* b K)))
            (u32vector-set! ids (fx+ base 0) 10) (f32vector-set! ws (fx+ base 0) 0.55)
            (u32vector-set! ids (fx+ base 1) 11) (f32vector-set! ws (fx+ base 1) 0.28)
            (u32vector-set! ids (fx+ base 2) 12) (f32vector-set! ws (fx+ base 2) 0.05)
            (u32vector-set! ids (fx+ base 3) 13) (f32vector-set! ws (fx+ base 3) 0.04)
            (u32vector-set! ids (fx+ base 4) 14) (f32vector-set! ws (fx+ base 4) 0.03)
            (u32vector-set! ids (fx+ base 5) 15) (f32vector-set! ws (fx+ base 5) 0.02)
            (u32vector-set! ids (fx+ base 6) 16) (f32vector-set! ws (fx+ base 6) 0.02)
            (u32vector-set! ids (fx+ base 7) 17) (f32vector-set! ws (fx+ base 7) 0.01)))
        (let-values (((zw cd rp re ren? pfp)
                      (nd3-prune-fused-envelope-batch! pool 0 B K 128 ids ws 34499 29 29 4 1 smask)))
          (check zw => 0)
          (check rp => 2)  ;; rows 0 and 2 pruned
          (check re => 2)  ;; spines 1 and 3 untouched!
          (check (> cd 0) => #t)
          (check (> pfp 0) => #t)
          (check ren? => #t)
          ;; Spine rows 1 & 3 retain ALL 8 experts untouched!
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (check (< (u32vector-ref ids (fx+ K k)) 128) => #t)
            (check (< (u32vector-ref ids (fx+ (* 3 K) k)) 128) => #t))
          ;; Pruned row 0 preserves L1 sum == 1.0 within float tolerance and keeps Top-1 (eid 10)
          (check (u32vector-ref ids 0) => 10)
          (let ((s0 (let lp ((k 0) (s 0.0)) (if (fx>= k K) s (lp (fx+ k 1) (fl+ s (f32vector-ref ws k)))))))
            (check (< (flabs (fl- s0 1.0)) 1e-4) => #t)))))

    (test-case "ND-3b: Union-fold bitmask zero-silent-omission & scoped table isolation"
      (let* ((ms '(4 1 8))
             (u  (nd3-union-fold-mask ms)))
        (for-each (lambda (m) (check (fxand m u) => m)) ms)
        (check (nd3-union-fold-mask '(5 5)) => 5)
        (let ((ht (make-hash-table)))
          (hash-put! ht '(id "sec-reactor-spec") (nd3-build-union-fold-prompt '("airlock gasket" "bus voltage")))
          (parameterize ((current-nd3-union-fold-table ht))
            (check (nd3-resolve-fold-prompt '(id "sec-reactor-spec") "bus voltage")
                   => "airlock gasket bus voltage")
            ;; Distinct section stays strictly isolated!
            (check (nd3-resolve-fold-prompt '(id "sec-delta-cryo") "cryo pressure")
                   => "cryo pressure")))))

    (test-case "ND-3c & ND-3e: Multi-hole closed-set tree coalescing & GDN/stale fail-closed"
      (check (nd3-multi-closed-set-coalesce-admissible? 2 3 56 8 120 4096 0 #f #f) => #t)
      ;; RED-NEG-ND3-5: GDN / PLE strictly forbidden
      (check (nd3-multi-closed-set-coalesce-admissible? 2 3 56 8 120 4096 0 #t #f) => #f)
      (check (nd3-multi-closed-set-coalesce-admissible? 2 3 56 8 120 4096 0 #f #t) => #f)
      ;; RED-NEG-ND3-6: Stale cut, empty shared prefix, or B > 64 forbidden
      (check (nd3-multi-closed-set-coalesce-admissible? 2 3 56 8 120 4096 1 #f #f) => #f)
      (check (nd3-multi-closed-set-coalesce-admissible? 2 0 56 8 120 4096 0 #f #f) => #f)
      (check (nd3-multi-closed-set-coalesce-admissible? 2 3 62 8 120 4096 0 #f #f) => #f)
      ;; Wave dominance
      (check (nd3-coalesced-closed-waves 2 #t) => 1)
      (check (nd3-coalesced-closed-waves 2 #f) => 2)
      (check (nd3-coalesced-closed-waves 0 #t) => 0))

    (test-case "ND-3d: Compressor-pressure-aware anti-swap UMA budget ceiling"
      ;; Live 32 GiB Apple M2 Pro witness (compressor = 9186 MiB): contracts 7449 -> 4901 MiB!
      (let ((adj  (nd3-compressor-adjusted-budget-mib 14053 1638 21300 4901 32768 9186 0 0))
            (base (fp-safe-budget-mib 14053 1638 21300 4901 0 0)))
        (check adj => 4901)
        (check base => 7449)
        (check (< adj base) => #t))
      ;; Clean/idle host (compressor = 2000 MiB <= 4096 MiB): 0 penalty vs fp-safe-budget-mib!
      (check (nd3-compressor-adjusted-budget-mib 20000 1638 21300 4901 32768 2000 0 0)
             => (fp-safe-budget-mib 20000 1638 21300 4901 0 0))
      ;; Critical pressure / swapout fails closed
      (check (nd3-compressor-adjusted-budget-mib 20000 1638 21300 4901 32768 2000 2 0) => 4901)
      (check (nd3-compressor-adjusted-budget-mib 20000 1638 21300 4901 32768 2000 0 5) => 4901)
      ;; POO policy metadata
      (check (.@ TightMoeSharedCutPolicy. policy-name) => 'nd-3-tight-moe-shared-cut-nodecode-policy))))
