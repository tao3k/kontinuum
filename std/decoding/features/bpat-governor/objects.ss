;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../objects.ss")

(export std-decoding-bpat-governor-feature EnableStdDecodingBpatGovernor)

(.def std-decoding-bpat-governor-feature
  feature: 'std-decoding-bpat-governor
  implementation: 'shannon-bpat-renewal-reward-governor
  (BpatGovernorDecodingProto. := BpatGovernorDecodingProto.)
  (decoding-ratio-bps := decoding-ratio-bps)
  (decoding-quantum-step-4-to-8-admitted? := decoding-quantum-step-4-to-8-admitted?)
  (std-decoding-adaptive-quantum-ratio-bps := std-decoding-adaptive-quantum-ratio-bps)
  (std-decoding-quantum-fill-width := std-decoding-quantum-fill-width)
  (std-decoding-roi-observe-admissible? := std-decoding-roi-observe-admissible?)
  (std-decoding-adaptive-union-cap-pct := std-decoding-adaptive-union-cap-pct)
  (std-decoding-mi-preserving-union-cap-pct := std-decoding-mi-preserving-union-cap-pct)
  (std-decoding-cert-relax-dwell-threshold := std-decoding-cert-relax-dwell-threshold)
  (std-decoding-cert-relax-h-admissible? := std-decoding-cert-relax-h-admissible?)
  (std-decoding-b1-t1-calibration-mode := std-decoding-b1-t1-calibration-mode)
  (std-decoding-precommit-entropy-sync-dispatch := std-decoding-precommit-entropy-sync-dispatch)
  (std-decoding-postwave-entropy-poll-required? := std-decoding-postwave-entropy-poll-required?)
  (std-decoding-silicon-entropy-ewma-next-mbits := std-decoding-silicon-entropy-ewma-next-mbits)
  (std-decoding-robust-t1-obs-us := std-decoding-robust-t1-obs-us)
  (std-decoding-next-t1-us-ewma := std-decoding-next-t1-us-ewma)
  (std-decoding-symmetric-roi-base-b1-us := std-decoding-symmetric-roi-base-b1-us)
  (std-decoding-inram-eblk-backoff-next := std-decoding-inram-eblk-backoff-next)
  (bpat-renewal-reward-admits? := bpat-renewal-reward-admits?))

(def (EnableStdDecodingBpatGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (bpat-governor := std-decoding-bpat-governor-feature)))
