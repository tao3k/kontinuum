;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Conformance Suite for Single-Authority Std Epistemic
;;; Sync Governor (`std/algorithms/epistemic-sync-governor.ss`).
;;; Exercises every fail-closed admission predicate, fixed-stripe mapper,
;;; sealed POO contract derivation, and tracked CLOS-MOP specialization.

(import :std/test
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/algorithms/epistemic-sync-governor)

(export epistemic-sync-governor-pure-pbt-test)

(def epistemic-sync-governor-pure-pbt-test
  (test-suite "StdEpistemicSyncGovernor: Pack/VM Fail-Closed Admission, Stripe Bounds & Sealed Contract"

    (test-case "Pack read/write admission blocks symlinks, negative sizes, zero caps, and oversize reads"
      (check (std-epistemic-sync-pack-read-admitted? #t 0 1024) => #t)
      (check (std-epistemic-sync-pack-read-admitted? #t 1024 1024) => #t)
      (check (std-epistemic-sync-pack-read-admitted? #t 1025 1024) => #f)
      (check (std-epistemic-sync-pack-read-admitted? #t -1 1024) => #f)
      (check (std-epistemic-sync-pack-read-admitted? #t 0 0) => #f)
      (check (std-epistemic-sync-pack-read-admitted? #f 512 1024) => #f)
      (check (std-epistemic-sync-pack-write-admitted? #f #f) => #t)
      (check (std-epistemic-sync-pack-write-admitted? #t #t) => #t)
      (check (std-epistemic-sync-pack-write-admitted? #t #f) => #f))

    (test-case "VM slot and budget admission enforce closed latch and non-negative bounds"
      (check (std-epistemic-sync-vm-slot-admitted? #f 0 4096 65536) => #t)
      (check (std-epistemic-sync-vm-slot-admitted? #f 61440 4096 65536) => #t)
      (check (std-epistemic-sync-vm-slot-admitted? #f 61441 4096 65536) => #f)
      (check (std-epistemic-sync-vm-slot-admitted? #f -1 4096 65536) => #f)
      (check (std-epistemic-sync-vm-slot-admitted? #f 0 0 65536) => #f)
      (check (std-epistemic-sync-vm-slot-admitted? #t 0 4096 65536) => #f)
      (check (std-epistemic-sync-vm-budget-admitted? #f 0) => #t)
      (check (std-epistemic-sync-vm-budget-admitted? #f 32768) => #t)
      (check (std-epistemic-sync-vm-budget-admitted? #f -1) => #f)
      (check (std-epistemic-sync-vm-budget-admitted? #t 1024) => #f))

    (test-case "Fixed-stripe index mapper stays strictly bounded and handles non-positive stripe counts"
      (check (std-epistemic-sync-stripe-index 123 0) => 0)
      (check (std-epistemic-sync-stripe-index 123 -8) => 0)
      (check (std-epistemic-sync-stripe-index -65 64) => 1)
      (let lp ((h -200))
        (when (fx<= h 200)
          (let ((idx (std-epistemic-sync-stripe-index h +std-sync-dir-lock-stripes+)))
            (check (and (fx>= idx 0) (fx< idx +std-sync-dir-lock-stripes+)) => #t))
          (lp (fx+ h 13)))))

    (test-case "Policy snapshot, sealed contract derivation, and tracked CLOS-MOP specialization"
      (let ((snap (std-epistemic-sync-policy-snapshot)))
        (check (cdr (assq 'authority snap)) => 'std-epistemic-sync-governor)
        (check (cdr (assq 'raw-std-mutexes snap)) => 0)
        (check (cdr (assq 'dir-lock-stripes snap)) => +std-sync-dir-lock-stripes+))
      (check (element? StdEpistemicSyncContract EpistemicSyncGovernorCoordinator.) => #t)
      (let ((derived (derive-epistemic-sync-governor (.o dir-lock-stripes: 32))))
        (check (.@ derived dir-lock-stripes) => 32)
        (check ((.@ derived pack-read-admitted?) #t 512 1024) => #t)
        (check ((.@ derived vm-budget-admitted?) #f -10) => #f))
      (check-exception (derive-epistemic-sync-governor (.o zero-ffi?: #f)) true)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 64)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #t)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 1) (dir-lock-stripes . 64)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #f)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 0)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #f)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 65)
                                            (max-lock-depth . 1) (seqlock-fenced? . #t)))
             => #f)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 64)
                                            (max-lock-depth . 2) (seqlock-fenced? . #t)))
             => #f)
      (check (engine-contract-admissible? EpistemicSyncGovernorCoordinator.
                                          '((raw-std-mutexes . 0) (dir-lock-stripes . 64)
                                            (max-lock-depth . 1) (seqlock-fenced? . #f)))
             => #f)
      (let ((cold-spec (engine-specialize EpistemicSyncGovernorCoordinator. ColdNoveltyServingRegime.))
            (barr-spec (engine-specialize EpistemicSyncGovernorCoordinator. RecurrentBarrierServingRegime.))
            (caps      (engine-capabilities EpistemicSyncGovernorCoordinator.)))
        (check (cdr (assq 'strategy cold-spec)) => 'wait-free-seqlock-fast-probe-with-atomic-staging)
        (check (cdr (assq 'strategy barr-spec)) => 'drained-exact-once-close-with-strict-cas-exclusion)
        (check (and (memq 'zero-raw-std-mutexes caps)
                    (memq 'no-follow-bounded-packstore-io caps)
                    #t) => #t)))))
