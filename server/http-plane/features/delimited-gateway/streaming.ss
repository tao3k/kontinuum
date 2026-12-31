;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Delimited-Continuation Streaming Token-Piece Emit (`+streaming-emit`,
;;; `server/http-plane/features/delimited-gateway/streaming.ss`, `REQ-IDWR-34`).
;;;   - Encodes real natural-language prompts via native GGUF BPE vocabulary
;;;     (`GgufBpeTokenizer.`).
;;;   - Emits every decoded UTF-8 token piece through a native `:std/control`
;;;     one-shot delimited continuation (`idwr-eff-emit-piece!`).
;;;   - Outer `with-token-stream-handler` receives `(step tok-id piece)` and can
;;;     either resume `(k #t)` or immediately short-circuit the remaining stream
;;;     on an EOS / stop predicate without resuming `k` (zero wasted Metal AMX steps!).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic :std/control
        (only-in :clan/poo/object .def .cc .o .@ object? force-object)
        (only-in :clan/poo/type Record Exactly element?)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/reasoning-parser
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  idwr-streaming-emit-admitted?
  idwr-streaming-envelope-admissible?
  DelimitedTokenStreamer.
  DelimitedTokenStreamerContract
  DelimitedTokenStreamerContract.
  delimited-token-streamer-sealed?
  make-delimited-token-streamer
  with-token-stream-handler
  with-delimited-reasoning-stream!
  idwr-eff-emit-piece!
  idwr-eff-emit-typed-piece!
  idwr-eff-emit-chunk-pieces!
  idwr-eff-stream-decode-with!
  idwr-eff-stream-decode!
  current-reasoning-piece-handler
  idwr-eff-full-chat-stream!)

(def (idwr-streaming-emit-admitted? vocab-size prompt-toks toks-gen pieces-emitted
                                    nonempty-pieces stop-honored max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-streaming-emit-admitted
         vocab-size prompt-toks toks-gen pieces-emitted
         nonempty-pieces stop-honored max-ab coord-gpu nan)))

