;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Interface for `(http-plane +l0-morphism-gateway)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./func.ss"
        "./objects.ss"
        "./federated-boot.ss"
        "./delimited-integration.ss")

(export Feature
        (import: "./types.ss")
        (import: "./func.ss")
        (import: "./objects.ss")
        (import: "./federated-boot.ss")
        (import: "./delimited-integration.ss"))

(.def Feature
  name:      'l0-morphism-gateway
  requires:  '()
  conflicts: '()
  contract:  L0MorphismGatewayProto.
  refine:    EnableL0MorphismGateway)
