;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Reasoning.evidence` (core bindings for
;;; `EvidenceScopeType`; package module inventory lives in `build.ss`).
(import (only-in "store.ss"
                 make-producer-digest
                 producer-digest-equal?
                 make-live-evidence-store
                 evidence-store-count
                 evidence-store-seal!
                 admissible-causal-tiers
                 evidence-store-execute-or-bypass!))
(export make-producer-digest
        producer-digest-equal?
        make-live-evidence-store
        evidence-store-count
        evidence-store-seal!
        admissible-causal-tiers
        evidence-store-execute-or-bypass!)
