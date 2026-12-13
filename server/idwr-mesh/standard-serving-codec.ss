;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StandardServingCodec
;;;
;;; Pure path parsing, RFC 8594 deprecation headers, OpenAI Responses JSON
;;; envelope builders, model-family canonicalization, sleep-level parsing, and
;;; fail-closed payload & response-ID firewall for the Standard Serving
;;; Protocol. Pure-Scheme, ZERO C/FFI, ZERO raw mutexes.

(export +standard-max-output-tokens+
        +standard-max-prompt-bytes+
        +standard-max-id-length+
        +standard-max-cache-key-length+
        standard-alist-ref
        standard-extract-req-path
        standard-default-model-id
        standard-model-family
        standard-canonical-model
        standard-extract-response-input
        standard-openai-error-hash
        standard-parse-sleep-level
        standard-deprecation-headers
        standard-build-openai-response-hash
        standard-protocol-valid-response-id?
        standard-protocol-valid-cache-key?
        standard-protocol-validate-response-request)

(import (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-serve-default-model-id)
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router)

(declare (block) (standard-bindings) (extended-bindings))

(def +standard-max-output-tokens+ 32768)
(def +standard-max-prompt-bytes+ 262144)
(def +standard-max-id-length+ 128)
(def +standard-max-cache-key-length+ 256)

(def (standard-alist-ref a k dflt)
  (let ((p (and (list? a) (assoc k a))))
    (if p (cdr p) dflt)))

(def (standard-extract-req-path rl)
  (let* ((s1 (http-str-find-sub rl " " 0))
         (p0 (if s1 (fx+ s1 1) 0))
         (s2 (or (http-str-find-sub rl " " p0) (string-length rl)))
         (q  (http-str-find-sub rl "?" p0))
         (en (if (and q (fx< q s2)) q s2)))
    (substring rl p0 en)))

;; Resolve active default model identifier lock-free from the mounted POO
;; `ModelCatalog` dynamic config snapshot.
(def (standard-default-model-id)
  (let ((mid (active-serve-default-model-id "")))
    (if (and (string? mid) (fx> (string-length mid) 0))
      mid
      "qwen4-35b-a3b")))

(def (standard-model-family s)
  (if (and (string? s) (http-str-find-sub (string-downcase s) "gemma" 0))
    "gemma"
    "qwen"))

;; Preserve explicit custom model profile identifiers; expand short family aliases
;; and resolve empty/missing requests dynamically from the active POO catalog.
(def (standard-canonical-model s)
  (cond
   ((or (not (string? s)) (fx= (string-length s) 0))
    (standard-default-model-id))
   ((string=? (string-downcase s) "gemma") "gemma-4-26b-a4b")
   ((string=? (string-downcase s) "qwen")  "qwen4-35b-a3b")
   (else s)))

