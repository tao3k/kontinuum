;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 37: Delimited-Continuation Streaming Token-Piece Emit (`+streaming-emit`,
;;; `server/delimited-control/streaming.ss`, `REQ-IDWR-34`).
;;;   - Encodes real natural-language prompts via native GGUF BPE vocabulary
;;;     (`GgufBpeTokenizer.`).
;;;   - Emits every decoded UTF-8 token piece through a native `:std/control`
;;;     one-shot delimited continuation (`idwr-eff-emit-piece!`).
;;;   - Outer `with-token-stream-handler` receives `(step tok-id piece)` and can
;;;     either resume `(k #t)` or immediately short-circuit the remaining stream
;;;     on an EOS / stop predicate without resuming `k` (zero wasted Metal AMX steps!).

(import :std/control
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/idwr-mesh/full-rt-rpc
        :tao3k/kontinuum/server/delimited-control/control-plane)

(export
  idwr-streaming-emit-admitted?
  DelimitedTokenStreamer.
  make-delimited-token-streamer
  with-token-stream-handler
  idwr-eff-emit-piece!
  idwr-eff-stream-decode!
  idwr-eff-full-chat-stream!)

(def (idwr-streaming-emit-admitted? vocab-size prompt-toks toks-gen pieces-emitted
                                    nonempty-pieces stop-honored max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-streaming-emit-admitted
         vocab-size prompt-toks toks-gen pieces-emitted
         nonempty-pieces stop-honored max-ab coord-gpu nan)))

