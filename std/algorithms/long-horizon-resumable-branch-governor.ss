;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-10E Pure-Gambit Zero-FFI Engine (`+long-horizon-resumable-branch-governor`):
;;;   - Ceiling XXII: Hierarchical Multi-Scale Milestone Folding & Alternating A/B
;;;     Atomic Checkpoint Recovery (`resume-ring-create`, `resume-ring-append-commit!`,
;;;     `resume-ring-radix-fold!`, `resume-ring-crash-mid-write!`,
;;;     `resume-ring-atomic-resume!`)
;;;   - Ceiling XXIII: Epoch-Sandboxed Speculative Parallel Branching & Defect M8
;;;     Cross-Branch Isolation Firewall (`branch-gov-create`, `branch-gov-fork!`,
;;;     `branch-gov-commit-winner!`, `branch-gov-abort-loser!`,
;;;     `branch-gov-bulk-excise!`)
;;;   - Ceiling XXIV: Open-World Non-Stationary Environment Drift & Defect M9
;;;     Surgical Dirty-Cone Re-Verification (`world-drift-create`,
;;;     `world-drift-external-shift!`, `world-drift-surgical-reverify!`,
;;;     `world-drift-attempt-commit!`)
;;;
;;; 100% pure Gerbil/Gambit, zero C/FFI, preallocated s64vector slabs and
;;; unboxed 56-bit fixnum bitmasks for exact 0.0 B/op AOT hot-path execution.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  LongHorizonResumableBranchGovernor.
  +HLHR-DEFAULT-MAX-SLOTS+
  +HLHR-DEFAULT-SLOT-BYTES+
  +SLBI-DEFAULT-MAX-BRANCHES+
  ;; Ceiling XXII: Hierarchical A/B Crash-Resumable Milestone Ring
  resume-ring-create
  resume-ring-append-commit!
  resume-ring-radix-fold!
  resume-ring-crash-mid-write!
  resume-ring-atomic-resume!
  resume-ring-active-slots
  resume-ring-folded-milestones
  resume-ring-durable-milestones
  resume-ring-committed-epoch
  resume-ring-active-bank
  resume-ring-active-bytes
  resume-ring-lost-milestones
  resume-ring-corrupt-recoveries
  resume-ring-compactions
  ;; Ceiling XXIII: Speculative Parallel Branching & Defect M8 Firewall
  branch-gov-create
  branch-gov-fork!
  branch-gov-commit-winner!
  branch-gov-release-wave!
  branch-gov-abort-loser!
  branch-gov-bulk-excise!
  branch-gov-active-branches
  branch-gov-committed-epoch
  branch-gov-committed-mask
  branch-gov-committed-winners
  branch-gov-excised-losers
  branch-gov-cross-branch-leaks
  branch-gov-rejected-stale
  ;; Ceiling XXIV: Open-World Non-Stationary Drift & Defect M9 Fence
  world-drift-create
  world-drift-external-shift!
  world-drift-surgical-reverify!
  world-drift-attempt-commit!
  world-drift-epoch
  world-drift-sealed-mask
  world-drift-dirty-mask
  world-drift-stale-commits
  world-drift-blocked-stale
  world-drift-shifts
  world-drift-surgical-reverifies
  world-drift-clean-cone-wasted
  world-drift-successful-commits)

