;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production `Server.HttpPlane` OpenAI `/v1/chat/completions` Streaming
;;; SSE/JSON Serving Adapter for `(inference-engine +cuda)` Continuous
;;; Multi-Session Batching (`runtime/inference-engine/features/cuda/openai-serve-adapter.ss`).
;;;
;;; Consumes `./paged-emmu-kv.ss` and `./multisess-batch-serve.ss` via `prefix-in`,
;;; enforces `DRed` monotonic epoch admission, streams OpenAI SSE frames live per
;;; superwave, retires completed requests mid-batch, and releases COW pages cleanly.

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (prefix-in "./paged-emmu-kv.ss" pg.)
        (prefix-in "./multisess-batch-serve.ss" ms.))

(export (struct-out cuda-openai-req)
        (struct-out cuda-openai-resp)
        cuda-openai-json-escape
        cuda-openai-format-sse-chunk
        cuda-openai-format-completion-json
        cuda-openai-serve-batch!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-openai-req
  (req-id model tenant-id dred-epoch first-tok max-tokens
   emuu-layout on-sse-chunk!)
  transparent: #t final: #t)

(defstruct cuda-openai-resp
  (req-id model tenant-id accepted? finish-reason
   prompt-tokens completion-tokens token-ids text sse-chunks json-body)
  transparent: #t final: #t)

(def (cuda-openai-json-escape (s : :string)) => :string
  (let ((out (open-output-string)) (n (string-length s)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (cond ((char=? ch #\") (display "\\\"" out))
                ((char=? ch #\\) (display "\\\\" out))
                ((char=? ch #\newline) (display "\\n" out))
                ((char=? ch #\return) (display "\\r" out))
                ((char=? ch #\tab) (display "\\t" out))
                (else (write-char ch out))))
        (lp (fx+ i 1))))
    (get-output-string out)))

(def (cuda-openai-format-sse-chunk (req-id : :string) (model : :string)
                                   (content : :string) finish-reason: (fin : :t := #f)) => :string
  (if (eq? fin 'done)
    "data: [DONE]\n\n"
    (string-append
      "data: {\"id\":\"" (cuda-openai-json-escape req-id)
      "\",\"object\":\"chat.completion.chunk\",\"model\":\"" (cuda-openai-json-escape model)
      "\",\"choices\":[{\"index\":0,\"delta\":"
      (if fin "{}" (string-append "{\"content\":\"" (cuda-openai-json-escape content) "\"}"))
      ",\"finish_reason\":" (if fin (string-append "\"" (cuda-openai-json-escape fin) "\"") "null")
      "}]}\n\n")))

(def (cuda-openai-format-completion-json (req-id : :string) (model : :string) (text : :string)
                                         (prompt-toks : :fixnum) (comp-toks : :fixnum)
                                         (cached-toks : :fixnum) (kv-saved : :integer)
                                         finish-reason: (fin : :string := "length")) => :string
  (string-append
    "{\"id\":\"" (cuda-openai-json-escape req-id)
    "\",\"object\":\"chat.completion\",\"model\":\"" (cuda-openai-json-escape model)
    "\",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\""
    (cuda-openai-json-escape text) "\"},\"finish_reason\":\"" (cuda-openai-json-escape fin)
    "\"}],\"usage\":{\"prompt_tokens\":" (number->string prompt-toks)
    ",\"completion_tokens\":" (number->string comp-toks)
    ",\"total_tokens\":" (number->string (fx+ prompt-toks comp-toks))
    ",\"prefix_cached_tokens\":" (number->string cached-toks)
    ",\"kv_blit_bytes_saved\":" (number->string kv-saved) "}}"))

(def (cuda-openai-serve-batch! (mctx : ms.cuda-multisess-ctx) (pfx-seq : pg.cuda-paged-seq)
                               (reqs : :list) (tok->piece : :procedure)
                               use-graph?: (use-graph? : :boolean := #t))
  (let* ((pfx-len (pg.cuda-paged-seq-seq-len pfx-seq))
         (n-reqs  (length reqs))
         (resps   (make-vector n-reqs #f))
         (active  '())
         (t0      (host-clock-now-s)))
    ;; 1. Admit each request via `EMMU-KV` COW Fork + `DRed` Epoch Firewall (`0` KV copy!)
    (let lp ((rs reqs) (idx 0) (gsl 0))
      (when (pair? rs)
        (let* ((r  (car rs))
               (sq (and (fx< gsl (ms.cuda-multisess-ctx-max-sessions mctx))
                        (ms.cuda-multisess-fork-session!
                          mctx pfx-seq gsl seq-id: (fx+ idx 1)
                          tenant-id: (cuda-openai-req-tenant-id r)
                          dred-epoch: (cuda-openai-req-dred-epoch r)))))
          (if (not sq)
            (vector-set! resps idx
              (make-cuda-openai-resp
                (cuda-openai-req-req-id r) (cuda-openai-req-model r) (cuda-openai-req-tenant-id r)
                #f "dred_epoch_rejected" pfx-len 0 '() "" '()
                (cuda-openai-format-completion-json
                  (cuda-openai-req-req-id r) (cuda-openai-req-model r) "" pfx-len 0 0 0 finish-reason: "dred_epoch_rejected")))
            (begin
              (when (cuda-openai-req-emuu-layout r)
                (pg.cuda-paged-seq-sync-emmu-layout! sq (cuda-openai-req-emuu-layout r) pfx-len))
              (set! active (cons (vector idx r sq (cuda-openai-req-first-tok r) '() '()) active))
              (set! gsl (fx+ gsl 1)))))
        (lp (cdr rs) (fx+ idx 1) gsl)))
    ;; 2. True Continuous Batching Loop (retires completed requests mid-batch!)
    (let clp ((act (reverse active)))
      (when (pair? act)
        (let* ((seqs (map (lambda (e) (vector-ref e 2)) act))
               (toks (map (lambda (e) (vector-ref e 3)) act)))
          (let-values (((pt _pv) (ms.cuda-multisess-step-wave! mctx seqs toks use-graph?: use-graph?)))
            (let ((next-act '()))
              (let ulp ((es act) (i 0))
                (when (pair? es)
                  (let* ((e   (car es)) (idx (vector-ref e 0)) (r (vector-ref e 1))
                         (sq  (vector-ref e 2)) (ntok (vector-ref pt i))
                         (pc  (tok->piece ntok))
                         (chk (cuda-openai-format-sse-chunk (cuda-openai-req-req-id r) (cuda-openai-req-model r) pc))
                         (cb  (cuda-openai-req-on-sse-chunk! r)))
                    (when cb (cb chk))
                    (vector-set! e 3 ntok)
                    (vector-set! e 4 (cons ntok (vector-ref e 4)))
                    (vector-set! e 5 (cons chk (vector-ref e 5)))
                    (if (fx>= (length (vector-ref e 4)) (cuda-openai-req-max-tokens r))
                      (let* ((tids (reverse (vector-ref e 4)))
                             (finc (cuda-openai-format-sse-chunk (cuda-openai-req-req-id r) (cuda-openai-req-model r) "" finish-reason: "length"))
                             (donc (cuda-openai-format-sse-chunk (cuda-openai-req-req-id r) (cuda-openai-req-model r) "" finish-reason: 'done))
                             (chks (reverse (cons donc (cons finc (vector-ref e 5)))))
                             (txt  (apply string-append (map tok->piece tids)))
                             (kv-s (pg.cuda-paged-kv-pool-kv-blit-bytes-saved (ms.cuda-multisess-ctx-kv-pool mctx))))
                        (when cb (cb finc) (cb donc))
                        (pg.cuda-paged-seq-release! sq)
                        (vector-set! resps idx
                          (make-cuda-openai-resp
                            (cuda-openai-req-req-id r) (cuda-openai-req-model r) (cuda-openai-req-tenant-id r)
                            #t "length" pfx-len (length tids) tids txt chks
                            (cuda-openai-format-completion-json
                              (cuda-openai-req-req-id r) (cuda-openai-req-model r) txt pfx-len (length tids) pfx-len kv-s))))
                      (set! next-act (cons e next-act))))
                  (ulp (cdr es) (fx+ i 1))))
              (clp (reverse next-act)))))))
    (let* ((wall (max 1e-6 (- (host-clock-now-s) t0)))
           (kvp  (ms.cuda-multisess-ctx-kv-pool mctx)))
      (values (vector->list resps) wall (pg.cuda-paged-pool-telemetry kvp)))))
