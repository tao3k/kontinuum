;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../long-horizon-resumable-branch-governor.ss")

(export long-horizon-resumable-branch-governor-feature
        EnableLongHorizonResumableBranchGovernor)

(.def long-horizon-resumable-branch-governor-feature
  feature: 'long-horizon-resumable-branch-governor
  implementation: 'pure-gambit-zero-ffi-ceilings-22-to-24-infinite-horizon
  (LongHorizonResumableBranchGovernor. := LongHorizonResumableBranchGovernor.)
  (resume-ring-create := resume-ring-create)
  (resume-ring-append-commit! := resume-ring-append-commit!)
  (resume-ring-radix-fold! := resume-ring-radix-fold!)
  (resume-ring-crash-mid-write! := resume-ring-crash-mid-write!)
  (resume-ring-atomic-resume! := resume-ring-atomic-resume!)
  (branch-gov-create := branch-gov-create)
  (branch-gov-fork! := branch-gov-fork!)
  (branch-gov-commit-winner! := branch-gov-commit-winner!)
  (branch-gov-abort-loser! := branch-gov-abort-loser!)
  (branch-gov-bulk-excise! := branch-gov-bulk-excise!)
  (world-drift-create := world-drift-create)
  (world-drift-external-shift! := world-drift-external-shift!)
  (world-drift-surgical-reverify! := world-drift-surgical-reverify!)
  (world-drift-attempt-commit! := world-drift-attempt-commit!))

(def (EnableLongHorizonResumableBranchGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (long-horizon-resumable-branch-governor :=
        long-horizon-resumable-branch-governor-feature)))
