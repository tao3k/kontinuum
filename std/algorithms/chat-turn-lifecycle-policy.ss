;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Chat Turn Prefix-Reuse, Async Prefetch Residency,
;;; Unified Thinking Template, and Zero-Orphan Worker Lifecycle Policy
;;; (`std/algorithms/chat-turn-lifecycle-policy.ss`).
;;;
;;; Grounded in Quint (`dev/proofs/quint/chat_turn_prefix_and_worker_lifecycle_spec.qnt`)
;;; and cryptographically bound via `leanpoo-verify` ITF conformance + source mutation.
;;; Strictly zero C/FFI, zero heavy imports, zero raw mutexes, zero mutable globals.

(export
  +worker-pipe-arm-byte+
  +async-prefetch-guard-mb+
  +dyadic-prefill-max-chunk+
  full-rt-select-prefix-reuse-strategy
  full-rt-compute-async-prefetch-budget-mb
  worker-usage-string
  parse-worker-cli-args
  worker-parent-eof-should-stop?
  gemma4-template-opens-thinking?
  qwen4-template-opens-thinking?)

(def +worker-pipe-arm-byte+    65)  ;; ASCII 'A' parent-pipe watchdog arm handshake
(def +async-prefetch-guard-mb+ 512) ;; Safety headroom above floor before async read-ahead
(def +dyadic-prefill-max-chunk+ 64) ;; Max dyadic prefill chunk (`epistemic-dyadic-tiered-uma-policy`)

;; SSOT longest-prefix KV/GDN reuse selector (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`).
;; Strictly selects the valid reuse candidate with maximum reusable token count,
;; preferring live GPU state (`live-exact` / `gqa-rewind`) over snapshot restore on ties.
;; Prevents stale short prompt snapshots (`mt-slot`) from shadowing long generated turns!
(def (full-rt-select-prefix-reuse-strategy
       (n-pids : :fixnum)
       (clen : :fixnum) (exact-slot-ok? : :boolean) (prefix-slot-ok? : :boolean)
       (mt-len : :fixnum) (mt-slot-ok? : :boolean)
       (live-ok? : :boolean) (live-kv-len : :fixnum) (live-lcp : :fixnum)
       (has-rec? : :boolean))
  (if (and exact-slot-ok? (fx> clen 0) (fx= clen (fx- n-pids 1)))
    (values 'exact-slot clen)
    (let* ((live-ex? (and live-ok? (fx> live-lcp 0) (fx= live-lcp live-kv-len) (fx< live-lcp n-pids)))
           (gqa-rw?  (and live-ok? (not has-rec?) (fx> live-lcp 0) (fx< live-lcp live-kv-len) (fx< live-lcp n-pids)))
           (live-len (if (or live-ex? gqa-rw?) live-lcp 0))
           (live-tag (cond (live-ex? 'live-exact) (gqa-rw? 'gqa-rewind) (else 'cold-reset)))
           (mt-cand  (if (and mt-slot-ok? (fx> mt-len 0) (fx< mt-len n-pids)) mt-len 0))
           (pr-cand  (if (and prefix-slot-ok? (fx> clen 0) (fx< clen n-pids)) clen 0))
           (best-tag 'cold-reset)
           (best-len 0))
      (when (fx> live-len best-len)
        (set! best-tag live-tag)
        (set! best-len live-len))
      (when (fx> mt-cand best-len)
        (set! best-tag 'mt-slot)
        (set! best-len mt-cand))
      (when (fx> pr-cand best-len)
        (set! best-tag 'prefix-slot)
        (set! best-len pr-cand))
      (values best-tag best-len))))

;; SSOT off-lock async weight prefetch budget (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`).
;; Strictly reserves `floor-ram-mb + 512 MiB` so OS page-cache read-ahead NEVER trips `-99`.
(def (full-rt-compute-async-prefetch-budget-mb
       (avail-ram-mb : :fixnum)
       (floor-ram-mb : :fixnum)
       (file-mb : :fixnum)) => :fixnum
  (let ((headroom (fx- avail-ram-mb (fx+ floor-ram-mb +async-prefetch-guard-mb+))))
    (if (fx<= headroom 0)
      0
      (fxmin (fxmax 0 file-mb) headroom))))

(def (worker-usage-string) => :string
  (string-append
    "Kontinuum Unified MoE/Full-Model Fast-RPC Worker\n"
    "Usage:\n"
    "  kontinuum worker [port]       Start single-active-big-model worker (default port: 19427)\n"
    "  kontinuum worker --help       Show this help message and exit\n"))

;; SSOT CLI argument parser (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`).
;; Never falls back to starting a blocking daemon on `--help` or invalid non-numeric ports!
(def (parse-worker-cli-args args)
  (cond
   ((null? args) (cons 'port 19427))
   (else
    (let ((a (car args)))
      (cond
       ((or (not (string? a)) (string=? a "")
            (string=? a "-h") (string=? a "--help") (string=? a "help"))
        'help)
       (else
        (let ((n (string->number a)))
          (if (and (integer? n) (exact? n) (fx>= n 1) (fx<= n 65535))
            (cons 'port n)
            (cons 'error (string-append "invalid worker port: " a))))))))))

;; SSOT parent-pipe EOF decision (`chat_turn_prefix_and_worker_lifecycle_spec.qnt`):
;; triggers zero-orphan shutdown iff parent sent the arm byte ('A' = 65) and then closed pipe.
(def (worker-parent-eof-should-stop? (arm-byte : :fixnum) (next-read-n : :fixnum)) => :boolean
  (and (fx= arm-byte +worker-pipe-arm-byte+) (fx<= next-read-n 0)))

;; Unified thinking-channel policy shared across Gemma-4 (`gemma4-turn`) and Qwen4/OpenJEV (`qwen4-chatml`).
(def (gemma4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean
  enable-thinking?)

(def (qwen4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean
  enable-thinking?)
