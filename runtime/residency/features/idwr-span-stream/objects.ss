;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-span-stream)`.

(import (only-in :clan/poo/object .o object?)
        (only-in "./span-stream.ss" make-full-rt-worker-state full-rt-worker-active? full-rt-worker-close! full-rt-worker-begin-chat-lcp-locked! full-rt-worker-run-span-first-stream! full-rt-worker-wiring-stats full-rt-worker-prefix-stats))

(export IdwrSpanStreamExports
        EnableIdwrSpanStream)

(def IdwrSpanStreamExports
  (.o (feature := 'residency-idwr-span-stream)
      (implementation := 'residency-idwr-span-first-stream-and-lcp-prefix-lifecycle)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-span-stream/interface)
      (make-worker-state := make-full-rt-worker-state)
      (worker-active? := full-rt-worker-active?)
      (worker-close! := full-rt-worker-close!)
      (begin-chat-lcp-locked! := full-rt-worker-begin-chat-lcp-locked!)
      (run-span-first-stream! := full-rt-worker-run-span-first-stream!)
      (wiring-stats := full-rt-worker-wiring-stats)
      (prefix-stats := full-rt-worker-prefix-stats)))

(def (EnableIdwrSpanStream (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-span-stream := IdwrSpanStreamExports)))
