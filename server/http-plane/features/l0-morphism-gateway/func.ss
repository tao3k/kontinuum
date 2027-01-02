;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/func
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Pure functional request
;;;            canonicalization, deterministic firewall, and OpenAI payload builder.

(import (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/server/wire/http-json)

(export
  l0-gateway-extract-prompt-text
  l0-gateway-canonical-key
  l0-gateway-request-flags
  l0-gateway-build-openai-payload)

(declare (block) (standard-bindings) (extended-bindings))

(def (l0-gateway-extract-prompt-text obj) => :string
  (if (not (hash-table? obj))
    ""
    (let ((p (hash-ref obj "prompt" #f)))
      (if (and (string? p) (fx> (string-length p) 0))
        (:- p :string)
        (let ((msgs (hash-ref obj "messages" #f)))
          (if (and (list? msgs) (pair? msgs))
            (:- (let lp ((xs msgs) (best ""))
                  (if (null? xs)
                    best
                    (let ((m (car xs)))
                      (if (hash-table? m)
                        (let ((c (hash-ref m "content" #f))
                              (r (hash-ref m "role" #f)))
                          (lp (cdr xs)
                              (if (and (string? c) (or (not (string? r)) (string=? r "user")))
                                c
                                best)))
                        (lp (cdr xs) best)))))
                :string)
            ""))))))

;; Zero-allocation unboxed FNV-1a fixnum key over lowercased ASCII prompt (`< 200 ns`).
(def (l0-gateway-canonical-key (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (h +fnv32-offset+))
      (if (fx>= i n)
        (fxmax 1 (fxand h #x00FFFFFFFFFFFFFF))
        (let* ((cc (char->integer (string-ref s i)))
               (lc (if (and (fx>= cc 65) (fx<= cc 90)) (fx+ cc 32) cc))
               (nx (fxand (fx* (fxxor h lc) 16777619) #x00FFFFFFFFFFFFFF)))
          (lp (fx+ i 1) nx))))))

(def (%non-empty-stop? v) => :boolean
  (cond ((string? v) (fx> (string-length v) 0))
        ((pair? v)   #t)
        (else        #f)))

;; Returns `(values det-req? no-stop-or-ban? not-bypassed-complex?)` with direct hash reads.
(def (l0-gateway-request-flags obj (contaminated? : :boolean := #f))
  (if (not (hash-table? obj))
    (values #f #f #f)
    (let* ((temp-raw (hash-ref obj "temperature" #f))
           (temp     (if (real? temp-raw) (exact->inexact temp-raw) 0.0))
           (n-raw    (hash-ref obj "n" #f))
           (n-ch     (if (fixnum? n-raw) n-raw 1))
           (sc-off?  (eq? (hash-ref obj "epistemic_short_circuit" #t) #f))
           (ban      (hash-ref obj "ban_substr" #f))
           (stp      (hash-ref obj "stop" #f))
           (complex? (or (hash-table? (hash-ref obj "context_graph" #f))
                         (hash-table? (hash-ref obj "decision_request" #f))
                         (hash-table? (hash-ref obj "causal_context" #f))
                         (hash-table? (hash-ref obj "inference_program" #f))
                         (hash-table? (hash-ref obj "rlvr_rollout" #f))
                         (hash-table? (hash-ref obj "response_format" #f))
                         (pair? (hash-ref obj "tools" #f))))
           (det?     (and (fl<= temp 0.0)
                          (fx= n-ch 1)
                          (not sc-off?)
                          (not complex?)))
           (nsb?     (and (not (and (string? ban) (fx> (string-length ban) 0)))
                          (not (%non-empty-stop? stp)))))
      (values det? nsb? (not contaminated?)))))

(def (l0-gateway-build-openai-payload
       (req-id : :string) (model-name : :string) (is-chat? : :boolean)
       (answer-text : :string) (motif-kind : :symbol)
       (cache-hit? : :boolean) (dred-ep : :fixnum) (plast-ep : :fixnum)
       (latency-ns : :fixnum)
       provenance: (prov : :symbol := 'local-symbolic-distiller))
  (let ((choice
          (if is-chat?
            (hash ("index" 0)
                  ("message" (hash ("role" "assistant") ("content" answer-text)))
                  ("finish_reason" "stop"))
            (hash ("index" 0)
                  ("text" answer-text)
                  ("finish_reason" "stop")))))
    (hash ("id" req-id)
          ("object" (if is-chat? "chat.completion" "text_completion"))
          ("created" (now-epoch-s))
          ("model" model-name)
          ("choices" (list choice))
          ("usage" (hash ("prompt_tokens" 0)
                         ("completion_tokens" 0)
                         ("total_tokens" 0)))
          ("kontinuum"
           (hash ("epistemic_short_circuit" #t)
                 ("tier" "l0-morphism-tlb")
                 ("motif_kind" (symbol->string motif-kind))
                 ("provenance" (symbol->string prov))
                 ("cache_hit" cache-hit?)
                 ("gpu_invoked" #f)
                 ("gpu_wave_dispatches" 0)
                 ("dred_epoch" dred-ep)
                 ("plasticity_epoch" plast-ep)
                 ("latency_ns" latency-ns))))))
