;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard OpenAI `/v1/chat/completions` `tools` & `tool_choice` ->
;;; Byte-Level DFA Compiler and `tool_calls` Extractor (`compiler/contract-decoder`).
;;;
;;; Compiles OpenAI function definitions into Foundation A Byte-Level DFAs:
;;;   - `tool_choice: "none"` -> unconstrained text
;;;   - `tool_choice: "auto"` -> Qwen2.5 tool prompt + `<tool_call>` / JSON extraction
;;;   - `tool_choice: "required"` -> union `anyOf` Byte-DFA over all declared tools
;;;   - `tool_choice: {"type": "function", "function": {"name": "F"}}`
;;;                               -> exact single-tool Byte-DFA for `F`
;;;
;;; Guarantees 100% declared tool-name membership and parameter JSON Schema
;;; conformance at every decode step with ZERO new `/v1/*` routes.

(import :std/encoding/json
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim)
        "./dfa-compiler.ss" :std/sync/atomic)

(export (struct-out tool-call-spec)
        parse-openai-tools-spec
        extract-openai-tool-calls tool-call-compiler-fault-count reset-tool-call-compiler-fault-count!)
(def *tool-call-compiler-fault-count* (make-atomic-fxbox 0))
(def (tool-call-compiler-fault-count) => :fixnum
  (atomic-fxbox-ref *tool-call-compiler-fault-count* (memory-order acquire)))
(def (reset-tool-call-compiler-fault-count!) => :void
  (atomic-fxbox-set! *tool-call-compiler-fault-count* 0 (memory-order release))
  (void))
