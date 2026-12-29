;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Pure HTTP/1.1 Request Parser & Native `:std/encoding/json`
;;; Serializer/Extractor for the Kontinuum IDWR Mesh Pure Native EMMU Cache Gateway
;;; (`server/http-plane/features/cluster-gateway/mesh-http-router.ss`, `REQ-IDWR-78`).
;;;   Uses Gerbil's standard `:std/encoding/json` (`string->json`, `json->string`,
;;;   `JSONReadOptions`) — ZERO hand-rolled `string-append` JSON assembly!

(export +http-max-content-length+
        http-str-find-sub
        http-str-prefix?
        http-str-suffix?
        http-rl-valid-target?
        http-rl-match?
        http-rl-prefix?
        http-rl-query-param-int
        http-parse-content-length
        http-parse-bearer-auth
        http-header-value-safe?
        http-utf8-byte-length
        http-format-response-head
        http-json-parse
        http-json-encode
        http-json-escape
        http-json-extract-str
        http-json-extract-last-content
        http-json-extract-int
        http-json-extract-valid-tenant
        http-resolve-tenant-domain
        http-json-extract-bool
        http-read-request
        http-req-bearer-token
        http-req-header
        http-write-json-response
        http-write-text-response
        (struct-out mesh-http-response-sink)
        mesh-http-begin-sse!
        mesh-http-write-sse-line!
        http-format-mesh-telemetry-json)

(import :std/encoding/json
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-status-from-string
                 host-http-response-write!
                 host-http-response-begin!
                 host-transport-buffered-writer-write-string-utf8
                 host-transport-buffered-writer-flush!)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-nibble-safe)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 str-trim str-prefix? str-suffix? str-find-sub))

(def +http-max-content-length+ 67108864) ;; 64 MiB fail-closed HTTP body cap

(def %json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "mesh-http-router missing key" k))))

;; Zero-allocation ASCII case-insensitive equality and prefix matching.
(def (%ascii-fold cp)
  (if (and (fx>= cp 65) (fx<= cp 90)) (fx+ cp 32) cp))

