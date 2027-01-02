;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Profiles.Platforms`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '((gxc: "platform-profile"
              (extra-inputs: ("profiles/platforms/specs/unified-amx.json"
                              "profiles/platforms/specs/discrete-tensor.json"
                              "profiles/platforms/specs/discrete-matrix.json"
                              "profiles/platforms/specs/discrete-cube.json"
                              "profiles/platforms/specs/vulkan-compute.json"
                              "profiles/platforms/specs/cpu-simd.json")))
        "platform-spec-contracts"
        "cuda-formal-policy"
        (gxc: "cuda-nvidia"
              (extra-inputs: ("profiles/platforms/specs/cuda-ada.json"
                              "profiles/platforms/specs/cuda-hopper.json")))
        (gxc: "macos-apple-silicon"
              (extra-inputs: ("profiles/platforms/specs/apple-silicon-pro.json"
                              "profiles/platforms/specs/apple-silicon-max.json"
                              "profiles/platforms/specs/apple-silicon-dispatch.json"
                              "profiles/platforms/specs/apple-silicon-staged-specs.json")))
        "tile-prototypes"
        "types"
        "funcs"
        (gxc: "universal"
              (extra-inputs: ("profiles/platforms/specs/universal-machine.json")))
        (gxc: "apple-silicon-pro"
              (extra-inputs: ("profiles/platforms/specs/apple-silicon-pro-machine.json")))
        (gxc: "cuda-tensor"
              (extra-inputs: ("profiles/platforms/specs/cuda-tensor-machine.json")))
        (gxc: "ascend-cube"
              (extra-inputs: ("profiles/platforms/specs/ascend-discrete-cube-machine.json")))
        "objects"
        "interface")))
