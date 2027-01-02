;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+margin-certified-depth-exit` (Ceiling IX).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../margin-certified-depth-exit.ss")

(export margin-certified-depth-exit-feature EnableMarginCertifiedDepthExit)

(def %mcde-engine MarginCertifiedDepthExitEngine.)

(.def margin-certified-depth-exit-feature
  feature: 'margin-certified-depth-exit
  implementation: 'still-slab-lipschitz-margin-certified-early-exit
  MarginCertifiedDepthExitEngine.: %mcde-engine)

(def (EnableMarginCertifiedDepthExit (inherited :~ object?))
  (.mix (.o margin-certified-depth-exit: margin-certified-depth-exit-feature)
        inherited))
