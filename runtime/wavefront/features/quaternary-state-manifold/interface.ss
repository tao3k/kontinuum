;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Interface for `(wavefront +quaternary-state-manifold)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./func.ss"
        "./objects.ss"
        "./cutset-codec.ss"
        "./targeted-margin-probe.ss"
        "./async-trim-policy.ss"
        "./worker-gateway-policy.ss"
        "./cold-expert-trim.ss")

(export Feature
        (import: "./types.ss")
        (import: "./func.ss")
        (import: "./objects.ss")
        (import: "./cutset-codec.ss")
        (import: "./targeted-margin-probe.ss")
        (import: "./async-trim-policy.ss")
        (import: "./worker-gateway-policy.ss")
        (import: "./cold-expert-trim.ss"))

(.def Feature
  name:      'quaternary-state-manifold
  requires:  '()
  conflicts: '()
  contract:  QuaternaryGpuManifoldProto.
  refine:    EnableQuaternaryStateManifoldFeature)
