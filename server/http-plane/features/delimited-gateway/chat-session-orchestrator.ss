;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Inference Chat Session Orchestrator (`server/http-plane/features/delimited-gateway/chat-session-orchestrator.ss`).
;;;
;;; Owns ALL non-HTTP inference session responsibilities cleanly decoupled from HTTP/SSE transport:
;;;   - Worker OS process liveness & transparent pre-first-byte SIGKILL self-healing;
;;;   - OpenAI/vLLM `reasoning_effort` & `enable_thinking` normalization;
;;;   - Stratum Graph turns-wire compilation + DRED fact revocation;
;;;   - Dynamic-config model slot resolution + Epistemic Collapse (ECC) tier planning & observation;
;;;   - Commit-barrier execution, disconnect token-savings accounting, and acceleration telemetry capture.
;;;
;;; Keeps `http-sse.ss` strictly a pure HTTP/1.1 + OpenAI SSE wire transport adapter.

(import (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-command-line host-process-handle-status)
        (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :clan/poo/object .@)
        :std/sync/atomic
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/features/http-sse/objects
                 delimited-http-warm-remote-model!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/reasoning-parser
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/stratum-graph-wire
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/epistemic-collapse-gateway
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-take!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
                 ect-encode-effort-wire))

(export
  (struct-out chat-session-plan)
  chat-session-ensure-worker-alive!
  chat-session-valid-messages?
  chat-session-parse-reasoning-effort
  chat-session-resolve-effort-wire
  chat-session-resolve-exact-lossless?
  chat-session-resolve-thinking-flag
  chat-session-prepare-chat-request!
  chat-session-waterfill-request?
  chat-session-handle-waterfill!
  chat-session-try-l0-short-circuit!
  chat-session-revoke-world-epoch!
  chat-session-execute-nonstream!
  chat-session-execute-stream!
  chat-session-warm-model!
  chat-session-park!)

