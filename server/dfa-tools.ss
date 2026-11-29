;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Level DFA Structured Outputs (`response_format`), OpenAI `tools` /
;;; `tool_choice` / `parallel_tool_calls`, and Zero-Leak Streaming SSE
;;; `delta.tool_calls` Runtime Glue for PR #1's Sealed 5-Route OpenAI Server.

(import :std/sync/atomic
        :std/net/http/server
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/plan-repair
        :kontinuum-serve/serve-types
        :kontinuum-serve/spec-pipeline
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler)

(export parse-dfa-and-tools-for-request
        dfa-cache-metrics
        apply-dfa-to-step-bitset!
        advance-req-dfa!
        req-dfa-meta-alist
        attach-dfa-meta!
        serve-sse-req!
        serve-sync-req!)

(def %dfa-cache-mu (make-mutex 'kont-dfa-cache))
(def %dfa-cache (make-hash-table))
(def %dfa-cache-max 64)
(def %dfa-compiled-cnt (make-atomic-fxbox 0))
(def %dfa-cache-hits-cnt (make-atomic-fxbox 0))
(def %dfa-masked-steps-cnt (make-atomic-fxbox 0))

(def (dfa-cache-metrics)
  (hash ("dfa_schemas_compiled" (atomic-fxbox-ref %dfa-compiled-cnt (memory-order acquire)))
        ("dfa_cache_hits" (atomic-fxbox-ref %dfa-cache-hits-cnt (memory-order acquire)))
        ("dfa_masked_steps" (atomic-fxbox-ref %dfa-masked-steps-cnt (memory-order acquire)))))

(def (%get-or-compile-dfa! (spec : response-format-spec))
  (let ((key (response-format-spec-key spec)))
    (mutex-lock! %dfa-cache-mu)
    (let ((hit (hash-get %dfa-cache key)))
      (if hit
        (begin
          (mutex-unlock! %dfa-cache-mu)
          (atomic-fxbox-fetch-add! %dfa-cache-hits-cnt 1 (memory-order relaxed))
          hit)
        (begin
          (mutex-unlock! %dfa-cache-mu)
          (let ((compiled (compile-response-format->c-dfa spec)))
            (atomic-fxbox-fetch-add! %dfa-compiled-cnt 1 (memory-order relaxed))
            (mutex-lock! %dfa-cache-mu)
            (let ((again (hash-get %dfa-cache key)))
              (if again
                (begin
                  (mutex-unlock! %dfa-cache-mu)
                  (c-kont-dfa-destroy compiled)
                  again)
                (begin
                  (when (fx< (hash-length %dfa-cache) %dfa-cache-max)
                    (hash-put! %dfa-cache key compiled))
                  (mutex-unlock! %dfa-cache-mu)
                  compiled)))))))))

;;; Parse OpenAI `tools`/`tool_choice`/`parallel_tool_calls` and `response_format`
;;; (plus automatic `json_lines` Byte-DFA when `plan_contract.strict_json_lines` is set).
;;; Returns `(values err-tag err-msg tool-spec rf-spec c-dfa)`.
(def (parse-dfa-and-tools-for-request obj (is-chat? : :boolean) (contract :? plan-contract))
  (let ((tools-res
         (if is-chat?
           (with-catch
             (lambda (e) (cons 'err (error-message e)))
             (lambda () (cons 'ok (parse-openai-tools-spec obj))))
           (cons 'ok #f))))
    (if (eq? (car tools-res) 'err)
      (values "invalid_tools_spec" (cdr tools-res) #f #f #f)
      (let* ((tool-spec (cdr tools-res))
             (rf-res
              (with-catch
                (lambda (e) (cons 'err (error-message e)))
                (lambda ()
                  (let* ((rf-raw (and (hash-table? obj)
                                      (hash-key? obj "response_format")
                                      (hash-ref obj "response_format")))
                         (rf0 (parse-response-format rf-raw))
                         (tc-rf (and tool-spec (tool-call-spec-dfa-rf-spec tool-spec)))
                         (jl-rf (and contract (plan-contract-strict-json-lines? contract)
                                     (make-json-lines-rf-spec)))
                         (rf (or rf0 tc-rf jl-rf))
                         (cdfa (and rf (%get-or-compile-dfa! rf))))
                    (cons 'ok (cons rf cdfa)))))))
        (if (eq? (car rf-res) 'err)
          (values "invalid_response_format" (cdr rf-res) #f #f #f)
          (values #f #f tool-spec (cadr rf-res) (cddr rf-res)))))))

(def (apply-dfa-to-step-bitset! (st : server-state) (req : gen-req) base-bs)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (and r.dfa (fx>= r.dfa-state 0))
      (let* ((V (c-kont-model-vocab-size s.model))
             (dfa-bs (c-kont-dfa-get-state-mask r.dfa s.tok V r.dfa-state)))
        (atomic-fxbox-fetch-add! %dfa-masked-steps-cnt 1 (memory-order relaxed))
        (if (and dfa-bs base-bs)
          (let ((sbs (or r.step-bitset
                         (let ((created (c-kont-bitset-create V)))
                           (set! r.step-bitset created)
                           created))))
            (c-kont-bitset-intersect sbs dfa-bs base-bs)
            sbs)
          (or dfa-bs base-bs)))
      base-bs)))

(def (advance-req-dfa! (st : server-state) (req : gen-req) (tok-id : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.dfa (fx>= r.dfa-state 0))
      (set! r.dfa-state (c-kont-dfa-step-token r.dfa s.tok r.dfa-state tok-id)))))

(def (req-dfa-meta-alist (req : gen-req))
  (using (r req :- gen-req)
    (let ((states (if r.dfa (c-kont-dfa-num-states r.dfa) 0))
          (acc? (and r.dfa (fx>= r.dfa-state 0)
                     (= (c-kont-dfa-is-accept r.dfa r.dfa-state) 1))))
      `((dfa-states . ,states)
        (dfa-accepted? . ,(if acc? #t #f))))))

(def (attach-dfa-meta! kont-meta info rf-spec)
  (when rf-spec
    (let ((st-p (assq 'dfa-states info))
          (ac-p (assq 'dfa-accepted? info)))
      (hash-put! kont-meta "structured_output"
                 (hash ("type" (symbol->string (response-format-spec-kind rf-spec)))
                       ("dfa_states" (if st-p (cdr st-p) 0))
                       ("dfa_accepted" (if (and ac-p (cdr ac-p)) #t #f))))))
  kont-meta)

(def (serve-sse-req! (st : server-state)
                     (resp : ResponseHandler)
                     (is-chat? : :boolean)
                     (req-id : :string)
                     (req : gen-req)
                     (plen : :fixnum)
                     c4-receipt
                     tool-spec
                     rf-spec)
  => :void
  (using (s st :- server-state)
    (let ((writer (begin-sse-stream! resp))
          (stream-tools? (and is-chat? tool-spec
                              (memq (tool-call-spec-mode tool-spec) '(required forced))))
          (sse-ms 0.0))
      (with-catch
        (lambda (_e)
          (req-cancel! req)
          (void))
        (lambda ()
          (let sloop ((buf-pieces '()))
            (let ((ev (req-pop-event-timeout! req 0.25)))
              (when ev
                (cond
                 ((eq? (car ev) 'timeout)
                  (write-sse-keepalive! writer)
                  (sloop buf-pieces))
                 ((eq? (car ev) 'token)
                  (if stream-tools?
                    (sloop (cons (cdr ev) buf-pieces))
                    (let ((tw0 (now-s)))
                      (write-sse-chunk! writer req-id (cdr ev))
                      (set! sse-ms (+ sse-ms (* (- (now-s) tw0) 1000.0)))
                      (sloop buf-pieces))))
                 ((eq? (car ev) 'done)
                  (let* ((info (cdr ev))
                         (reason (cdr (assq 'reason info)))
                         (text (cdr (assq 'text info)))
                         (kont-meta (attach-dfa-meta!
                                      (build-kont-response-meta info plen c4-receipt sse-ms)
                                      info rf-spec)))
                    (if stream-tools?
                      (let* ((full-text (if (and (string? text) (fx> (string-length text) 0))
                                          text
                                          (apply string-append (reverse buf-pieces))))
                             (tcalls (extract-openai-tool-calls tool-spec req-id full-text)))
                        (if tcalls
                          (write-sse-tool-call-deltas! writer req-id s.model-name tcalls kont-meta)
                          (begin
                            (when (fx> (string-length full-text) 0)
                              (write-sse-chunk! writer req-id full-text))
                            (write-sse-meta-chunk! writer req-id reason kont-meta))))
                      (write-sse-meta-chunk! writer req-id reason kont-meta))
                    (write-sse-done! writer))))))))))))

(def (serve-sync-req! (st : server-state)
                      (resp : ResponseHandler)
                      (is-chat? : :boolean)
                      (req-id : :string)
                      (req : gen-req)
                      (plen : :fixnum)
                      c4-receipt
                      tool-spec
                      rf-spec)
  => :void
  (using (s st :- server-state)
    (let wait-done ()
      (let ((ev (req-pop-event! req)))
        (cond
         ((not ev)
          (write-json-response! resp Internal-Server-Error (hash ("error" "aborted"))))
         ((eq? (car ev) 'done)
          (let* ((info (cdr ev))
                 (reason (cdr (assq 'reason info)))
                 (text (cdr (assq 'text info)))
                 (n-gen (cdr (assq 'n-gen info)))
                 (kont-meta (attach-dfa-meta!
                              (build-kont-response-meta info plen c4-receipt 0.0)
                              info rf-spec))
                 (tcalls (and is-chat? tool-spec
                              (extract-openai-tool-calls tool-spec req-id text))))
            (write-completion-response! resp is-chat? req-id s.model-name
                                        reason text plen n-gen kont-meta tcalls)))
         (else (wait-done)))))))
