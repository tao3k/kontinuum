;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-span-stream)`.

(import (only-in :clan/poo/object .o object?)
        (only-in "./span-stream.ss"
                 make-full-rt-worker-state
                 full-rt-worker-active?
                 full-rt-worker-close!
                 full-rt-worker-evict-prefix-cache!
                 full-rt-worker-begin-chat-lcp-locked!
                 full-rt-worker-run-span-first-stream!
                 full-rt-worker-sync-spine-anchors-locked!
                 full-rt-worker-ensure-trace-jit-locked!
                 full-rt-worker-invalidate-trace-jit-locked!
                 full-rt-worker-release-prefix-locked!
                 full-rt-worker-drain-evict-locked!
                 full-rt-worker-cancel-and-drain-prefetch-locked!
                 full-rt-worker-spawn-weight-wiring-locked!
                 full-rt-worker-resume-weight-wiring-locked!
                 full-rt-worker-upgrade-arena-locked!
                 full-rt-worker-wiring-stats
                 full-rt-worker-prefix-stats))

(export IdwrSpanStreamExports
        EnableIdwrSpanStream)

(def IdwrSpanStreamExports
  (.o (feature := 'residency-idwr-span-stream)
      (implementation := 'residency-idwr-span-first-stream-and-lcp-prefix-lifecycle)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-span-stream/interface)
      (make-worker-state := make-full-rt-worker-state)
      (worker-active? := full-rt-worker-active?)
      (worker-close! := full-rt-worker-close!)
      (evict-prefix-cache! := full-rt-worker-evict-prefix-cache!)
      (begin-chat-lcp-locked! := full-rt-worker-begin-chat-lcp-locked!)
      (run-span-first-stream! := full-rt-worker-run-span-first-stream!)
      (sync-spine-anchors-locked! := full-rt-worker-sync-spine-anchors-locked!)
      (ensure-trace-jit-locked! := full-rt-worker-ensure-trace-jit-locked!)
      (invalidate-trace-jit-locked! := full-rt-worker-invalidate-trace-jit-locked!)
      (release-prefix-locked! := full-rt-worker-release-prefix-locked!)
      (drain-evict-locked! := full-rt-worker-drain-evict-locked!)
      (cancel-and-drain-prefetch-locked! := full-rt-worker-cancel-and-drain-prefetch-locked!)
      (spawn-weight-wiring-locked! := full-rt-worker-spawn-weight-wiring-locked!)
      (resume-weight-wiring-locked! := full-rt-worker-resume-weight-wiring-locked!)
      (upgrade-arena-locked! := full-rt-worker-upgrade-arena-locked!)
      (wiring-stats := full-rt-worker-wiring-stats)
      (prefix-stats := full-rt-worker-prefix-stats)))

(def (EnableIdwrSpanStream (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-span-stream := IdwrSpanStreamExports)))