(def +HLHR-DEFAULT-MAX-SLOTS+ 8)
(def +HLHR-DEFAULT-SLOT-BYTES+ 256)
(def +SLBI-DEFAULT-MAX-BRANCHES+ 8)
(def +BITMASK-56+ #x00ffffffffffffff)

;; ── Ceiling XXII: Hierarchical Multi-Scale Folding & A/B Atomic Checkpoints ─
;; s64vector layout (13 slots):
;;   0: max-slots
;;   1: slot-bytes
;;   2: active-slots
;;   3: folded-milestones
;;   4: durable-milestones
;;   5: committed-epoch
;;   6: active-bank (0 = Bank A, 1 = Bank B)
;;   7: bank-a-milestones
;;   8: bank-b-milestones
;;   9: bank-a-epoch
;;  10: bank-b-epoch
;;  11: lost-milestones    (invariant: strictly 0)
;;  12: corrupt-recoveries (invariant: strictly 0)
;;  13: compaction-count

(def (resume-ring-create
       (max-slots +HLHR-DEFAULT-MAX-SLOTS+)
       (slot-bytes +HLHR-DEFAULT-SLOT-BYTES+))
  (let ((st (make-s64vector 14 0))
        (cap (if (fx> max-slots 0) max-slots 1)))
    (s64vector-set! st 0 cap)
    (s64vector-set! st 1 slot-bytes)
    (s64vector-set! st 5 1)
    (s64vector-set! st 9 1)
    st))

(def (resume-ring-active-slots st) (s64vector-ref st 2))
(def (resume-ring-folded-milestones st) (s64vector-ref st 3))
(def (resume-ring-durable-milestones st) (s64vector-ref st 4))
(def (resume-ring-committed-epoch st) (s64vector-ref st 5))
(def (resume-ring-active-bank st) (s64vector-ref st 6))
(def (resume-ring-active-bytes st)
  (fx* (s64vector-ref st 2) (s64vector-ref st 1)))
(def (resume-ring-lost-milestones st) (s64vector-ref st 11))
(def (resume-ring-corrupt-recoveries st) (s64vector-ref st 12))
(def (resume-ring-compactions st) (s64vector-ref st 13))

(def (%commit-standby-bank! st new-active new-folded new-durable)
  (let ((next-ep (fx+ (s64vector-ref st 5) 1))
        (bank    (s64vector-ref st 6)))
    (s64vector-set! st 2 new-active)
    (s64vector-set! st 3 new-folded)
    (s64vector-set! st 4 new-durable)
    (s64vector-set! st 5 next-ep)
    (if (fx= bank 0)
      (begin
        (s64vector-set! st 8 new-durable)
        (s64vector-set! st 10 next-ep)
        (s64vector-set! st 6 1))
      (begin
        (s64vector-set! st 7 new-durable)
        (s64vector-set! st 9 next-ep)
        (s64vector-set! st 6 0)))
    #t))

;; Append a verified milestone, auto-compacting into folded-milestones whenever
;; active-slots == max-slots so ring RAM stays strictly O(1).
(def (resume-ring-append-commit! st verified?)
  (if verified?
    (let ((cap    (s64vector-ref st 0))
          (act    (s64vector-ref st 2))
          (folded (s64vector-ref st 3))
          (dur    (s64vector-ref st 4)))
      (if (fx< act cap)
        (%commit-standby-bank! st (fx+ act 1) folded (fx+ dur 1))
        (begin
          (s64vector-set! st 13 (fx+ (s64vector-ref st 13) 1))
          (%commit-standby-bank! st 1 (fx+ folded act) (fx+ dur 1)))))
    #f))

;; Explicit radix-r hierarchical fold conserving durable = active + folded.
(def (resume-ring-radix-fold! st radix)
  (let ((act    (s64vector-ref st 2))
        (folded (s64vector-ref st 3))
        (dur    (s64vector-ref st 4)))
    (if (and (fx>= radix 1) (fx<= radix act))
      (begin
        (s64vector-set! st 13 (fx+ (s64vector-ref st 13) 1))
        (%commit-standby-bank! st (fx- act radix) (fx+ folded radix) dur))
      #f)))

;; Simulate power loss during standby-bank write; active bank remains untouched.
(def (resume-ring-crash-mid-write! st corrupt-delta)
  (let ((dur  (s64vector-ref st 4))
        (bank (s64vector-ref st 6)))
    (if (fx= bank 0)
      (begin
        (s64vector-set! st 8 (fx+ dur corrupt-delta))
        (s64vector-set! st 10 0))
      (begin
        (s64vector-set! st 7 (fx+ dur corrupt-delta))
        (s64vector-set! st 9 0)))
    #t))

;; Deterministic crash recovery from the committed active bank (0 lost milestones).
(def (resume-ring-atomic-resume! st)
  (let* ((bank  (s64vector-ref st 6))
         (rec-m (if (fx= bank 0) (s64vector-ref st 7) (s64vector-ref st 8)))
         (rec-e (if (fx= bank 0) (s64vector-ref st 9) (s64vector-ref st 10)))
         (cur-m (s64vector-ref st 4))
         (cur-e (s64vector-ref st 5)))
    (when (fx< rec-m cur-m)
      (s64vector-set! st 11 (fx+ (s64vector-ref st 11) (fx- cur-m rec-m))))
    (when (not (fx= rec-e cur-e))
      (s64vector-set! st 12 (fx+ (s64vector-ref st 12) 1)))
    (s64vector-set! st 4 rec-m)
    (s64vector-set! st 5 rec-e)
    #t))

;; ── Ceiling XXIII: Speculative Parallel Branching & Defect M8 Firewall ──────
;; s64vector layout (8 slots):
;;   0: max-branches
;;   1: active-branches
;;   2: committed-epoch
;;   3: committed-mask (56-bit monotonic bitset)
;;   4: committed-winners
;;   5: excised-losers
;;   6: cross-branch-leaks (invariant: strictly 0)
;;   7: rejected-stale

(def (branch-gov-create (max-branches +SLBI-DEFAULT-MAX-BRANCHES+))
  (let ((st (make-s64vector 8 0))
        (cap (if (fx> max-branches 0) max-branches 1)))
    (s64vector-set! st 0 cap)
    (s64vector-set! st 2 1)
    st))

(def (branch-gov-active-branches st) (s64vector-ref st 1))
(def (branch-gov-committed-epoch st) (s64vector-ref st 2))
(def (branch-gov-committed-mask st) (s64vector-ref st 3))
(def (branch-gov-committed-winners st) (s64vector-ref st 4))
(def (branch-gov-excised-losers st) (s64vector-ref st 5))
(def (branch-gov-cross-branch-leaks st) (s64vector-ref st 6))
(def (branch-gov-rejected-stale st) (s64vector-ref st 7))

(def (branch-gov-fork! st count)
  (let ((cap (s64vector-ref st 0))
        (act (s64vector-ref st 1)))
    (if (and (fx>= count 1) (fx<= (fx+ act count) cap))
      (begin
        (s64vector-set! st 1 (fx+ act count))
        #t)
      (begin
        (s64vector-set! st 7 (fx+ (s64vector-ref st 7) 1))
        #f))))

;; Defect M8 firewall: only a verified winner matching committed-epoch commits
;; its delta mask; epoch advances atomically and bulk-excises all sibling losers.
(def (branch-gov-commit-winner! st base-epoch verified? winner-delta-mask)
  (let ((act (s64vector-ref st 1))
        (ep  (s64vector-ref st 2)))
    (if (and verified? (fx= base-epoch ep) (fx> act 0))
      (let ((delta (fxand winner-delta-mask +BITMASK-56+)))
        (s64vector-set! st 1 0)
        (s64vector-set! st 2 (fx+ ep 1))
        (s64vector-set! st 3 (fxior (s64vector-ref st 3) delta))
        (s64vector-set! st 4 (fx+ (s64vector-ref st 4) 1))
        (s64vector-set! st 5 (fx+ (s64vector-ref st 5) (fx- act 1)))
        #t)
      (begin
        (s64vector-set! st 7 (fx+ (s64vector-ref st 7) 1))
        #f))))

(def (branch-gov-abort-loser! st)
  (let ((act (s64vector-ref st 1)))
    (if (fx> act 0)
      (begin
        (s64vector-set! st 1 (fx- act 1))
        (s64vector-set! st 5 (fx+ (s64vector-ref st 5) 1))
        #t)
      #f)))

;; Defect M23a liveness closure: wave-scoped unverified / cold-miss release.
;; Releases `min(active, wave-count)` strictly when `base-epoch == committed-epoch`
;; so repeated cold misses never starve `active-branches == max-branches`, while
;; delayed stale-epoch waves NEVER clobber a newer epoch's concurrently forked branches.
(def (branch-gov-release-wave! st base-epoch wave-count)
  (let ((act (s64vector-ref st 1))
        (ep  (s64vector-ref st 2))
        (cnt (if (fx> wave-count 0) wave-count 1)))
    (cond
      ((not (fx= base-epoch ep))
       'stale-epoch-already-excised)
      ((fx<= act 0)
       'idle-noop)
      (else
       (let ((rel (fxmin act cnt)))
         (s64vector-set! st 1 (fx- act rel))
         (s64vector-set! st 5 (fx+ (s64vector-ref st 5) rel))
         'released-current-epoch)))))

(def (branch-gov-bulk-excise! st)
  (let ((act (s64vector-ref st 1)))
    (s64vector-set! st 1 0)
    (s64vector-set! st 2 (fx+ (s64vector-ref st 2) 1))
    (s64vector-set! st 5 (fx+ (s64vector-ref st 5) act))
    #t))

;; ── Ceiling XXIV: Open-World Non-Stationary Drift & Defect M9 Fence ─────────
;; s64vector layout (9 slots):
;;   0: world-epoch
;;   1: sealed-mask
;;   2: dirty-mask
;;   3: stale-world-commits  (invariant: strictly 0)
;;   4: blocked-stale-commits
;;   5: world-shifts
;;   6: surgical-reverifies
;;   7: clean-cone-wasted    (invariant: strictly 0)
;;   8: successful-commits

(def (world-drift-create (init-sealed-mask #x3f))
  (let ((st (make-s64vector 9 0)))
    (s64vector-set! st 0 1)
    (s64vector-set! st 1 (fxand init-sealed-mask +BITMASK-56+))
    st))

(def (world-drift-epoch st) (s64vector-ref st 0))
(def (world-drift-sealed-mask st) (s64vector-ref st 1))
(def (world-drift-dirty-mask st) (s64vector-ref st 2))
(def (world-drift-stale-commits st) (s64vector-ref st 3))
(def (world-drift-blocked-stale st) (s64vector-ref st 4))
(def (world-drift-shifts st) (s64vector-ref st 5))
(def (world-drift-surgical-reverifies st) (s64vector-ref st 6))
(def (world-drift-clean-cone-wasted st) (s64vector-ref st 7))
(def (world-drift-successful-commits st) (s64vector-ref st 8))

;; Surgical invalidation on external mutation: moves ONLY (sealed & impacted)
;; into dirty-mask, preserving every disjoint clean milestone untouched.
(def (world-drift-external-shift! st impacted-mask)
  (let* ((sealed (s64vector-ref st 1))
         (dirty  (s64vector-ref st 2))
         (imp    (fxand impacted-mask +BITMASK-56+))
         (newly-dirty (fxand sealed imp)))
    (s64vector-set! st 0 (fx+ (s64vector-ref st 0) 1))
    (s64vector-set! st 1 (fxxor sealed newly-dirty))
    (s64vector-set! st 2 (fxior dirty newly-dirty))
    (s64vector-set! st 5 (fx+ (s64vector-ref st 5) 1))
    #t))

;; Surgical dirty-cone re-verification: restores verified subset back to sealed.
(def (world-drift-surgical-reverify! st reverify-mask verified?)
  (if verified?
    (let* ((sealed  (s64vector-ref st 1))
           (dirty   (s64vector-ref st 2))
           (rev     (fxand reverify-mask +BITMASK-56+))
           (cleaned (fxand dirty rev)))
      (s64vector-set! st 1 (fxior sealed cleaned))
      (s64vector-set! st 2 (fxxor dirty cleaned))
      (when (not (fx= cleaned 0))
        (s64vector-set! st 6 (fx+ (s64vector-ref st 6) 1)))
      #t)
    #f))

;; Defect M9 fenced commit: requires seal-epoch == world-epoch, zero dirty
;; overlap with req-mask, and full sealed coverage of req-mask.
(def (world-drift-attempt-commit! st seal-world-epoch req-mask)
  (let* ((ep     (s64vector-ref st 0))
         (sealed (s64vector-ref st 1))
         (dirty  (s64vector-ref st 2))
         (req    (fxand req-mask +BITMASK-56+)))
    (if (and (fx= seal-world-epoch ep)
             (fx= (fxand dirty req) 0)
             (fx= (fxand sealed req) req))
      (begin
        (s64vector-set! st 8 (fx+ (s64vector-ref st 8) 1))
        #t)
      (begin
        (s64vector-set! st 4 (fx+ (s64vector-ref st 4) 1))
        #f))))

;; ── POO Engine Prototype (Std.Contracts AlgorithmContract Compliant) ────────

(.def (LongHorizonResumableBranchGovernor. @ [AlgorithmEngineBase.])
  feature-name: 'long-horizon-resumable-branch-governor
  implementation-name: 'pure-gambit-zero-ffi-ceilings-22-to-24-infinite-horizon
  zero-ulp-exact?: #t
  resume-ring-create: (lambda (self cap slot-bytes)
                        (resume-ring-create cap slot-bytes))
  resume-ring-append-commit!: (lambda (self st verified?)
                                (resume-ring-append-commit! st verified?))
  resume-ring-radix-fold!: (lambda (self st radix)
                             (resume-ring-radix-fold! st radix))
  resume-ring-crash-mid-write!: (lambda (self st delta)
                                  (resume-ring-crash-mid-write! st delta))
  resume-ring-atomic-resume!: (lambda (self st)
                                (resume-ring-atomic-resume! st))
  branch-gov-create: (lambda (self cap)
                       (branch-gov-create cap))
  branch-gov-fork!: (lambda (self st count)
                      (branch-gov-fork! st count))
  branch-gov-commit-winner!: (lambda (self st base-ep verified? delta)
                               (branch-gov-commit-winner! st base-ep verified? delta))
  branch-gov-abort-loser!: (lambda (self st)
                             (branch-gov-abort-loser! st))
  branch-gov-bulk-excise!: (lambda (self st)
                             (branch-gov-bulk-excise! st))
  world-drift-create: (lambda (self mask)
                        (world-drift-create mask))
  world-drift-external-shift!: (lambda (self st imp)
                                 (world-drift-external-shift! st imp))
  world-drift-surgical-reverify!: (lambda (self st rev verified?)
                                    (world-drift-surgical-reverify! st rev verified?))
  world-drift-attempt-commit!: (lambda (self st ep req)
                                 (world-drift-attempt-commit! st ep req)))