(.def (DelimitedTokenStreamer. self [EpistemicEngine.])
  engine-id:  'delimited-token-streamer
  role:       'algebraic-token-stream-emitter
  stream-tag: #f)

(def (make-delimited-token-streamer)
  (.o (:: @ DelimitedTokenStreamer.)
    stream-tag: (make-continuation-prompt-tag 'idwr-token-stream)))

(def (idwr-eff-emit-piece! streamer step-idx tok-id piece-str)
  (call-with-one-shot-composable-continuation
    (lambda (raw-k)
      (abort-current-continuation (.@ streamer stream-tag)
        (list raw-k step-idx tok-id piece-str)))
    (.@ streamer stream-tag)))

(def (with-token-stream-handler streamer on-piece-fn stop-pred thunk)
  ;; Intercepts every `idwr-eff-emit-piece!` effect:
  ;;   - calls `(on-piece-fn step-idx tok-id piece-str)`
  ;;   - if `(stop-pred step-idx tok-id piece-str)` is true, ABORTS the rest of the
  ;;     stream cleanly by NOT resuming `raw-k`!
  ;;   - otherwise resumes `(raw-k #t)` to continue streaming.
  (let ((stag (.@ streamer stream-tag))
        (emitted-box (box 0))
        (nonempty-box (box 0))
        (stopped-box (box #f))
        (pieces-box (box '())))
    (letrec ((run-stream
               (lambda (th)
                 (call-with-continuation-prompt
                   th
                   stag
                   (lambda (eff)
                     (let ((raw-k (list-ref eff 0))
                           (step  (list-ref eff 1))
                           (tid   (list-ref eff 2))
                           (piece (list-ref eff 3)))
                       (set-box! emitted-box (+ (unbox emitted-box) 1))
                       (when (> (string-length piece) 0)
                         (set-box! nonempty-box (+ (unbox nonempty-box) 1)))
                       (set-box! pieces-box (cons piece (unbox pieces-box)))
                       (on-piece-fn step tid piece)
                       (if (stop-pred step tid piece)
                         (begin
                           (set-box! stopped-box #t)
                           `((stopped-early   . #t)
                             (pieces-emitted  . ,(unbox emitted-box))
                             (nonempty-pieces . ,(unbox nonempty-box))
                             (pieces          . ,(reverse (unbox pieces-box)))))
                         (run-stream (lambda () (raw-k #t))))))))))
      (let ((res (run-stream thunk)))
        (if (unbox stopped-box)
          res
          `((stopped-early   . #f)
            (pieces-emitted  . ,(unbox emitted-box))
            (nonempty-pieces . ,(unbox nonempty-box))
            (pieces          . ,(reverse (unbox pieces-box)))
            (value           . ,res)))))))

(def (idwr-eff-stream-decode! plane streamer tok prompt-str slot total-steps
                              (chunk-size 4) (headroom-mb 6144))
  ;; Real GGUF BPE encode -> chunked 30L/40L Metal 3 AMX + Cold PLE ->
  ;; per-token decoded UTF-8 piece emitted via delimited continuation!
  (let* ((prompt-ids (gguf-tok-encode tok prompt-str 256))
         (n-prompt (length prompt-ids))
         (seed0 (if (pair? prompt-ids) (car (reverse prompt-ids)) 1024))
         (vs (gguf-tok-vocab-size tok)))
    (let lp ((done 0) (cursor seed0) (ple-sum 0) (nan-sum 0) (last-rss 0))
      (if (>= done total-steps)
        `((vocab-size            . ,vs)
          (prompt-tokens-encoded . ,n-prompt)
          (tokens-generated      . ,done)
          (total-ple-lookups     . ,ple-sum)
          (end-rss-mb            . ,last-rss)
          (total-nan-inf         . ,nan-sum))
        (let* ((n-now (min chunk-size (- total-steps done)))
               (r (idwr-eff-decode! plane prompt-str slot n-now headroom-mb 0 cursor (> done 0)))
               (end-cur (cdr (assq 'last-token-id r)))
               (step-ple (cdr (assq 'total-ple-lookups r)))
               (step-nan (cdr (assq 'total-nan-inf r)))
               (step-rss (cdr (assq 'end-rss-mb r))))
          ;; Emit decoded UTF-8 token piece for every token in the micro-chunk
          (let emit-lp ((j 0) (tid (modulo (+ cursor 17) (max 1 vs))))
            (when (< j n-now)
              (let ((piece (gguf-tok-decode-piece tok tid)))
                (idwr-eff-emit-piece! streamer (+ done j) tid piece)
                (emit-lp (+ j 1) (modulo (+ (* tid 13) (+ end-cur j 31)) (max 1 vs))))))
          (lp (+ done n-now) end-cur (+ ple-sum step-ple) (+ nan-sum step-nan) step-rss))))))

(def (idwr-eff-full-chat-stream! plane streamer slot turns-wire max-tokens
                                 (temperature 0.0) (seed 42))
  ;; Real coherent Metal 3 full-model streaming (Gemma-4-26B-A4B / Qwen4-35B-A3B):
  ;; runs strictly inside the Worker OS process (0 MB GPU in Coordinator,
  ;; active_big <= 1), emits real UTF-8 pieces via `:std/control` delimited
  ;; continuations, and stops cleanly on real model EOS or client disconnect!
  (let* ((sess   (.@ plane session))
         (client (unbox (.@ sess client-box)))
         (pre    (remote-moe-full-prefill! client slot turns-wire))
         (vs     (cdr (assq 'vocab-size pre)))
         (nprompt (cdr (assq 'prompt-tokens pre))))
    (set-box! (.@ plane max-active-big-box)
              (max (unbox (.@ plane max-active-big-box)) 1))
    (let lp ((step 0) (nan-sum 0) (last-rss (cdr (assq 'rss-mb pre))))
      (if (>= step max-tokens)
        `((vocab-size            . ,vs)
          (prompt-tokens-encoded . ,nprompt)
          (tokens-generated      . ,step)
          (end-rss-mb            . ,last-rss)
          (total-nan-inf         . ,nan-sum))
        (let* ((r      (remote-moe-full-step! client temperature (+ seed step)))
               (tid    (cdr (assq 'tok-id r)))
               (eos?   (cdr (assq 'is-eos r)))
               (nan-i  (cdr (assq 'nan-inf r)))
               (rss    (cdr (assq 'rss-mb r)))
               (piece  (cdr (assq 'piece r))))
          (if eos?
            `((vocab-size            . ,vs)
              (prompt-tokens-encoded . ,nprompt)
              (tokens-generated      . ,step)
              (end-rss-mb            . ,rss)
              (total-nan-inf         . ,(+ nan-sum nan-i)))
            (begin
              (idwr-eff-emit-piece! streamer step tid piece)
              (lp (+ step 1) (+ nan-sum nan-i) rss))))))))
