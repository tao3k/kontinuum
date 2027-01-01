;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for EDVM Control-Plane Safety Guards &
;;; Smooth Q3/Q2 Cold-Tail Pyramid Tiering
;;; (`t/yanxu/Runtime/wavefront/control-plane-safety-pbt-test.ss`).
;;; Bound 1-to-1 with `EdvmControlPlaneSafetyAndRefutationLaw.lean`,
;;; live Rust Quint (`edvm_control_plane_safety.qnt`), and CBMC C11.

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export control-plane-safety-pbt-test)

(def (%next-lcg s)
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def control-plane-safety-pbt-test
  (test-suite "edvm-control-plane-safety-and-smooth-pyramid-tier-pbt"

    (test-case "POO inheritance and capability flags on ControlPlaneSafetyPolicy."
      (check (.@ ewm.ControlPlaneSafetyPolicy. caller-cert-floor-guarded?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. cooldown-canary-sanctity?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. zero-miss-governance-parity?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. q2-slab-bijection-guarded?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. shortlist-aware-tau-priors?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. custom-floor-cert-rank-coherent?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. smooth-q2-cold-tail-max-pct) => 50)
      ;; Inherited from EntropyBackoffSanctityPolicy.
      (check (.@ ewm.ControlPlaneSafetyPolicy. calm-backoff-sanctity?) => #t)
      (check (.@ ewm.ControlPlaneSafetyPolicy. dual-sensor-pruner-first?) => #t))

    (test-case "Caller certificate-floor preservation rejects exact-lossless and ZeroUlpExact"
      (check (ewm.runner-asym-bkl-attach-admissible? #f #t #t #t #t 0) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #t #t #t 2) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #t #f #t #t #t 0) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #f #t #t 0) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #t #f #t 0) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #t #t #f 0) => #f)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #t #t #t 0) => #t)
      (check (ewm.runner-asym-bkl-attach-admissible? #f #f #t #t #t 1) => #t))

    (test-case "Cooldown-tick sanctity blocks pre-draft-skips inflation on calm expiry"
      ;; Entry cooldown active (`had-cd? = #t`), decremented to 0: MUST NOT increment skips!
      (check (ewm.dflash-cooldown-skip-increment-admissible? #f #t #t #t #f 0 0) => #f)
      (check (ewm.dflash-cooldown-skip-increment-admissible? #t #f #t #t #f 0 0) => #f)
      (check (ewm.dflash-cooldown-skip-increment-admissible? #t #t #f #f #t 0 0) => #f)
      ;; Still in cooldown after decrement: MUST NOT increment skips!
      (check (ewm.dflash-cooldown-skip-increment-admissible? #f #f #t #t #f 0 1) => #f)
      (check (ewm.dflash-cooldown-skip-increment-admissible? #f #f #f #f #t 1 0) => #f)
      ;; Genuine non-cooldown pre-draft rejection: MUST increment skips!
      (check (ewm.dflash-cooldown-skip-increment-admissible? #f #f #t #t #f 0 0) => #t)
      (check (ewm.dflash-cooldown-skip-increment-admissible? #f #f #f #f #t 0 0) => #t)
      ;; Multi-cycle calm cooldown simulation: skips stay 0 forever across 50 calm cycles.
      (let lp ((i 0) (cd 1) (skips 0))
        (if (fx>= i 50)
          (check skips => 0)
          (let* ((had-cd? (fx> cd 0))
                 (cd-after (if had-cd? (fx- cd 1) 0))
                 (inc? (ewm.dflash-cooldown-skip-increment-admissible? #f had-cd? #t #t #f 0 cd-after))
                 (skips2 (if inc? (fx+ skips 1) skips)))
            (lp (fx+ i 1) (if (fx= cd-after 0) 1 cd-after) skips2)))))

    (test-case "Quantized surge-slab guard preserves bijection and fail-closed GPU unbind"
      ;; Relocating eid from slot 0 to slot 1 on requant success -> bit 0 set (`1`)
      (check (ewm.q2-slab-mutation-guard-packed #t 0 1 64 #t #f) => 1)
      ;; Self-requant fail (`old == eid`, not in Q4 surge) -> bit 1 set (`2`)
      (check (ewm.q2-slab-mutation-guard-packed #f 0 0 64 #f #f) => 2)
      ;; Relocating eid + requant fail + not in Q4 surge -> both bits set (`3`)
      (check (ewm.q2-slab-mutation-guard-packed #t 0 1 64 #f #f) => 3)
      ;; Requant fail while still in Q4 surge -> no GPU unbind (`0`)
      (check (ewm.q2-slab-mutation-guard-packed #f 0 0 64 #f #t) => 0)
      ;; 500-step randomized 2-slot state-machine bijection + live-count + zero-dangling audit
      (let lp ((step 0) (rng 424242) (s0 -1) (s1 -1) (e2s -1) (lv 0) (gpu-bound? #f))
        (let ((occ (fx+ (if (fx>= s0 0) 1 0) (if (fx>= s1 0) 1 0))))
          (check lv => occ)
          (check (and (fx>= s0 0) (fx>= s1 0)) => #f)
          (check gpu-bound? => (fx>= e2s 0))
          (when (fx< step 500)
            (let* ((r1 (%next-lcg rng))
                   (op (fxmodulo r1 4)))
              (cond
                ((or (fx= op 0) (fx= op 1))
                 ;; Requant eid=0 into dst slot (op = 0 or 1), succeeding
                 (let* ((dst op)
                        (old (if (fx= dst 0) s0 s1))
                        (s0a (if (and (fx= dst 0) (fx>= old 0)) -1 s0))
                        (s1a (if (and (fx= dst 1) (fx>= old 0)) -1 s1))
                        (lva (if (fx>= old 0) (fxmax 0 (fx- lv 1)) lv))
                        (e2a (if (fx>= old 0) -1 e2s))
                        (evict-prior? (fx= (fxand (ewm.q2-slab-mutation-guard-packed (fx>= e2s 0) (fxmax 0 e2s) dst 2 #t #f) 1) 1))
                        (s0b (if (and evict-prior? (fx= e2s 0)) -1 s0a))
                        (s1b (if (and evict-prior? (fx= e2s 1)) -1 s1a))
                        (lvb (if evict-prior? (fxmax 0 (fx- lva 1)) lva)))
                   (lp (fx+ step 1) r1
                       (if (fx= dst 0) 0 s0b)
                       (if (fx= dst 1) 0 s1b)
                       dst
                       (fx+ lvb 1)
                       #t)))
                ((fx= op 2)
                 ;; Self-requant fail on slot 0
                 (if (fx= s0 0)
                   (let* ((unbind? (fx= (fxand (ewm.q2-slab-mutation-guard-packed #f 0 0 2 #f #f) 2) 2)))
                     (lp (fx+ step 1) r1 -1 s1 -1 (fxmax 0 (fx- lv 1)) (not unbind?)))
                   (lp (fx+ step 1) r1 s0 s1 e2s lv gpu-bound?)))
                (else
                 ;; Evict occupied slot
                 (cond
                   ((fx>= s0 0) (lp (fx+ step 1) r1 -1 s1 -1 (fxmax 0 (fx- lv 1)) #f))
                   ((fx>= s1 0) (lp (fx+ step 1) r1 s0 -1 -1 (fxmax 0 (fx- lv 1)) #f))
                   (else (lp (fx+ step 1) r1 s0 s1 e2s lv gpu-bound?))))))))))

    (test-case "Smooth Q3/Q2 pyramid tier eliminates 26B cliff and keeps 35B Over-RAM fail-closed"
      ;; 26B Q4_K_M on 32 GiB workstation across multitasking RAM dip 12600 -> 12400 -> 11600 MiB
      (let* ((b1 (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 12600 6144 (quotient (* 12600 35) 100) 12 30 128 2782 1986 0 0))
             (b2 (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 12400 6144 (quotient (* 12400 35) 100) 12 30 128 2782 1986 0 0))
             (b3 (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 11600 6144 (quotient (* 11600 35) 100) 12 30 128 2782 1986 0 0)))
        (check (<= (- b1 b2) 700) => #t)
        (check (>= b2 8099) => #t)
        (check (>= b3 8099) => #t)
        (check (ewm.smooth-pyramid-tier-full-coverage? #t #t b2 12 30 128 2780 1986) => #t)
        (check (ewm.smooth-pyramid-tier-full-coverage? #t #t b3 12 30 128 2780 1986) => #t))
      ;; Fail-closed under any OS pressure or swapout
      (check (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 16000 6144 4500 12 30 128 2782 1986 1 0) => 4500)
      (check (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 16000 6144 4500 12 30 128 2782 1986 0 1) => 4500)
      ;; 35B Q4_K_M Over-RAM strictly untouched at base-surge-mib = 4500
      (check (ewm.smooth-pyramid-tier-budget-mib #t #t 32768 15500 7200 4500 24 40 256 1920 1360 0 0) => 4500)
      ;; Randomized convex partition invariants (`<= 50%` Q2 tail, zero Q2 when Q4 > 0, exact packed bits)
      (let lp ((i 0) (rng 98765))
        (when (fx< i 200)
          (let* ((r1 (%next-lcg rng))
                 (r2 (%next-lcg r1))
                 (sm (fx+ 500 (fxmodulo r1 14000)))
                 (bc (fx+ 4 (fxmodulo r2 20)))
                 (ne 128)
                 (rem (- ne bc)))
            (let-values (((q4 q3 q2) (ewm.smooth-pyramid-tier-partition #t #t sm bc 30 ne 8 2782 2780 1986 rem)))
              (check (<= (+ q4 q3 q2) rem) => #t)
              (when (ewm.smooth-pyramid-tier-full-coverage? #t #t sm bc 30 ne 2780 1986)
                (check (+ q4 q3 q2) => rem)
                (check (<= (* 2 q2) rem) => #t)
                (when (> q4 0)
                  (check q2 => 0)))
              (check (ewm.smooth-pyramid-tier-partition-packed #t #t sm bc 30 ne 8 2782 2780 1986 rem)
                     => (+ q4 (* q3 65536) (* q2 4294967296))))
            (lp (fx+ i 1) r2)))))

    (test-case "Shortlist-aware resident tau prior activation and custom-q16 cert rank coherence"
      ;; Shortlist tau priors active on lanes 0 and 1 when large-vocab FR-Spec shortlist is resident
      (check (ewm.dflash-shortlist-tau-prior-active? 0 #t 88064 262144) => #t)
      (check (ewm.dflash-shortlist-tau-prior-active? 1 #t 88064 262144) => #t)
      ;; Strictly false on ZeroUlpExact (lane 2), invalid buffer, or small vocab
      (check (ewm.dflash-shortlist-tau-prior-active? 2 #t 88064 262144) => #f)
      (check (ewm.dflash-shortlist-tau-prior-active? 0 #f 88064 262144) => #f)
      (check (ewm.dflash-shortlist-tau-prior-active? 0 #t 32768 65536) => #f)
      (check (ewm.dflash-shortlist-tau-prior-active? 0 #t 16383 262144) => #f)
      (check (ewm.dflash-shortlist-tau-prior-active? 0 #t 262144 262144) => #f)
      ;; Custom mass floor rank coherence + fail-closed ZeroUlpExact
      (check (ewm.slab-cert-kind-and-floor->rank 'bounded-kl 45430) => 0)
      (check (ewm.slab-cert-kind-and-floor->rank 'argmax-invariant 52429) => 1)
      (check (ewm.slab-cert-kind-and-floor->rank 'custom-q16 45430) => 0)
      (check (ewm.slab-cert-kind-and-floor->rank 'custom-q16 58982) => 1)
      (check (ewm.slab-cert-kind-and-floor->rank 'custom-q16 65536) => 2)
      (check (ewm.slab-cert-kind-and-floor->rank 'zero-ulp-exact 45430) => 2)
      (check (ewm.slab-cert-kind-and-floor->rank 'bounded-kl 65536) => 2)
      (check (ewm.slab-cert-kind-and-floor->rank 'unknown-bogus 45430) => 2))))
