;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.Config`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("dynamic-config-codec"
        "dynamic-config-state"
        "dynamic-config-coupled"
        "dynamic-config-introspect"
        "dynamic-config-io"
        "dynamic-config"
        "active-snapshot"
        "dynamic-config-cli"
        "cli-bridge"
        "config-evolution"
        "config-guard"
        "features/policy-envelope/types"
        "features/policy-envelope/objects"
        "features/policy-envelope/interface"
        "features/governed-reload/interface"
        "features/governed-reload/types"
        "governed-reload"
        "interface"
        "types"
        "objects"
        "features/governed-reload/objects")))
