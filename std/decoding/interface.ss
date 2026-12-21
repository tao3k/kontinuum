;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Std.Decoding`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Decoding)

(.def Decoding
  identity: 'decoding
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.exact-decoding
          kontinuum.cap.shannon-bpat
          kontinuum.assurance.lossless-0ulp)
  core:
  (.o admissions: (.o)
      scope-contract: StdDecodingScopeType
      exports:
      (.o decoding-spec-valid?:    decoding-algorithm-spec-valid?
          decoding-ratio-bps:      impl.decoding-ratio-bps
          decoding-step-4-to-8?:   impl.decoding-quantum-step-4-to-8-admitted?
          unbiased-b2-cal-q16:     impl.std-decoding-unbiased-b2-cal-q16
          adaptive-quantum-bps:    impl.std-decoding-adaptive-quantum-ratio-bps
          quantum-fill-width:      impl.std-decoding-quantum-fill-width
          prefetch-h-cap-mbits:    impl.std-decoding-prefetch-h-cap-mbits
          prefetch-launch-admit?:  impl.std-decoding-prefetch-launch-admissible?
          eagle-adaptive-width:    impl.eagle-adaptive-tree-width
          bpat-renewal-admits?:    impl.bpat-renewal-reward-admits?
          jacobi-window-width:     impl.jacobi-adaptive-window-width
          canonical-specs:         impl.canonical-std-decoding-specs))
  features: '(bpat-governor
              dflash
              eagle3
              eagle4
              jacobi))
