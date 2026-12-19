;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle
;;;
;;; Prompt-Prefix-Cache Feature-Owned POO Policy for Longest-Prefix KV/GDN Reuse,
;;; Async Weight Prefetch Residency Budget, and Zero-Orphan Worker Process Lifecycle.
;;;
;;; Grounded in Quint (`dev/proofs/quint/chat_turn_prefix_and_worker_lifecycle_spec.qnt`)
;;; and Lean 4 (`dev/proofs/lean/ChatTurnPrefixAndWorkerLifecycleSafety.lean`).

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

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
  qwen4-template-opens-thinking?
  PrefixLifecyclePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +worker-pipe-arm-byte+    65)  ;; ASCII 'A' parent-pipe watchdog arm handshake
(def +async-prefetch-guard-mb+ 512) ;; Safety headroom above floor before async read-ahead
(def +dyadic-prefill-max-chunk+ 64) ;; Max dyadic prefill chunk

(def (full-rt-select-prefix-reuse-strategy
       (n-pids : :fixnum)
       (clen : :fixnum) (exact-slot-ok? : :boolean) (prefix-slot-ok? : :boolean)
       (mt-len : :fixnum) (mt-slot-ok? : :boolean)
       (live-ok? : :boolean) (live-kv-len : :fixnum) (live-lcp : :fixnum)
       (has-rec? : :boolean)
       swa-slack: (swa-slack : :fixnum := 0))
  (if (and exact-slot-ok? (fx> clen 0) (fx= clen (fx- n-pids 1)))
    (values 'exact-slot clen)
    (let* ((live-ex? (and live-ok? (fx> live-lcp 0) (fx= live-lcp live-kv-len) (fx< live-lcp n-pids)))
           ;; Circular SWA ring anti-aliasing guard: rewinding a circular SWA KV cache
           ;; by `delta = live-kv-len - live-lcp >= swa-slack` would read future-overwritten
           ;; ring slots and corrupt multi-turn attention. Fail closed to `'cold-reset`.
           (swa-rw-ok? (or (fx<= swa-slack 0)
                           (fx< (fx- live-kv-len live-lcp) swa-slack)))
           (gqa-rw?  (and live-ok? (not has-rec?) swa-rw-ok?
                          (fx> live-lcp 0) (fx< live-lcp live-kv-len) (fx< live-lcp n-pids)))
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

(def (full-rt-compute-async-prefetch-budget-mb
       (avail-ram-mb : :fixnum) (floor-ram-mb : :fixnum) (file-mb : :fixnum)) => :fixnum
  (let ((headroom (fx- avail-ram-mb (fx+ floor-ram-mb +async-prefetch-guard-mb+))))
    (if (fx<= headroom 0) 0 (fxmin (fxmax 0 file-mb) headroom))))

(def (worker-usage-string) => :string
  (string-append
    "Kontinuum Unified MoE/Full-Model Fast-RPC Worker\n"
    "Usage:\n"
    "  kontinuum worker [port]       Start single-active-big-model worker (default port: 19427)\n"
    "  kontinuum worker --help       Show this help message and exit\n"))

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

(def (worker-parent-eof-should-stop? (arm-byte : :fixnum) (next-read-n : :fixnum)) => :boolean
  (and (fx= arm-byte +worker-pipe-arm-byte+) (fx<= next-read-n 0)))

(def (gemma4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean enable-thinking?)
(def (qwen4-template-opens-thinking? (enable-thinking? : :boolean)) => :boolean enable-thinking?)

(.def (PrefixLifecyclePolicy. self)
  feature-name:                   'prompt-prefix-cache/prefix-lifecycle
  worker-pipe-arm-byte:           +worker-pipe-arm-byte+
  async-prefetch-guard-mb:        +async-prefetch-guard-mb+
  dyadic-prefill-max-chunk:       +dyadic-prefill-max-chunk+
  .select-prefix-reuse:           full-rt-select-prefix-reuse-strategy
  .compute-async-prefetch-budget: full-rt-compute-async-prefetch-budget-mb
  .parse-worker-cli-args:         parse-worker-cli-args
  .parent-eof-should-stop?:       worker-parent-eof-should-stop?
  .extend:                        (lambda (layer) (proto-compose layer self)))

(force-object PrefixLifecyclePolicy.)
