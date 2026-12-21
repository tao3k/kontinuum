;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../objects.ss")

(export std-decoding-dflash-feature EnableStdDecodingDflash)

(.def std-decoding-dflash-feature
  feature: 'std-decoding-dflash
  implementation: 'pure-dflash-block-diffusion-decoding-spec
  (DflashDecodingProto. := DflashDecodingProto.)
  (decoding-quantum-step-4-to-8-admitted? := decoding-quantum-step-4-to-8-admitted?)
  (std-decoding-unbiased-b2-cal-q16 := std-decoding-unbiased-b2-cal-q16)
  (std-decoding-adaptive-quantum-ratio-bps := std-decoding-adaptive-quantum-ratio-bps)
  (std-decoding-quantum-fill-width := std-decoding-quantum-fill-width)
  (std-decoding-prefetch-h-cap-mbits := std-decoding-prefetch-h-cap-mbits)
  (std-decoding-prefetch-launch-admissible? := std-decoding-prefetch-launch-admissible?)
  (std-decoding-roi-observe-admissible? := std-decoding-roi-observe-admissible?)
  (std-decoding-horizon-saturated? := std-decoding-horizon-saturated?)
  (std-decoding-next-horizon-sat-streak := std-decoding-next-horizon-sat-streak)
  (std-decoding-b1-t1-calibration-mode := std-decoding-b1-t1-calibration-mode)
  (std-decoding-inram-coal-init-tau-milli := std-decoding-inram-coal-init-tau-milli)
  (std-decoding-precommit-entropy-sync-dispatch := std-decoding-precommit-entropy-sync-dispatch)
  (std-decoding-postwave-entropy-poll-required? := std-decoding-postwave-entropy-poll-required?)
  (std-decoding-bf16-ground-width-bucket := std-decoding-bf16-ground-width-bucket)
  (std-decoding-bf16-ground-rows-per-tg := std-decoding-bf16-ground-rows-per-tg)
  (std-decoding-bf16-v4-admissible? := std-decoding-bf16-v4-admissible?)
  (std-decoding-symmetric-roi-base-b1-us := std-decoding-symmetric-roi-base-b1-us)
  (std-decoding-async-stash-cap-flush-admissible? := std-decoding-async-stash-cap-flush-admissible?)
  (std-decoding-inram-eblk-backoff-next := std-decoding-inram-eblk-backoff-next)
  (bpat-renewal-reward-admits? := bpat-renewal-reward-admits?))

(def (EnableStdDecodingDflash (inherited :~ object?))
  (.o (:: self inherited)
      (dflash := std-decoding-dflash-feature)))