(def (standard-extract-response-input obj)
  (let ((inp (and (hash-table? obj) (hash-get obj "input"))))
    (cond
     ((and (string? inp) (fx> (string-length inp) 0)) inp)
     ((pair? inp)
      (let lp ((xs inp) (last-s #f))
        (if (null? xs)
          (or last-s (http-json-extract-last-content obj "Kontinuum standard serving."))
          (let* ((it (car xs))
                 (c  (cond
                      ((string? it) it)
                      ((hash-table? it)
                       (let ((cv (hash-get it "content")))
                         (cond
                          ((string? cv) cv)
                          ((pair? cv)
                           (let ((first-c (car cv)))
                             (and (hash-table? first-c) (hash-get first-c "text"))))
                          (else (hash-get it "text")))))
                      (else #f))))
            (lp (cdr xs) (if (and (string? c) (fx> (string-length c) 0)) c last-s))))))
     (else (http-json-extract-last-content obj "Kontinuum standard serving.")))))

(def (standard-openai-error-hash typ code msg)
  (list->hash-table
    `(("error" . ,(list->hash-table
                    `(("type"    . ,typ)
                      ("code"    . ,code)
                      ("message" . ,msg)))))))

(def (standard-parse-sleep-level rl obj)
  (let ((bl (and (hash-table? obj) (hash-get obj "level"))))
    (if (and (integer? bl) (exact? bl) (>= bl 1) (<= bl 2))
      bl
      (http-rl-query-param-int rl "level" 1 1 2))))

;; RFC 8594 deprecation headers attached automatically to exact deprecated `/v1/8d/*` routes.
(def (standard-deprecation-headers rl)
  (if (not (or (http-rl-prefix? rl "GET"  "/v1/8d/")
               (http-rl-prefix? rl "POST" "/v1/8d/")))
    '()
    (let ((succ
           (cond
            ((or (http-rl-match? rl "GET" "/v1/8d/telemetry")
                 (http-rl-match? rl "GET" "/v1/8d/diagnostics"))
             "/get_server_info")
            ((or (http-rl-match? rl "POST" "/v1/8d/emmu/compact")
                 (http-rl-match? rl "POST" "/v1/8d/packstore/auto-compact"))
             "/flush_cache")
            ((http-rl-match? rl "POST" "/v1/8d/admin/reload-policy")
             "/admin/reload-policy")
            ((http-rl-match? rl "GET" "/v1/8d/admin/audit-tail")
             "/admin/audit/tail")
            ((http-rl-match? rl "GET" "/v1/8d/admin/audit-verify")
             "/admin/audit/verify")
            (else "/v1/responses"))))
      `(("Deprecation" . "true")
        ("Sunset"      . "Wed, 31 Dec 2026 23:59:59 GMT")
        ("Link"        . ,(string-append "<" succ ">; rel=\"successor-version\""))))))

(def (standard-build-openai-response-hash rec)
  (let* ((rid     (standard-alist-ref rec 'id ""))
         (prev-id (standard-alist-ref rec 'previous-response-id ""))
         (in-tok  (standard-alist-ref rec 'input-tokens 1))
         (out-tok (standard-alist-ref rec 'output-tokens 1))
         (c-tok   (standard-alist-ref rec 'cached-tokens 0))
         (base
           `(("id"         . ,rid)
             ("object"     . "response")
             ("created_at" . ,(standard-alist-ref rec 'created-at 0))
             ("status"     . "completed")
             ("model"      . ,(standard-alist-ref rec 'model (standard-default-model-id)))
             ("output"     . ,(list
                                (list->hash-table
                                  `(("id"      . ,(string-append "msg_" rid))
                                    ("type"    . "message")
                                    ("status"  . "completed")
                                    ("role"    . "assistant")
                                    ("content" . ,(list
                                                    (list->hash-table
                                                      `(("type" . "output_text")
                                                        ("text" . ,(standard-alist-ref rec 'output-text ""))))))))))
             ("usage"      . ,(list->hash-table
                                `(("input_tokens"  . ,in-tok)
                                  ("output_tokens" . ,out-tok)
                                  ("total_tokens"  . ,(+ in-tok out-tok))
                                  ("input_tokens_details"
                                   . ,(list->hash-table
                                        `(("cached_tokens" . ,c-tok))))))))))
    (list->hash-table
      (if (fx> (string-length prev-id) 0)
        (cons `("previous_response_id" . ,prev-id) base)
        base))))

;; Printable ASCII response ID firewall: rejects empty, oversized, whitespace,
;; CR/LF/NUL control chars, and slash path-separator characters.
(def (standard-protocol-valid-response-id? rid) => :boolean
  (and (string? rid)
       (let ((n (string-length rid)))
         (and (fx>= n 1)
              (fx<= n +standard-max-id-length+)
              (and (let lp ((i 0))
                     (if (fx>= i n)
                       #t
                       (let* ((ch (string-ref rid i))
                              (cp (char->integer ch)))
                         (if (and (fx>= cp 33)
                                  (fx<= cp 126)
                                  (not (char=? ch #\/))
                                  (not (char=? ch #\\)))
                           (lp (fx+ i 1))
                           #f))))
                   #t)))))

;; Cache-key header-safety firewall: rejects oversized keys or CR/LF/NUL bytes.
(def (standard-protocol-valid-cache-key? key) => :boolean
  (and (string? key)
       (let ((n (string-length key)))
         (and (fx<= n +standard-max-cache-key-length+)
              (and (let lp ((i 0))
                     (if (fx>= i n)
                       #t
                       (let ((cp (char->integer (string-ref key i))))
                         (if (or (fx< cp 32) (fx= cp 127))
                           #f
                           (lp (fx+ i 1))))))
                   #t)))))

(def (%valid-optional-token-field? obj key) => :boolean
  (if (not (hash-key? obj key))
    #t
    (let ((v (hash-get obj key)))
      (and (integer? v)
           (exact? v)
           (>= v 1)
           (<= v +standard-max-output-tokens+)))))

;; Fail-closed payload bounds firewall evaluated before sequence allocation or inference.
(def (standard-protocol-validate-response-request obj prompt prev-id cache-key)
  (cond
   ((not (hash-table? obj))
    (values #f "invalid_json_object"))
   ((not (%valid-optional-token-field? obj "max_output_tokens"))
    (values #f "invalid_max_output_tokens"))
   ((not (%valid-optional-token-field? obj "max_tokens"))
    (values #f "invalid_max_tokens"))
   ((or (not (string? prompt))
        (fx> (string-length prompt) +standard-max-prompt-bytes+))
    (values #f "prompt_exceeds_limit"))
   ((and (string? prev-id)
         (fx> (string-length prev-id) 0)
         (not (standard-protocol-valid-response-id? prev-id)))
    (values #f "invalid_previous_response_id"))
   ((and (string? cache-key)
         (fx> (string-length cache-key) 0)
         (not (standard-protocol-valid-cache-key? cache-key)))
    (values #f "invalid_prompt_cache_key"))
   (else
    (values #t 'ok))))