(defstruct chat-session-plan
  ((turns-wire   : :string)
   (slot         : :fixnum)
   (model-id     : :string)
   (ecc-tier     : :symbol)
   (eff-strategy : :string)
   (ecc-mode     : :string)
   (ecc-meta     : :t))
  transparent: #t
  final: #t)

;; Pre-first-byte OS SIGKILL self-healing guard for worker RPC liveness:
;; Probes Worker socket (with one immediate retry for accept startup races); if dead,
;; closes parent stdin pipe BEFORE reaping and cold-boots a fresh Worker PID.
(def (chat-session-ensure-worker-alive! gw (on-fault! (lambda (_e) (void))))
  (let* ((sess   (.@ gw session))
         (eng    (.@ gw search-eng))
         (client (atomic-box-ref (.@ sess client-box)))
         (probe! (lambda ()
                   (and client
                        (with-catch (lambda (e) (on-fault! e) #f)
                          (lambda () (pair? (remote-moe-stats client)))))))
         (alive? (or (probe!) (probe!))))
    (unless alive?
      (let ((old-proc (atomic-box-take! (.@ sess proc-box)))
            (new-port (atomic-box-update/old! (.@ eng next-port-box) (lambda (cur) (+ cur 1)))))
        (when old-proc
          (with-catch on-fault! (lambda () (host-port-close! old-proc)))
          (with-catch on-fault! (lambda () (host-process-handle-status old-proc))))
        (atomic-box-take! (.@ sess client-box))
        (session-open-worker! sess (car (host-process-command-line)) new-port)
        (atomic-box-update! (.@ eng crashes-recovered-box) (lambda (cur) (+ cur 1)))
        (atomic-box-set! (.@ eng resumed-ok-box) 1)))))

(def (chat-session-valid-messages? req) => :boolean
  (if (not (hash-key? req "messages"))
    #t
    (let ((msgs (hash-get req "messages")))
      (if (and (list? msgs)
               (let lp ((xs msgs))
                 (cond
                  ((null? xs) #t)
                  ((hash-table? (car xs))
                   (let ((r (rc-opt-string (car xs) "role" "user"))
                         (c (rc-opt-string (car xs) "content" "")))
                     (if (rc-any-invalid? (list r c))
                       #f
                       (lp (cdr xs)))))
                  (else #f))))
        #t
        #f))))

;; Parse OpenAI / vLLM standard `reasoning_effort`
;; (`none`/`off` -> -1 disable thinking; `low`=1, `medium`=2, `high`=3, default=0).
(def (chat-session-parse-reasoning-effort req ctk) => :fixnum
  (let* ((raw (or (and (hash-table? req) (hash-get req "reasoning_effort"))
                  (and (hash-table? ctk) (hash-get ctk "reasoning_effort"))))
         (s   (if (string? raw) (string-downcase raw) "")))
    (cond
      ((or (string=? s "none") (string=? s "off")) -1)
      ((string=? s "low")    1)
      ((string=? s "medium") 2)
      ((string=? s "high")   3)
      (else                  0))))

;; Encode OpenAI `reasoning_effort` + optional explicit `max_thinking_tokens` / `thinking_budget`
;; into the disjoint RPC effort wire word (`0..3` symbolic, `16..16384` explicit token budget; TG-4).
(def (chat-session-resolve-effort-wire req ctk (effort-r : :fixnum)) => :fixnum
  (if (fx< effort-r 0)
    0
    (let* ((raw (or (and (hash-table? req) (hash-get req "max_thinking_tokens"))
                    (and (hash-table? req) (hash-get req "thinking_budget"))
                    (and (hash-table? ctk) (hash-get ctk "max_thinking_tokens"))
                    (and (hash-table? ctk) (hash-get ctk "thinking_budget"))))
           (eb  (if (and (fixnum? raw) (fx>= (:- raw :fixnum) 16))
                  (:- raw :fixnum)
                  0)))
      (ect-encode-effort-wire effort-r eb))))

;; Resolve OpenAI / Kontinuum `thinking_mode` (`"exact-lossless"` / `"exact_lossless"` -> `#t`)
;; OR explicit `"epistemic_short_circuit": false` (disables premature `ThinkTrap` short-circuiting!).
(def (chat-session-resolve-exact-lossless? req ctk) => :boolean
  (let* ((raw (or (and (hash-table? req) (hash-get req "thinking_mode"))
                  (and (hash-table? req) (hash-get req "thinking-mode"))
                  (and (hash-table? ctk) (hash-get ctk "thinking_mode"))
                  (and (hash-table? ctk) (hash-get ctk "thinking-mode"))))
         (esc (and (hash-table? req) (hash-key? req "epistemic_short_circuit")
                   (eq? (hash-get req "epistemic_short_circuit") #f)))
         (s   (cond ((string? raw) (string-downcase raw))
                    ((symbol? raw) (string-downcase (symbol->string raw)))
                    (else ""))))
    (or esc
        (string=? s "exact-lossless")
        (string=? s "exact_lossless"))))

(def (chat-session-resolve-thinking-flag gw req ctk (effort-r : :fixnum))
  (let ((def-th (delimited-gateway-enable-thinking-default gw)))
    (cond
      ((fx= effort-r -1) #f)
      ((and (hash-table? ctk) (hash-key? ctk "thinking"))
       (rc-opt-bool ctk "thinking" def-th))
      ((and (hash-table? ctk) (hash-key? ctk "enable_thinking"))
       (rc-opt-bool ctk "enable_thinking" def-th))
      ((and (hash-table? req) (hash-key? req "enable_thinking"))
       (rc-opt-bool req "enable_thinking" def-th))
      (else def-th))))

(def (chat-session-prepare-chat-request! gw req body m-str strategy temp)
  (let-values (((sg-ok? turns-wire dred-ids sg-err sg-detail)
                (idwr-compile-request-turns-wire-with-defeats! req body)))
    (when (pair? dred-ids)
      (idwr-ecc-revoke-fact-ids! dred-ids)
      (l0gw.delimited-gateway-l0-revoke-dred!))
    (if (not sg-ok?)
      (values #f sg-err sg-detail #f)
      (let-values (((_is-compact? slot model-id)
                    (delimited-gateway-resolve-model-slot gw m-str body))
                   ((ecc-ok? ecc-tier eff-strategy ecc-mode ecc-meta ecc-err ecc-det)
                    (idwr-ecc-extract-request-plan req strategy temp)))
        (if (not ecc-ok?)
          (values #f ecc-err ecc-det #f)
          (values #t "" ""
                  (make-chat-session-plan turns-wire slot model-id ecc-tier eff-strategy ecc-mode ecc-meta)))))))

(def (chat-session-waterfill-request? req) => :boolean
  (if (idwr-ecc-waterfill-request? req) #t #f))

(def (chat-session-handle-waterfill! gw conn req (plan : chat-session-plan)
                                     with-admission! send-json! on-fault!)
  (idwr-ecc-handle-waterfill-request!
    conn req (chat-session-plan-model-id plan)
    (lambda (p-wire p-strat)
      (with-admission! gw
        (lambda ()
          (chat-session-ensure-worker-alive! gw on-fault!)
          (let* ((ps (make-atomic-box '()))
                 (rs (with-token-stream-handler (.@ gw streamer)
                       (lambda (_s _t pc) (atomic-box-update! ps (lambda (c) (cons pc c))))
                       (lambda (_s _t _p) #f)
                       (lambda ()
                         (idwr-eff-full-chat-stream!
                           (.@ gw plane) (.@ gw streamer)
                           (chat-session-plan-slot plan) p-wire 16 0.0 42 p-strat #f))))
                 (vl (let ((p (assq 'value rs))) (and p (cdr p))))
                 (g  (lambda (k d) (let ((p (and (list? vl) (assq k vl)))) (if p (cdr p) d)))))
            (values (apply string-append (reverse (atomic-box-ref ps)))
                    (g 'draft-proposed 0) (g 'draft-accepted 0) (g 'waves 0))))))
    send-json!))

(def (chat-session-try-l0-short-circuit! conn req (plan : chat-session-plan)
                                         temp think? stream?
                                         send-json! send-sse-json! send-sse-done! send-sse-delta!)
  (or (l0gw.try-delimited-gateway-l0-short-circuit!
        conn req
        (chat-session-plan-model-id plan)
        temp stream?
        send-json! send-sse-json! send-sse-done! send-sse-delta!)
      (idwr-ecc-try-l0-short-circuit!
        conn req
        (chat-session-plan-turns-wire plan)
        (chat-session-plan-slot plan)
        (chat-session-plan-model-id plan)
        temp think? stream?
        (chat-session-plan-ecc-mode plan)
        send-json! send-sse-json! send-sse-done! send-sse-delta!)))

(def (chat-session-revoke-world-epoch!) => :void
  (idwr-ecc-revoke-world-epoch!)
  (l0gw.delimited-gateway-l0-revoke-dred!)
  (void))

;; Execute a non-streaming chat completion and return the OpenAI response payload hash.
(def (chat-session-execute-nonstream! gw req (plan : chat-session-plan)
                                      max-toks temp think? effort-w on-fault!
                                      exact-lossless?: (exact-lossless? : :boolean := #f))
  (l0gw.delimited-gateway-l0-record-gpu-dispatch!)
  (chat-session-ensure-worker-alive! gw on-fault!)
  (let* ((plane     (.@ gw plane))
         (strm      (.@ gw streamer))
         (slot      (chat-session-plan-slot plan))
         (turns-w   (chat-session-plan-turns-wire plan))
         (model-id  (chat-session-plan-model-id plan))
         (strategy  (chat-session-plan-eff-strategy plan))
         (ecc-tier  (chat-session-plan-ecc-tier plan))
         (ecc-mode  (chat-session-plan-ecc-mode plan))
         (ecc-meta  (chat-session-plan-ecc-meta plan))
         (eff-el?   (or exact-lossless?
                        (chat-session-resolve-exact-lossless?
                          req (and (hash-table? req) (hash-get req "chat_template_kwargs")))))
         (pieces    (make-atomic-box '()))
         (r-pcs     (make-atomic-box '()))
         (_res
           (parameterize ((current-reasoning-piece-handler
                            (lambda (_step _tid piece)
                              (atomic-box-update! r-pcs (lambda (cur) (cons piece cur)))
                              #f)))
             (with-token-stream-handler
               strm
               (lambda (_step _tid piece)
                 (atomic-box-update! pieces (lambda (cur) (cons piece cur))))
               (lambda (_step _tid _piece) #f)
               (lambda ()
                 (idwr-eff-full-chat-stream! plane strm slot turns-w max-toks temp 42 strategy think? effort-w eff-el?)))))
         (text   (apply string-append (reverse (atomic-box-ref pieces))))
         (r-txt  (apply string-append (reverse (atomic-box-ref r-pcs))))
         (ntoks  (+ (length (atomic-box-ref pieces)) (length (atomic-box-ref r-pcs))))
         (val    (let ((p (assq 'value _res))) (and p (cdr p))))
         (gv     (lambda (k d) (let ((p (and (list? val) (assq k val)))) (if p (cdr p) d))))
         (ptoks  (gv 'prompt-tokens-encoded 0))
         (csav   (fxmin ptoks (fxmax 0 (gv 'cached-prompt-tokens 0))))
         (ctoks  (gv 'tokens-generated ntoks))
         (wvs    (gv 'waves 0))
         (dprop  (gv 'draft-proposed 0))
         (dacc   (gv 'draft-accepted 0))
         (atau   (gv 'avg-tau 0.0))
         (esc?   (and (or (eq? ecc-tier 'tier-one-oopp-nodecode) (eq? ecc-tier 'tier-two-mimo-dark-slot))
                      (fx> wvs 0)))
         (fr     (if (or (eq? (gv 'finish-reason 'stop) 'length) (>= ctoks max-toks))
                   "length"
                   "stop"))
         (ccode  (inexact->exact (round (* atau 100.0))))
         (lsav   (fxquotient (fxmax 0 ccode) 1000))
         (dres?  (fx= (fxmodulo (fxmodulo (fxmax 0 ccode) 1000) 100) 10))
         (accel  (gv 'acceleration #f))
         (max-ab (atomic-box-ref (.@ plane max-active-big-box))))
    (when (hash-table? accel)
      (atomic-box-set! (.@ gw last-accel-telem-atomic) accel (memory-order release))
      (l0gw.delimited-gateway-sync-worker-accel-trim! accel))
    (l0gw.delimited-gateway-record-decoded-tokens! ctoks (fx* ctoks 64))
    (idwr-ecc-record-tier-outcome! ecc-tier wvs ecc-meta esc? ccode)
    (idwr-ecc-observe-completion! req turns-w slot temp think? ecc-mode text fr esc?)
    (let ((msg-h (if (fx> (string-length r-txt) 0)
                   (hash ("role" "assistant")
                         ("reasoning_content" r-txt)
                         ("content" text))
                   (hash ("role" "assistant")
                         ("content" text)))))
      (hash ("id" "chatcmpl-kont")
            ("object" "chat.completion")
            ("created" (now-epoch-s))
            ("model" model-id)
            ("choices" (list (hash ("index" 0)
                                   ("message" msg-h)
                                   ("finish_reason" fr))))
            ("usage" (hash ("prompt_tokens" ptoks)
                           ("completion_tokens" ctoks)
                           ("total_tokens" (+ ptoks ctoks))
                           ("prompt_tokens_details" (hash ("cached_tokens" csav)))))
            ("decode_telemetry"
             (hash ("strategy" strategy)
                   ("waves" wvs)
                   ("draft_proposed" dprop)
                   ("draft_accepted" dacc)
                   ("avg_tau" atau)
                   ("worker_decode_ms" (gv 'elapsed-ms 0))
                   ("worker_rss_mb" (gv 'end-rss-mb 0))))
            ("epistemic_collapse"
             (hash ("tier" (if esc? "tier4-plas-wavefront" (symbol->string ecc-tier)))
                   ("gpu_decode_waves" wvs)
                   ("fano_escalated" esc?)
                   ("winner_prob_bp" dprop)
                   ("margin_bp" dacc)
                   ("depth_layers_saved" lsav)
                   ("zero_recompute_resumed" dres?)
                   ("world_epoch" (idwr-ecc-world-epoch))))
            ("active_big_max" max-ab)))))

;; Execute a streaming chat completion with pure transport callbacks.
;; Returns `(values prompt-toks comp-toks finish-reason)` when stream ends cleanly,
;; or delegates runtime errors to `on-error!`.
(def (chat-session-execute-stream! gw req (plan : chat-session-plan)
                                   max-toks temp think? effort-w
                                   on-reasoning! on-content! is-disconnected? on-error! on-fault!
                                   exact-lossless?: (exact-lossless? : :boolean := #f))
  (l0gw.delimited-gateway-l0-record-gpu-dispatch!)
  (chat-session-ensure-worker-alive! gw on-fault!)
  (let* ((plane      (.@ gw plane))
         (strm       (.@ gw streamer))
         (slot       (chat-session-plan-slot plan))
         (turns-w    (chat-session-plan-turns-wire plan))
         (strategy   (chat-session-plan-eff-strategy plan))
         (ecc-tier   (chat-session-plan-ecc-tier plan))
         (ecc-mode   (chat-session-plan-ecc-mode plan))
         (ecc-meta   (chat-session-plan-ecc-meta plan))
         (eff-el?    (or exact-lossless?
                         (chat-session-resolve-exact-lossless?
                           req (and (hash-table? req) (hash-get req "chat_template_kwargs")))))
         (sent-cnt   (make-atomic-box 0))
         (prompt-cnt (make-atomic-box 0))
         (cached-cnt (make-atomic-box 0))
         (comp-cnt   (make-atomic-box 0))
         (waves-cnt  (make-atomic-box 0))
         (pieces-rev (make-atomic-box '()))
         (fin-rsn    (make-atomic-box "stop"))
         (record-disconn!
           (lambda (step)
             (let ((sent-n (max 1 step))
                   (delta  (max 0 (- max-toks (+ step 1)))))
               (delimited-gateway-counter-add! (.@ gw disconnect-aborts-atomic) 1)
               (delimited-gateway-counter-add! (.@ gw tokens-saved-atomic) delta)
               (delimited-gateway-counter-set! (.@ gw last-disconn-sent-atomic) sent-n)))))
    (delimited-gateway-counter-set! (.@ gw barrier-armed-atomic) 1)
    (let* ((rparser (create-streaming-reasoning-parser
                      (resolve-reasoning-parser-proto (chat-session-plan-model-id plan) (and think? #t))))
           (sres
            (with-catch
              (lambda (e) (on-error! e) #f)
              (lambda ()
                (with-idwr-commit-barrier
                  (lambda ()
                    (with-delimited-reasoning-stream!
                      strm
                      rparser
                      (lambda (_step _tid piece)
                        (if (is-disconnected?)
                          #f
                          (begin
                            (atomic-box-update! sent-cnt (lambda (cur) (+ cur 1)))
                            (on-reasoning! piece))))
                      (lambda (_step _tid piece)
                        (if (is-disconnected?)
                          #f
                          (begin
                            (atomic-box-update! sent-cnt (lambda (cur) (+ cur 1)))
                            (atomic-box-update! pieces-rev (lambda (cur) (cons piece cur)))
                            (on-content! piece))))
                      (lambda (step) (record-disconn! step))
                      (lambda ()
                        (idwr-eff-full-chat-stream!
                          plane strm slot turns-w max-toks temp 42 strategy think? effort-w eff-el?)))))))))
      (let* ((val (and (list? sres) (let ((p (assq 'value sres))) (and p (cdr p)))))
             (acc (and (list? val) (let ((p (assq 'acceleration val))) (and p (cdr p)))))
             (ptk (and (list? val) (let ((p (assq 'prompt-tokens-encoded val))) (and p (cdr p)))))
             (cpk (and (list? val) (let ((p (assq 'cached-prompt-tokens val))) (and p (cdr p)))))
             (ctk (and (list? val) (let ((p (assq 'tokens-generated val))) (and p (cdr p)))))
             (wvc (and (list? val) (let ((p (assq 'waves val))) (and p (cdr p)))))
             (wfr (and (list? val) (let ((p (assq 'finish-reason val))) (and p (cdr p))))))
        (when (fixnum? ptk) (atomic-box-set! prompt-cnt ptk))
        (when (fixnum? cpk)
          (let ((pcur (atomic-box-ref prompt-cnt)))
            (atomic-box-set! cached-cnt (fxmin pcur (fxmax 0 cpk)))))
        (when (fixnum? ctk) (atomic-box-set! comp-cnt ctk))
        (when (fixnum? wvc) (atomic-box-set! waves-cnt wvc))
        (when (hash-table? acc)
          (atomic-box-set! (.@ gw last-accel-telem-atomic) acc (memory-order release))
          (l0gw.delimited-gateway-sync-worker-accel-trim! acc))
        (when (or (eq? wfr 'length) (>= (max (atomic-box-ref sent-cnt) (atomic-box-ref comp-cnt)) max-toks))
          (atomic-box-set! fin-rsn "length")))
      (let ((em-tot (max (atomic-box-ref sent-cnt) (atomic-box-ref comp-cnt))))
        (l0gw.delimited-gateway-record-decoded-tokens! em-tot (fx* em-tot 64)))
      (unless (is-disconnected?)
        (let* ((wvs  (atomic-box-ref waves-cnt))
               (esc? (and (or (eq? ecc-tier 'tier-one-oopp-nodecode) (eq? ecc-tier 'tier-two-mimo-dark-slot))
                          (fx> wvs 0)))
               (txt  (apply string-append (reverse (atomic-box-ref pieces-rev)))))
          (idwr-ecc-record-tier-outcome! ecc-tier wvs ecc-meta esc?)
          (idwr-ecc-observe-completion! req turns-w slot temp think? ecc-mode txt (atomic-box-ref fin-rsn) esc?)))
      (values (atomic-box-ref prompt-cnt)
              (max (atomic-box-ref sent-cnt) (atomic-box-ref comp-cnt))
              (atomic-box-ref fin-rsn)
              (atomic-box-ref cached-cnt)))))

(def (chat-session-warm-model! gw slot model-id on-fault! async?: (async? #f))
  (chat-session-ensure-worker-alive! gw on-fault!)
  (let* ((client (atomic-box-ref (.@ (.@ gw session) client-box)))
         (res    (delimited-http-warm-remote-model! client slot async?: async?))
         (ph-p   (assq 'warm-phase res))
         (phase  (if ph-p (cdr ph-p) 4))
         (status (cond ((fx= phase 4) "warm")
                       ((fx= phase 3) "yielded")
                       (else "warming"))))
    (hash ("status" status)
          ("model" model-id)
          ("slot" (cdr (assq 'active-slot res)))
          ("vocab_size" (cdr (assq 'vocab-size res)))
          ("warm_ms" (cdr (assq 'warm-ms res)))
          ("warm_phase" phase)
          ("async" (and async? #t))
          ("worker_rss_mb" (cdr (assq 'rss-mb res))))))

(def (chat-session-park! gw)
  (let ((pl (.@ gw plane)))
    (with-idwr-control-plane pl
      (lambda () (idwr-eff-tool-suspend! pl (lambda () 'parked))))
    (hash ("parked" #t)
          ("active_big" 0)
          ("worker_rss_mb" (atomic-box-ref (.@ pl tool-park-rss-box))))))
