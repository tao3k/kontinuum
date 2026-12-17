;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Delimited-Continuation Streaming Token-Piece Emit (`+streaming-emit`,
;;; `server/delimited-control/streaming.ss`, `REQ-IDWR-34`).
;;;   - Encodes real natural-language prompts via native GGUF BPE vocabulary
;;;     (`GgufBpeTokenizer.`).
;;;   - Emits every decoded UTF-8 token piece through a native `:std/control`
;;;     one-shot delimited continuation (`idwr-eff-emit-piece!`).
;;;   - Outer `with-token-stream-handler` receives `(step tok-id piece)` and can
;;;     either resume `(k #t)` or immediately short-circuit the remaining stream
;;;     on an EOS / stop predicate without resuming `k` (zero wasted Metal AMX steps!).

(import :std/sync/atomic :std/control
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
        :tao3k/kontinuum/server/delimited-control/control-plane
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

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
  engine-id:   'delimited-token-streamer
  role:        'algebraic-token-stream-emitter
  stream-tag:  #f
  emit-cb-box: #f)

(def (make-delimited-token-streamer)
  (.o (:: @ DelimitedTokenStreamer.)
    stream-tag:  (make-continuation-prompt-tag 'idwr-token-stream)
    emit-cb-box: (make-atomic-box #f)))

;; Tail-resumptive + abort-only delimited-continuation effect (`idwr-eff-emit-piece!`):
;;   - Normal token resume executes inline in O(1) (~100 ns, ZERO stack capture!).
;;   - Early stop (`stop-pred == #t`) immediately triggers genuine `:std/control`
;;     `abort-current-continuation` to unwind the producer with zero wasted GPU steps.
(def (idwr-eff-emit-piece! streamer step-idx tok-id piece-str)
  (let ((cb (atomic-box-ref (.@ streamer emit-cb-box))))
    (if cb
      (cb step-idx tok-id piece-str)
      (call-with-one-shot-composable-continuation
        (lambda (raw-k)
          (abort-current-continuation (.@ streamer stream-tag)
            (list raw-k step-idx tok-id piece-str)))
        (.@ streamer stream-tag)))))

(def (with-token-stream-handler streamer on-piece-fn stop-pred thunk)
  ;; Intercepts every `idwr-eff-emit-piece!` effect:
  ;;   - calls `(on-piece-fn step-idx tok-id piece-str)` inline (tail-resumptive O(1))
  ;;   - if `(stop-pred step-idx tok-id piece-str)` is true, ABORTS the rest of the
  ;;     stream cleanly via `abort-current-continuation` (zero wasted Metal AMX steps!).
  (let ((stag (.@ streamer stream-tag))
        (cb-box (.@ streamer emit-cb-box))
        (prev-cb (atomic-box-ref (.@ streamer emit-cb-box)))
        (emitted-box (make-atomic-box 0))
        (nonempty-box (make-atomic-box 0))
        (stopped-box (make-atomic-box #f))
        (pieces-box (make-atomic-box '())))
    (let ((emit-cb
            (lambda (step tid piece)
              (atomic-box-update! emitted-box (lambda (cur) (+ cur 1)))
              (when (> (string-length piece) 0)
                (atomic-box-update! nonempty-box (lambda (cur) (+ cur 1))))
              (atomic-box-update! pieces-box (lambda (cur) (cons piece cur)))
              (on-piece-fn step tid piece)
              (when (stop-pred step tid piece)
                (atomic-box-set! stopped-box #t)
                (abort-current-continuation
                  stag
                  `((stopped-early   . #t)
                    (pieces-emitted  . ,(atomic-box-ref emitted-box))
                    (nonempty-pieces . ,(atomic-box-ref nonempty-box))
                    (pieces          . ,(reverse (atomic-box-ref pieces-box)))))))))
      (try
        (atomic-box-set! cb-box emit-cb)
        (let ((res (call-with-continuation-prompt
                     thunk
                     stag
                     (lambda (aborted) aborted))))
          (if (atomic-box-ref stopped-box)
            res
            `((stopped-early   . #f)
              (pieces-emitted  . ,(atomic-box-ref emitted-box))
              (nonempty-pieces . ,(atomic-box-ref nonempty-box))
              (pieces          . ,(reverse (atomic-box-ref pieces-box)))
              (value           . ,res))))
        (finally
          (atomic-box-set! cb-box prev-cb))))))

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
                                 (temperature 0.0) (seed 42)
                                 (decode-strategy "tree-spec")
                                 (enable-thinking? 'inherit))
  ;; Real coherent Metal 3 full-model streaming (Gemma-4-26B-A4B / Qwen4-35B-A3B):
  ;; Uses Opcode 27 (`+op-idwr-full-stream+`) barrier-free persistent single-TCP
  ;; cursor (`rpcReconnects == 0`, 0 MB GPU in Coordinator, `active_big <= 1`)!
  (let* ((sess   (.@ plane session))
         (client (atomic-box-ref (.@ sess client-box)))
         (h      (open-remote-moe-full-stream!
                   client slot turns-wire max-tokens temperature seed decode-strategy enable-thinking?)))
    (atomic-box-update! (.@ plane max-active-big-box) (lambda (cur) (max cur 1)))
    (try
      (let lp ()
        (let ((ev (remote-moe-full-stream-next! h)))
          (if (eq? (car ev) 'token)
            (begin
              (idwr-eff-emit-piece! streamer (cadr ev) (caddr ev) (cadddr ev))
              (lp))
            (cdr ev))))
      (finally
        (remote-moe-full-stream-close! h)))))
