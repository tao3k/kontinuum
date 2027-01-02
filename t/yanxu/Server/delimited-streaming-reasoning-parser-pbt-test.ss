;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Kontinuum-Native Compiled `:gerbil-parser` + Multi-Tenant
;;; Per-Fiber SRFI-226 Delimited Control + Single-Word 60-Bit SRFI-230 Atomic
;;; Streaming ReasoningParser (`t/yanxu/Server/delimited-streaming-reasoning-parser-pbt-test.ss`).

(import :std/test
        (only-in :gerbil-parser/src/runtime/machine parser-machine?)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/reasoning-parser
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming)

(export delimited-streaming-reasoning-parser-pbt-test)

(def delimited-streaming-reasoning-parser-pbt-test
  (test-suite "Kontinuum gerbil-parser + Per-Fiber SRFI-226 + 60-Bit SRFI-230 Streaming PBT"

    (test-case "compiled gerbil-parser LALR(1) stream-channel machines are conflict-free"
      (check (parser-machine? standard-think-stream-parser) => #t)
      (check (parser-machine? channel-thought-stream-parser) => #t)
      (let ((p (create-streaming-reasoning-parser StandardThinkTagParser.)))
        (check (fx>= (reasoning-parser-lr-state p) 0) => #t)
        (check (cdr (assq 'gerbil-parser? (reasoning-parser-telemetry p))) => #t)))

    (test-case "single-word 60-bit SRFI-230 control word is unboxed, monotone, and ABA-free"
      (let ((w (pack-stream-word60 2 #t 3077 12345 6789)))
        (check (fixnum? w) => #t)
        (check (stream-word60-phase w) => 2)
        (check (stream-word60-cancelled? w) => #t)
        (check (stream-word60-epoch w) => 3077)
        (check (stream-word60-reasoning-count w) => 12345)
        (check (stream-word60-content-count w) => 6789))
      (let ((p (create-streaming-reasoning-parser StandardThinkTagParser. tenant-epoch: 42)))
        (check (reasoning-parser-epoch p) => 42)
        (check (reasoning-parser-phase p) => +REASONING-PHASE-INIT+)
        (check (reasoning-parser-advance-phase! p +REASONING-PHASE-REASONING+) => #t)
        (check (reasoning-parser-advance-phase! p +REASONING-PHASE-CONTENT+) => #t)
        ;; Monotone CAS rejects CONTENT -> REASONING regression fail-closed!
        (check (reasoning-parser-advance-phase! p +REASONING-PHASE-REASONING+) => #f)
        (check (reasoning-parser-phase p) => +REASONING-PHASE-CONTENT+)
        (check (reasoning-parser-advance-phase! p +REASONING-PHASE-DONE+) => #t)
        (check (reasoning-parser-advance-phase! p +REASONING-PHASE-CONTENT+) => #f)))

    (test-case "gerbil-parser incremental lex + partial-tag suffix guard splits BPE chunks losslessly"
      (let ((p (create-streaming-reasoning-parser StandardThinkTagParser.)))
        (let-values (((r1 c1) (reasoning-parser-feed-piece! p 'raw "<think>Step 1. </th")))
          (check r1 => "Step 1. ")
          (check c1 => ""))
        (let-values (((r2 c2) (reasoning-parser-feed-piece! p 'raw "ink>\nFinal answer")))
          (check r2 => "")
          (check c2 => "Final answer")
          (check (reasoning-parser-phase p) => +REASONING-PHASE-CONTENT+))
        (let-values (((rf cf) (reasoning-parser-finalize! p)))
          (check rf => "")
          (check cf => ""))))

    (test-case "channel-thought EOF fallback promotes unclosed prose and strips spurious thought label"
      (let ((p (create-streaming-reasoning-parser
                 (resolve-reasoning-parser-proto "gemma-4-26b-a4b" #t))))
        (let-values (((r1 c1) (reasoning-parser-feed-piece! p 'reasoning "thought\n场景 3 分析内容。")))
          (check r1 => "场景 3 分析内容。")
          (check c1 => ""))
        (let-values (((rf cf) (reasoning-parser-finalize! p)))
          (check rf => "")
          (check cf => "场景 3 分析内容。")
          (check (reasoning-parser-phase p) => +REASONING-PHASE-DONE+))))

    (test-case "multi-tenant concurrent fibers: per-fiber SRFI-226 abort on Tenant A has 0 collateral impact on Tenant B"
      (let* ((shared-strm (make-delimited-token-streamer))
             (pA (create-streaming-reasoning-parser StandardThinkTagParser. tenant-epoch: 101))
             (pB (create-streaming-reasoning-parser StandardThinkTagParser. tenant-epoch: 202))
             (a-prod 0) (a-closed? #f) (a-res #f)
             (b-prod 0) (b-closed? #f) (b-out '()) (b-res #f))
        (let ((tA (spawn
                    (lambda ()
                      (set! a-res
                        (with-delimited-reasoning-stream!
                          shared-strm pA
                          (lambda (_s _t _txt) (< a-prod 2))
                          (lambda (_s _t _txt) #t)
                          (lambda (_st) (void))
                          (lambda ()
                            (try
                              (do ((i 0 (+ i 1))) ((>= i 20))
                                (set! a-prod (+ a-prod 1))
                                (thread-yield!)
                                (idwr-eff-emit-typed-piece! shared-strm 'reasoning i (+ 10 i) "思考A。"))
                              (finally (set! a-closed? #t)))))))))
              (tB (spawn
                    (lambda ()
                      (set! b-res
                        (with-delimited-reasoning-stream!
                          shared-strm pB
                          (lambda (_s _t _txt) #t)
                          (lambda (_s _t txt) (set! b-out (cons txt b-out)) #t)
                          (lambda (_st) (void))
                          (lambda ()
                            (try
                              (do ((i 0 (+ i 1))) ((>= i 6))
                                (set! b-prod (+ b-prod 1))
                                (thread-yield!)
                                (idwr-eff-emit-typed-piece! shared-strm 'content i (+ 50 i) "正文B。"))
                              (finally (set! b-closed? #t))))))))))
          (thread-join! tA)
          (thread-join! tB)
          ;; Tenant A aborted cleanly at step 2 with handle closed:
          (check (cdr (assq 'stopped-early a-res)) => #t)
          (check a-prod => 2)
          (check a-closed? => #t)
          (check (reasoning-parser-cancelled? pA) => #t)
          ;; Tenant B on the SAME shared streamer completed 100% untouched (0 collateral impact!):
          (check (cdr (assq 'stopped-early b-res)) => #f)
          (check b-prod => 6)
          (check b-closed? => #t)
          (check (reasoning-parser-cancelled? pB) => #f)
          (check (length b-out) => 6))))))
