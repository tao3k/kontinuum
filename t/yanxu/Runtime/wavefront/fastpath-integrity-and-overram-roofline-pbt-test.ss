;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped PBT for Fail-Closed Fast-Path Integrity (`FI-1..FI-4`, `AR-10`),
;;; Zero-Omission `.kmsl` Closure, and Over-RAM SSD-I/O Roofline Governor (`OR-1..OR-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor)

(export fastpath-integrity-and-overram-roofline-pbt-test)

(def (%ss-suffix? s)
  (let ((n (string-length s)))
    (and (>= n 3) (string=? (substring s (- n 3) n) ".ss"))))

(def fastpath-integrity-and-overram-roofline-pbt-test
  (test-suite "Wavefront Fast-Path Integrity (FI-1..4) & Over-RAM Roofline (OR-1..4)"
    (test-case "JSON Prototype contract validates & binds default invariants"
      (check (wavefront-residency-stratum-spec-valid? WavefrontResidencyStratumPolicy.) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. require-residency-contract) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. require-kmsl-manifest-closure) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. require-kmsl-symbol-seal) => #t)
      (check (.@ WavefrontResidencyStratumPolicy. over-ram-trigger-pct) => 95)
      (check (.@ WavefrontResidencyStratumPolicy. over-ram-prefill-warm-cold-cap) => 32)
      (check (.@ WavefrontResidencyStratumPolicy. over-ram-prefill-cold-boot-cap) => 48)
      (check (.@ WavefrontResidencyStratumPolicy. over-ram-require-cold-madvise-dontneed) => #t))

    (test-case "FI-1 & FI-2: 100% live directory bijection & stale .kmsl missing-symbol rejection"
      (let* ((tracked (kmsl-generator-tracked-files))
             (actual  (let lp ((xs (directory-files "kernel/tile-pipeline/features/graph-ast")) (acc '()))
                        (if (null? xs) acc
                          (lp (cdr xs)
                              (if (%ss-suffix? (car xs))
                                (cons (string-append "kernel/tile-pipeline/features/graph-ast/" (car xs)) acc)
                                acc)))))
             (n-act   (length actual))
             (n-trk   (length tracked)))
        ;; Every single .ss file in graph-ast/ MUST be tracked (0 omissions, RED-NEG-FI-2).
        (check (> n-act 50) => #t)
        (check (= n-trk n-act) => #t)
        (check (wavefront-kmsl-cache-admissible? n-act n-trk #t 0) => #t)
        ;; RED-NEG-FI-2: omitting even 1 file (or 27 files like legacy list) fails closed.
        (check (wavefront-kmsl-cache-admissible? n-act (- n-act 1) #t 0) => #f)
        (check (wavefront-kmsl-cache-admissible? 60 33 #t 0) => #f)
        ;; RED-NEG-FI-1: poisoned .kmsl payload missing gated GDN/PLE or split-ind symbols fails closed.
        (let* ((poisoned "kernel void mg_moe_gu_ind_q4_k(device float* x) {}")
               (missing  (kmsl-payload-missing-symbols poisoned)))
          (check (> (length missing) 10) => #t)
          (check (and (member "mg_gdn_recurrence_b1_gated" missing) #t) => #t)
          (check (and (member "mg_moe_gu_split_ind_q5_k" missing) #t) => #t)
          (check (wavefront-kmsl-cache-admissible? n-act n-trk #t (length missing)) => #f))))

    (test-case "FI-3 & FI-4: fail-closed residency contract forbids silent 10x fallback"
      (check (wavefront-residency-contract-verdict #t #t #t #t #t #t #t 0) => 'certified)
      ;; RED-NEG-FI-3: strict mode rejects missing gated-rec, split-ind, or grouped-gemm.
      (check (wavefront-residency-contract-verdict #t #t #t #t #t #t #f 0) => 'rejected-fail-closed)
      (check (wavefront-residency-contract-verdict #t #t #f #t #t #f #t 0) => 'rejected-fail-closed)
      (check (wavefront-residency-contract-verdict #t #t #t #t #f #f #t 0) => 'rejected-fail-closed)
      ;; RED-NEG-FI-4: any missing symbol forbids certified.
      (check (wavefront-residency-contract-verdict #t #t #t #t #t #t #t 1) => 'rejected-fail-closed)
      ;; Explicit non-strict opt-out logs degraded-warn instead of silent certified.
      (check (wavefront-residency-contract-verdict #f #t #t #t #f #t #f 2) => 'degraded-warn))

    (test-case "OR-1..OR-4: Over-RAM regime, single-micro-wave cold cap, zero-ulp & spine sanctity"
      ;; RED-NEG-OR-1: true 2-shard 33,778 MiB > 95% of 32,768 MiB -> Over-RAM; 15,100 MiB -> In-RAM.
      (check (wavefront-over-ram-regime? 33778 32768 95) => #t)
      (check (wavefront-over-ram-regime? 22000 32768 95) => #f)
      (check (wavefront-over-ram-regime? 15100 32768 95) => #f)
      ;; RED-NEG-OR-2: cold cap strictly <= stage-cap (48) -> nw = 1!
      (check (wavefront-over-ram-prefill-cold-cap #t 48 0 256 32 48 25) => 48)
      (check (wavefront-over-ram-prefill-cold-cap #t 48 80 256 32 48 25) => 32)
      (check (wavefront-over-ram-prefill-cold-cap #t 24 0 256 32 48 25) => 24)
      (check (wavefront-over-ram-prefill-cold-cap #f 48 0 256 32 48 25) => 0)
      ;; RED-NEG-OR-3: zero-ulp-exact (65536) and evict-cold-mmap=#f strictly rejected.
      (check (wavefront-over-ram-prefill-compact-safe? #t 64 65536 32 48 #t #t) => #f)
      (check (wavefront-over-ram-prefill-compact-safe? #t 64 39322 32 48 #t #f) => #f)
      (check (wavefront-over-ram-prefill-compact-safe? #t 64 39322 32 48 #f #t) => #f)
      (check (wavefront-over-ram-prefill-compact-safe? #t 64 39322 32 48 #t #t) => #t)
      ;; RED-NEG-OR-4: 41L * 1812 KiB SSD read cut >= 4x..5x (11609 -> 2322 MiB).
      (check (wavefront-over-ram-ssd-read-mib 41 160 1812) => 11609)
      (check (wavefront-over-ram-ssd-read-mib 41 32 1812) => 2322))

    (test-case "Runtime pre-wired-overram-prefill-compact! enforces nw=1, spine exactness & zero-ulp guard"
      (let* ((ctx (make-pre-wired-residency-stratum-ctx
                    #t 'certified #t #t #t '() #t 33778 32768 32 0 0 #f))
             (B 64) (K 8) (E 256) (sc 48)
             (e2s (make-s32vector E -1))
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.125)))
        ;; Populate 80 Tier-1 resident experts [0..79]
        (do ((e 0 (fx+ e 1))) ((fx>= e 80)) (s32vector-set! e2s e e))
        ;; Fill 64 rows across all 256 experts (forcing > 150 unique cold experts before compaction!)
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let ((eid (modulo (+ (* b 7) (* k 19)) E)))
              (u32vector-set! ids (+ (* b K) k) eid)
              (f32vector-set! ws (+ (* b K) k) (if (= k 0) 0.30 0.10)))))
        ;; 1. Zero-ULP-Exact (65536) MUST perform ZERO pruning!
        (let-values (((zw cd rp re ren? pfp)
                      (pre-wired-overram-prefill-compact! ctx B K E ids ws e2s 80 sc 65536 (- B 1) #t)))
          (check cd => 0)
          (check rp => 0)
          (check ren? => #f))
        ;; 2. Bounded-KL (39322) compacts cold union strictly <= stage-cap (nw = 1) while preserving spine row!
        (let ((spine-before (let lp ((k 0) (a '()))
                              (if (= k K) (reverse a)
                                (lp (+ k 1) (cons (u32vector-ref ids (+ (* (- B 1) K) k)) a))))))
          (let-values (((zw cd rp re ren? pfp)
                        (pre-wired-overram-prefill-compact! ctx B K E ids ws e2s 80 sc 39322 (- B 1) #t)))
            (check (> cd 0) => #t)
            (check ren? => #t)
            ;; Spine row B-1 MUST be 100% unchanged!
            (let ((spine-after (let lp ((k 0) (a '()))
                                 (if (= k K) (reverse a)
                                   (lp (+ k 1) (cons (u32vector-ref ids (+ (* (- B 1) K) k)) a))))))
              (check spine-after => spine-before))
            ;; Count unique cold experts left across all rows -> MUST be <= sc (nw = 1)!
            (let ((seen (make-u8vector E 0)) (cold-u 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i (* B K)))
                (let ((e (u32vector-ref ids i)))
                  (when (and (< e E) (< (s32vector-ref e2s e) 0) (= (u8vector-ref seen e) 0))
                    (u8vector-set! seen e 1)
                    (set! cold-u (+ cold-u 1)))))
              (check (<= cold-u sc) => #t))
            ;; Every row MUST remain non-empty with preserved total weight (~1.0)!
            (let ((empty-rows 0))
              (do ((b 0 (fx+ b 1))) ((fx>= b B))
                (let ((s 0.0))
                  (do ((k 0 (fx+ k 1))) ((fx>= k K))
                    (when (< (u32vector-ref ids (+ (* b K) k)) E)
                      (set! s (+ s (f32vector-ref ws (+ (* b K) k))))))
                  (when (< s 0.99) (set! empty-rows (+ empty-rows 1)))))
              (check empty-rows => 0))))))))
