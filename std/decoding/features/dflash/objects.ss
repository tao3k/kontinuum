;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        (prefix-in "../../objects.ss" dec.))

(export std-decoding-dflash-feature EnableStdDecodingDflash)

(.def std-decoding-dflash-feature
  feature: 'std-decoding-dflash
  implementation: 'pure-dflash-block-diffusion-decoding-spec
  (DflashDecodingProto. := dec.DflashDecodingProto.)
  (decoding-quantum-step-4-to-8-admitted? := dec.decoding-quantum-step-4-to-8-admitted?)
  (unbiased-b2-cal-q16 := dec.unbiased-b2-cal-q16)
  (adaptive-quantum-ratio-bps := dec.adaptive-quantum-ratio-bps)
  (quantum-fill-width := dec.quantum-fill-width)
  (prefetch-h-cap-mbits := dec.prefetch-h-cap-mbits)
  (prefetch-launch-admissible? := dec.prefetch-launch-admissible?)
  (roi-observe-admissible? := dec.roi-observe-admissible?)
  (horizon-saturated? := dec.horizon-saturated?)
  (next-horizon-sat-streak := dec.next-horizon-sat-streak)
  (b1-t1-calibration-mode := dec.b1-t1-calibration-mode)
  (inram-coal-init-tau-milli := dec.inram-coal-init-tau-milli)
  (precommit-entropy-sync-dispatch := dec.precommit-entropy-sync-dispatch)
  (postwave-entropy-poll-required? := dec.postwave-entropy-poll-required?)
  (bf16-ground-width-bucket := dec.bf16-ground-width-bucket)
  (bf16-ground-rows-per-tg := dec.bf16-ground-rows-per-tg)
  (bf16-v4-admissible? := dec.bf16-v4-admissible?)
  (symmetric-roi-base-b1-us := dec.symmetric-roi-base-b1-us)
  (async-stash-cap-flush-admissible? := dec.async-stash-cap-flush-admissible?)
  (inram-eblk-backoff-next := dec.inram-eblk-backoff-next)
  (aux-preempt-dflash-admissible? := dec.aux-preempt-dflash-admissible?)
  (tree-spine-capacity := dec.tree-spine-capacity)
  (spine-preserving-max-forks := dec.spine-preserving-max-forks)
  (inram-eblk-wakeup-h-cap := dec.inram-eblk-wakeup-h-cap)
  (inram-eblk-probation-wakeup? := dec.inram-eblk-probation-wakeup?)
  (inram-eblk-probation-wakeup-state := dec.inram-eblk-probation-wakeup-state)
  (bf16-ground-max-chunk := dec.bf16-ground-max-chunk)
  (bpat-renewal-reward-admits? := dec.bpat-renewal-reward-admits?))

(def (EnableStdDecodingDflash (inherited :~ object?))
  (.o (:: self inherited)
      (dflash := std-decoding-dflash-feature)))
