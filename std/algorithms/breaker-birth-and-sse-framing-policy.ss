;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Pure Policy for:
;;;   1. Host-probed Residency Circuit Breaker birth seeding (pre-birth cold
;;;      model-open allocation delta MUST NOT false-trip `'open` when available
;;;      RAM >= r-trip, swapout/pageout == 0, and kernel pressure < critical,
;;;      while genuine low-RAM / swap / kernel-critical MUST still fail-closed).
;;;   2. Open-breaker live host telemetry refresh before turn admission denial
;;;      (prevents permanent `ntoks=-99` wedge after a transient spike clears).
;;;   3. Fail-closed HTTP SSE header framing (defer `HTTP/1.1 200 OK` until
;;;      first token or clean completion; pre-header failure returns HTTP 500
;;;      JSON; post-header failure emits SSE error event + `[DONE]`).
;;;   4. Unified AOT serving binary freshness gate against compiled `.ssi`/`.dylib`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO global mutable state.
;;; Mechanized in:
;;;   - Quint: `dev/proofs/quint/breaker_birth_and_sse_framing_spec.qnt`
;;;   - Lean4: `dev/proofs/lean/BreakerBirthAndSseFramingSafety.lean`

(export
  breaker-birth-effective-burn-rate
  breaker-birth-admits-healthy-host?
  breaker-open-should-refresh-host-telemetry?
  sse-stream-header-action
  aot-serve-bin-stale?)

;; Pre-birth allocation delta (e.g. cold `open-model-session` KV/scratch buffer
;; allocation occurring BEFORE the breaker existed) is excluded from initial
;; birth seeding; runtime ingestion (`is-birth-seed? = #f`) enforces the full
;; non-negative burn-velocity rate.
(def (breaker-birth-effective-burn-rate (raw-burn-mib-s : :fixnum)
                                        (is-birth-seed? : :boolean))
  => :fixnum
  (if is-birth-seed?
    0
    (fxmax 0 raw-burn-mib-s)))

;; Fail-closed host health predicate at breaker birth:
;; admits only when available RAM >= trip floor, swapout & pageout are strictly
;; below trip velocity, and OS kernel pressure is non-critical.
(def (breaker-birth-admits-healthy-host? (avail-mib : :fixnum)
                                         (r-trip-mib : :fixnum)
                                         (swapout-rate : :fixnum)
                                         (swap-trip : :fixnum)
                                         (pageout-rate : :fixnum)
                                         (page-trip : :fixnum)
                                         (kernel-crit? : :boolean))
  => :boolean
  (and (fx>= avail-mib r-trip-mib)
       (fx< swapout-rate swap-trip)
       (fx< pageout-rate page-trip)
       (not kernel-crit?)))

;; When an attached circuit breaker is currently `'open`, refresh live host OS
;; telemetry before denying a new turn so a cleared transient spike can enter
;; `'half-open` instead of permanently wedging the worker on stale burn/avail.
(def (breaker-open-should-refresh-host-telemetry? (breaker-state : :symbol))
  => :boolean
  (eq? breaker-state 'open))

;; Fail-closed SSE response framing state machine:
;;   - `'pre-open` : always `'defer-headers` (never send `200 OK` before prefill!)
;;   - `'token`    : `'send-200-and-chunk` if headers not yet sent, else `'send-chunk`
;;   - `'error`    : `'send-http-500-json` if headers not yet sent, else `'send-sse-error-and-done`
;;   - `'done`     : `'send-200-empty-done` if headers not yet sent, else `'send-final-and-done`
(def (sse-stream-header-action (headers-sent? : :boolean)
                               (event-kind : :symbol))
  => :symbol
  (case event-kind
    ((pre-open)
     'defer-headers)
    ((token)
     (if headers-sent? 'send-chunk 'send-200-and-chunk))
    ((error)
     (if headers-sent? 'send-sse-error-and-done 'send-http-500-json))
    ((done)
     (if headers-sent? 'send-final-and-done 'send-200-empty-done))
    (else
     (if headers-sent? 'send-sse-error-and-done 'send-http-500-json))))

;; AOT serving binary freshness gate: stale whenever any compiled serving/runtime
;; `.ssi` or native substrate `.dylib` dependency has a strictly newer mtime.
(def (aot-serve-bin-stale? (bin-mtime : :fixnum)
                           (max-dep-mtime : :fixnum))
  => :boolean
  (fx> max-dep-mtime bin-mtime))
