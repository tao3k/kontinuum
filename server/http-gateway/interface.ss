;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HttpGateway)

(.def HttpGateway
  identity: 'http-gateway
  tags: '(kontinuum
          kontinuum.layer.server
          kontinuum.cap.http-sse-gateway
          kontinuum.cap.prefix-lineage-packing
          kontinuum.cap.extent-captured-continuation)
  core:
  (.o admissions: (.o)
      scope-contract: HttpGatewayScopeType
      exports:
      (.o choose-online-cut-policy: impl.choose-online-cut-policy
          pack-lineage-items: impl.pack-lineage-items
          executable-binary-name: impl.executable-binary-name))
  features: (.o))