(def (%ascii-ci=? a b)
  (and (string? a) (string? b)
       (let ((na (string-length a)))
         (and (fx= na (string-length b))
              (let lp ((i 0))
                (cond ((fx>= i na) #t)
                      ((fx= (%ascii-fold (char->integer (string-ref a i)))
                            (%ascii-fold (char->integer (string-ref b i))))
                       (lp (fx+ i 1)))
                      (else #f)))))))

(def (%ascii-ci-prefix? pfx s)
  (and (string? pfx) (string? s)
       (let ((pn (string-length pfx))
             (sn (string-length s)))
         (and (fx<= pn sn)
              (let lp ((i 0))
                (cond ((fx>= i pn) #t)
                      ((fx= (%ascii-fold (char->integer (string-ref pfx i)))
                            (%ascii-fold (char->integer (string-ref s i))))
                       (lp (fx+ i 1)))
                      (else #f)))))))

;; Zero-allocation UTF-8 byte length scanner (avoids full temporary `u8vector`
;; allocation via `string->utf8` on every HTTP response).
(def (http-utf8-byte-length s)
  (if (not (string? s))
    0
    (let ((n (string-length s)))
      (let lp ((i 0) (bytes 0))
        (if (fx>= i n)
          bytes
          (let ((cp (char->integer (string-ref s i))))
            (lp (fx+ i 1)
                (fx+ bytes
                     (cond ((fx< cp #x80) 1)
                           ((fx< cp #x800) 2)
                           ((fx< cp #x10000) 3)
                           (else 4))))))))))

;; Rejects CR, LF, NUL, and non-HTAB control bytes to prevent HTTP response splitting.
(def (http-header-value-safe? s)
  (and (string? s)
       (let ((n (string-length s)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((cp (char->integer (string-ref s i))))
               (if (or (fx= cp 127)
                       (and (fx< cp 32) (not (fx= cp 9))))
                 #f
                 (lp (fx+ i 1)))))))))

;; Strict fail-closed `Content-Length` parser (closes CL smuggling via `"10, 20"`,
;; `"-5"`, `"1abc2"`, or unbounded integer overflow).
(def (http-parse-content-length raw)
  (if (not (string? raw))
    #f
    (let* ((n (string-length raw))
           (s (let skip-l ((i 0))
                (if (and (fx< i n)
                         (let ((c (string-ref raw i)))
                           (or (char=? c #\space) (char=? c #\tab) (char=? c #\return))))
                  (skip-l (fx+ i 1))
                  i)))
           (e (let skip-r ((j n))
                (if (and (fx> j s)
                         (let ((c (string-ref raw (fx- j 1))))
                           (or (char=? c #\space) (char=? c #\tab) (char=? c #\return))))
                  (skip-r (fx- j 1))
                  j))))
      (if (fx>= s e)
        #f
        (let lp ((i s) (acc 0))
          (if (fx>= i e)
            acc
            (let ((cp (char->integer (string-ref raw i))))
              (if (and (fx>= cp 48) (fx<= cp 57))
                (let ((nxt (fx+ (fx* acc 10) (fx- cp 48))))
                  (if (fx> nxt +http-max-content-length+)
                    #f
                    (lp (fx+ i 1) nxt)))
                #f))))))))

;; Strict zero-alloc-prefix `Authorization: Bearer <token>` extractor.
(def (http-parse-bearer-auth raw)
  (if (not (string? raw))
    #f
    (let ((trimmed (str-trim raw)))
      (if (%ascii-ci-prefix? "bearer " trimmed)
        (let ((tok (str-trim (substring trimmed 7 (string-length trimmed)))))
          (if (and (fx> (string-length tok) 0)
                   (http-header-value-safe? tok)
                   (let no-sp ((i 0) (tn (string-length tok)))
                     (cond ((fx>= i tn) #t)
                           ((char=? (string-ref tok i) #\space) #f)
                           (else (no-sp (fx+ i 1) tn)))))
            tok
            #f))
        #f))))

(def (%str-eq-at? hay off pat)
  (let ((hn (string-length hay)) (pn (string-length pat)))
    (and (fx>= off 0)
         (fx<= (fx+ off pn) hn)
         (let lp ((i 0))
           (cond ((fx>= i pn) #t)
                 ((char=? (string-ref hay (fx+ off i)) (string-ref pat i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (http-str-prefix? pfx s) (and (string? pfx) (string? s) (str-prefix? pfx s)))
(def (http-str-suffix? sfx s) (and (string? sfx) (string? s) (str-suffix? sfx s)))
(def (http-str-find-sub hay needle start)
  (and (string? hay) (string? needle) (fx> (string-length needle) 0)
       (fx>= start 0) (fx<= (fx+ start (string-length needle)) (string-length hay))
       (str-find-sub hay needle start)))

(def (%hex-val ch) (hex-nibble-safe ch))

;; Zero-allocation HTTP/1.1 request-line parser & fail-closed target validator (`F21`/`F23`).
;; Returns `(values meth-end tgt-start path-end tgt-end)` or `(values #f #f #f #f)`.
;; Rejects non-origin targets, control bytes, `\`, `#`, `..` path segments, and
;; malformed or `%00`/`%2e`/`%2f`/`%5c` percent-encoded traversal in the path.
(def (%rl-target-bounds rl)
  (if (not (string? rl))
    (values #f #f #f #f)
    (let ((n (string-length rl)))
      (let find-sp ((i 0))
        (cond
         ((fx>= i n) (values #f #f #f #f))
         ((char=? (string-ref rl i) #\space)
          (let ((ts (fx+ i 1)))
            (if (or (fx= i 0) (fx>= ts n) (not (char=? (string-ref rl ts) #\/)))
              (values #f #f #f #f)
              (let scan ((j ts) (pe #f) (seg-start (fx+ ts 1)))
                (if (or (fx>= j n)
                        (let ((c (string-ref rl j)))
                          (or (char=? c #\space) (char=? c #\return) (char=? c #\newline))))
                  (let* ((path-end (or pe j))
                         (seg-len  (fx- path-end seg-start)))
                    (if (and (not pe) (fx= seg-len 2)
                             (char=? (string-ref rl seg-start) #\.)
                             (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                      (values #f #f #f #f)
                      (values i ts path-end j)))
                  (let* ((c  (string-ref rl j))
                         (cp (char->integer c)))
                    (cond
                     ((or (fx< cp 32) (fx= cp 127) (char=? c #\\) (char=? c #\#))
                      (values #f #f #f #f))
                     ((and (not pe) (char=? c #\?))
                      (if (and (fx= (fx- j seg-start) 2)
                               (char=? (string-ref rl seg-start) #\.)
                               (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                        (values #f #f #f #f)
                        (scan (fx+ j 1) j seg-start)))
                     ((and (not pe) (char=? c #\/))
                      (if (and (fx= (fx- j seg-start) 2)
                               (char=? (string-ref rl seg-start) #\.)
                               (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                        (values #f #f #f #f)
                        (scan (fx+ j 1) #f (fx+ j 1))))
                     ((and (not pe) (char=? c #\%))
                      (let ((h1 (and (fx< (fx+ j 2) n) (%hex-val (string-ref rl (fx+ j 1)))))
                            (h2 (and (fx< (fx+ j 2) n) (%hex-val (string-ref rl (fx+ j 2))))))
                        (if (and h1 h2)
                          (let ((b (fx+ (fx* h1 16) h2)))
                            (if (or (fx= b 0) (fx= b #x2e) (fx= b #x2f) (fx= b #x5c))
                              (values #f #f #f #f)
                              (scan (fx+ j 3) #f seg-start)))
                          (values #f #f #f #f))))
                     (else (scan (fx+ j 1) pe seg-start)))))))))
         (else
          (let ((cp (char->integer (string-ref rl i))))
            (if (and (fx>= cp 65) (fx<= cp 90))
              (find-sp (fx+ i 1))
              (values #f #f #f #f)))))))))

(def (http-rl-valid-target? rl)
  (let-values (((me _ts _pe _te) (%rl-target-bounds rl)))
    (and me #t)))

(def (http-rl-match? rl method exact-path)
  (if (not (and (string? method) (string? exact-path)))
    #f
    (let-values (((me ts pe _te) (%rl-target-bounds rl)))
      (and me
           (fx= me (string-length method))
           (%str-eq-at? rl 0 method)
           (fx= (fx- pe ts) (string-length exact-path))
           (%str-eq-at? rl ts exact-path)))))

(def (http-rl-prefix? rl method path-prefix)
  (if (not (and (string? method) (string? path-prefix)))
    #f
    (let-values (((me ts pe _te) (%rl-target-bounds rl)))
      (and me
           (fx= me (string-length method))
           (%str-eq-at? rl 0 method)
           (fx>= (fx- pe ts) (string-length path-prefix))
           (%str-eq-at? rl ts path-prefix)))))

;; Strictly parse an integer query parameter `key=<digits>` after `?` in the request target.
(def (http-rl-query-param-int rl key default-val min-val max-val)
  (if (or (not (string? key)) (fx= (string-length key) 0) (> min-val max-val))
    default-val
    (let-values (((me _ts pe te) (%rl-target-bounds rl)))
      (if (or (not me) (fx>= (fx+ pe 1) te))
        default-val
        (let ((klen (string-length key))
              (q0   (fx+ pe 1)))
          (let lp ((i q0))
            (cond
             ((fx> (fx+ i klen 1) te) default-val)
             ((and (or (fx= i q0) (char=? (string-ref rl (fx- i 1)) #\&))
                   (%str-eq-at? rl i key)
                   (char=? (string-ref rl (fx+ i klen)) #\=))
              (let ((ds (fx+ i klen 1)))
                (let dig ((j ds) (acc 0))
                  (if (and (fx< j te) (char-numeric? (string-ref rl j)))
                    (let ((d (fx- (char->integer (string-ref rl j)) 48)))
                      (dig (fx+ j 1) (if (> acc max-val) acc (+ (* acc 10) d))))
                    (if (and (fx> j ds)
                             (or (fx= j te) (char=? (string-ref rl j) #\&)))
                      (min max-val (max min-val acc))
                      default-val)))))
             (else (lp (fx+ i 1))))))))))

(def (http-json-parse body)
  (with-exception-catcher
    (lambda (_e) (make-hash-table))
    (lambda ()
      (let ((obj (and (string? body)
                      (> (string-length body) 0)
                      (string->json body %json-read-opts))))
        (if (hash-table? obj) obj (make-hash-table))))))

(def (http-json-encode obj)
  (json->string obj))

;; Encode a string via native JSON and strip the surrounding quotes for string helpers.
(def (http-json-escape s)
  (let ((enc (json->string s)))
    (substring enc 1 (- (string-length enc) 1))))

(def (http-json-extract-str body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (if (string? v) v default-val)))

(def (http-json-extract-last-content body default-val)
  (let* ((obj  (if (hash-table? body) body (http-json-parse body)))
         (msgs (hash-get obj "messages")))
    (if (and (pair? msgs))
      (let lp ((xs msgs) (last-c #f))
        (if (null? xs)
          (or last-c (http-json-extract-str obj "prompt" default-val))
          (let* ((m (car xs))
                 (c (and (hash-table? m) (hash-get m "content"))))
            (lp (cdr xs) (if (string? c) c last-c)))))
      (http-json-extract-str obj "prompt" default-val))))

(def (http-json-extract-int body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (cond ((and (real? v) (integer? v) (finite? v)) (inexact->exact v))
          ((and (real? v) (finite? v))              (inexact->exact (round v)))
          (else default-val))))

;; Strict positive u32 tenant-domain extractor (zero implicit `1001` default; closes `F21`/`F23`).
(def (http-json-extract-valid-tenant body)
  (let* ((obj (if (hash-table? body) body (http-json-parse body))))
    (and (hash-table? obj)
         (hash-key? obj "tenant_domain")
         (let ((v (hash-get obj "tenant_domain")))
           (and (integer? v) (exact? v) (>= v 1) (<= v #xffffffff) v)))))

;; Authenticated fail-closed tenant-domain resolution (`REQ-JPROTO-58`, `ADR-0164`):
;;   - When `"tenant_domain"` is present in `obj`, validate strictly (return `#f` on malformed).
;;   - When omitted, inherit the authenticated `tenant-domain` from `auth` (prevents a scoped
;;     tenant token from falling back to `1001` by omitting `"tenant_domain"`), defaulting to
;;     `1001` only when unauthenticated/admin AND `"tenant_domain"` is absent.
(def (http-resolve-tenant-domain body (auth #f))
  (let ((obj (if (hash-table? body) body (http-json-parse body))))
    (if (and (hash-table? obj) (hash-key? obj "tenant_domain"))
      (http-json-extract-valid-tenant obj)
      (let* ((ap (and (pair? auth) (assoc 'tenant-domain auth)))
             (av (and ap (cdr ap))))
        (if (and (integer? av) (exact? av) (>= av 1) (<= av #xffffffff))
          av
          1001)))))

(def (http-json-extract-bool body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (if (boolean? v) v default-val)))

(def (%trim-header-val s) (str-trim s))

(def (http-req-bearer-token req)
  (if (and (pair? req) (pair? (cdr req)) (pair? (cddr req)))
    (caddr req)
    #f))

(def (http-req-header req name default-val)
  (let ((hdrs (and (pair? req) (pair? (cdr req)) (pair? (cddr req)) (pair? (cdddr req))
                   (cadddr req))))
    (cond
      ((and (string? name) (procedure? hdrs))
       (let ((v (hdrs name "")))
         (if (and (string? v) (fx> (string-length v) 0)) v default-val)))
      ((and (string? name) (pair? hdrs))
       (let lp ((xs hdrs))
         (cond ((null? xs) default-val)
               ((and (pair? (car xs)) (%ascii-ci=? (caar xs) name)) (cdar xs))
               (else (lp (cdr xs))))))
      (else default-val))))

(def (%split-header-pair h)
  (let ((n (string-length h)))
    (let lp ((i 0))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref h i) #\:)
             (cons (string-downcase (substring h 0 i))
                   (%trim-header-val (substring h (fx+ i 1) n))))
            (else (lp (fx+ i 1)))))))

(def (http-read-request conn)
  (let ((line (read-line conn)))
    (if (eof-object? line)
      #f
      (let* ((n (string-length line))
             (clean (if (and (fx> n 0) (char=? (string-ref line (fx- n 1)) #\return))
                      (substring line 0 (fx- n 1))
                      line))
             (hdrs
               (let lp ((len #f) (bad-cl? #f) (bearer #f) (halist '()))
                 (let ((h (read-line conn)))
                   (cond ((eof-object? h) (list (or len 0) bad-cl? bearer (reverse halist)))
                         ((or (string=? h "") (string=? h "\r"))
                          (list (or len 0) bad-cl? bearer (reverse halist)))
                         (else
                          (let* ((kv (%split-header-pair h))
                                 (nxt-ha (if kv (cons kv halist) halist)))
                            (cond
                             ((%ascii-ci-prefix? "content-length:" h)
                              (let ((v (http-parse-content-length (substring h 15 (string-length h)))))
                                (if (or (not v) (and len (not (fx= len v))))
                                  (lp len #t bearer nxt-ha)
                                  (lp v bad-cl? bearer nxt-ha))))
                             ((%ascii-ci-prefix? "authorization:" h)
                              (let ((tok (http-parse-bearer-auth (substring h 14 (string-length h)))))
                                (lp len bad-cl? tok nxt-ha)))
                             (else (lp len bad-cl? bearer nxt-ha))))))))))
        (let ((clen    (car hdrs))
              (bad-cl? (cadr hdrs))
              (bearer  (caddr hdrs))
              (halist  (cadddr hdrs)))
          (if bad-cl?
            #f
            (let ((body (if (fx> clen 0)
                          (let ((out (open-output-string)))
                            (let r ((got 0))
                              (when (fx< got clen)
                                (let ((c (read-char conn)))
                                  (unless (eof-object? c)
                                    (write-char c out)
                                    (let ((cp (char->integer c)))
                                      (r (fx+ got (cond ((fx< cp #x80) 1)
                                                        ((fx< cp #x800) 2)
                                                        ((fx< cp #x10000) 3)
                                                        (else 4)))))))))
                            (get-output-string out))
                          "")))
              (list clean body bearer halist))))))))

(def (%format-extra-headers hdrs)
  (if (or (not (pair? hdrs)) (null? hdrs))
    ""
    (let ((out (open-output-string)))
      (for-each
        (lambda (h)
          (when (and (pair? h) (string? (car h)))
            (let ((k (car h))
                  (v (if (string? (cdr h)) (cdr h) (number->string (cdr h)))))
              (unless (and (fx> (string-length k) 0)
                           (http-header-value-safe? k)
                           (http-header-value-safe? v))
                (error "mesh-http-router: CRLF/control injection in response header" k))
              (display k out)
              (display ": " out)
              (display v out)
              (display "\r\n" out))))
        hdrs)
      (get-output-string out))))

;; Pure zero-I/O HTTP/1.1 response header builder with fail-closed CRLF guards.
(def (http-format-response-head status-str content-type byte-len (extra-headers '()))
  (unless (and (string? status-str) (fx> (string-length status-str) 0)
               (http-header-value-safe? status-str))
    (error "mesh-http-router: unsafe HTTP status line" status-str))
  (unless (and (string? content-type) (fx> (string-length content-type) 0)
               (http-header-value-safe? content-type))
    (error "mesh-http-router: unsafe Content-Type header" content-type))
  (unless (and (fixnum? byte-len) (fx>= byte-len 0))
    (error "mesh-http-router: negative Content-Length" byte-len))
  (string-append "HTTP/1.1 " status-str "\r\n"
                 "Content-Type: " content-type "\r\n"
                 (%format-extra-headers extra-headers)
                 "Content-Length: " (number->string byte-len) "\r\n"
                 "Connection: close\r\n\r\n"))

;; Native Gerbil `:std/net/http/server` response sink wrapper (`ZeroSpawnEgressTileQuantumAndHttpBridgeLaw.lean`):
;; routes responses cleanly through Tier-1 `HostHttpServerCap.` with ZERO hand-rolled HTTP/1.1 framing.
(defstruct mesh-http-response-sink (resp) transparent: #t final: #t)

(def (%normalize-safe-headers hdrs)
  (if (or (not (pair? hdrs)) (null? hdrs))
    '()
    (let lp ((xs hdrs) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((h (car xs)))
          (if (and (pair? h) (string? (car h)))
            (let ((k (car h))
                  (v (if (string? (cdr h)) (cdr h) (number->string (cdr h)))))
              (unless (and (fx> (string-length k) 0)
                           (http-header-value-safe? k)
                           (http-header-value-safe? v))
                (error "mesh-http-router: CRLF/control injection in response header" k))
              (lp (cdr xs) (cons (cons k v) acc)))
            (lp (cdr xs) acc)))))))

(def (http-write-json-response conn status-str payload extra-headers: (p-extra '()))
  (let ((json-body (if (string? payload) payload (json->string payload))))
    (if (mesh-http-response-sink? conn)
      (host-http-response-write!
        (mesh-http-response-sink-resp conn)
        (host-http-status-from-string status-str)
        (cons '("Content-Type" . "application/json") (%normalize-safe-headers p-extra))
        (string->utf8 json-body))
      (let ((byte-len (http-utf8-byte-length json-body)))
        (display (string-append (http-format-response-head status-str "application/json" byte-len p-extra)
                                json-body)
                 conn)
        (force-output conn)))))

(def (http-write-text-response conn status-str content-type body-str)
  (if (mesh-http-response-sink? conn)
    (host-http-response-write!
      (mesh-http-response-sink-resp conn)
      (host-http-status-from-string status-str)
      (list (cons "Content-Type" content-type))
      (string->utf8 body-str))
    (let ((byte-len (http-utf8-byte-length body-str)))
      (display (string-append (http-format-response-head status-str content-type byte-len '())
                              body-str)
               conn)
      (force-output conn))))

(def (mesh-http-begin-sse! conn status-str (extra-headers '()))
  (let ((safe-extra (%normalize-safe-headers extra-headers)))
    (if (mesh-http-response-sink? conn)
      (cons 'native-bw
            (host-http-response-begin!
              (mesh-http-response-sink-resp conn)
              (host-http-status-from-string status-str)
              (append '(("Content-Type" . "text/event-stream")
                        ("Cache-Control" . "no-cache"))
                      safe-extra)))
      (begin
        (display (string-append "HTTP/1.1 " status-str "\r\n"
                                "Content-Type: text/event-stream\r\n"
                                "Cache-Control: no-cache\r\n")
                 conn)
        (for-each (lambda (h)
                    (display (string-append (car h) ": " (cdr h) "\r\n") conn))
                  safe-extra)
        (display "Connection: close\r\n\r\n" conn)
        (force-output conn)
        conn))))

(def (mesh-http-write-sse-line! sse-out line)
  (if (and (pair? sse-out) (eq? (car sse-out) 'native-bw))
    (let ((bw (cdr sse-out)))
      (host-transport-buffered-writer-write-string-utf8 bw (string-append line "\n"))
      (host-transport-buffered-writer-flush! bw))
    (begin
      (display (string-append line "\n") sse-out)
      (force-output sse-out))))

(def (http-format-mesh-telemetry-json t)
  (let* ((p-gb   (assoc 'co-resident-gb t))
         (p-mdls (assoc 'configured-models t))
         (gb     (if p-gb (cdr p-gb) 0.0))
         (mdls   (if p-mdls (cdr p-mdls) '())))
    (json->string
      (list->hash-table
        `(("co_resident_models"            . ,(%alist-ref t 'co-resident-models))
          ("co_resident_gb"                . ,gb)
          ("models"                        . ,mdls)
        ("aux_router_ram_mb"             . 0)
        ("total_requests"                . ,(%alist-ref t 'total-requests))
        ("total_tokens_streamed"         . ,(%alist-ref t 'total-tokens-streamed))
        ("endo_gate_invocations"         . ,(%alist-ref t 'endo-gate-invocations))
        ("endo_early_exits"              . ,(%alist-ref t 'endo-early-exits))
        ("endo_ood_escalations"          . ,(%alist-ref t 'endo-ood-escalations))
        ("model_reload_count"            . ,(%alist-ref t 'model-reload-count))
        ("distinct_models_served"        . ,(%alist-ref t 'distinct-models-served))
        ("peak_phys_mb"                  . ,(%alist-ref t 'peak-phys-mb))
        ("peak_mtl_mb"                   . ,(%alist-ref t 'peak-mtl-mb))
        ("darwin_headroom_mb"            . ,(%alist-ref t 'darwin-headroom-mb))
        ("anon_slab_bytes"               . ,(%alist-ref t 'anon-slab-bytes))
        ("neon_lm_head_used"             . ,(%alist-ref t 'neon-lm-head-used))
        ("total_nan_inf"                 . ,(%alist-ref t 'total-nan-inf))
        ("cache_engine"                  . "emmu-cache")
        ("emmu_cache_native_only"        . ,(%alist-ref t 'emmu-cache-native-only))
        ("emmu_planes_disjoint"          . ,(%alist-ref t 'planes-disjoint))
        ("emmu_publishes"                . ,(%alist-ref t 'emmu-publishes))
        ("emmu_ghost_hits"               . ,(%alist-ref t 'emmu-ghost-hits))
        ("emmu_forks"                    . ,(%alist-ref t 'emmu-forks))
        ("emmu_parks"                    . ,(%alist-ref t 'emmu-parks))
        ("emmu_recalls"                  . ,(%alist-ref t 'emmu-recalls))
        ("emmu_pack_dedup_hits"          . ,(%alist-ref t 'pack-dedup-hits))
        ("emmu_pack_dedup_saved_bytes"   . ,(%alist-ref t 'pack-dedup-saved-bytes))
        ("emmu_pack_restore_syscalls"    . ,(%alist-ref t 'pack-restore-syscalls))
        ("emmu_compacts"                 . ,(%alist-ref t 'pack-compacts))
        ("emmu_pack_generation"          . ,(%alist-ref t 'pack-generation))
        ("emmu_pack_retracted_after"     . ,(%alist-ref t 'pack-retracted-after))
        ("emmu_tenant_rejects"           . ,(%alist-ref t 'tenant-rejects))
        ("emmu_absorbs"                  . ,(%alist-ref t 'emmu-absorbs))
        ("emmu_reject_rollbacks"         . ,(%alist-ref t 'emmu-reject-rollbacks))
        ("emmu_dred_invalidations"       . ,(%alist-ref t 'emmu-dred-invalidations))
        ("emmu_firewall_rollbacks"       . ,(%alist-ref t 'emmu-firewall-rollbacks))
        ("emmu_rollback_restore_syscalls" . ,(%alist-ref t 'emmu-rollback-restore-syscalls))
        ("emmu_s32_neon_parity"          . ,(%alist-ref t 'emmu-s32-neon-parity))
        ("emmu_s32_last_pruned"          . ,(%alist-ref t 'emmu-s32-last-pruned))
        ("emmu_s32_last_sink_local_kept" . ,(%alist-ref t 'emmu-s32-last-sink-local-kept))
        ("emmu_s32_last_iso_excluded"    . ,(%alist-ref t 'emmu-s32-last-iso-excluded))
        ("universal_basis_transfers"     . ,(%alist-ref t 'ub-transfers))
        ("universal_qwen_capture_bps"    . ,(%alist-ref t 'ub-qwen-capture-bps))
        ("universal_gemma_capture_bps"   . ,(%alist-ref t 'ub-gemma-capture-bps))
        ("universal_ood_offset_bps"      . ,(%alist-ref t 'ub-ood-offset-bps))
        ("universal_disk_reads"          . ,(%alist-ref t 'ub-disk-reads))
        ("cross_model_transfer_runs"     . ,(%alist-ref t 'cm-transfer-runs))
        ("cross_model_ood_before"        . ,(%alist-ref t 'cm-gemma-ood-before))
        ("cross_model_ood_after"         . ,(%alist-ref t 'cm-gemma-ood-after))
        ("cross_model_domain_a_retain"   . ,(%alist-ref t 'cm-domain-a-retain-ood))
        ("cross_model_early_exit"        . ,(%alist-ref t 'cm-early-exit-unlocked))
        ("cross_model_rollback_ok"       . ,(%alist-ref t 'cm-rollback-ok))
        ("cross_model_disk_reads"        . ,(%alist-ref t 'cm-disk-gguf-reads))
        ("multicluster_transfer_runs"    . ,(%alist-ref t 'mc-transfer-runs))
        ("multicluster_unique_subwords"  . ,(%alist-ref t 'mc-total-unique-subwords))
        ("multicluster_active_gemma"     . ,(%alist-ref t 'mc-active-clusters-gemma))
        ("multicluster_active_qwen"      . ,(%alist-ref t 'mc-active-clusters-qwen))
        ("multicluster_single_overflow"  . ,(%alist-ref t 'mc-single-overflow-ood))
        ("multicluster_gemma_all3_ood"   . ,(%alist-ref t 'mc-gemma-all3-ood-after))
        ("multicluster_qwen_all3_ood"    . ,(%alist-ref t 'mc-qwen-all3-ood-after))
        ("multicluster_recall_ok"        . ,(%alist-ref t 'mc-cluster-recall-ok))
        ("multicluster_recall_syscalls"  . ,(%alist-ref t 'mc-cluster-recall-syscalls))
        ("paged_bank_chat_turns"         . ,(%alist-ref t 'pm-chat-turns))
        ("paged_bank_k_max"              . ,(%alist-ref t 'pm-k-max-cap))
        ("paged_bank_total_clusters"     . ,(%alist-ref t 'pm-total-clusters))
        ("paged_bank_peak_active_ram"    . ,(%alist-ref t 'pm-peak-active-clusters))
        ("paged_bank_unique_subwords"    . ,(%alist-ref t 'pm-total-unique-subwords))
        ("paged_bank_cold_parked"        . ,(%alist-ref t 'pm-cold-clusters-parked))
        ("paged_bank_revisit_recalled"      . ,(%alist-ref t 'pm-revisit-recalled))
        ("paged_bank_revisit_recalls_total" . ,(%alist-ref t 'pm-revisit-recalls-total))
        ("paged_bank_revisit_syscalls"      . ,(%alist-ref t 'pm-revisit-syscalls))
        ("paged_bank_revisit_ood_after"     . ,(%alist-ref t 'pm-revisit-ood-after))
        ("paged_bank_revisit_early_exit"    . ,(%alist-ref t 'pm-revisit-early-exit))
        ("paged_bank_tenant_rejects"        . ,(%alist-ref t 'pm-tenant-rejects))
        ("paged_bank_distinct_tenants"      . ,(%alist-ref t 'pm-distinct-tenants))
        ("paged_bank_online_compactions"    . ,(%alist-ref t 'pm-online-compactions))
        ("paged_bank_retracted_clusters"    . ,(%alist-ref t 'pm-retracted-clusters))
        ("paged_bank_pack_generation"       . ,(%alist-ref t 'pm-pack-generation))
        ("paged_bank_pack_retracted_after"  . ,(%alist-ref t 'pm-pack-retracted-after)))))))
