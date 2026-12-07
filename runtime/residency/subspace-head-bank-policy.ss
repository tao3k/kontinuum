;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Policy Contracts for Resident I8MM Q6_K Head-Handle Bank,
;;; JSON-String-Aware SSE Finite-Float Sanitizer & Hardened HTTP/1.1 Target
;;; Validation (`ADR-0127`, `REQ-BANK-1..4`).
;;;
;;; Strictly Plane-2 (`RUNTIME_IMPORTS_SERVER=0`), zero FFI allocations,
;;; zero C/Metal/CUDA changes, zero sibling directory edits.

(import :tao3k/kontinuum/runtime/residency/microkernel-serving-governor)

(export +head-bank-max-slots-limit+
        +head-bank-default-max-slots+
        +head-bank-default-idle-ttl-ms+
        +head-bank-max-vocab-size+
        +head-bank-min-hidden-dim+
        +head-bank-max-hidden-dim+
        +head-bank-hidden-align+
        +head-bank-max-reqs-limit+
        +head-bank-max-logical-limit+
        +head-bank-max-cands-limit+
        +head-bank-q6k-superblock-bytes+
        +http-max-request-target-len+
        valid-i8mm-head-shape?
        validate-i8mm-head-request
        estimate-q6k-head-bytes
        head-slot-covers-request?
        select-lru-eviction-slot-index
        slot-idle-expired?
        head-bank-conservation-ok?
        sanitize-json-aware-sse-payload
        validate-http-request-target
        strict-idwr-emmu-exact-routes
        strict-idwr-emmu-route-allowed?)

(def +head-bank-max-slots-limit+      64)
(def +head-bank-default-max-slots+    8)
(def +head-bank-default-idle-ttl-ms+  30000)
(def +head-bank-max-vocab-size+       262144)
(def +head-bank-min-hidden-dim+       256)
(def +head-bank-max-hidden-dim+       8192)
(def +head-bank-hidden-align+         256)
(def +head-bank-max-reqs-limit+       256)
(def +head-bank-max-logical-limit+    4096)
(def +head-bank-max-cands-limit+      4096)
(def +head-bank-q6k-superblock-bytes+ 210)
(def +http-max-request-target-len+    2048)

;;; =========================================================================
;;; 1. Resident ADR-0113 Q6_K Head Shape, Key & Conservation Policy
;;; =========================================================================

(def (%exact-int? x)
  (and (integer? x) (exact? x)))

;; Mirrors C11 `kont_substrate_e2e_head_open` bounds (`substrate_unified_e2e_wave.c:92-95`).
(def (valid-i8mm-head-shape? vocab-size hidden-dim max-reqs max-cands)
  (and (%exact-int? vocab-size)
       (%exact-int? hidden-dim)
       (%exact-int? max-reqs)
       (%exact-int? max-cands)
       (>= vocab-size 1) (<= vocab-size +head-bank-max-vocab-size+)
       (>= hidden-dim +head-bank-min-hidden-dim+)
       (<= hidden-dim +head-bank-max-hidden-dim+)
       (= (modulo hidden-dim +head-bank-hidden-align+) 0)
       (>= max-reqs 1) (<= max-reqs +head-bank-max-reqs-limit+)
       (>= max-cands 1) (<= max-cands +head-bank-max-cands-limit+)
       (<= max-cands vocab-size)))

