;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Tests for Engineering Rules & POO Policies (`ND-5a..5e`):
;;;   Hot-Core-Invariant Causal Top-Mass Prefix Co-Routing, Spine-Adjacent Suffix Shielding,
;;;   Causal Prefix-Only Deterministic Layer-Union Compaction, Verify-Row Exact Parity &
;;;   Defeat-Fenced Grounded Candidate Cold-Tail Drafter Pre-Seeding.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv)

(export hotcore-invariant-prefix-and-cold-fpv-pbt-test)

(def (mk-synthetic-wave B K n-experts seed)
  (let ((ids (make-u32vector (fx* B K) 0))
        (ws  (make-f32vector (fx* B K) 0.0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b B))
      (let ((base (fx* b K)))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let* ((eid (fxmodulo (fx+ seed (fx* b 7) (fx* k 13)) n-experts))
                 (w   (case k
                        ((0) 0.42)
                        ((1) 0.24)
                        ((2) 0.16)
                        ((3) 0.06)
                        ((4) 0.04)
                        ((5) 0.03)
                        ((6) 0.03)
                        (else 0.02))))
            (u32vector-set! ids (fx+ base k) eid)
            (f32vector-set! ws  (fx+ base k) w)))))
    (values ids ws)))

(def (prefix-equal? ids1 ws1 ids2 ws2 scan-b K)
  (let ((n (fx* scan-b K)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((not (fx= (u32vector-ref ids1 i) (u32vector-ref ids2 i))) #f)
        ((fl> (flabs (fl- (f32vector-ref ws1 i) (f32vector-ref ws2 i))) 1e-6) #f)
        (else (lp (fx+ i 1)))))))

(def (row-active-count ids n-experts b K)
  (let ((base (fx* b K)))
    (let lp ((k 0) (c 0))
      (if (fx>= k K) c
        (lp (fx+ k 1) (if (fx< (u32vector-ref ids (fx+ base k)) n-experts) (fx+ c 1) c))))))

(def (row-weight-sum ids ws n-experts b K)
  (let ((base (fx* b K)))
    (let lp ((k 0) (s 0.0))
      (if (fx>= k K) s
        (let ((idx (fx+ base k)))
          (lp (fx+ k 1) (if (fx< (u32vector-ref ids idx) n-experts)
                          (fl+ s (f32vector-ref ws idx))
                          s)))))))

(def hotcore-invariant-prefix-and-cold-fpv-pbt-test
  (test-suite "ND-5a..5e Hot-Core-Invariant Causal Prefix & Cold-FPV Safety"

    (test-case "ND-5a/5b/5e: POO policy metadata, spine-adjacent shielding, ZeroUlp exactness & verify parity"
      (check (.@ HotCoreInvariantPrefixPolicy. policy-name) => 'nd-5-hotcore-invariant-prefix-and-cold-fpv-policy)
      (check (.@ HotCoreInvariantPrefixPolicy. spine-adj-window) => 4)
      (check (.@ HotCoreInvariantPrefixPolicy. prefix-union-hard-floor-q16) => 52431)
      (check (.@ HotCoreInvariantPrefixPolicy. max-cold-seed-candidates) => 4)
      ;; ZeroUlpExactCert (alpha = 0) -> 65536 everywhere (RED-NEG-ND5-1)
      (check (nd5-causal-row-floor-q16 0 60 5 33 26 0 4 #t) => 65536)
      (check (nd5-causal-row-k-min 0 8 26 5 33 0 60 4 #t) => 8)
      ;; Spine row & W_adj=4 spine-adjacent rows unconditionally 65536 (RED-NEG-ND5-2)
      (for-each (lambda (b)
                  (check (nd5-row-is-spine-shielded? b 33 0 60 4) => #t)
                  (check (nd5-causal-row-floor-q16 32768 60 b 33 26 0 4 #t) => 65536)
                  (check (nd5-causal-row-k-min 32768 8 26 b 33 0 60 4 #t) => 8))
                '(29 30 31 32 33))
      ;; Row 28 is outside W_adj=4 -> tight prefix floor 52431 (80.0%) & k_min = 2
      (check (nd5-row-is-spine-shielded? 28 33 0 60 4) => #f)
      (check (nd5-causal-row-floor-q16 32768 60 28 33 26 0 4 #t) => 52431)
      (check (nd5-causal-row-k-min 32768 8 26 28 33 0 60 4 #t) => 2)
      ;; Verify rows (b > 33) with verify-exact?=#t -> 65536 & k_min=8 (RED-NEG-ND5-3)
      (check (nd5-causal-row-floor-q16 32768 60 34 33 26 0 4 #t) => 65536)
      (check (nd5-causal-row-k-min 32768 8 26 34 33 0 60 4 #t) => 8)
      ;; Causal prefix floor invariance across different batch sizes (RED-NEG-ND5-4)
      (check (nd5-causal-row-floor-q16 32768 64 12 33 26 0 4 #t)
             => (nd5-causal-row-floor-q16 32768 34 12 33 26 0 4 #t)))

    (test-case "ND-5a/5b/5c/5e: Bit-for-bit causal prefix invariance across Pass 1 (B=64) vs Pass 2 (B=46) & L1 conservation"
      (let* ((K 8) (E 128) (sp 33) (B1 64) (B2 46))
        (let-values (((ids1 ws1) (mk-synthetic-wave B1 K E 11))
                     ((ids2 ws2) (mk-synthetic-wave B2 K E 11)))
          ;; Corrupt verify rows (b > 33) of wave 2 to be completely different from wave 1!
          (do ((b (fx+ sp 1) (fx+ b 1))) ((fx>= b B2))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (u32vector-set! ids2 (fx+ (fx* b K) k) (fxmodulo (fx+ 97 b k) E))))
          (let-values (((z1 c1 p1 e1 r1 pf1)
                        (nd5-prune-causal-fused-envelope-batch! B1 K E ids1 ws1 32768 26 40 4 sp 0))
                       ((z2 c2 p2 e2 r2 pf2)
                        (nd5-prune-causal-fused-envelope-batch! B2 K E ids2 ws2 32768 26 40 4 sp 0)))
            (check z1 => 0)
            (check z2 => 0)
            (check (fx> c1 0) => #t)
            (check r1 => #t)
            ;; BIT-FOR-BIT IDENTICAL prefix [0 .. 33] despite totally different verify rows & batch sizes!
            (check (prefix-equal? ids1 ws1 ids2 ws2 (fx+ sp 1) K) => #t)
            ;; Spine + W_adj=4 rows [29..33] keep ALL 8 experts untouched!
            (do ((b 29 (fx+ b 1))) ((fx> b 33))
              (check (row-active-count ids1 E b K) => 8))
            ;; Verify rows [34..63] keep ALL 8 experts untouched!
            (do ((b 34 (fx+ b 1))) ((fx>= b B1))
              (check (row-active-count ids1 E b K) => 8))
            ;; Non-spine prefix rows [0..28] strictly conserve L1 sum == 1.0 & keep Top-1 (slot 0)!
            (do ((b 0 (fx+ b 1))) ((fx>= b 29))
              (check (fx< (u32vector-ref ids1 (fx* b K)) E) => #t)
              (check (fl< (flabs (fl- (row-weight-sum ids1 ws1 E b K) 1.0)) 1e-4) => #t))))))

    (test-case "ND-5a: ZeroUlpExactCert (alpha = 0) drops ZERO experts across entire wave"
      (let-values (((ids ws) (mk-synthetic-wave 48 8 128 5)))
        (let-values (((zw cd rp re ren? pfp)
                      (nd5-prune-causal-fused-envelope-batch! 48 8 128 ids ws 0 26 40 4 33 0)))
          (check zw => 0)
          (check cd => 0)
          (check rp => 0)
          (check re => 48)
          (check ren? => #f)
          (check pfp => 0))))

    (test-case "ND-5c & ND-5d: Prefix union cap bounds & adversarial cold-drafter seed gates (RED-NEG-ND5-5..8)"
      (check (nd5-prefix-union-cap 26 40) => 36)
      (check (nd5-prefix-union-cap 48 40) => 0)
      (check (nd5-prefix-union-cap 26 0)  => 0)
      (check (nd5-prefix-union-fit-admissible? #t 32768 26 40 50 28) => #t)
      (check (nd5-prefix-union-fit-admissible? #t 0     26 40 50 28) => #f)
      ;; Valid cold-drafter seed
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #f #t #t 4 #t) => #t)
      ;; RED-NEG-ND5-6: stale-in-cut = 1 rejected
      (check (nd5-cold-drafter-seed-admissible? #f 1 #f #f #t #t 4 #t) => #f)
      ;; RED-NEG-ND5-7: cross-tenant or unrestored tail rejected
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #f #f #t 4 #t) => #f)
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #f #t #t 4 #f) => #f)
      ;; RED-NEG-ND5-8: thinking or PLE or warm-hit or 0/5 candidates rejected
      (check (nd5-cold-drafter-seed-admissible? #f 0 #t #f #t #t 4 #t) => #f)
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #t #t #t 4 #t) => #f)
      (check (nd5-cold-drafter-seed-admissible? #t 0 #f #f #t #t 4 #t) => #f)
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #f #t #t 0 #t) => #f)
      (check (nd5-cold-drafter-seed-admissible? #f 0 #f #f #t #t 5 #t) => #f))

    (test-case "ND-5a/5b/5c/5e: 30-layer 128E Sparse-MoE Pass-1 (B=64) vs Pass-2 (B=58) bit-for-bit prefix invariance"
      (let* ((nl 30) (E 128) (K 8) (sp 33) (B1 64) (B2 58))
        (do ((li 0 (fx+ li 1))) ((fx>= li nl))
          (let-values (((ids1 ws1) (mk-synthetic-wave B1 K E (fx+ 3 (fx* li 17))))
                       ((ids2 ws2) (mk-synthetic-wave B2 K E (fx+ 3 (fx* li 17)))))
            ;; Mutate verify suffix (b > 33) of Pass 2 completely independently of Pass 1!
            (do ((b (fx+ sp 1) (fx+ b 1))) ((fx>= b B2))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (u32vector-set! ids2 (fx+ (fx* b K) k) (fxmodulo (fx+ 53 li b (fx* k 5)) E))))
            (let-values (((_z1 c1 _p1 _e1 _r1 _pf1)
                          (nd5-prune-causal-fused-envelope-batch! B1 K E ids1 ws1 32768 26 40 4 sp 0))
                         ((_z2 _c2 _p2 _e2 _r2 _pf2)
                          (nd5-prune-causal-fused-envelope-batch! B2 K E ids2 ws2 32768 26 40 4 sp 0)))
              (check (fx> c1 0) => #t)
              (check (prefix-equal? ids1 ws1 ids2 ws2 (fx+ sp 1) K) => #t)
              (do ((b 29 (fx+ b 1))) ((fx> b 33))
                (check (row-active-count ids1 E b K) => 8))
              (do ((b 34 (fx+ b 1))) ((fx>= b B2))
                (check (row-active-count ids2 E b K) => 8)))))))))
