;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+self-evolving-verifier` (Ceiling XII).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../self-evolving-verifier.ss")

(export self-evolving-verifier-feature EnableSelfEvolvingVerifier)

(def %sev-engine SelfEvolvingVerifierEngine.)

(.def self-evolving-verifier-feature
  feature: 'self-evolving-verifier
  implementation: 'still-bitset-self-evolving-verifier-godelian-boundary
  SelfEvolvingVerifierEngine.: %sev-engine)

(def (EnableSelfEvolvingVerifier (inherited :~ object?))
  (.mix (.o self-evolving-verifier: self-evolving-verifier-feature)
        inherited))
