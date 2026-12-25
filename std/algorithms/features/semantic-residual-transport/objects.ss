;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+semantic-residual-transport` (Ceiling XV).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../semantic-residual-transport.ss")

(export semantic-residual-transport-feature EnableSemanticResidualTransport)

(def %srt-engine SemanticResidualTransportEngine.)

(.def semantic-residual-transport-feature
  feature: 'semantic-residual-transport
  implementation: 'still-slab-bijective-semantic-residual-transport
  SemanticResidualTransportEngine.: %srt-engine)

(def (EnableSemanticResidualTransport (inherited :~ object?))
  (.mix (.o semantic-residual-transport: semantic-residual-transport-feature)
        inherited))