;; Fail-closed validation returning `(values ok? http-code reason-string)`.
(def (validate-i8mm-head-request tenant-u32 vocab-size hidden-dim max-reqs max-cands)
  (let-values (((tok? tc tmsg) (validate-u32-tenant-domain tenant-u32)))
    (cond
     ((not tok?) (values #f tc tmsg))
     ((not (valid-i8mm-head-shape? vocab-size hidden-dim max-reqs max-cands))
      (values #f 400 "invalid-i8mm-head-shape"))
     (else (values #t 200 "ok")))))

;; Exact Q6_K weight buffer size in bytes: `vocab_size * (hidden_dim / 256) * 210`.
(def (estimate-q6k-head-bytes vocab-size hidden-dim)
  (if (and (%exact-int? vocab-size) (%exact-int? hidden-dim)
           (>= vocab-size 1)
           (>= hidden-dim +head-bank-min-hidden-dim+)
           (= (modulo hidden-dim +head-bank-hidden-align+) 0))
    (* vocab-size (quotient hidden-dim +head-bank-hidden-align+) +head-bank-q6k-superblock-bytes+)
    0))

;; Strict same-tenant capacity-covering slot match (`REQ-BANK-1`).
;; Zero cross-tenant sharing: `slot-tenant` MUST equal `req-tenant` and be valid u32.
(def (head-slot-covers-request? slot-state slot-tenant slot-vocab slot-hidden
                                slot-max-reqs slot-max-cands
                                req-tenant req-vocab req-hidden req-reqs req-cands)
  (and (eq? slot-state 'idle)
       (valid-u32-tenant-domain? slot-tenant)
       (valid-u32-tenant-domain? req-tenant)
       (= slot-tenant req-tenant)
       (= slot-vocab req-vocab)
       (= slot-hidden req-hidden)
       (>= req-reqs 1) (<= req-reqs slot-max-reqs)
       (>= req-cands 1) (<= req-cands slot-max-cands)))

;; Pure LRU selector over a vector/list of `(idx state last-used-ms)` descriptors.
;; Returns the index of the oldest `'idle` slot, or `#f` if no idle slot exists.
;; Active (`'active`) and reserving (`'opening`) slots are NEVER eligible.
(def (select-lru-eviction-slot-index slot-descs)
  (let lp ((xs slot-descs) (best-idx #f) (best-ts #f))
    (if (null? xs)
      best-idx
      (let* ((d   (car xs))
             (idx (car d))
             (st  (cadr d))
             (ts  (caddr d)))
        (if (and (eq? st 'idle)
                 (or (not best-idx) (< ts best-ts)))
          (lp (cdr xs) idx ts)
          (lp (cdr xs) best-idx best-ts))))))

(def (slot-idle-expired? now-ms last-used-ms ttl-ms)
  (and (%exact-int? now-ms) (%exact-int? last-used-ms) (%exact-int? ttl-ms)
       (>= ttl-ms 0)
       (>= (- now-ms last-used-ms) ttl-ms)))

;; Exact handle conservation predicate (`REQ-BANK-2`).
(def (head-bank-conservation-ok? max-slots opened active opening idle closed
                                 evictions reaped draining?)
  (and (%exact-int? max-slots) (>= max-slots 1) (<= max-slots +head-bank-max-slots-limit+)
       (%exact-int? opened) (>= opened 0)
       (%exact-int? active) (>= active 0)
       (%exact-int? opening) (>= opening 0)
       (%exact-int? idle) (>= idle 0)
       (%exact-int? closed) (>= closed 0)
       (%exact-int? evictions) (>= evictions 0)
       (%exact-int? reaped) (>= reaped 0)
       (<= (+ active opening idle) max-slots)
       (= opened (+ active idle closed))
       (<= (+ evictions reaped) closed)
       (or (not draining?) (= idle 0))))

;;; =========================================================================
;;; 2. JSON-String-Aware SSE Finite-Float Sanitizer (`REQ-BANK-3`, `F16-v2`)
;;; =========================================================================

(def (%json-val-delim-char? (ch : :char))
  (or (char=? ch #\space)
      (char=? ch #\tab)
      (char=? ch #\newline)
      (char=? ch #\return)
      (char=? ch #\,)
      (char=? ch #\:)
      (char=? ch #\[)
      (char=? ch #\])
      (char=? ch #\{)
      (char=? ch #\})))

(def (%nonfinite-token-at? (s : :string) (i : :fixnum) (n : :fixnum))
  (and (fx<= (fx+ i 6) n)
       (let ((c0 (string-ref s i))
             (c1 (string-ref s (fx+ i 1)))
             (c2 (string-ref s (fx+ i 2)))
             (c3 (string-ref s (fx+ i 3)))
             (c4 (string-ref s (fx+ i 4)))
             (c5 (string-ref s (fx+ i 5))))
         (and (or (char=? c0 #\+) (char=? c0 #\-))
              (char=? c4 #\.)
              (char=? c5 #\0)
              (or (and (char=? c1 #\n) (char=? c2 #\a) (char=? c3 #\n))
                  (and (char=? c1 #\i) (char=? c2 #\n) (char=? c3 #\f)))))))

(def (%boundary-ok-at? (s : :string) (i : :fixnum) (tok-len : :fixnum) (n : :fixnum))
  (let ((end (fx+ i tok-len)))
    (and (or (fx= i 0) (%json-val-delim-char? (string-ref s (fx- i 1))))
         (or (fx= end n) (%json-val-delim-char? (string-ref s end))))))

;; State-machine lexer tracking double-quoted JSON strings and backslash escape
;; parity (`\"` keeps `in-str?=#t`; `\\"` exits `in-str?`). Resets string state
;; on raw unescaped newline (RFC 8259 forbids raw newlines inside JSON strings)
;; so one malformed SSE line cannot poison later frames.
;;
;; Replaces ONLY bare unquoted `+nan.0` / `-nan.0` / `+inf.0` / `-inf.0` at JSON
;; value boundaries with `null`, preserving quoted string literals bit-exact.
;; Returns `(values clean? sanitized-str replaced-count quoted-seen-count)`.
(def (sanitize-json-aware-sse-payload (sse-body : :string))
  (let ((n (string-length sse-body))
        (out (open-output-string)))
    (let lp ((i 0) (in-str? #f) (escaped? #f) (replaced 0) (quoted-seen 0))
      (if (fx>= i n)
        (values (fx= replaced 0) (get-output-string out) replaced quoted-seen)
        (let ((ch (string-ref sse-body i)))
          (cond
           (in-str?
            (cond
             (escaped?
              (write-char ch out)
              (lp (fx+ i 1)
                  (not (char=? ch #\newline))
                  #f replaced quoted-seen))
             ((char=? ch #\newline)
              ;; Raw newline terminates malformed line string state.
              (write-char ch out)
              (lp (fx+ i 1) #f #f replaced quoted-seen))
             ((char=? ch #\\)
              (write-char ch out)
              (lp (fx+ i 1) #t #t replaced quoted-seen))
             ((char=? ch #\")
              (write-char ch out)
              (lp (fx+ i 1) #f #f replaced quoted-seen))
             ((%nonfinite-token-at? sse-body i n)
              ;; Quoted non-finite literal: copy verbatim without mutating content!
              (display (substring sse-body i (fx+ i 6)) out)
              (lp (fx+ i 6) #t #f replaced (fx+ quoted-seen 1)))
             (else
              (write-char ch out)
              (lp (fx+ i 1) #t #f replaced quoted-seen))))
           (else
            (cond
             ((char=? ch #\")
              (write-char ch out)
              (lp (fx+ i 1) #t #f replaced quoted-seen))
             ((and (%nonfinite-token-at? sse-body i n)
                   (%boundary-ok-at? sse-body i 6 n))
              (display "null" out)
              (lp (fx+ i 6) #f #f (fx+ replaced 1) quoted-seen))
             (else
              (write-char ch out)
              (lp (fx+ i 1) #f #f replaced quoted-seen))))))))))

;;; =========================================================================
;;; 3. HTTP/1.1 Request-Target & Exact Island-3 Allowlist (`REQ-BANK-4`)
;;; =========================================================================

(def (%allowed-http-method? (m : :string))
  (or (string=? m "GET")
      (string=? m "POST")
      (string=? m "HEAD")
      (string=? m "DELETE")))

(def (%has-ctrl-or-backslash? (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let* ((ch (string-ref s i))
               (cp (char->integer ch)))
          (if (or (fx< cp 32) (fx= cp 127) (char=? ch #\\))
            #t
            (lp (fx+ i 1))))))))

(def (%has-pct-nul-or-crlf? (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i 3) n) #f)
       ((char=? (string-ref s i) #\%)
        (let ((h1 (char-downcase (string-ref s (fx+ i 1))))
              (h2 (char-downcase (string-ref s (fx+ i 2)))))
          (if (and (char=? h1 #\0)
                   (or (char=? h2 #\0) (char=? h2 #\a) (char=? h2 #\d)))
            #t
            (lp (fx+ i 1)))))
       (else (lp (fx+ i 1)))))))

(def (%split-query (raw-target : :string))
  (let ((n (string-length raw-target)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) (values raw-target ""))
       ((char=? (string-ref raw-target i) #\?)
        (values (substring raw-target 0 i) (substring raw-target (fx+ i 1) n)))
       (else (lp (fx+ i 1)))))))

(def (%has-dotdot-segment? (path : :string))
  (let ((n (string-length path)))
    (let lp ((i 0) (seg-start 0))
      (cond
       ((fx>= i n)
        (string=? (substring path seg-start n) ".."))
       ((char=? (string-ref path i) #\/)
        (if (string=? (substring path seg-start i) "..")
          #t
          (lp (fx+ i 1) (fx+ i 1))))
       (else (lp (fx+ i 1) seg-start))))))

(def (%has-encoded-dotdot? (path : :string))
  (let ((n (string-length path)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i 3) n) #f)
       ((and (char=? (string-ref path i) #\%)
             (char=? (string-ref path (fx+ i 1)) #\2)
             (char=? (char-downcase (string-ref path (fx+ i 2))) #\e))
        #t)
       (else (lp (fx+ i 1)))))))

;; Validates HTTP method and origin-form request-target (`RFC 9112`).
;; Returns `(values ok? http-code clean-path query-or-error)`.
(def (validate-http-request-target method raw-target)
  (cond
   ((or (not (string? method)) (not (string? raw-target)))
    (values #f 400 "" "non-string-http-target"))
   ((not (%allowed-http-method? method))
    (values #f 400 "" "disallowed-http-method"))
   ((or (fx= (string-length raw-target) 0)
        (fx> (string-length raw-target) +http-max-request-target-len+))
    (values #f 400 "" "invalid-request-target-length"))
   ((not (char=? (string-ref raw-target 0) #\/))
    (values #f 400 "" "request-target-must-start-with-slash"))
   ((%has-ctrl-or-backslash? raw-target)
    (values #f 400 "" "forbidden-control-char-or-backslash"))
   ((%has-pct-nul-or-crlf? raw-target)
    (values #f 400 "" "forbidden-encoded-nul-or-crlf"))
   (else
    (let-values (((path query) (%split-query raw-target)))
      (cond
       ((or (%has-dotdot-segment? path) (%has-encoded-dotdot? path))
        (values #f 400 "" "forbidden-path-traversal"))
       (else (values #t 200 path query)))))))

;; Exact allowlist for Island 3 `/v1/8d/emmu/*` and `/v1/mesh/emmu/*` POST routes
;; (`REQ-IDWR-73..85`), closing `F13` / `F13-ext` / `F13-ext2` / `F13-ext3` suffix
;; smuggling without editing `server/idwr-mesh/*`.
(def +idwr-emmu-exact-routes+
  '("/v1/8d/emmu/fork"
    "/v1/8d/emmu/park"
    "/v1/8d/emmu/recall"
    "/v1/8d/emmu/compact"
    "/v1/8d/emmu/feedback"
    "/v1/8d/emmu/super32-prune"
    "/v1/8d/emmu/escape"
    "/v1/8d/emmu/firewall-drill"
    "/v1/8d/emmu/bitplane-upgrade"
    "/v1/8d/emmu/wormhole-route"
    "/v1/8d/emmu/predictive-prefetch"
    "/v1/8d/emmu/universal-transfer"
    "/v1/mesh/emmu/cross-model-transfer"
    "/v1/mesh/emmu/cluster-transfer"
    "/v1/mesh/emmu/paged-bank/checkpoint"
    "/v1/mesh/emmu/paged-bank/rehydrate"
    "/v1/mesh/emmu/paged-bank/compact"))

(def (strict-idwr-emmu-exact-routes)
  +idwr-emmu-exact-routes+)

(def (%path-has-pfx? (pfx : :string) (path : :string))
  (let ((n (string-length pfx)))
    (and (fx>= (string-length path) n)
         (string=? (substring path 0 n) pfx))))

(def (strict-idwr-emmu-route-allowed? (path : :string))
  (if (or (%path-has-pfx? "/v1/8d/emmu/" path)
          (%path-has-pfx? "/v1/mesh/emmu/" path))
    (and (or (string=? path "/v1/mesh/emmu/paged-bank")
             (member path +idwr-emmu-exact-routes+))
         #t)
    #t))
