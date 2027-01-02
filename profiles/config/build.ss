;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Profiles.Config`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        (gxc: "dynamical-stability"
              (extra-inputs: ("profiles/inference/specs/dynamical-stability-default.json")))
        (gxc: "epistemic-annihilation"
              (extra-inputs: ("profiles/inference/specs/epistemic-annihilation-default.json")))
        (gxc: "grammar-catalog"
              (extra-inputs: ("profiles/inference/specs/grammar-catalog-default.json")))
        (gxc: "tile-catalog"
              (extra-inputs: ("profiles/inference/specs/tile-catalog-default.json")))
        "http-server"
        (gxc: "objects"
              (extra-inputs: ("profiles/inference/specs/host-symbiotic-serving-default.json"
                              "profiles/inference/specs/model-catalog-default.json")))
        "presets"
        "interface")))