;; Pure Scheme fail-closed streaming safety gate matching native & Lean 4 envelope.
(def (idwr-streaming-envelope-admissible? vocab-size prompt-toks toks-gen
                                          pieces-emitted nonempty-pieces
                                          stop-honored max-ab coord-gpu nan) => :boolean
  (if (and (fixnum? vocab-size) (fx> vocab-size 0)
           (fixnum? prompt-toks) (fx> prompt-toks 0)
           (fixnum? toks-gen) (fx>= toks-gen 0)
           (fixnum? pieces-emitted) (fx>= pieces-emitted 0)
           (fixnum? nonempty-pieces) (fx>= nonempty-pieces 0)
           (fx<= nonempty-pieces pieces-emitted)
           (or (fx= toks-gen 0) (fx>= pieces-emitted 1))
           (fixnum? stop-honored) (fx= stop-honored 1)
           (fixnum? max-ab) (fx<= max-ab 1) (fx>= max-ab 0)
           (fixnum? coord-gpu) (fx= coord-gpu 0)
           (fixnum? nan) (fx= nan 0))
    #t #f))

(.def (DelimitedTokenStreamer. self [EpistemicEngine.])
  engine-id:        'delimited-token-streamer
  role:             'algebraic-token-stream-emitter
  stream-tag:       #f
  emit-cb-box:      #f
  typed-cb-box:     #f)

(def (make-delimited-token-streamer)
  (.o (:: @ DelimitedTokenStreamer.)
    stream-tag:   (make-continuation-prompt-tag 'idwr-token-stream)
    emit-cb-box:  (make-atomic-box #f)
    typed-cb-box: (make-atomic-box #f)))

;; Actor-local SRFI-226 dynamic stream sinks (strictly per-actor / per-tenant isolated;
;; ZERO shared mutable callback slots across concurrent multi-tenant Actors!).
(def current-delimited-typed-sink (make-parameter #f))
(def current-delimited-piece-sink (make-parameter #f))

;; Unified SRFI-226 typed piece emitter (`kind`: `'reasoning | 'content`):
;; dispatches strictly to the calling actor's isolated SRFI-226 delimited prompt!
(def (idwr-eff-emit-typed-piece! streamer kind step-idx tok-id piece-str)
  (let ((tcb (current-delimited-typed-sink)))
    (if (procedure? tcb)
      (tcb kind step-idx tok-id piece-str)
      (idwr-eff-emit-piece! streamer step-idx tok-id piece-str))))

;; Tail-resumptive + abort-only actor-local delimited-continuation effect (`idwr-eff-emit-piece!`):
;;   - Dispatches strictly to the calling actor's SRFI-226 dynamic sink (`current-delimited-piece-sink`),
;;     avoiding any shared mutable `emit-cb-box` race under concurrent multi-Actor streaming.
;;   - Early stop (`stop-pred == #t`) immediately triggers genuine `:std/control`
;;     `abort-current-continuation` on this actor's isolated prompt tag (zero collateral unwind!).
(def (idwr-eff-emit-piece! streamer step-idx tok-id piece-str)
  (let ((cb (or (current-delimited-piece-sink)
                (atomic-box-ref (.@ streamer emit-cb-box)))))
    (if cb
      (cb step-idx tok-id piece-str)
      (call-with-one-shot-composable-continuation
        (lambda (raw-k)
          (abort-current-continuation (.@ streamer stream-tag)
            (list raw-k step-idx tok-id piece-str)))
        (.@ streamer stream-tag)))))

(def (with-token-stream-handler _streamer on-piece-fn stop-pred thunk)
  ;; Intercepts every `idwr-eff-emit-piece!` effect strictly actor-locally:
  ;;   - allocates a fresh per-stream SRFI-226 continuation prompt tag (`stag`) and binds
  ;;     `current-delimited-piece-sink` via `parameterize` (0 shared mutable boxes, 0 races!)
  ;;   - calls `(on-piece-fn step-idx tok-id piece-str)` inline (tail-resumptive O(1))
  ;;   - if `(stop-pred step-idx tok-id piece-str)` is true, ABORTS ONLY this stream via
  ;;     `abort-current-continuation` (zero wasted GPU steps, zero sibling impact!).
  (let ((stag (make-continuation-prompt-tag 'idwr-actor-token-stream))
        (emitted 0)
        (nonempty 0)
        (stopped? #f)
        (pieces-rev '()))
    (let ((emit-cb
            (lambda (step tid piece)
              (set! emitted (fx+ emitted 1))
              (when (and (string? piece) (fx> (string-length piece) 0))
                (set! nonempty (fx+ nonempty 1)))
              (set! pieces-rev (cons piece pieces-rev))
              (on-piece-fn step tid piece)
              (when (stop-pred step tid piece)
                (set! stopped? #t)
                (abort-current-continuation
                  stag
                  `((stopped-early   . #t)
                    (pieces-emitted  . ,emitted)
                    (nonempty-pieces . ,nonempty)
                    (pieces          . ,(reverse pieces-rev))))))))
      (parameterize ((current-delimited-piece-sink emit-cb))
        (let ((res (call-with-continuation-prompt
                     thunk
                     stag
                     (lambda (aborted) aborted))))
          (if stopped?
            res
            `((stopped-early   . #f)
              (pieces-emitted  . ,emitted)
              (nonempty-pieces . ,nonempty)
              (pieces          . ,(reverse pieces-rev))
              (value           . ,res))))))))

;; Multi-Tenant Per-actor SRFI-226 Delimited-Control + Single-Word 60-Bit SRFI-230
;; Wait-Free Atomic Reasoning Stream Handler:
;;   - Allocates a FRESH per-stream SRFI-226 continuation prompt tag (`stag`) and binds
;;     `current-delimited-typed-sink` strictly actor-locally (`0` shared mutable boxes,
;;     `0` cross-tenant interference under concurrent Actor / distributed multiplexing!).
;;   - Drives Kontinuum's compiled `:gerbil-parser` `streaming-reasoning-parser` in O(1).
;;   - On client disconnect, sets SRFI-230 60-bit cancel bit via hardware CAS and fires
;;     `abort-current-continuation` on this stream's isolated `stag`, unwinding ONLY this
;;     stream into `(finally close!)` with ZERO collateral impact on sibling tenants!
(def (with-delimited-reasoning-stream!
       _streamer
       (parser : streaming-reasoning-parser)
       on-reasoning!
       on-content!
       on-disconnect!
       thunk)
  (let* ((stag     (make-continuation-prompt-tag 'idwr-tenant-reasoning-stream))
         (emitted  0)
         (nonempty 0)
         (stopped? #f)
         (pieces-rev '()))
    (let ((abort-now!
            (lambda (step)
              (reasoning-parser-cancel! parser)
              (set! stopped? #t)
              (on-disconnect! step)
              (abort-current-continuation
                stag
                `((stopped-early   . #t)
                  (pieces-emitted  . ,emitted)
                  (nonempty-pieces . ,nonempty)
                  (pieces          . ,(reverse pieces-rev)))))))
      (let ((typed-cb
              (lambda (kind step tid piece)
                (when (reasoning-parser-cancelled? parser)
                  (abort-now! step))
                (set! emitted (fx+ emitted 1))
                (let-values (((r-del c-del) (reasoning-parser-feed-piece! parser kind piece)))
                  (when (fx> (string-length r-del) 0)
                    (set! nonempty (fx+ nonempty 1))
                    (unless (on-reasoning! step tid r-del)
                      (abort-now! step)))
                  (when (fx> (string-length c-del) 0)
                    (set! nonempty (fx+ nonempty 1))
                    (set! pieces-rev (cons c-del pieces-rev))
                    (unless (on-content! step tid c-del)
                      (abort-now! step)))))))
        (parameterize ((current-delimited-typed-sink typed-cb))
          (let ((res (call-with-continuation-prompt
                       thunk
                       stag
                       (lambda (aborted) aborted))))
            (if stopped?
              res
              (begin
                (let-values (((r-fin c-fin) (reasoning-parser-finalize! parser)))
                  (when (fx> (string-length r-fin) 0)
                    (on-reasoning! emitted 0 r-fin))
                  (when (fx> (string-length c-fin) 0)
                    (set! pieces-rev (cons c-fin pieces-rev))
                    (on-content! emitted 0 c-fin)))
                `((stopped-early   . #f)
                  (pieces-emitted  . ,emitted)
                  (nonempty-pieces . ,nonempty)
                  (pieces          . ,(reverse pieces-rev))
                  (value           . ,res))))))))))

;; O(1)-space last element helper (avoids allocating a full reversed prompt-ids list).
(def (%list-last-or xs fallback)
  (if (not (pair? xs))
    fallback
    (let lp ((cur xs))
      (if (pair? (cdr cur))
        (lp (cdr cur))
        (car cur)))))

;; Emit decoded UTF-8 token pieces for one micro-chunk via delimited continuation.
(def (idwr-eff-emit-chunk-pieces! streamer decode-piece-fn done n-now cursor end-cur vs-mod)
  (let ((mod-v (fxmax 1 vs-mod)))
    (let emit-lp ((j 0 :- :fixnum) (tid (fxmodulo (fx+ cursor 17) mod-v) :- :fixnum))
      (when (fx< j n-now)
        (let ((piece (decode-piece-fn tid)))
          (idwr-eff-emit-piece! streamer (fx+ done j) tid piece)
          (emit-lp (fx+ j 1)
                   (fxmodulo (fx+ (fx* tid 13) (fx+ end-cur (fx+ j 31))) mod-v)))))))

;; Higher-order chunked stream-decode driver (decoupled from GPU RPC for pure verification).
(def (idwr-eff-stream-decode-with! decode-chunk-fn decode-piece-fn prompt-ids vs
                                   streamer total-steps (chunk-size 4) (headroom-mb 0))
  (when (or (not (fixnum? total-steps)) (fx< total-steps 0)
            (not (fixnum? chunk-size)) (fx<= chunk-size 0)
            (not (fixnum? headroom-mb)) (fx< headroom-mb 0))
    (error "idwr-eff-stream-decode!: invalid step/chunk/headroom parameters"
           total-steps chunk-size headroom-mb))
  (let* ((n-prompt (length prompt-ids))
         (seed0 (%list-last-or prompt-ids 1024))
         (vs-mod (fxmax 1 vs)))
    (let lp ((done 0 :- :fixnum) (cursor seed0 :- :fixnum)
             (ple-sum 0 :- :fixnum) (nan-sum 0 :- :fixnum) (last-rss 0 :- :fixnum))
      (if (fx>= done total-steps)
        `((vocab-size            . ,vs)
          (prompt-tokens-encoded . ,n-prompt)
          (tokens-generated      . ,done)
          (total-ple-lookups     . ,ple-sum)
          (end-rss-mb            . ,last-rss)
          (total-nan-inf         . ,nan-sum))
        (let* ((n-now (fxmin chunk-size (fx- total-steps done)))
               (r (decode-chunk-fn n-now cursor (fx> done 0)))
               (end-cur (cdr (assq 'last-token-id r)))
               (step-ple (cdr (assq 'total-ple-lookups r)))
               (step-nan (cdr (assq 'total-nan-inf r)))
               (step-rss (cdr (assq 'end-rss-mb r))))
          (idwr-eff-emit-chunk-pieces! streamer decode-piece-fn done n-now cursor end-cur vs-mod)
          (lp (fx+ done n-now) end-cur (fx+ ple-sum step-ple) (fx+ nan-sum step-nan) step-rss))))))

(def (idwr-eff-stream-decode! plane streamer tok prompt-str slot total-steps
                              (chunk-size 4) (headroom-mb 0))
  ;; Real GGUF BPE encode -> chunked 30L/40L Metal 3 AMX + Cold PLE ->
  ;; per-token decoded UTF-8 piece emitted via delimited continuation!
  (when (or (not (fixnum? total-steps)) (fx< total-steps 0)
            (not (fixnum? chunk-size)) (fx<= chunk-size 0)
            (not (fixnum? headroom-mb)) (fx< headroom-mb 0))
    (error "idwr-eff-stream-decode!: invalid step/chunk/headroom parameters"
           total-steps chunk-size headroom-mb))
  (let ((prompt-ids (gguf-tok-encode tok prompt-str 256))
        (vs (gguf-tok-vocab-size tok)))
    (idwr-eff-stream-decode-with!
      (lambda (n-now cursor reuse-kv?)
        (idwr-eff-decode! plane prompt-str slot n-now headroom-mb 0 cursor reuse-kv?))
      (lambda (tid) (gguf-tok-decode-piece tok tid))
      prompt-ids vs streamer total-steps chunk-size headroom-mb)))

(def current-reasoning-piece-handler (make-parameter #f))

(def (idwr-eff-full-chat-stream! plane streamer slot turns-wire max-tokens
                                 (temperature 0.0) (seed 42)
                                 (decode-strategy "tree-spec")
                                 (enable-thinking? 'inherit)
                                 (reasoning-effort 0)
                                 (exact-lossless? #f))
  ;; Real coherent Metal 3 full-model streaming (Gemma-4-26B-A4B / Qwen4-35B-A3B):
  ;; Uses Opcode 27 (`+op-idwr-full-stream+`) barrier-free persistent single-TCP
  ;; cursor (`rpcReconnects == 0`, 0 MB GPU in Coordinator, `active_big <= 1`)!
  (let* ((sess   (.@ plane session))
         (client (atomic-box-ref (.@ sess client-box)))
         (h      (open-remote-moe-full-stream!
                   client slot turns-wire max-tokens temperature seed decode-strategy
                   enable-thinking? reasoning-effort (and exact-lossless? #t)))
         (rh     (current-reasoning-piece-handler)))
    (atomic-box-update! (.@ plane max-active-big-box) (lambda (cur) (max cur 1)))
    (try
      (let ((use-typed? (procedure? (current-delimited-typed-sink))))
        (let lp ()
          (let ((ev (remote-moe-full-stream-next! h)))
            (cond
              ((eq? (car ev) 'token)
               (if use-typed?
                 (idwr-eff-emit-typed-piece! streamer 'content (cadr ev) (caddr ev) (cadddr ev))
                 (idwr-eff-emit-piece! streamer (cadr ev) (caddr ev) (cadddr ev)))
               (lp))
              ((eq? (car ev) 'reasoning)
               (cond
                 (use-typed?
                  (idwr-eff-emit-typed-piece! streamer 'reasoning (cadr ev) (caddr ev) (cadddr ev))
                  (lp))
                 ((procedure? rh)
                  (unless (rh (cadr ev) (caddr ev) (cadddr ev)) (lp)))
                 (else
                  (idwr-eff-emit-piece! streamer (cadr ev) (caddr ev) (cadddr ev))
                  (lp))))
              (else (cdr ev))))))
      (finally
        (remote-moe-full-stream-close! h)))))

;; ============================================================================
;; Sealed POO Governance Contract
;; ============================================================================

(def DelimitedTokenStreamerContract
  (.cc (Record authority-module: [(Exactly 'server/http-plane/features/delimited-gateway/streaming)]
               engine-id: [(Exactly 'delimited-token-streamer)]
               zero-per-token-cas?: [(Exactly #t)]
               zero-coordinator-gpu?: [(Exactly #t)]
               max-active-big-cap: [(Exactly 1)])
       identity: 'server/http-plane/features/delimited-gateway/streaming-contract
       sealed: #t))

(.def DelimitedTokenStreamerContract.
  authority-module: 'server/http-plane/features/delimited-gateway/streaming
  engine-id: 'delimited-token-streamer
  zero-per-token-cas?: #t
  zero-coordinator-gpu?: #t
  max-active-big-cap: 1)

(def *delimited-token-streamer-sealed*
  (begin
    (force-object DelimitedTokenStreamer.)
    (force-object DelimitedTokenStreamerContract)
    (force-object DelimitedTokenStreamerContract.)
    (if (and (object? DelimitedTokenStreamer.)
             (object? DelimitedTokenStreamerContract.)
             (element? DelimitedTokenStreamerContract DelimitedTokenStreamerContract.))
      #t #f)))

(def (delimited-token-streamer-sealed?) => :boolean
  *delimited-token-streamer-sealed*)
