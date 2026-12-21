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
          roi-observe-admit?:      impl.std-decoding-roi-observe-admissible?
          adaptive-union-cap-pct:  impl.std-decoding-adaptive-union-cap-pct
          mi-union-cap-pct:        impl.std-decoding-mi-preserving-union-cap-pct
          horizon-saturated?:      impl.std-decoding-horizon-saturated?
          next-horizon-sat-streak: impl.std-decoding-next-horizon-sat-streak
          cert-relax-dwell:        impl.std-decoding-cert-relax-dwell-threshold
          cert-relax-h-admit?:     impl.std-decoding-cert-relax-h-admissible?
          b1-t1-cal-mode:          impl.std-decoding-b1-t1-calibration-mode
          inram-coal-init-tau:     impl.std-decoding-inram-coal-init-tau-milli
          precommit-entropy-sync?: impl.std-decoding-precommit-entropy-sync-dispatch
          postwave-entropy-poll?:  impl.std-decoding-postwave-entropy-poll-required?
          silicon-h-ewma-mbits:    impl.std-decoding-silicon-entropy-ewma-next-mbits
          robust-t1-obs-us:        impl.std-decoding-robust-t1-obs-us
          next-t1-us-ewma:         impl.std-decoding-next-t1-us-ewma
          bf16-width-bucket:       impl.std-decoding-bf16-ground-width-bucket
          bf16-rows-per-tg:        impl.std-decoding-bf16-ground-rows-per-tg
          bf16-v4-admissible?:     impl.std-decoding-bf16-v4-admissible?
          symmetric-roi-base-b1:   impl.std-decoding-symmetric-roi-base-b1-us
          async-stash-cap-admit?:  impl.std-decoding-async-stash-cap-flush-admissible?
          inram-eblk-backoff-next: impl.std-decoding-inram-eblk-backoff-next
          eagle-adaptive-width:    impl.eagle-adaptive-tree-width
          bpat-renewal-admits?:    impl.bpat-renewal-reward-admits?
          jacobi-window-width:     impl.jacobi-adaptive-window-width
          canonical-specs:         impl.canonical-std-decoding-specs))
  features: '(bpat-governor
              dflash
              eagle3
              eagle4
              jacobi))
