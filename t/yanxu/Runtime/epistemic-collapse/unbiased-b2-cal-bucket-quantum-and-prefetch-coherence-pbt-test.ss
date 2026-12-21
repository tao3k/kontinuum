;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`:
;;;   1. Unbiased Bernoulli r=1 (B=2) calibration in Tier-1 `Std.Decoding` SSOT
;;;      (`[1.00x, 1.45x]`, zero upward drift when calibrated, monotone retreat on misses,
;;;      and live `B=8 > B=2` witness refuting the `2.25x` saturation trap).
;;;   2. Complete bucket-4 -> bucket-8 adaptive quantum fill (`3 -> 8` and `4 -> 8` at `11800` bps)
;;;      with Over-RAM spike rejection (`> 1.18x`).
;;;   3. Aux-preemption-aware & entropy-aligned prefetch launch admissibility
;;;      (zero aux-preempted diffusion discards, zero commit-vs-predraft mismatch).
;;;   4. `Std.Decoding` SSOT prototype wiring and delegation parity.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy)

(export unbiased-b2-cal-bucket-quantum-and-prefetch-coherence-pbt-test)

(def unbiased-b2-cal-bucket-quantum-and-prefetch-coherence-pbt-test
  (test-suite "unbiased-b2-cal-bucket-quantum-and-prefetch-coherence-pbt"

    (test-case "Part A: Unbiased Bernoulli B=2 calibration eliminates 2.25x ratchet trap"
      ;; Bounds invariant across adversarial inputs
      (for-each
        (lambda (prev)
          (for-each
            (lambda (acc)
              (for-each
                (lambda (p1m)
                  (for-each
                    (lambda (pw)
                      (let ((nxt (std-decoding-unbiased-b2-cal-q16 prev acc p1m pw)))
                        (check (fx>= nxt +std-decoding-cal-q16-min+) => #t)
                        (check (fx<= nxt +std-decoding-cal-b2-max+) => #t)
                        (check (fx< nxt 147456) => #t)))
                    '(1 2 4 8)))
                '(0 300 550 700 1000)))
            '(1 2 4 8)))
        '(0 65536 75366 95027 147456))
      ;; Zero upward ratchet when p1 = 1.00 is already calibrated
      (for-each
        (lambda (prev)
          (check (fx<= (std-decoding-unbiased-b2-cal-q16 prev 2 1000 8) prev) => #t))
        '(65536 75366 85000 95027))
      ;; Strict monotonic retreat on misses (`real-acc = 1`) whenever `prev > 1.00x`
      (for-each
        (lambda (prev)
          (check (fx< (std-decoding-unbiased-b2-cal-q16 prev 1 550 8) prev) => #t))
        '(70000 75366 85000 95027))
      ;; Non-speculative B=1 waves preserve clamped value
      (check (std-decoding-unbiased-b2-cal-q16 80000 1 550 1) => 80000)
      ;; Runtime delegation parity (`dflash-update-decoupled-b2-cal-q16`)
      (check (dflash-update-decoupled-b2-cal-q16 75366 4 1.55 8)
             => (std-decoding-unbiased-b2-cal-q16 75366 4 550 8))
      ;; Live tree-builder witness: at flat silicon tau(2)=1.08, tau(4)=1.72, tau(8)=1.72,
      ;; honest cal-b2 <= 1.45x selects B=8 over B=2 whereas legacy 2.25x traps at B=2!
      (let* ((bd 8)
             (ht (make-u32vector (* bd 2) 10))
             (hm (make-f32vector (* bd 4) 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1)))
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! ht (fx* r 2) (+ 100 r))
          (u32vector-set! ht (+ (fx* r 2) 1) (+ 200 r))
          (f32vector-set! hm (fx* r 4) (if (fx= r 1) 0.65 0.58))
          (f32vector-set! hm (+ (fx* r 4) 1) 0.05))
        (let-values (((vn-honest _br1 _el1)
                      (dflash-build-entropy-tree! 42 ht hm bd ot op 8 2.2 22.0
                        (lambda (B) (cond ((fx<= B 2) 1.08) ((fx<= B 4) 1.72) (else 1.72)))
                        #f #f 0.02 0.60 1.0 72090 #f #t #f 0.67 +dflash-cal-b2-q16-max+))
                     ((vn-legacy _br2 _el2)
                      (dflash-build-entropy-tree! 42 ht hm bd ot op 8 2.2 22.0
                        (lambda (B) (cond ((fx<= B 2) 1.08) ((fx<= B 4) 1.72) (else 1.72)))
                        #f #f 0.02 0.60 1.0 72090 #f #t #f 0.67 147456)))
          (check vn-legacy => 2)
          (check vn-honest => 8))))

    (test-case "Part B: Complete bucket-4 -> bucket-8 adaptive quantum fill (3->8 and 4->8)"
      (check (std-decoding-adaptive-quantum-ratio-bps 3 8) => 11800)
      (check (std-decoding-adaptive-quantum-ratio-bps 4 8) => 11800)
      (check (std-decoding-adaptive-quantum-ratio-bps 8 16) => 10800)
      (check (dflash-adaptive-quantum-ratio-bps-v2 3 8) => 11800)
      (check (dflash-adaptive-quantum-ratio-bps-v2 4 8) => 11800)
      ;; Upgrades k=3 -> 8 when tau(8)/tau(3) = 1.12 <= 1.18 and Renewal-Reward strictly improves
      (check (std-decoding-quantum-fill-width 3 8 1700 1900 2200 2900 100) => 8)
      ;; Rejects Over-RAM spike tau(8)/tau(3) = 1.25 > 1.18
      (check (std-decoding-quantum-fill-width 3 8 1600 2000 2200 3200 100) => 3)
      (check (std-decoding-quantum-fill-width 4 8 1600 2000 2200 3200 100) => 4))

    (test-case "Part C: Aux-preemption-aware & entropy-aligned prefetch launch coherence"
      ;; Aux-preempted waves NEVER launch diffusion prefetch
      (check (std-decoding-prefetch-launch-admissible? #t #f 0 1200) => #f)
      (check (std-decoding-prefetch-launch-admissible? #t #t 500 1200) => #f)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 4 16 42 0 0 #f 100 8 4096 #f #t) => #f)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 4 16 42 0 0 #f 100 8 4096 #f #f) => #t)
      ;; Commit-time prefetch ceiling is strictly <= next-wave predraft ceiling for all tau2
      (for-each
        (lambda (t2)
          (let ((pf-cap (std-decoding-prefetch-h-cap-mbits t2))
                (pd-cap (std-decoding-predraft-h-cap-mbits t2)))
            (check (fx<= pf-cap pd-cap) => #t)
            (check (fx<= pf-cap 1950) => #t)
            ;; At high tau2=1550, pd-cap=1750 -> h=1850 is rejected at commit (no commit-then-skip!)
            (when (fx>= t2 1500)
              (check (std-decoding-prefetch-launch-admissible? #f #t 1850 t2) => #f)
              (check (std-decoding-prefetch-launch-admissible? #f #t 1750 t2) => #t))))
        '(1000 1200 1350 1425 1500 1650 2000))
      ;; Antitone in tau2
      (check (fx<= (std-decoding-prefetch-h-cap-mbits 1550)
                   (std-decoding-prefetch-h-cap-mbits 1350)) => #t))

    (test-case "Part D: Std.Decoding SSOT prototypes & Yuanxu module exports"
      (let ((ex (.@ (.@ Decoding core) exports)))
        (check (procedure? (.@ ex unbiased-b2-cal-q16)) => #t)
        (check (procedure? (.@ ex adaptive-quantum-bps)) => #t)
        (check (procedure? (.@ ex quantum-fill-width)) => #t)
        (check (procedure? (.@ ex prefetch-h-cap-mbits)) => #t)
        (check (procedure? (.@ ex prefetch-launch-admit?)) => #t)
        (check ((.@ DflashDecodingProto. unbiased-b2-cal) 75366 2 550 8)
               => (std-decoding-unbiased-b2-cal-q16 75366 2 550 8))))))
