;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+epistemic-silicon-synthesis` (Ceiling XIII).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../epistemic-silicon-synthesis.ss")

(export epistemic-silicon-synthesis-feature EnableEpistemicSiliconSynthesis)

(def %esjs-engine EpistemicSiliconSynthesisEngine.)

(.def epistemic-silicon-synthesis-feature
  feature: 'epistemic-silicon-synthesis
  implementation: 'still-slab-proof-carrying-silicon-synthesis
  EpistemicSiliconSynthesisEngine.: %esjs-engine)

(def (EnableEpistemicSiliconSynthesis (inherited :~ object?))
  (.mix (.o epistemic-silicon-synthesis: epistemic-silicon-synthesis-feature)
        inherited))
