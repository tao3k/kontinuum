;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/types
;;; Feature:   SparseExpertResidency (`REQ-DELC-59`)
;;;
;;; C4-linearized `:clan/poo` multi-platform prototype hierarchy matching
;;; `SparseExpertResidencySafety.lean` (`sparseExpertC4Graph`):
;;;   `SparseExpertResidencyGovernor. > WavePinnedResidencyMixin. >
;;;    HotRegimeLfuMixin. > WarmPrefetchMixin. > SpineLockedResidencyBase.`

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  +tier-cold-mmap+
  +tier-warm-prefetch+
  +tier-hot-regime+
  +tier-wave-pinned+
  +tier-spine-locked+
  (struct-out sparse-expert-slot)
  (struct-out sparse-expert-controller)
  SpineLockedResidencyBase.
  WarmPrefetchMixin.
  HotRegimeLfuMixin.
  WavePinnedResidencyMixin.
  SparseExpertResidencyGovernor.
  SparseExpertResidencyFeatureContract)

(declare (block) (standard-bindings) (extended-bindings))

;; Strict C4 residency tier ranks (matching `ExpertResidencyTier.tierRank` in Lean 4)
(def +tier-cold-mmap+     1)
(def +tier-warm-prefetch+ 2)
(def +tier-hot-regime+    3)
(def +tier-wave-pinned+   4)
(def +tier-spine-locked+  5)

(defstruct sparse-expert-slot
  ((key              : :t)       ;; `(layer-id . expert-id)` or symbol
   (layer-id         : :fixnum)
   (expert-id        : :fixnum)
   (byte-size        : :fixnum)
   (tier-rank        : :fixnum)
   (pin-count        : :fixnum)
   (resident?        : :boolean)
   (decayed-freq     : :fixnum)
   (last-used-epoch  : :fixnum)
   (last-evict-epoch : :fixnum))
  transparent: #t)

(defstruct sparse-expert-controller
  ((expert-budget-bytes : :fixnum)
   (spine-bytes         : :fixnum)
   (resident-bytes      : :fixnum)
   (pinned-bytes        : :fixnum)
   (epoch               : :fixnum)
   (thrash-count        : :fixnum)
   (prefetch-cooldown   : :fixnum)
   (slots-ht            : :t)
   (policy              : :t))
  transparent: #t)

;; C4-linearized multi-platform POO hierarchy
(.def (SpineLockedResidencyBase. self [])
  spine-rank:           +tier-spine-locked+
  spine-evictable?:     #f
  default-budget-bytes: (* 1024 1024 1024))

(.def (WarmPrefetchMixin. self [SpineLockedResidencyBase.])
  warm-rank:             +tier-warm-prefetch+
  thrash-window-epochs:  2
  thrash-cooldown-waves: 3)

(.def (HotRegimeLfuMixin. self [SpineLockedResidencyBase.])
  hot-rank:              +tier-hot-regime+
  lfu-decay-shift:       1)

(.def (WavePinnedResidencyMixin. self [SpineLockedResidencyBase.])
  pinned-rank:           +tier-wave-pinned+
  allow-unbounded-batch?: #t)

(.def (SparseExpertResidencyGovernor. self
        [WavePinnedResidencyMixin. HotRegimeLfuMixin. WarmPrefetchMixin.])
  governor-id:           'sparse-expert-residency-governor)

(def SparseExpertResidencyFeatureContract
  (make-feature-scope-contract
    'residency/sparse-expert-residency-feature
    'sparse-expert-residency
    'sparse-expert-residency
    'c4-micro-wave-sparse-expert-residency
    required-export-slot: 'governor))
