;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/residency/interface.ss`).
;;; Unifies multi-platform POO Residency features (`execution-residency`,
;;; `sparse-expert-residency`) under one top-level runtime plane.

(import (only-in :clan/poo/object .def .o)
        (rename-in "./features/execution-residency/interface.ss"
                   (Feature ExecutionResidencyFeature))
        (rename-in "./features/sparse-expert-residency/interface.ss"
                   (Feature SparseExpertResidencyFeature))
        (rename-in "./features/wave-arbiter/interface.ss"
                   (Feature WaveArbiterFeature)))

(export Residency)

(.def Residency
  identity: 'residency
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.execution-residency
          kontinuum.cap.sparse-expert-residency
          kontinuum.cap.wave-arbiter
          kontinuum.cap.multi-platform-poo)
  core:
  (.o admissions: (.o)
      exports:
      (.o execution-residency-feature: ExecutionResidencyFeature
          sparse-expert-residency-feature: SparseExpertResidencyFeature
          wave-arbiter-feature: WaveArbiterFeature))
  features: '(execution-residency
              sparse-expert-residency
              wave-arbiter))
