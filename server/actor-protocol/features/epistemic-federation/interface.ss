;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration & native exports for `(actor-protocol +epistemic-federation)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./func.ss"
        "./objects.ss"
        "./failover-governor.ss")

(export Feature
        (import: "./types.ss")
        (import: "./func.ss")
        (import: "./objects.ss")
        (import: "./failover-governor.ss"))

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEpistemicFederation
  contract: EpistemicFederationFeatureContract)
