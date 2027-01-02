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
        standard-model-alias-resolve
        standard-canonical-model
        standard-extract-response-input
        standard-openai-error-hash
        standard-parse-sleep-level
        standard-deprecation-route-count
        standard-deprecation-headers
        standard-build-openai-response-hash
        standard-protocol-valid-response-id?
        standard-protocol-valid-cache-key?
        standard-protocol-validate-response-request
        standard-serving-codec-sealed?)

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(declare (block) (standard-bindings) (extended-bindings))

(def +standard-max-output-tokens+ 32768)
(def +standard-max-prompt-bytes+ 262144)
(def +standard-max-id-length+ 128)
(def +standard-max-cache-key-length+ 256)

(def (standard-alist-ref a k dflt)
  (let ((p (and (list? a) (assoc k a))))
    (if p (cdr p) dflt)))

(def (%ascii-lower-cp (cp : :fixnum)) => :fixnum
  (if (and (fx>= cp 65) (fx<= cp 90))
    (fx+ cp 32)
    cp))

;; Zero-allocation case-insensitive ASCII exact comparison against a lowercase literal.
(def (%ascii-ci-eq? (s : :string) (lit : :string)) => :boolean
  (let ((n (string-length s)))
    (if (fx= n (string-length lit))
      (if (let lp ((i 0))
            (if (fx>= i n)
              #t
              (if (fx= (%ascii-lower-cp (char->integer (string-ref s i)))
                       (char->integer (string-ref lit i)))
                (lp (fx+ i 1))
                #f)))
        #t
        #f)
      #f)))

;; Zero-allocation case-insensitive ASCII substring search for lowercase needle `"gemma"`.
(def (%ascii-ci-contains-gemma? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (if (fx< n 5)
      #f
      (let ((limit (fx- n 5)))
        (if (let lp ((i 0))
              (if (fx> i limit)
                #f
                (if (and (fx= (%ascii-lower-cp (char->integer (string-ref s i))) 103)          ;; 'g'
                         (fx= (%ascii-lower-cp (char->integer (string-ref s (fx+ i 1)))) 101)  ;; 'e'
                         (fx= (%ascii-lower-cp (char->integer (string-ref s (fx+ i 2)))) 109)  ;; 'm'
                         (fx= (%ascii-lower-cp (char->integer (string-ref s (fx+ i 3)))) 109)  ;; 'm'
                         (fx= (%ascii-lower-cp (char->integer (string-ref s (fx+ i 4)))) 97))  ;; 'a'
                  #t
                  (lp (fx+ i 1)))))
          #t
          #f)))))

;; Zero-allocation ASCII prefix check on request line.
(def (%str-prefix-at? (s : :string) (off : :fixnum) (pref : :string)) => :boolean
  (let ((plen (string-length pref))
        (slen (string-length s)))
    (if (fx> (fx+ off plen) slen)
      #f
      (if (let lp ((i 0))
            (if (fx>= i plen)
              #t
              (if (char=? (string-ref s (fx+ off i)) (string-ref pref i))
                (lp (fx+ i 1))
                #f)))
        #t
        #f))))

;; Pre-built immutable RFC 8594 deprecation header alists (zero per-request alloc).
(def (%make-deprecation-headers (succ : :string)) => :list
  (list (cons "Deprecation" "true")
        (cons "Sunset"      "Wed, 31 Dec 2026 23:59:59 GMT")
        (cons "Link"        (string-append "<" succ ">; rel=\"successor-version\""))))

(def +standard-deprecation-default-headers+
  (%make-deprecation-headers "/v1/responses"))

;; Load-time immutable O(1) LUT keyed by `"METHOD /path"` -> pre-built header alist.
(def +standard-deprecation-headers-lut+
  (let ((t         (make-hash-table))
        (info-hdrs (%make-deprecation-headers "/get_server_info"))
        (flsh-hdrs (%make-deprecation-headers "/flush_cache")))
    (hash-put! t "GET /v1/8d/telemetry"              info-hdrs)
    (hash-put! t "GET /v1/8d/diagnostics"            info-hdrs)
    (hash-put! t "POST /v1/8d/emmu/compact"          flsh-hdrs)
    (hash-put! t "POST /v1/8d/packstore/auto-compact" flsh-hdrs)
    (hash-put! t "POST /v1/8d/admin/reload-policy"   (%make-deprecation-headers "/admin/reload-policy"))
    (hash-put! t "GET /v1/8d/admin/audit-tail"       (%make-deprecation-headers "/admin/audit/tail"))
    (hash-put! t "GET /v1/8d/admin/audit-verify"     (%make-deprecation-headers "/admin/audit/verify"))
    t))

(def (standard-deprecation-route-count) => :fixnum
  (hash-length +standard-deprecation-headers-lut+))

(def (standard-extract-req-path rl)
  (if (not (string? rl))
    ""
    (let* ((s1 (http-str-find-sub rl " " 0))
           (p0 (if s1 (fx+ s1 1) 0))
           (s2 (or (http-str-find-sub rl " " p0) (string-length rl)))
           (q  (http-str-find-sub rl "?" p0))
           (en (if (and q (fx< q s2)) q s2)))
      (substring rl p0 en))))

;; Resolve active default model identifier lock-free from the mounted POO
;; `ModelCatalog` dynamic config snapshot.
(def (standard-default-model-id)
  (let ((mid ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) default-model-id) "")))
    (if (and (string? mid) (fx> (string-length mid) 0))
      mid
      "qwen4-35b-a3b")))

(def (standard-model-family s)
  (if (and (string? s) (%ascii-ci-contains-gemma? s))
    "gemma"
    "qwen"))

;; Zero-allocation short alias expansion (`#f` when `s` is not a short family alias).
(def (standard-model-alias-resolve s)
  (cond
   ((not (string? s)) #f)
   ((%ascii-ci-eq? s "gemma") "gemma-4-26b-a4b")
   ((%ascii-ci-eq? s "qwen")  "qwen4-35b-a3b")
   (else #f)))

;; Preserve explicit custom model profile identifiers; expand short family aliases
;; and resolve empty/missing requests dynamically from the active POO catalog.
(def (standard-canonical-model s)
  (cond
   ((or (not (string? s)) (fx= (string-length s) 0))
    (standard-default-model-id))
   ((standard-model-alias-resolve s) => values)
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
  (let ((s-typ  (if (string? typ) typ "invalid_request_error"))
        (s-code (if (string? code) code "invalid_request"))
        (s-msg  (if (string? msg) msg "Request rejected.")))
    (list->hash-table
      `(("error" . ,(list->hash-table
                      `(("type"    . ,s-typ)
                        ("code"    . ,s-code)
                        ("message" . ,s-msg))))))))

(def (standard-parse-sleep-level rl obj)
  (let ((bl (and (hash-table? obj) (hash-get obj "level"))))
    (if (and (integer? bl) (exact? bl) (>= bl 1) (<= bl 2))
      bl
      (if (string? rl)
        (http-rl-query-param-int rl "level" 1 1 2)
        1))))

;; RFC 8594 deprecation headers attached automatically to exact deprecated `/v1/8d/*` routes
;; via single O(1) lookup against load-time immutable header alists.
(def (standard-deprecation-headers rl)
  (if (not (string? rl))
    '()
    (let ((method-prefix
            (cond
             ((%str-prefix-at? rl 0 "GET /v1/8d/")  "GET ")
             ((%str-prefix-at? rl 0 "POST /v1/8d/") "POST ")
             (else #f))))
      (if (not method-prefix)
        '()
        (let* ((path (standard-extract-req-path rl))
               (key  (string-append method-prefix path)))
          (hash-ref +standard-deprecation-headers-lut+
                    key
                    +standard-deprecation-default-headers+))))))

(def (%nonneg-int v dflt)
  (if (and (integer? v) (exact? v) (>= v 0)) v dflt))

(def (standard-build-openai-response-hash rec)
  (let* ((raw-rid  (standard-alist-ref rec 'id ""))
         (rid      (if (string? raw-rid) raw-rid ""))
         (raw-prev (standard-alist-ref rec 'previous-response-id ""))
         (prev-id  (if (string? raw-prev) raw-prev ""))
         (in-tok   (%nonneg-int (standard-alist-ref rec 'input-tokens 1) 1))
         (out-tok  (%nonneg-int (standard-alist-ref rec 'output-tokens 1) 1))
         (c-tok    (%nonneg-int (standard-alist-ref rec 'cached-tokens 0) 0))
         (base
           `(("id"         . ,rid)
             ("object"     . "response")
             ("created_at" . ,(%nonneg-int (standard-alist-ref rec 'created-at 0) 0))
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

;; Printable ASCII response ID firewall: single-pass zero-alloc scan rejecting
;; empty, oversized, whitespace, CR/LF/NUL control chars, slashes, and `..` traversal.
(def (standard-protocol-valid-response-id? rid) => :boolean
  (and (string? rid)
       (let ((n (string-length rid)))
         (and (fx>= n 1)
              (fx<= n +standard-max-id-length+)
              (if (let lp ((i 0) (prev-dot? #f))
                    (if (fx>= i n)
                      #t
                      (let* ((ch (string-ref rid i))
                             (cp (char->integer ch)))
                        (if (and (fx>= cp 33)
                                 (fx<= cp 126)
                                 (not (char=? ch #\/))
                                 (not (char=? ch #\\))
                                 (not (and prev-dot? (char=? ch #\.))))
                          (lp (fx+ i 1) (char=? ch #\.))
                          #f))))
                #t
                #f)))))

;; Cache-key header-safety firewall: rejects oversized keys or CR/LF/NUL bytes.
(def (standard-protocol-valid-cache-key? key) => :boolean
  (and (string? key)
       (let ((n (string-length key)))
         (and (fx<= n +standard-max-cache-key-length+)
              (if (let lp ((i 0))
                    (if (fx>= i n)
                      #t
                      (let ((cp (char->integer (string-ref key i))))
                        (if (or (fx< cp 32) (fx= cp 127))
                          #f
                          (lp (fx+ i 1))))))
                #t
                #f)))))

(def (%valid-optional-token-field? obj key) => :boolean
  (if (not (hash-key? obj key))
    #t
    (let ((v (hash-get obj key)))
      (and (integer? v)
           (exact? v)
           (>= v 1)
           (<= v +standard-max-output-tokens+)))))

;; Fail-closed payload bounds firewall evaluated before sequence allocation or inference.
;; Rejects non-string non-#f prev-id / cache-key as well as invalid strings.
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
   ((and prev-id
         (or (not (string? prev-id))
             (and (fx> (string-length prev-id) 0)
                  (not (standard-protocol-valid-response-id? prev-id)))))
    (values #f "invalid_previous_response_id"))
   ((and cache-key
         (or (not (string? cache-key))
             (and (fx> (string-length cache-key) 0)
                  (not (standard-protocol-valid-cache-key? cache-key)))))
    (values #f "invalid_prompt_cache_key"))
   (else
    (values #t 'ok))))

(def (standard-serving-codec-sealed?) => :boolean
  (and (fx= (hash-length +standard-deprecation-headers-lut+) 7)
       (fx= +standard-max-output-tokens+ 32768)
       (fx= +standard-max-prompt-bytes+ 262144)
       (fx= +standard-max-id-length+ 128)
       (fx= +standard-max-cache-key-length+ 256)))