(def (%tool-call-compiler-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *tool-call-compiler-fault-count* 1 (memory-order acquire-release))
  #f)

(def %tc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct tool-call-spec
  ((mode              :  :symbol)               ; 'none | 'auto | 'required | 'forced
   (parallel?         :  :boolean)              ; #t => JSON array of 1..4 parallel tool calls
   (tool-names        :  :list)                 ; list of declared function name strings
   (forced-name       :? :string)               ; forced tool name when mode == 'forced
   (dfa-rf-spec       :? response-format-spec)  ; compiled Byte-DFA spec for 'required/'forced
   (tools-prompt-text :  :string))              ; deterministic system prompt block (COW-friendly)
  final: #t)

(def (%hget obj (k : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj k)))
      (if (void? v) #f v))
    #f))

(def (build-single-tool-call-schema (fname : :string) params-schema)
  (let* ((args-s (if (hash-table? params-schema)
                   params-schema
                   (hash ("type" "object"))))
         (props (hash ("name" (hash ("const" fname)))
                      ("arguments" args-s))))
    (hash ("type" "object")
          ("properties" props)
          ("required" (list "name" "arguments")))))

(def (build-tools-prompt-block (fn-defs : :list) (mode : :symbol) (forced-name :? :string) (parallel? : :boolean := #f))
  => :string
  (let ((out (open-output-string)))
    (display "You have access to the following functions:\n" out)
    (for-each
      (lambda (fd)
        (let ((name (car fd))
              (desc (cadr fd))
              (params (caddr fd)))
          (display "- " out)
          (display name out)
          (when (and (string? desc) (fx> (string-length desc) 0))
            (display ": " out)
            (display desc out))
          (display " | parameters: " out)
          (display (canonical-json-string params) out)
          (display "\n" out)))
      fn-defs)
    (cond
     (parallel?
      (display "When calling one or more functions in parallel, reply ONLY with a JSON array: [{\"name\": \"<function_name>\", \"arguments\": {<args>}}, ...]." out))
     ((eq? mode 'forced)
      (display "Call function `" out)
      (display (or forced-name "") out)
      (display "` by replying ONLY with a JSON object: {\"name\": \"<function_name>\", \"arguments\": {<args>}}." out))
     ((eq? mode 'required)
      (display "Call one of the declared functions by replying ONLY with a JSON object: {\"name\": \"<function_name>\", \"arguments\": {<args>}}." out))
     (else
      (display "When calling a function, reply with <tool_call>{\"name\": \"<function_name>\", \"arguments\": {<args>}}</tool_call>. Otherwise reply in plain text." out)))
    (get-output-string out)))

(def (parse-openai-tools-spec obj)
  ;; Parses OpenAI `tools` and `tool_choice` from a `/v1/chat/completions` request hash.
  ;; Returns `#f` when no tools are declared (or `tool_choice: "none"` without prompt injection),
  ;; returns `tool-call-spec` when active, or raises an error on malformed input (-> HTTP 400).
  (let ((tools-raw (and (hash-table? obj) (hash-key? obj "tools") (hash-ref obj "tools")))
        (tc-raw    (and (hash-table? obj) (hash-key? obj "tool_choice") (hash-ref obj "tool_choice"))))
    (cond
     ((or (not tools-raw) (void? tools-raw) (null? tools-raw))
      (when (and tc-raw (not (void? tc-raw)) (not (equal? tc-raw "none")) (not (equal? tc-raw "auto")))
        (error "tool_choice requires a non-empty tools array"))
      #f)
     ((not (list? tools-raw))
      (error "tools must be a JSON array"))
     (else
      ;; Parse each tool definition: `{"type": "function", "function": {"name": ..., "description": ..., "parameters": ...}}`
      (let* ((fn-defs
              (map (lambda (t)
                     (unless (hash-table? t)
                       (error "each tool entry must be a JSON object"))
                     (let* ((ttype (%hget t "type"))
                            (fn (or (%hget t "function") t))
                            (fname (and (hash-table? fn) (%hget fn "name")))
                            (desc  (and (hash-table? fn) (%hget fn "description")))
                            (params (and (hash-table? fn) (%hget fn "parameters"))))
                       (when (and ttype (not (equal? ttype "function")))
                         (error "unsupported tool type (expected \"function\")" ttype))
                       (unless (and (string? fname) (fx> (string-length fname) 0))
                         (error "tool function.name must be a non-empty string"))
                       (when (and params (not (void? params)) (not (hash-table? params)))
                         (error "tool function.parameters must be a JSON object" fname params))
                       (list fname
                             (if (string? desc) desc "")
                             (if (hash-table? params) params (hash ("type" "object"))))))
                   tools-raw))
             (names (let lp ((xs fn-defs) (seen '()))
                      (if (null? xs)
                        (reverse seen)
                        (let ((nm (caar xs)))
                          (when (member nm seen)
                            (error "duplicate tool function.name" nm))
                          (lp (cdr xs) (cons nm seen))))))
             (mode-and-forced
              (cond
               ((or (not tc-raw) (void? tc-raw) (equal? tc-raw "auto"))
                (cons 'auto #f))
               ((equal? tc-raw "none")
                (cons 'none #f))
               ((equal? tc-raw "required")
                (cons 'required #f))
               ((hash-table? tc-raw)
                (let* ((tt (%hget tc-raw "type"))
                       (fn (%hget tc-raw "function"))
                       (fn-name (or (and (hash-table? fn) (%hget fn "name"))
                                    (%hget tc-raw "name"))))
                  (when (and tt (not (equal? tt "function")))
                    (error "unsupported tool_choice.type" tt))
                  (unless (and (string? fn-name) (member fn-name names))
                    (error "tool_choice function name not found in declared tools" fn-name))
                  (cons 'forced fn-name)))
               (else
                (error "invalid tool_choice (expected none, auto, required, or function object)"))))
             (mode (car mode-and-forced))
             (forced (cdr mode-and-forced))
             (par-raw (if (and (hash-table? obj) (hash-key? obj "parallel_tool_calls"))
                        (hash-ref obj "parallel_tool_calls")
                        #f))
             (_ (when (and (not (void? par-raw)) (not (boolean? par-raw)))
                  (error "parallel_tool_calls must be a boolean" par-raw)))
             (parallel? (eq? par-raw #t))
             ;; Keep deterministic tools prompt block even when mode == 'none' so multi-turn
             ;; tool loops (Turn 0 required -> Turn 1 none) share the exact same COW KV prefix!
             (prompt-block (build-tools-prompt-block fn-defs 'auto #f parallel?))
             (wrap-parallel
              (lambda (item-schema)
                (if parallel?
                  (hash ("type" "array")
                        ("items" item-schema)
                        ("minItems" 1)
                        ("maxItems" 4))
                  item-schema)))
             (dfa-rf
              (cond
               ((eq? mode 'forced)
                (let* ((entry (assoc forced fn-defs))
                       (schema (wrap-parallel (build-single-tool-call-schema (car entry) (caddr entry)))))
                  (make-response-format-spec
                    'json-schema
                    (string-append (if parallel? "tool_call_forced_par:" "tool_call_forced:")
                                   (canonical-json-string schema))
                    schema)))
               ((eq? mode 'required)
                (let* ((schemas (map (lambda (fd) (build-single-tool-call-schema (car fd) (caddr fd))) fn-defs))
                       (union-item (if (null? (cdr schemas))
                                     (car schemas)
                                     (hash ("anyOf" schemas))))
                       (schema (wrap-parallel union-item)))
                  (make-response-format-spec
                    'json-schema
                    (string-append (if parallel? "tool_call_required_par:" "tool_call_required:")
                                   (canonical-json-string schema))
                    schema)))
               (else #f))))
        (make-tool-call-spec mode parallel? names forced dfa-rf prompt-block))))))

(def (%find-substr (hay : :string) (needle : :string) (from : :fixnum))
  ;; Pure zero-alloc `char=?` scanner (`ADR-0172`): immune to Gerbil `builtin.ssxi.ss:1465`
  ;; `string-contains` `boolean::t` return-type DCE under `optimize: #t`.
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (or (fx< from 0) (fx= nl 0) (fx> (fx+ from nl) hl))
      #f
      (let ((lim (fx- hl nl)))
        (let lp ((i from :- :fixnum))
          (cond
           ((fx> i lim) #f)
           ((let ck ((k 0 :- :fixnum))
              (cond
               ((fx>= k nl) #t)
               ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
               (else #f)))
            i)
           (else (lp (fx+ i 1)))))))))

(def (%trim-ws (s : :string)) => :string (str-trim s))

(def (%extract-all-tagged-payloads (text : :string))
  (let ((open-tag "<tool_call>")
        (close-tag "</tool_call>")
        (olen 11)
        (clen 12)
        (n (string-length text)))
    (let lp ((pos 0 :- :fixnum) (acc '()))
      (let ((p0 (%find-substr text open-tag pos)))
        (if (not p0)
          (reverse acc)
          (let* ((start (fx+ p0 olen))
                 (p1 (%find-substr text close-tag start))
                 (chunk (%trim-ws (if p1 (substring text start p1) (substring text start n)))))
            (lp (if p1 (fx+ p1 clen) n)
                (if (fx> (string-length chunk) 0) (cons chunk acc) acc))))))))

(def (%extract-one-call (ts : tool-call-spec) (req-id : :string) (idx : :fixnum) obj)
  (using (spec ts :- tool-call-spec)
    (if (not (hash-table? obj))
      #f
      (let* ((fname (%hget obj "name"))
             (has-args? (hash-key? obj "arguments"))
             (args  (if has-args? (hash-ref obj "arguments") (hash)))
             (valid-args? (or (hash-table? args) (string? args)))
             (valid-name? (and (string? fname)
                               (member fname spec.tool-names)
                               (or (not spec.forced-name)
                                   (string=? fname spec.forced-name)))))
        (if (not (and valid-name? valid-args?))
          #f
          (let ((args-str (if (string? args) args (canonical-json-string args))))
            (hash ("id" (string-append "call_" req-id "_" (number->string idx)))
                  ("type" "function")
                  ("function" (hash ("name" fname)
                                    ("arguments" args-str))))))))))

(def (%parse-json-calls (ts : tool-call-spec) (req-id : :string) (base-idx : :fixnum) (candidate : :string))
  (if (or (fx= (string-length candidate) 0)
          (not (or (char=? (string-ref candidate 0) #\{)
                   (char=? (string-ref candidate 0) #\[))))
    #f
    (with-catch
      %tool-call-compiler-record-fault-false!
      (lambda ()
        (let ((parsed (string->json candidate %tc-json-read-opts)))
          (cond
           ((hash-table? parsed)
            (let ((one (%extract-one-call ts req-id base-idx parsed)))
              (and one (list one))))
           ((list? parsed)
            (using (spec ts :- tool-call-spec)
              (if (or (and (not spec.parallel?)
                           (or (eq? spec.mode 'forced) (eq? spec.mode 'required)))
                      (fx> (length parsed) 4))
                #f
                (let lp ((xs parsed) (i base-idx) (acc '()))
                  (if (null? xs)
                    (let ((res (reverse acc)))
                      (and (pair? res) res))
                    (let ((one (%extract-one-call ts req-id i (car xs))))
                      (if one
                        (lp (cdr xs) (fx+ i 1) (cons one acc))
                        #f)))))))
           (else #f)))))))

(def (extract-openai-tool-calls (spec : tool-call-spec) (req-id : :string) (text : :string))
  ;; Returns a non-empty list of OpenAI `tool_calls` hash-tables if `text` contains
  ;; one or more valid declared function calls (multiple `<tool_call>` blocks,
  ;; raw JSON object, or parallel JSON array), or `#f`.
  (using (ts spec :- tool-call-spec)
    (if (eq? ts.mode 'none)
      #f
      (let ((tagged (%extract-all-tagged-payloads text)))
        (if (pair? tagged)
          (let lp ((chunks tagged) (idx 0) (acc '()))
            (if (null? chunks)
              (let ((res (reverse acc)))
                (and (pair? res) res))
              (let ((calls (%parse-json-calls ts req-id idx (car chunks))))
                (if calls
                  (lp (cdr chunks) (fx+ idx (length calls)) (append (reverse calls) acc))
                  #f))))
          (%parse-json-calls ts req-id 0 (%trim-ws text)))))))
