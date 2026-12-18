;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/chat_turn_prefix_and_worker_lifecycle_spec.qnt` directly to
;;; REAL production Gerbil SSOT module:
;;;   - `runtime/residency/features/prompt-prefix-cache/prefix-lifecycle.ss`
;;;     (imported directly by `full-rt-span-bridge.ss`, `full-rt-rpc.ss`,
;;;      `moe-worker-main.ss`, and `models/mtl-graph/chat-templates.ss`).

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/completion
        :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/prefix-lifecycle)

(include "itf-harness.ss")

(def (strat-sym->code sym)
  (case sym
    ((cold-reset)  0)
    ((exact-slot)  1)
    ((live-exact)  2)
    ((gqa-rewind)  3)
    ((mt-slot)     4)
    ((prefix-slot) 5)
    (else -1)))

(def (replay-itf-trace! path)
  (let* ((states         (read-itf-states path))
         (prev-help      0)
         (prev-invalid   0)
         (prev-eof-stops 0)
         (prev-live-len  0)
         (prev-mt-len    0)
         (prev-turn-seq  0)
         (prev-pref-seq  0))
    (let loop ((xs states) (idx 0))
      (unless (null? xs)
        (let* ((st         (car xs))
               (q-mt       (jint (jref st "mtLen")))
               (q-live     (jint (jref st "liveKvLen")))
               (q-lcp      (jint (jref st "liveLcp")))
               (q-npids    (jint (jref st "nPids")))
               (q-rec      (if (jref st "hasRec") #t #f))
               (q-strat    (jint (jref st "lastStrategy")))
               (q-reuse    (jint (jref st "lastReuseLen")))
               (q-wasted   (jint (jref st "wastedRecompute")))
               (q-turn-seq (jint (jref st "turnSeq")))
               (q-help     (jint (jref st "helpExitCount")))
               (q-invalid  (jint (jref st "invalidExitCount")))
               (q-eof      (jint (jref st "cleanEofStops")))
               (q-avail    (jint (jref st "availRamMb")))
               (q-fmb      (jint (jref st "fileMb")))
               (q-pref     (jint (jref st "prefetchMb")))
               (q-pref-seq (jint (jref st "prefetchSeq")))
               (q-think    (if (jref st "thinkingEnabled") #t #f))
               (q-g-open   (if (jref st "gemmaOpenThink") #t #f))
               (q-q-open   (if (jref st "qwenOpenThink") #t #f)))
          ;; Domain A: Longest-prefix KV/GDN reuse matches Quint on every follow-up turn!
          (assert-eq! 'no-wasted-recompute q-wasted 0)
          (when (> q-turn-seq prev-turn-seq)
            (let-values (((sym rlen)
                          (full-rt-select-prefix-reuse-strategy
                            q-npids
                            0 #f #f
                            prev-mt-len (> prev-mt-len 0)
                            (> prev-live-len 0) prev-live-len q-lcp
                            q-rec)))
              (assert-eq! 'prefix-strategy-match (strat-sym->code sym) q-strat)
              (assert-eq! 'prefix-reuse-len-match rlen q-reuse)))
          ;; Domain B: Worker CLI `--help`/invalid-port & parent-pipe EOF zero-orphan shutdown
          (when (> q-help prev-help)
            (assert-eq! 'cli-help-flag (parse-worker-cli-args '("--help")) 'help)
            (assert-eq! 'cli-short-h   (parse-worker-cli-args '("-h")) 'help))
          (when (> q-invalid prev-invalid)
            (let ((r (parse-worker-cli-args '("not-a-port"))))
              (assert-true! 'cli-invalid-error (and (pair? r) (eq? (car r) 'error)))))
          (when (> q-eof prev-eof-stops)
            (assert-eq! 'parent-eof-triggers-stop
              (worker-parent-eof-should-stop? +worker-pipe-arm-byte+ 0) #t)
            (assert-eq! 'unarmed-eof-does-not-stop
              (worker-parent-eof-should-stop? 0 0) #f))
          ;; Domain C: Off-lock async prefetch headroom & unified Gemma-4/Qwen thinking policy
          (when (> q-pref-seq prev-pref-seq)
            (let ((real-bud (full-rt-compute-async-prefetch-budget-mb q-avail 8192 q-fmb)))
              (assert-eq! 'prefetch-budget-match real-bud q-pref)))
          (when (> idx 0)
            (assert-eq! 'gemma-template-thinking (gemma4-template-opens-thinking? q-think) q-g-open)
            (assert-eq! 'qwen-template-thinking  (qwen4-template-opens-thinking? q-think) q-q-open))
          (set! prev-help q-help)
          (set! prev-invalid q-invalid)
          (set! prev-eof-stops q-eof)
          (set! prev-live-len q-live)
          (set! prev-mt-len q-mt)
          (set! prev-turn-seq q-turn-seq)
          (set! prev-pref-seq q-pref-seq)
          (loop (cdr xs) (+ idx 1)))))))

(def (run-adversarial-probes!)
  ;; Probe 1 (Boundary): Stale short `mt-slot` (16) MUST NEVER shadow long live KV (1280),
  ;; CLI port boundary (0 / 65536 rejected; 1 / 65535 admitted; `--help` exits), and
  ;; tight RAM (<= 8704 MiB) MUST yield 0 MiB async prefetch budget.
  (let-values (((s1 l1) (full-rt-select-prefix-reuse-strategy 1300 0 #f #f 16 #t #t 1280 1280 #t))
               ((s2 l2) (full-rt-select-prefix-reuse-strategy 1300 0 #f #f 16 #t #t 1280 1260 #f))
               ((s3 l3) (full-rt-select-prefix-reuse-strategy 1300 0 #f #f 16 #t #t 1280 1260 #t))
               ((s4 l4) (full-rt-select-prefix-reuse-strategy 1300 1299 #t #t 16 #t #t 1280 1280 #f))
               ((s5 l5) (full-rt-select-prefix-reuse-strategy 1300 500 #f #t 16 #t #f 0 0 #f))
               ((s6 l6) (full-rt-select-prefix-reuse-strategy 100 16 #f #t 16 #t #t 16 16 #f))
               ((s7 l7) (full-rt-select-prefix-reuse-strategy 100 16 #f #t 16 #t #f 0 0 #f))
               ((s8 l8) (full-rt-select-prefix-reuse-strategy 16 16 #f #t 16 #t #t 16 16 #f))
               ((s9 l9) (full-rt-select-prefix-reuse-strategy 1 0 #t #t 0 #t #t 0 0 #f)))
    (assert-eq! 'live-exact-beats-mt-slot s1 'live-exact)
    (assert-eq! 'live-exact-len l1 1280)
    (assert-eq! 'gqa-rewind-beats-mt-slot s2 'gqa-rewind)
    (assert-eq! 'gqa-rewind-len l2 1260)
    (assert-eq! 'rec-partial-falls-to-mt s3 'mt-slot)
    (assert-eq! 'rec-partial-mt-len l3 16)
    (assert-eq! 'exact-slot-wins s4 'exact-slot)
    (assert-eq! 'exact-slot-len l4 1299)
    (assert-eq! 'prefix-slot-beats-mt s5 'prefix-slot)
    (assert-eq! 'prefix-slot-len l5 500)
    (assert-eq! 'tie-live-beats-mt s6 'live-exact)
    (assert-eq! 'tie-live-len l6 16)
    (assert-eq! 'tie-mt-beats-prefix s7 'mt-slot)
    (assert-eq! 'tie-mt-len l7 16)
    (assert-eq! 'strict-lt-npids s8 'cold-reset)
    (assert-eq! 'strict-lt-npids-len l8 0)
    (assert-eq! 'zero-clen-cold s9 'cold-reset)
    (assert-eq! 'zero-clen-len l9 0))
  (assert-eq! 'port-default (parse-worker-cli-args '()) '(port . 19427))
  (assert-eq! 'port-min     (parse-worker-cli-args '("1")) '(port . 1))
  (assert-eq! 'port-max     (parse-worker-cli-args '("65535")) '(port . 65535))
  (assert-eq! 'cli-help     (parse-worker-cli-args '("help")) 'help)
  (assert-eq! 'cli-h        (parse-worker-cli-args '("-h")) 'help)
  (assert-eq! 'cli-dashhelp (parse-worker-cli-args '("--help")) 'help)
  (assert-eq! 'cli-empty    (parse-worker-cli-args '("")) 'help)
  (assert-eq! 'cli-nonstr   (parse-worker-cli-args '(42)) 'help)
  (assert-true! 'port-zero-err  (eq? (car (parse-worker-cli-args '("0"))) 'error))
  (assert-true! 'port-hi-err    (eq? (car (parse-worker-cli-args '("65536"))) 'error))
  (assert-true! 'port-bogus-err (eq? (car (parse-worker-cli-args '("bogus"))) 'error))
  (assert-true! 'port-float-err (eq? (car (parse-worker-cli-args '("1.5"))) 'error))
  (assert-true! 'usage-has-help (> (string-length (worker-usage-string)) 20))
  (assert-eq! 'eof-armed-zero  (worker-parent-eof-should-stop? 65 0) #t)
  (assert-eq! 'eof-armed-neg   (worker-parent-eof-should-stop? 65 -1) #t)
  (assert-eq! 'eof-armed-pos   (worker-parent-eof-should-stop? 65 1) #f)
  (assert-eq! 'eof-wrong-byte  (worker-parent-eof-should-stop? 64 0) #f)
  (assert-eq! 'eof-unarmed     (worker-parent-eof-should-stop? 0 0) #f)
  (assert-eq! 'prefetch-tight-zero  (full-rt-compute-async-prefetch-budget-mb 8704 8192 14000) 0)
  (assert-eq! 'prefetch-one-mb      (full-rt-compute-async-prefetch-budget-mb 8705 8192 14000) 1)
  (assert-eq! 'prefetch-below-zero  (full-rt-compute-async-prefetch-budget-mb 7900 8192 14000) 0)
  (assert-eq! 'prefetch-neg-file    (full-rt-compute-async-prefetch-budget-mb 16384 8192 -5) 0)
  (assert-eq! 'prefetch-clamped     (full-rt-compute-async-prefetch-budget-mb 16384 8192 14000) 7680)
  (assert-eq! 'prefetch-capped-file (full-rt-compute-async-prefetch-budget-mb 16384 8192 2380) 2380)
  (assert-eq! 'gemma-think-on  (gemma4-template-opens-thinking? #t) #t)
  (assert-eq! 'gemma-think-off (gemma4-template-opens-thinking? #f) #f)
  (assert-eq! 'qwen-think-on   (qwen4-template-opens-thinking? #t) #t)
  (assert-eq! 'qwen-think-off  (qwen4-template-opens-thinking? #f) #f)
  (emit-refute-probe! "boundary" "chat-turn-prefix-and-worker-lifecycle:longest-prefix-cli-bounds-and-prefetch-floor")

  ;; Probe 2 (Concurrency): Concurrent parent-pipe EOF completion signaling across
  ;; 8 threads verifies exact-once zero-orphan shutdown completion without races.
  (let* ((done-cmp (make-completion 'itf-eof-shutdown))
         (ths (map (lambda (i)
                     (spawn (lambda ()
                              (when (worker-parent-eof-should-stop?
                                      (if (= (modulo i 2) 0) +worker-pipe-arm-byte+ 0)
                                      0)
                                (completion-try-post! done-cmp #t)))))
                   '(0 1 2 3 4 5 6 7))))
    (for-each thread-join! ths)
    (assert-eq! 'eof-completion-posted (completion-wait! done-cmp) #t))
  (emit-refute-probe! "concurrency" "chat-turn-prefix-and-worker-lifecycle:concurrent-parent-pipe-eof-zero-orphan-completion"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))
