;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        (prefix-in "../../clock.ss" clk.)
        (prefix-in "../../completion-gate.ss" cg.))

(export std-ops-concurrency-primitives-feature EnableStdOpsConcurrencyPrimitives)

(.def std-ops-concurrency-primitives-feature
  feature: 'std-ops-concurrency-primitives
  implementation: 'tier1-pure-atomic-latch-gate-clock-primitives
  (modules := '(clock completion-gate atomic-cell-ops control-ops event-latch-ops runtime-paths))
  (clock-now-s := clk.now-s)
  (make-completion-fifo-gate := cg.make-completion-fifo-gate))

(def (EnableStdOpsConcurrencyPrimitives (inherited :~ object?))
  (.o (:: self inherited)
      (concurrency-primitives := std-ops-concurrency-primitives-feature)))
