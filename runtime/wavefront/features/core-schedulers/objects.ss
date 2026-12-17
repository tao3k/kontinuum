;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +core-schedulers)`.

(import (only-in :clan/poo/object .o object?)
        "./schedulers.ss")

(export DecodeCoreSchedulersExports
        EnableDecodeCoreSchedulers)

(def DecodeCoreSchedulersExports
  (.o (feature := 'decode-core-schedulers)
      (implementation := 'decode-fiber-hds-beam-o1-radix-ttl-and-plas-schedulers)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/core-schedulers/interface)
      (core-schedulers-iface := (make-core-schedulers-iface))
      (HdsBeamPolicyContract := HdsBeamPolicyContract)
      (hds-decide-hier := scheme-hds-decide-hier)
      (make-radix-cache := make-scheme-radix-cache)
      (plas-step-arrays! := scheme-plas-step-arrays!)
      (plas-bench-vs-fifo-x100 := scheme-plas-bench-vs-fifo-x100)))

(def (EnableDecodeCoreSchedulers (inherited :~ object?))
  (.o (:: self inherited)
      (core-schedulers := DecodeCoreSchedulersExports)))
