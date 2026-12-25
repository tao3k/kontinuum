;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ object?)
        (prefix-in "../../objects.ss" dec.))

(export std-decoding-bpat-governor-feature EnableStdDecodingBpatGovernor)

(.def std-decoding-bpat-governor-feature
  feature: 'std-decoding-bpat-governor
  implementation: 'shannon-bpat-renewal-reward-governor
  (BpatGovernorDecodingProto. := dec.BpatGovernorDecodingProto.)
  (decoding-ratio-bps := dec.decoding-ratio-bps)
  (decoding-quantum-step-4-to-8-admitted? := dec.decoding-quantum-step-4-to-8-admitted?)
  (adaptive-quantum-ratio-bps := dec.adaptive-quantum-ratio-bps)
  (quantum-fill-width := dec.quantum-fill-width)
  (roi-observe-admissible? := dec.roi-observe-admissible?)
  (adaptive-union-cap-pct := dec.adaptive-union-cap-pct)
  (mi-preserving-union-cap-pct := dec.mi-preserving-union-cap-pct)
  (cert-relax-dwell-threshold := dec.cert-relax-dwell-threshold)
  (cert-relax-h-admissible? := dec.cert-relax-h-admissible?)
  (b1-t1-calibration-mode := dec.b1-t1-calibration-mode)
  (precommit-entropy-sync-dispatch := dec.precommit-entropy-sync-dispatch)
  (postwave-entropy-poll-required? := dec.postwave-entropy-poll-required?)
  (silicon-entropy-ewma-next-mbits := dec.silicon-entropy-ewma-next-mbits)
  (robust-t1-obs-us := dec.robust-t1-obs-us)
  (next-t1-us-ewma := dec.next-t1-us-ewma)
  (symmetric-roi-base-b1-us := dec.symmetric-roi-base-b1-us)
  (inram-eblk-backoff-next := dec.inram-eblk-backoff-next)
  (aux-preempt-dflash-admissible? := dec.aux-preempt-dflash-admissible?)
  (inram-eblk-wakeup-h-cap := dec.inram-eblk-wakeup-h-cap)
  (inram-eblk-probation-wakeup? := dec.inram-eblk-probation-wakeup?)
  (inram-eblk-probation-wakeup-state := dec.inram-eblk-probation-wakeup-state)
  (target-lmhead-shortlist-coverage-admissible? := dec.target-lmhead-shortlist-coverage-admissible?)
  (spine-tip-extension-admissible? := dec.spine-tip-extension-admissible?)
  (fresh-turn-calibration-reset-required? := dec.fresh-turn-calibration-reset-required?)
  (kv-regime-tau-damp-milli := dec.kv-regime-tau-damp-milli)
  (bpat-renewal-reward-admits? := dec.bpat-renewal-reward-admits?)
  (multi-drafter-wave-arbitrate := dec.multi-drafter-wave-arbitrate)
  (multi-drafter-wave-arbitrate/explain := dec.multi-drafter-wave-arbitrate/explain)
  (rule-pack := (.@ dec.BpatGovernorDecodingProto. rule-pack))
  (tunable-schema := (.@ dec.BpatGovernorDecodingProto. tunable-schema)))

(def (EnableStdDecodingBpatGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (bpat-governor := std-decoding-bpat-governor-feature)))
