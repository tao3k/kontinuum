;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +spec-verify-lanes)`.

(import (only-in :clan/poo/object .o object?)
        "./lanes.ss")

(export DecodeSpecVerifyLanesExports
        EnableDecodeSpecVerifyLanes)

(def DecodeSpecVerifyLanesExports
  (.o (feature := 'decode-spec-verify-lanes)
      (implementation := 'decode-per-lane-speculative-verification-scratch-and-pruning)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/interface)
      (spec-verify-lanes-iface := (make-spec-verify-lanes-iface))
      (resolve-mask-outcome := spec-verify-resolve-mask-outcome)
      (waves-count := parallel-spec-verify-waves-count)
      (reset-metrics! := spec-verify-reset-metrics!)
      (ensure-lanes! := %ensure-spec-lanes!)
      (adopt-committed-fork! := %adopt-committed-fork!)
      (fill-newest-first-hist! := %fill-newest-first-hist!)
      (prune-desc! := %pass1-prune-desc!)
      (verify-desc! := %pass3-verify-desc!)))

(def (EnableDecodeSpecVerifyLanes (inherited :~ object?))
  (.o (:: self inherited)
      (spec-verify-lanes := DecodeSpecVerifyLanesExports)))
