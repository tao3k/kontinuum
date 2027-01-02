;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Testing & Asymptotic Complexity Verification for Wave-10E
;;; Engine #23: `+long-horizon-resumable-branch-governor` (Ceilings XXII-XXIV + M8/M9).
;;; Hot-path AOT benchmarks live exclusively in top-level `benchmarks/`.

(import :std/test
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor)

(export std-long-horizon-resumable-branch-governor-pbt-test)

(define-algorithm-spec LongHorizonResumableBranchSpec. [AlgorithmVerificationSpec.]
  (engine: LongHorizonResumableBranchGovernor.)
  (feature: 'long-horizon-resumable-branch-governor)
  (zero-ulp?: #t)
  (properties
    ;; Ceiling XXII-A: Auto-compaction keeps O(1) active slots & exact conservation
    (property "resume-ring-auto-compaction-const-slots-and-conservation" (spec)
      (trials: 48) (seed: 6001)
      ((n   (gen-fixnum-range 1 80))
       (cap (gen-fixnum-range 2 16)))
      (let ((st (resume-ring-create cap 256)))
        (let lp ((i 0))
          (when (fx< i n)
            (resume-ring-append-commit! st #t)
            (lp (fx+ i 1))))
        (and (fx<= (resume-ring-active-slots st) cap)
             (fx<= (resume-ring-active-bytes st) (fx* cap 256))
             (fx= (resume-ring-durable-milestones st) n)
             (fx= (resume-ring-durable-milestones st)
                  (fx+ (resume-ring-active-slots st)
                       (resume-ring-folded-milestones st)))
             (fx= (resume-ring-lost-milestones st) 0))))

    ;; Ceiling XXII-B: Mid-write standby crash + atomic resume loses 0 milestones
    (property "resume-ring-mid-write-crash-atomic-resume-zero-loss" (spec)
      (trials: 48) (seed: 6002)
      ((commits (gen-fixnum-range 1 32))
       (delta   (gen-fixnum-range 1 999)))
      (let ((st (resume-ring-create 8 256)))
        (let lp ((i 0))
          (when (fx< i commits)
            (resume-ring-append-commit! st #t)
            (resume-ring-crash-mid-write! st delta)
            (resume-ring-atomic-resume! st)
            (lp (fx+ i 1))))
        (and (fx= (resume-ring-durable-milestones st) commits)
             (fx= (resume-ring-committed-epoch st) (fx+ commits 1))
             (fx= (resume-ring-lost-milestones st) 0)
             (fx= (resume-ring-corrupt-recoveries st) 0))))

    ;; Ceiling XXII-C: Explicit radix fold conserves total durable milestones
    (property "resume-ring-explicit-radix-fold-conservation" (spec)
      (trials: 48) (seed: 6003)
      ((n (gen-fixnum-range 2 8))
       (r (gen-fixnum-range 1 8)))
      (let ((st (resume-ring-create 8 256)))
        (let lp ((i 0))
          (when (fx< i n)
            (resume-ring-append-commit! st #t)
            (lp (fx+ i 1))))
        (let ((ok? (resume-ring-radix-fold! st r)))
          (and (eq? ok? (fx<= r n))
               (fx= (resume-ring-durable-milestones st)
                    (fx+ (resume-ring-active-slots st)
                         (resume-ring-folded-milestones st)))))))

    ;; Ceiling XXIII-A: Defect M8 delayed losing sibling replay blocked
    (property "branch-gov-defect-m8-delayed-sibling-replay-blocked" (spec)
      (trials: 48) (seed: 6004)
      ((width    (gen-fixnum-range 2 8))
       (win-bit  (gen-fixnum-range 0 20))
       (lose-bit (gen-fixnum-range 21 40)))
      (let* ((st (branch-gov-create 8))
             (win-m (fxarithmetic-shift-left 1 win-bit))
             (lose-m (fxarithmetic-shift-left 1 lose-bit)))
        (branch-gov-fork! st width)
        (let* ((ep  (branch-gov-committed-epoch st))
               (ok1 (branch-gov-commit-winner! st ep #t win-m))
               (ok2 (branch-gov-commit-winner! st ep #t lose-m)))
          (and ok1
               (not ok2)
               (fx= (branch-gov-committed-mask st) win-m)
               (fx= (branch-gov-excised-losers st) (fx- width 1))
               (fx= (branch-gov-cross-branch-leaks st) 0)
               (fx= (branch-gov-rejected-stale st) 1)))))

    ;; Ceiling XXIII-B: Unverified branch commit rejected fail-closed
    (property "branch-gov-unverified-commit-rejected" (spec)
      (trials: 48) (seed: 6005)
      ((width (gen-fixnum-range 1 8))
       (delta (gen-fixnum-range 1 1024)))
      (let ((st (branch-gov-create 8)))
        (branch-gov-fork! st width)
        (let ((ok? (branch-gov-commit-winner! st (branch-gov-committed-epoch st) #f delta)))
          (and (not ok?)
               (fx= (branch-gov-committed-mask st) 0)
               (fx= (branch-gov-active-branches st) width)
               (fx= (branch-gov-rejected-stale st) 1)))))

    ;; Ceiling XXIII-C: Over-capacity fork rejected & preserves active bound
    (property "branch-gov-over-capacity-fork-clamped" (spec)
      (trials: 48) (seed: 6006)
      ((a (gen-fixnum-range 1 8))
       (b (gen-fixnum-range 1 8)))
      (let ((st (branch-gov-create 8)))
        (branch-gov-fork! st a)
        (let ((ok? (branch-gov-fork! st b)))
          (and (eq? ok? (fx<= (fx+ a b) 8))
               (fx<= (branch-gov-active-branches st) 8)))))

    ;; Wave release clamps strictly to active branches (never underflows negative)
    (property "branch-gov-release-wave-clamped-to-active-branches" (spec)
      (trials: 16) (seed: 6010)
      ((a (gen-fixnum-range 1 5))
       (extra (gen-fixnum-range 1 4)))
      (let ((st (branch-gov-create 8)))
        (branch-gov-fork! st a)
        (let ((rel-ok? (branch-gov-release-wave! st (branch-gov-committed-epoch st) (fx+ a extra))))
          (and rel-ok?
               (fx= (branch-gov-active-branches st) 0)
               (fx= (branch-gov-excised-losers st) a)))))

    ;; Atomic resume accounts for volatile milestone loss iff rec-m < cur-m
    (property "resume-ring-atomic-resume-accounts-volatile-loss-only-when-rec-lt-cur" (spec)
      (trials: 16) (seed: 6011)
      ((extra-vol (gen-fixnum-range 1 5)))
      (let ((r (resume-ring-create 8 64)))
        (resume-ring-append-commit! r #t)
        (resume-ring-append-commit! r #t)
        (s64vector-set! r 4 (fx+ 2 extra-vol))
        (resume-ring-atomic-resume! r)
        (and (fx= (resume-ring-durable-milestones r) 2)
             (fx= (resume-ring-lost-milestones r) extra-vol))))

    ;; Ceiling XXIV-A: Defect M9 stale world-epoch commit blocked, clean cone intact
    (property "world-drift-defect-m9-stale-blocked-and-clean-cone-preserved" (spec)
      (trials: 48) (seed: 6007)
      ((imp (gen-fixnum-range 1 15)))
      (let* ((univ #xff)
             (st (world-drift-create univ))
             (old-ep (world-drift-epoch st)))
        (world-drift-external-shift! st imp)
        (let* ((stale-ok (world-drift-attempt-commit! st old-ep univ))
               (clean-m  (fxxor univ imp))
               (clean-ok (world-drift-attempt-commit! st (world-drift-epoch st) clean-m)))
          (and (not stale-ok)
               clean-ok
               (fx= (world-drift-stale-commits st) 0)
               (fx= (world-drift-clean-cone-wasted st) 0)
               (fx= (fxand (world-drift-sealed-mask st) (world-drift-dirty-mask st)) 0)
               (fx= (fxior (world-drift-sealed-mask st) (world-drift-dirty-mask st)) univ)))))

    ;; Ceiling XXIV-B: Surgical re-verification clears dirty cone completely
    (property "world-drift-surgical-reverify-restores-full-commit" (spec)
      (trials: 48) (seed: 6008)
      ((imp1 (gen-fixnum-range 1 31))
       (imp2 (gen-fixnum-range 1 63)))
      (let* ((univ #xff)
             (st (world-drift-create univ)))
        (world-drift-external-shift! st imp1)
        (world-drift-external-shift! st imp2)
        (let ((dirty (world-drift-dirty-mask st)))
          (world-drift-surgical-reverify! st dirty #t)
          (and (fx= (world-drift-dirty-mask st) 0)
               (fx= (world-drift-sealed-mask st) univ)
               (world-drift-attempt-commit! st (world-drift-epoch st) univ)))))

    ;; Ceiling XXIV-C: Failed surgical re-verification keeps dirty cone blocked
    (property "world-drift-failed-reverify-leaves-dirty-blocked" (spec)
      (trials: 48) (seed: 6009)
      ((imp (gen-fixnum-range 1 63)))
      (let ((st (world-drift-create #xff)))
        (world-drift-external-shift! st imp)
        (world-drift-surgical-reverify! st imp #f)
        (and (fx= (world-drift-dirty-mask st) imp)
             (not (world-drift-attempt-commit! st (world-drift-epoch st) imp))
             (fx= (world-drift-stale-commits st) 0)))))

  (complexity
    (complexity-law "hierarchical-ab-append-and-crash-resume-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((st (resume-ring-create 8 256)))
          (let lp ((i 0))
            (when (fx< i n)
              (resume-ring-append-commit! st #t)
              (lp (fx+ i 1))))
          st))
      (op: (st _sz)
        (resume-ring-append-commit! st #t)
        (resume-ring-crash-mid-write! st 17)
        (resume-ring-atomic-resume! st)))
    (complexity-law "open-world-shift-and-surgical-reverify-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (world-drift-create #xffff))
      (op: (st _sz)
        (world-drift-external-shift! st #x0f)
        (world-drift-attempt-commit! st (fx- (world-drift-epoch st) 1) #x0f)
        (world-drift-surgical-reverify! st #x0f #t)
        (world-drift-attempt-commit! st (world-drift-epoch st) #xffff)))))

(define-algorithm-test-suite
  std-long-horizon-resumable-branch-governor-pbt-test
  "Wave-10E +long-horizon-resumable-branch-governor (Ceilings XXII-XXIV + M8/M9)"
  LongHorizonResumableBranchSpec.)
