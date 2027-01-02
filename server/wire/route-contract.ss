;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Canonical OpenAI Entrypoint & Envelope Contract (`server/wire/route-contract.ss`):
;;; enforces the closed 5-route HTTP surface (`/health`, `/v1/models`, `/metrics`,
;;; `/v1/chat/completions`, `/v1/completions`) and fail-closed inference request
;;; payload validation. Gateway routing, Cedar policy evaluation, authorization,
;;; and agent orchestration belong strictly outside Kontinuum (Weaver).

(import :tao3k/kontinuum/compiler/program-ir/core)

(export +canonical-client-routes+
        +admitted-server-routes+
        +rc-max-u32+
        +rc-max-u64+
        +rc-max-ts-ms+
        +rc-max-port+
        canonical-client-route?
        admitted-server-route?
        assert-admitted-server-route!
        rc-opt-exact-int
        rc-opt-bool
        rc-opt-finite-float
        rc-opt-string
        rc-any-invalid?
        rc-string-contains-at
        rc-string-contains?
        rc-query-exact-int
        rc-query-string
        rc-http-request-line-match?
        rc-single-segment-tail
        validate-canonical-generate-request
        route-contract-wire-format-valid?
        route-contract-admitted-count
        route-contract-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def +rc-max-u32+ #xffffffff)
(def +rc-max-u64+ #xffffffffffffffff)
(def +rc-max-ts-ms+ #xfffffffffffffff)
(def +rc-max-port+ 65535)

;; Single-probe absent sentinel eliminates double hash-key?/hash-get lookups.
(def +rc-absent+ (gensym 'rc-absent))

;;; Fail-closed exact integer extractor for JSON request hash tables (`ADR-0168`).
;;; Returns `default` when `key` is absent, the exact integer when in `[min-v, max-v]`,
;;; or `'invalid` when `obj` is not a hash table or `key` carries any non-exact-integer
;;; or out-of-range value.
(def (rc-opt-exact-int obj (key : :string) default min-v max-v)
  (if (not (hash-table? obj))
    'invalid
    (let ((v (hash-ref obj key +rc-absent+)))
      (cond
       ((eq? v +rc-absent+) default)
       ((and (integer? v) (exact? v) (>= v min-v) (<= v max-v)) v)
       (else 'invalid)))))

;;; Fail-closed strict JSON boolean extractor (`ADR-0170`).
;;; Rejects truthy strings (`"false"`, `"no"`) and numeric coercions (`0`/`1`).
(def (rc-opt-bool obj (key : :string) default)
  (if (not (hash-table? obj))
    'invalid
    (let ((v (hash-ref obj key +rc-absent+)))
      (cond
       ((eq? v +rc-absent+) default)
       ((boolean? v) v)
       (else 'invalid)))))

;;; Fail-closed finite real extractor (`ADR-0170`).
;;; Rejects `+nan.0`, `-nan.0`, `+inf.0`, `-inf.0`, non-reals, and out-of-range values.
(def (rc-opt-finite-float obj (key : :string) default min-v max-v)
  (if (not (hash-table? obj))
    'invalid
    (let ((v (hash-ref obj key +rc-absent+)))
      (cond
       ((eq? v +rc-absent+) default)
       ((and (real? v) (finite? v) (>= v min-v) (<= v max-v))
        (exact->inexact v))
       (else 'invalid)))))

;;; Fail-closed optional JSON string extractor (`ADR-0170`).
(def (rc-opt-string obj (key : :string) default)
  (if (not (hash-table? obj))
    'invalid
    (let ((v (hash-ref obj key +rc-absent+)))
      (cond
       ((eq? v +rc-absent+) default)
       ((string? v) v)
       (else 'invalid)))))

(def (rc-any-invalid? xs)
  => :boolean
  (let lp ((rs xs))
    => :boolean
    (cond
     ((null? rs) #f)
     ((eq? (car rs) 'invalid) #t)
     (else (lp (cdr rs))))))

;;; Compiler-safe zero-allocation substring index scanner (`ADR-0172`).
;;; Immune to Gerbil `builtin.ssxi.ss:1465` `string-contains` `boolean::t` return-type
;;; DCE miscompilation under `optimize: #t`. Returns exact fixnum index `>= from`, or `#f`.
(def (rc-string-contains-at (hay : :string) (needle : :string) (from : :fixnum))
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (cond
     ((or (fx< from 0) (fx> from hl)) #f)
     ((fx= nl 0) from)
     ((fx> (fx+ from nl) hl) #f)
     (else
      (let ((lim (fx- hl nl)))
        (let lp ((i from))
          (cond
           ((fx> i lim) #f)
           ((let ck ((k 0))
              (cond
               ((fx>= k nl) #t)
               ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
               (else #f)))
            i)
           (else (lp (fx+ i 1))))))))))

;;; Compiler-safe zero-allocation substring predicate (`ADR-0172`).
(def (rc-string-contains? (hay : :string) (needle : :string))
  => :boolean
  (if (rc-string-contains-at hay needle 0) #t #f))

;;; Fail-closed anchored query-parameter string extractor (`ADR-0172`).
;;; Parses ONLY within the URI target (stops at first `#\space` after request-target if
;;; passed a full HTTP/1.1 request line), strictly after `?` at exact `?key=` or `&key=`
;;; boundaries. Returns `default` if absent or empty.
(def (rc-query-string (req-or-path : :string) (key : :string) (default : :string))
  => :string
  (let* ((raw-n (string-length req-or-path))
         (kn    (string-length key)))
    (if (fx= kn 0)
      default
      (let* (;; If `req-or-path` begins with `METHOD SP TARGET`, advance to `TARGET` and stop at next SP.
             (sp1   (let lp ((i 0))
                      (cond
                       ((fx>= i raw-n) #f)
                       ((char=? (string-ref req-or-path i) #\space) i)
                       (else (lp (fx+ i 1))))))
             (start (if (and sp1 (fx< (fx+ sp1 1) raw-n) (char=? (string-ref req-or-path (fx+ sp1 1)) #\/))
                      (fx+ sp1 1)
                      0))
             (end   (let lp ((i start))
                      (cond
                       ((fx>= i raw-n) raw-n)
                       ((or (char=? (string-ref req-or-path i) #\space)
                            (char=? (string-ref req-or-path i) #\#))
                        i)
                       (else (lp (fx+ i 1))))))
             (q     (let lp ((i start))
                      (cond
                       ((fx>= i end) #f)
                       ((char=? (string-ref req-or-path i) #\?) i)
                       (else (lp (fx+ i 1)))))))
        (if (not q)
          default
          (let scan ((i (fx+ q 1)))
            (if (fx>= i end)
              default
              (let* ((amp (let lp2 ((j i))
                            (if (or (fx>= j end) (char=? (string-ref req-or-path j) #\&))
                              j
                              (lp2 (fx+ j 1)))))
                     (match-key?
                      (and (fx> (fx- amp i) kn)
                           (char=? (string-ref req-or-path (fx+ i kn)) #\=)
                           (let ck ((k 0))
                             (cond
                              ((fx>= k kn) #t)
                              ((char=? (string-ref req-or-path (fx+ i k)) (string-ref key k))
                               (ck (fx+ k 1)))
                              (else #f))))))
                (if match-key?
                  (let ((vs (fx+ i kn 1)))
                    (if (fx< vs amp)
                      (substring req-or-path vs amp)
                      default))
                  (scan (fx+ amp 1)))))))))))

;;; Fail-closed anchored HTTP/1.1 request-line matcher (`ADR-0172`).
;;; Verifies `req-line` begins with `method` + SP + `exact-path` terminated strictly by
;;; `?`, SP, or end-of-string (zero allocations; blocks query/suffix route hijacking).
(def (rc-http-request-line-match? (req-line : :string) (method : :string) (exact-path : :string))
  => :boolean
  (let ((rn (string-length req-line))
        (mn (string-length method))
        (pn (string-length exact-path)))
    (and (fx> mn 0)
         (fx> pn 0)
         (fx>= rn (fx+ mn 1 pn))
         (let cm ((i 0))
           (cond
            ((fx>= i mn) #t)
            ((char=? (string-ref req-line i) (string-ref method i)) (cm (fx+ i 1)))
            (else #f)))
         (char=? (string-ref req-line mn) #\space)
         (let ((pstart (fx+ mn 1)))
           (and (let cp ((j 0))
                  (cond
                   ((fx>= j pn) #t)
                   ((char=? (string-ref req-line (fx+ pstart j)) (string-ref exact-path j))
                    (cp (fx+ j 1)))
                   (else #f)))
                (let ((pend (fx+ pstart pn)))
                  (or (fx= pend rn)
                      (let ((c (string-ref req-line pend)))
                        (or (char=? c #\space) (char=? c #\?))))))))))

;;; Fail-closed anchored query-parameter exact integer extractor (`ADR-0169`).
;;; Parses ONLY after `?` at exact `?key=` or `&key=` parameter boundaries (stopping
;;; before `#` fragment or HTTP SP), requiring ASCII decimal digits with optional
;;; leading `-` strictly when `min-v < 0`. Zero-allocation decimal parser.
(def (rc-query-exact-int (path : :string) (key : :string) default min-v max-v)
  (let* ((raw-n (string-length path))
         (kn    (string-length key)))
    (if (fx= kn 0)
      default
      (let* ((end (let lp ((i 0))
                    (cond
                     ((fx>= i raw-n) raw-n)
                     ((or (char=? (string-ref path i) #\space)
                          (char=? (string-ref path i) #\#))
                      i)
                     (else (lp (fx+ i 1))))))
             (q   (let lp ((i 0))
                    (cond
                     ((fx>= i end) #f)
                     ((char=? (string-ref path i) #\?) i)
                     (else (lp (fx+ i 1)))))))
        (if (not q)
          default
          (let scan ((i (fx+ q 1)))
            (if (fx>= i end)
              default
              (let* ((amp (let lp2 ((j i))
                            (if (or (fx>= j end) (char=? (string-ref path j) #\&)) j (lp2 (fx+ j 1)))))
                     (match-key?
                      (and (fx> (fx- amp i) kn)
                           (char=? (string-ref path (fx+ i kn)) #\=)
                           (let ck ((k 0))
                             (cond
                              ((fx>= k kn) #t)
                              ((char=? (string-ref path (fx+ i k)) (string-ref key k)) (ck (fx+ k 1)))
                              (else #f))))))
                (if match-key?
                  (let ((vs (fx+ i kn 1)))
                    (if (fx>= vs amp)
                      'invalid
                      (let* ((neg? (char=? (string-ref path vs) #\-))
                             (ds   (if neg? (fx+ vs 1) vs)))
                        (if (or (and neg? (>= min-v 0)) (fx>= ds amp))
                          'invalid
                          ;; Zero-allocation exact ASCII decimal accumulator
                          (let parse ((p ds) (acc 0))
                            (if (fx>= p amp)
                              (let ((v (if neg? (- acc) acc)))
                                (if (and (>= v min-v) (<= v max-v)) v 'invalid))
                              (let ((c (string-ref path p)))
                                (if (or (char<? c #\0) (char>? c #\9))
                                  'invalid
                                  (parse (fx+ p 1)
                                         (+ (* acc 10) (fx- (char->integer c) 48)))))))))))
                  (scan (fx+ amp 1)))))))))))

;;; Strict single-segment tail extractor for REST item paths like `/v1/protocols/{id}` (`ADR-0169`).
;;; Returns the non-empty tail string when `path` starts with `prefix` and the tail
;;; contains zero `/`, `\`, `?`, `#`, NUL, bare `.`, or `..` traversal segments; else `#f`.
(def (rc-single-segment-tail (prefix : :string) (path : :string))
  (let ((pn (string-length prefix))
        (sn (string-length path)))
    (and (fx> sn pn)
         (not (and (fx= (fx- sn pn) 1) (char=? (string-ref path pn) #\.)))
         (let ck ((i 0))
           (cond
            ((fx>= i pn) #t)
            ((char=? (string-ref prefix i) (string-ref path i)) (ck (fx+ i 1)))
            (else #f)))
         (let scan ((i pn))
           (cond
            ((fx>= i sn) #t)
            ((let ((c (string-ref path i)))
               (or (char=? c #\/) (char=? c #\\) (char=? c #\?) (char=? c #\#) (char=? c #\nul)))
             #f)
            ((and (char=? (string-ref path i) #\.)
                  (fx< (fx+ i 1) sn)
                  (char=? (string-ref path (fx+ i 1)) #\.)) #f)
            (else (scan (fx+ i 1)))))
         (substring path pn sn))))

(def (%rc-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-ref obj key +rc-absent+)))
      (if (eq? v +rc-absent+) #f v))
    #f))

(def +canonical-client-routes+
  '("/v1/chat/completions" "/v1/completions"))

(def +admitted-server-routes+
  '("/health" "/v1/models" "/metrics"
    "/v1/chat/completions" "/v1/completions"))

;; Load-time immutable O(1) route & wire-format sets (zero linear `member` scans).
(def +canonical-client-route-set+
  (let ((ht (make-hash-table)))
    (for-each (lambda (r) (hash-put! ht r #t)) +canonical-client-routes+)
    ht))

(def +admitted-server-route-set+
  (let ((ht (make-hash-table)))
    (for-each (lambda (r) (hash-put! ht r #t)) +admitted-server-routes+)
    ht))

(def +context-graph-wire-format-set+
  (let ((ht (make-hash-table)))
    (hash-put! ht "compact-canonical" #t)
    (hash-put! ht "sorted-json" #t)
    (hash-put! ht "canonical-sexpr" #t)
    ht))

(def (canonical-client-route? (path : :string))
  => :boolean
  (if (hash-ref +canonical-client-route-set+ path #f) #t #f))

(def (admitted-server-route? (path : :string))
  => :boolean
  (if (hash-ref +admitted-server-route-set+ path #f) #t #f))

(def (route-contract-wire-format-valid? wf)
  => :boolean
  (if (and (string? wf) (hash-ref +context-graph-wire-format-set+ wf #f)) #t #f))

(def (route-contract-admitted-count)
  => :fixnum
  (hash-length +admitted-server-route-set+))

(def (route-contract-sealed?)
  => :boolean
  (and (fx= (hash-length +canonical-client-route-set+) 2)
       (fx= (hash-length +admitted-server-route-set+) 5)
       (fx= (hash-length +context-graph-wire-format-set+) 3)
       #t))

(def (assert-admitted-server-route! (path : :string))
  => :string
  (unless (admitted-server-route? path)
    (error "HTTP route violates sealed Kontinuum canonical entrypoint contract" path))
  path)

(def (%opt-bool? obj (key : :string))
  => :boolean
  (if (hash-table? obj)
    (let ((v (hash-ref obj key +rc-absent+)))
      (or (eq? v +rc-absent+) (boolean? v)))
    #t))

(def (%opt-exact-int? obj (key : :string))
  => :boolean
  (if (hash-table? obj)
    (let ((v (hash-ref obj key +rc-absent+)))
      (or (eq? v +rc-absent+) (and (integer? v) (exact? v))))
    #t))

(def (%producer-digest-hash? pd)
  => :boolean
  (and (hash-table? pd)
       (%opt-exact-int? pd "weights_id")
       (%opt-exact-int? pd "prefix_layer")
       (%opt-exact-int? pd "numeric_mode")
       (%opt-exact-int? pd "kv_layout")))

(def (%opt-str? obj (key : :string))
  => :boolean
  (if (hash-table? obj)
    (let ((v (hash-ref obj key +rc-absent+)))
      (or (eq? v +rc-absent+) (and (string? v) (fx> (string-length v) 0))))
    #t))

(def (%opt-str-list? obj (key : :string))
  => :boolean
  (if (hash-table? obj)
    (let ((xs (hash-ref obj key +rc-absent+)))
      (or (eq? xs +rc-absent+)
          (and (list? xs)
               (let lp ((rs xs))
                 => :boolean
                 (cond ((null? rs) #t)
                       ((and (string? (car rs)) (fx> (string-length (car rs)) 0)) (lp (cdr rs)))
                       (else #f))))))
    #t))

(def (%derivation-item? d)
  => :boolean
  (cond
   ((and (string? d) (fx> (string-length d) 0)) #t)
   ((hash-table? d)
    (let ((c (hash-get d "conclusion"))
          (ps (hash-get d "premises")))
      (and (string? c) (fx> (string-length c) 0)
           (list? ps)
           (let lp ((rs ps))
             => :boolean
             (cond ((null? rs) #t)
                   ((and (string? (car rs)) (fx> (string-length (car rs)) 0)) (lp (cdr rs)))
                   (else #f))))))
   (else #f)))

(def (%fact-update-item? it)
  => :boolean
  (and (hash-table? it)
       (let ((fid (or (%rc-get it "id") (%rc-get it "subject_key"))))
         (or (and (string? fid) (fx> (string-length fid) 0))
             (and (integer? fid) (exact? fid))))
       (%opt-bool? it "valid")
       (%opt-bool? it "retract")
       (%opt-bool? it "auto_abort_continuations")
       (%opt-exact-int? it "valid_time")
       (%opt-exact-int? it "knowledge_time")
       (%opt-str? it "valid_time_domain")
       (%opt-str? it "knowledge_time_domain")
       (%opt-str? it "modality")
       (%opt-str? it "supersedes")
       (%opt-str-list? it "derived_from")
       (if (hash-key? it "derivations")
         (let ((ds (hash-get it "derivations")))
           (and (list? ds)
                (let lp ((rs ds))
                  => :boolean
                  (cond ((null? rs) #t)
                        ((%derivation-item? (car rs)) (lp (cdr rs)))
                        (else #f)))))
         #t)))

(def (%kv-scope-obj? s)
  => :boolean
  (and (hash-table? s)
       (%opt-str? s "domain")
       (%opt-str? s "principal")
       (%opt-str? s "restriction_digest")))

(def (%agent-shield-obj? a)
  => :boolean
  (and (hash-table? a)
       (%opt-bool? a "enabled")
       (%opt-bool? a "relocate_volatile")
       (%opt-bool? a "sort_tools")
       (%opt-bool? a "preserve_compaction")))

(def (%kv-cartridge-obj? c)
  => :boolean
  (and (hash-table? c)
       (let ((cid (%rc-get c "id")))
         (and (string? cid) (fx> (string-length cid) 0)))
       (%opt-bool? c "pin")
       (if (hash-key? c "ttl_ms")
         (let ((t (hash-get c "ttl_ms")))
           (and (integer? t) (exact? t) (> t 0)))
         #t)))

(def (%context-graph-obj? g)
  => :boolean
  (if (and (hash-table? g)
           (let ((rid (%rc-get g "root_id")))
             (and (string? rid) (fx> (string-length rid) 0)))
           (if (hash-key? g "nodes") (list? (hash-get g "nodes")) #t)
           (if (hash-key? g "wire_format")
             (route-contract-wire-format-valid? (hash-get g "wire_format"))
             #t)
           (if (hash-key? g "producer_digest")
             (%producer-digest-hash? (hash-get g "producer_digest"))
             #t)
           (if (hash-key? g "kv_scope")
             (%kv-scope-obj? (hash-get g "kv_scope"))
             #t)
           (if (hash-key? g "mutated_ids")
             (let ((ms (hash-get g "mutated_ids")))
               (and (list? ms)
                    (let lp ((xs ms))
                      (cond ((null? xs) #t)
                            ((string? (car xs)) (lp (cdr xs)))
                            (else #f)))))
             #t)
           (%opt-bool? g "compact_tail")
           (%opt-str-list? g "compact_drop_ids"))
    #t #f))

(def (%causal-context-obj? cc)
  => :boolean
  (if (and (hash-table? cc)
           (let ((qd (%rc-get cc "query_digest"))
                 (qc (%rc-get cc "query_cut"))
                 (dk (%rc-get cc "dep_keys")))
             (and (integer? qd) (exact? qd)
                  (hash-table? qc)
                  (integer? (%rc-get qc "valid_time")) (exact? (%rc-get qc "valid_time"))
                  (integer? (%rc-get qc "knowledge_time")) (exact? (%rc-get qc "knowledge_time"))
                  (%opt-str? qc "valid_time_domain")
                  (%opt-str? qc "knowledge_time_domain")
                  (%opt-str? qc "modality")
                  (if (hash-key? cc "dep_keys")
                    (and (list? dk)
                         (let lp ((xs dk))
                           (cond ((null? xs) #t)
                                 ((or (string? (car xs))
                                      (and (integer? (car xs)) (exact? (car xs))))
                                  (lp (cdr xs)))
                                 (else #f))))
                    #t)
                  (if (hash-key? cc "producer_digest")
                    (%producer-digest-hash? (hash-get cc "producer_digest"))
                    #t)
                  (%opt-bool? cc "policy_authorized")
                  (%opt-bool? cc "taint_clean")
                  (%opt-str? cc "origin_role")
                  (%opt-str? cc "origin_trust")
                  (%opt-bool? cc "quarantine")
                  (%opt-bool? cc "reject_quarantined")
                  (%opt-str? cc "proposer")
                  (%opt-str? cc "endorser")
                  (%opt-str? cc "endorsement_bound_cut")
                  (%opt-str? cc "endorsement_content_digest")
                  (%opt-str-list? cc "open_defeaters")
                  (%opt-bool? cc "llm_claimed_pass")
                  (%opt-bool? cc "self_claimed_success")
                  (if (hash-key? cc "endorsement")
                    (hash-table? (hash-get cc "endorsement"))
                    #t)
                  (if (hash-key? cc "calibration")
                    (hash-table? (hash-get cc "calibration"))
                    #t))))
    #t #f))

(def (%valid-stop-field? v)
  => :boolean
  (cond
   ((or (not v) (void? v)) #t)
   ((string? v) #t)
   ((list? v)
    (and (fx<= (length v) 4)
         (let lp ((xs v :- :list))
           => :boolean
           (or (null? xs) (and (string? (car xs)) (lp (cdr xs)))))))
   (else #f)))

(def (%decision-request-state-valid? st)
  => :boolean
  (cond
   ((string? st) (fx> (string-length st) 0))
   ((hash-table? st)
    (let ((a (hash-get st "anchor"))
          (d (hash-get st "delta")))
      (and (string? a) (fx> (string-length a) 0)
           (or (not (hash-key? st "delta")) (string? d)))))
   (else #f)))

(def (%non-empty-string-list? xs)
  (let lp ((xs xs))
    (or (null? xs)
        (and (string? (car xs))
             (fx> (string-length (car xs)) 0)
             (lp (cdr xs))))))

(def (%decision-request-obj? dr)
  => :boolean
  (if (and (hash-table? dr)
           (%decision-request-state-valid? (hash-get dr "state"))
           (let ((q (hash-get dr "question"))
                 (opts (hash-get dr "options")))
             (and (string? q) (fx> (string-length q) 0)
                  (list? opts)
                  (let ((k (length opts)))
                    (and (fx>= k 2) (fx<= k 16)
                         (%non-empty-string-list? opts)))))
           (or (not (hash-key? dr "session_id"))
               (let ((sid (hash-get dr "session_id")))
                 (and (string? sid) (fx> (string-length sid) 0))))
           (or (not (hash-key? dr "reset_prefix"))
               (boolean? (hash-get dr "reset_prefix")))
           (or (not (hash-key? dr "min_confidence"))
               (let ((mc (hash-get dr "min_confidence")))
                 (and (real? mc) (finite? mc) (>= mc 0.0) (<= mc 1.0))))
           (or (not (hash-key? dr "seal_threshold"))
               (let ((st (hash-get dr "seal_threshold")))
                 (and (real? st) (finite? st) (>= st 0.0) (<= st 1.0))))
           (or (not (hash-key? dr "bypass_l0"))
               (boolean? (hash-get dr "bypass_l0")))
           (or (not (hash-key? dr "auto_escalate"))
               (boolean? (hash-get dr "auto_escalate")))
           (or (not (hash-key? dr "escalation_max_tokens"))
               (let ((emt (hash-get dr "escalation_max_tokens")))
                 (and (integer? emt) (exact? emt) (fx>= emt 1) (fx<= emt 512))))
           (or (not (hash-key? dr "escalation_prompt"))
               (let ((ep (hash-get dr "escalation_prompt")))
                 (and (string? ep) (fx> (string-length ep) 0))))
           (or (not (hash-key? dr "enable_thinking"))
               (boolean? (hash-get dr "enable_thinking")))
           (or (not (hash-key? dr "fact_ids"))
               (let ((fi (hash-get dr "fact_ids")))
                 (and (list? fi)
                      (%non-empty-string-list? fi))))
           (or (not (hash-key? dr "fact_labels"))
               (let ((fl (hash-get dr "fact_labels"))
                     (opts (hash-get dr "options")))
                 (and (list? fl) (fx= (length fl) (length opts))
                      (%non-empty-string-list? fl)))))
    #t #f))

;;; Returns `#f` when `obj` conforms to the sealed canonical OpenAI inference
;;; request contract, or an error detail string when a contract check fails.
(def (validate-canonical-generate-request obj)
  (cond
   ((not (hash-table? obj))
    "request body must be a JSON object")
   ((and (hash-key? obj "causal_ir")
         (not (hash-table? (hash-get obj "causal_ir"))))
    "invalid causal_ir: expected JSON object")
   ((and (hash-key? obj "decision_request")
         (not (%decision-request-obj? (hash-get obj "decision_request"))))
    "invalid decision_request: requires non-empty state (string or {anchor,delta}), non-empty question, and 2..16 non-empty option strings")
   ((and (hash-table? (%rc-get obj "decision_request"))
         (or (and (integer? (%rc-get obj "n")) (> (%rc-get obj "n") 1))
             (hash-table? (%rc-get obj "inference_program"))
             (hash-table? (%rc-get obj "rlvr_rollout"))
             (hash-table? (%rc-get obj "causal_context"))))
    "invalid request: decision_request cannot combine with n > 1, inference_program, rlvr_rollout, or causal_context")
   ((and (hash-key? obj "n")
         (let ((nv (hash-get obj "n")))
           (and (not (void? nv))
                (not (and (integer? nv) (exact? nv) (>= nv 1) (<= nv 16))))))
    "invalid n: expected exact integer in [1, 16]")
   ((and (hash-key? obj "n")
         (let ((nv (hash-get obj "n")))
           (and (integer? nv) (exact? nv) (> nv 1)
                (or (hash-table? (%rc-get obj "causal_context"))
                    (hash-table? (%rc-get obj "plan_contract"))))))
    "invalid n: n > 1 is not supported with causal_context or plan_contract")
   ((and (hash-key? obj "stop") (not (%valid-stop-field? (hash-get obj "stop"))))
    "invalid stop: expected string or list of up to 4 strings")
   ((and (hash-key? obj "stream_options")
         (let ((so (hash-get obj "stream_options")))
           (not (or (void? so) (not so)
                    (and (hash-table? so) (%opt-bool? so "include_usage"))))))
    "invalid stream_options: expected object with optional boolean include_usage")
   ((and (hash-key? obj "fact_updates")
         (let ((fu (hash-get obj "fact_updates")))
           (not (and (list? fu)
                     (let lp ((xs fu))
                       (or (null? xs) (and (%fact-update-item? (car xs)) (lp (cdr xs)))))))))
    "invalid fact_updates: expected list of typed bi-temporal fact update objects")
   ((and (hash-key? obj "context_graph")
         (not (%context-graph-obj? (hash-get obj "context_graph"))))
    "invalid context_graph: requires non-empty root_id, optional nodes/wire_format/producer_digest/kv_scope")
   ((and (hash-key? obj "causal_context")
         (not (%causal-context-obj? (hash-get obj "causal_context"))))
    "invalid causal_context: requires integer query_digest, exact integer query_cut(valid_time,knowledge_time), typed dep_keys")
   ((and (hash-key? obj "kv_scope")
         (not (%kv-scope-obj? (hash-get obj "kv_scope"))))
    "invalid kv_scope: expected object with optional non-empty string domain/principal/restriction_digest")
   ((and (hash-key? obj "c4_shield")
         (not (boolean? (hash-get obj "c4_shield"))))
    "invalid c4_shield: expected boolean")
   ((and (hash-key? obj "agent_shield")
         (not (%agent-shield-obj? (hash-get obj "agent_shield"))))
    "invalid agent_shield: expected object with optional boolean enabled/relocate_volatile/sort_tools/preserve_compaction")
   ((and (hash-key? obj "kv_cartridge")
         (not (%kv-cartridge-obj? (hash-get obj "kv_cartridge"))))
    "invalid kv_cartridge: expected object with non-empty string id and optional pin/ttl_ms")
   ((and (hash-key? obj "inference_program")
         (validate-inference-program-obj (hash-get obj "inference_program")))
    => (lambda (err) err))
   ((and (hash-key? obj "rlvr_rollout")
         (validate-rlvr-rollout-obj (hash-get obj "rlvr_rollout")))
    => (lambda (err) err))
   ((and (hash-table? (%rc-get obj "inference_program"))
         (hash-table? (%rc-get obj "rlvr_rollout")))
    "invalid request: inference_program and rlvr_rollout are mutually exclusive")
   ((and (or (hash-table? (%rc-get obj "inference_program"))
             (hash-table? (%rc-get obj "rlvr_rollout")))
         (or (eq? (%rc-get obj "stream") #t)
             (hash-table? (%rc-get obj "causal_context"))
             (hash-table? (%rc-get obj "plan_contract"))))
    "invalid request: inference_program/rlvr_rollout require stream=false and cannot combine with causal_context or plan_contract")
   (else #f)))
