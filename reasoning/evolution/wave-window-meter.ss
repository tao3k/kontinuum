;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Lock-Free Sliding-Window Wave Meter
;;; (`reasoning/evolution/wave-window-meter.ss`, ADR-0074).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP coupling):
;;;   - Accumulates real decoded token counts and real microsecond latencies
;;;     across Fast-Cadence CPU/Metal inference waves via SRFI-230 atomics.
;;;   - Harvests exact lossless C11 counter deltas (`hot_pool_dispatch_hits`,
;;;     `hot_pool_evictions`, `lazy_loads`, `hysteresis_skips`, `oc_shed_events`)
;;;     and zero-div-safe `measured_tok_s` directly into an
;;;     `overclock-telemetry-window` (Lean 4 Theorem 27).

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop)

(export wave-window-meter
        wave-window-meter?
        new-wave-window-meter
        compute-measured-tok-s
        wave-meter-record-wave!
        wave-meter-harvest-window!
        wave-meter-stats)

(defstruct wave-window-meter
  ((mu                  : :object)  ;; protects prev-counter snapshot on rare slow-cadence harvest
   (window-waves-b      : :t)       ;; atomic-fxbox: waves in current window
   (window-tokens-b     : :t)       ;; atomic-fxbox: decoded tokens in current window
   (window-us-b         : :t)       ;; atomic-fxbox: elapsed microseconds in current window
   (total-waves-b       : :t)       ;; atomic-fxbox: cumulative waves observed
   (total-harvests-b    : :t)       ;; atomic-fxbox: cumulative windows harvested
   (last-tok-s-b        : :t)       ;; atomic-fxbox: last measured tok/s
   (prev-hits-b         :~ atomic-box?)
   (prev-evictions-b    :~ atomic-box?)
   (prev-lazy-loads-b   :~ atomic-box?)
   (prev-hyst-skips-b   :~ atomic-box?)
   (prev-shed-events-b  :~ atomic-box?))
  final: #t)

(def (new-wave-window-meter) => wave-window-meter
  (make-wave-window-meter
    (make-completion-fifo-gate 'kont-wave-meter)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-box 0) (make-atomic-box 0) (make-atomic-box 0) (make-atomic-box 0) (make-atomic-box 0)))

;; Zero-div-safe integer throughput calculation (Lean 4 Theorem 27).
(def (compute-measured-tok-s (tokens : :integer) (elapsed-us : :integer)) => :integer
  (if (or (<= tokens 0) (<= elapsed-us 0))
    0
    (quotient (* tokens 1000000) elapsed-us)))

;; Lock-free O(1) hot-path recording called after every Fast-Cadence inference wave.
;; Returns the new wave count inside the current sliding window.
(def (wave-meter-record-wave! (m : wave-window-meter)
                              (tokens-decoded : :fixnum)
                              (wave-us : :fixnum))
  => :fixnum
  (when (fx> tokens-decoded 0)
    (atomic-fxbox-fetch-add! m.window-tokens-b tokens-decoded (memory-order relaxed)))
  (when (fx> wave-us 0)
    (atomic-fxbox-fetch-add! m.window-us-b wave-us (memory-order relaxed)))
  (atomic-fxbox-fetch-add! m.total-waves-b 1 (memory-order relaxed))
  (fx+ 1 (atomic-fxbox-fetch-add! m.window-waves-b 1 (memory-order acquire-release))))

(def (%hget-int h k) => :integer
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (and (integer? v) (> v 0)) (:- v :integer) 0)))

(def (%delta-update! b (cur : :integer)) => :integer
  (let* ((prev (:- (atomic-box-ref b) :integer))
         (diff (:- (- cur prev) :integer))
         (d    (if (> diff 0) diff 0)))
    (atomic-box-set! b cur)
    d))

;; Harvest real measured `tok/s` + exact C11 counter deltas into a Slow-Cadence
;; `overclock-telemetry-window`, resetting the active sliding window atomically.
(def (wave-meter-harvest-window! (m : wave-window-meter)
                                 (c11-telemetry :~ hash-table?)
                                 (host-avail-bytes : :integer)
                                 (host-pressure-level : :fixnum)
                                 (ulp0-clean? : :boolean))
  => overclock-telemetry-window
  (with-completion-fifo-gate m.mu
    (let* ((_waves  (atomic-fxbox-swap! m.window-waves-b 0 (memory-order acquire-release)))
           (tokens  (atomic-fxbox-swap! m.window-tokens-b 0 (memory-order acquire-release)))
           (el-us   (atomic-fxbox-swap! m.window-us-b 0 (memory-order acquire-release)))
           (tok-s   (compute-measured-tok-s tokens el-us))
           (d-hits  (%delta-update! m.prev-hits-b (%hget-int c11-telemetry "hot_pool_dispatch_hits")))
           (d-evict (%delta-update! m.prev-evictions-b (%hget-int c11-telemetry "hot_pool_evictions")))
           (d-loads (%delta-update! m.prev-lazy-loads-b (%hget-int c11-telemetry "lazy_loads")))
           (d-hyst  (%delta-update! m.prev-hyst-skips-b (%hget-int c11-telemetry "hysteresis_skips")))
           (d-shed  (%delta-update! m.prev-shed-events-b (%hget-int c11-telemetry "oc_shed_events"))))
      (atomic-fxbox-set! m.last-tok-s-b (if (fixnum? tok-s) tok-s 0) (memory-order release))
      (atomic-fxbox-fetch-add! m.total-harvests-b 1 (memory-order relaxed))
      (make-overclock-telemetry-window
        tok-s d-hits d-evict d-loads d-hyst d-shed
        (if (< host-avail-bytes 0) 0 host-avail-bytes)
        host-pressure-level ulp0-clean?))))

(def (wave-meter-stats (m : wave-window-meter))
  (hash ("window_waves"     (atomic-fxbox-ref m.window-waves-b (memory-order acquire)))
        ("window_tokens"    (atomic-fxbox-ref m.window-tokens-b (memory-order acquire)))
        ("window_us"        (atomic-fxbox-ref m.window-us-b (memory-order acquire)))
        ("total_waves"      (atomic-fxbox-ref m.total-waves-b (memory-order acquire)))
        ("total_harvests"   (atomic-fxbox-ref m.total-harvests-b (memory-order acquire)))
        ("last_measured_tok_s" (atomic-fxbox-ref m.last-tok-s-b (memory-order acquire)))))
