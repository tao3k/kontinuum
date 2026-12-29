;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Helpers for `Server.SchedulerPlane` (`server/scheduler-plane/func.ss`).

(export
  scheduler-clamp-batch-quantum
  scheduler-vsync-budget-remaining-us)

(declare (block) (standard-bindings) (extended-bindings))

(def (scheduler-clamp-batch-quantum (req-n : :fixnum) (cap : :fixnum)) => :fixnum
  (if (fx<= req-n 0) 0 (if (fx> req-n cap) cap req-n)))

(def (scheduler-vsync-budget-remaining-us (elapsed-us : :fixnum) (budget-us : :fixnum)) => :fixnum
  (if (fx>= elapsed-us budget-us) 0 (fx- budget-us elapsed-us)))
