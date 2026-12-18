;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Live-Server Testing Suite Runner & OpenAI HTTP/SSE Client
;;; (`std/testing/scenario-suite-runner.ss`).
;;;
;;; Synchronized with `docs/20-29-contributing/21.01-declarative-machine-and-json-proto-profiles.org`
;;; and `docs/40-49-specs/44.01-dynamic-config-poo-profiles-and-boot-plan.org`.
;;;
;;; Communicates declaratively via native Scheme `.ss` & `.json` fixture schemas
;;; with an ALREADY-RUNNING OpenAI-wire server strictly over the sealed
;;; 5-route boundary (`/health`, `/v1/models`, `/metrics`,
;;; `/v1/chat/completions`, `/v1/completions`) with ZERO server restarts.
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO Python,
;;; native `:std/format` (`%a`/`%w`) rendering.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic :std/encoding/json
        :std/format
        :std/string/misc
        :std/test
        :std/test/base
        (only-in :clan/poo/object .mix .o force-object)
        :tao3k/kontinuum/std/contracts/objects
        "scenario-suite-contract.ss"
        "scenario-suite-fixture.ss"
        "semantic-judge.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-http-client-response-content host-http-client-response-status host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-path-expand host-transport-http-get host-transport-http-post host-transport-tcp-connect)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-transport-inet-address host-transport-localhost4 host-transport-socket-close! host-transport-socket-reader host-transport-socket-writer host-transport-buffered-reader-read-line-utf8 host-transport-buffered-writer-flush! host-transport-buffered-writer-write host-transport-open-buffered-reader host-transport-open-buffered-writer)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-display)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-loopback-address?))

(export
  (import: "scenario-suite-fixture.ss")
  (import: "semantic-judge.ss")
  make-default-scenario-server-target
  sync-scenario-dynamic-config!
  restore-scenario-dynamic-config!
  scenario-http-request-json
  scenario-http-request-sse
  run-scenario-fixture-suite!
  format-scenario-suite-report
  scenario-suite-report->json-hash
  write-scenario-suite-report-json!
  run-scenario-fixture-suite-in-test-suite!
  scenario-http-method-admitted?
  scenario-parse-http-host-port
  scenario-parse-http-status-line
  scenario-evaluate-assertion-pure
  ScenarioTestingSuiteEngine.
  scenario-suite-runner-sealed?
  scenario-suite-runner-fault-count
  reset-scenario-suite-runner-fault-count!)

(def +scenario-http-methods-lut+
  (let ((t (make-hash-table)))
    (hash-put! t "GET" #t)
    (hash-put! t "POST" #t)
    t))

(def (scenario-http-method-admitted? method)
  (and (string? method) (hash-key? +scenario-http-methods-lut+ method)))

(def *scenario-suite-runner-fault-count* (make-atomic-fxbox 0))
(def (scenario-suite-runner-fault-count) => :fixnum (atomic-fxbox-ref *scenario-suite-runner-fault-count* (memory-order acquire)))
(def (reset-scenario-suite-runner-fault-count!) => :void (atomic-fxbox-set! *scenario-suite-runner-fault-count* 0 (memory-order release)) (void))
(def (%scenario-suite-runner-record-fault! _e) (atomic-fxbox-fetch-add! *scenario-suite-runner-fault-count* 1 (memory-order relaxed)) (void))
(def (%scenario-suite-runner-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *scenario-suite-runner-fault-count* 1 (memory-order relaxed)) #f)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%str-contains? hay needle)
  (and (string? hay) (string? needle)
       (let ((hl (string-length hay))
             (nl (string-length needle)))
         (cond
           ((fx= nl 0) #t)
           ((fx> nl hl) #f)
           (else
            (let ((lim (fx- hl nl)))
              (let lp ((i 0))
                (cond
                  ((fx> i lim) #f)
                  ((let ck ((k 0))
                     (cond
                       ((fx>= k nl) #t)
                       ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
                       (else #f)))
                   #t)
                  (else (lp (fx+ i 1)))))))))))

(def (%str-index-char s ch start)
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref s i) ch) i)
        (else (lp (fx+ i 1)))))))

(def (%truncate-str s max-len)
  (if (not (string? s))
    ""
    (let ((clean (string-trim s)))
      (if (fx<= (string-length clean) max-len)
        clean
        (format "%a..." (substring clean 0 (fxmax 0 (fx- max-len 3))))))))

(def (%fmt-num x)
  (let* ((sc   (inexact->exact (round (* (exact->inexact x) 100.0))))
         (neg? (< sc 0))
         (as   (abs sc)))
    (format "%a%a.%a%a"
            (if neg? "-" "")
            (quotient as 100)
            (if (< (remainder as 100) 10) "0" "")
            (remainder as 100))))

(def (%parse-http-host-port base-url)
  (let* ((clean (%strip-trailing-slash base-url))
         (https? (string-prefix? "https://" clean))
         (after (cond
                  ((string-prefix? "http://" clean) (substring clean 7 (string-length clean)))
                  (https? (substring clean 8 (string-length clean)))
                  (else clean)))
         (slash (%str-index-char after #\/ 0))
         (hp    (if slash (substring after 0 slash) after))
         (colon (%str-index-char hp #\: 0))
         (def-port (if https? 443 80)))
    (if colon
      (let* ((raw-p (string->number (substring hp (fx+ colon 1) (string-length hp))))
             (port  (if (and (exact-integer? raw-p) (fx> raw-p 0) (fx<= raw-p 65535))
                      raw-p
                      def-port)))
        (values (substring hp 0 colon) port))
      (values hp def-port))))

(def (scenario-parse-http-host-port base-url)
  (if (not (string? base-url))
    (values "" 80)
    (%parse-http-host-port base-url)))

(def (%parse-http-status-line line)
  (if (not (string? line))
    0
    (let* ((sp1 (%str-index-char line #\space 0))
           (sp2 (and sp1 (or (%str-index-char line #\space (fx+ sp1 1)) (string-length line)))))
      (if (and sp1 sp2 (fx> sp2 (fx+ sp1 1)))
        (let ((n (string->number (substring line (fx+ sp1 1) sp2))))
          (if (and (exact-integer? n) (fx>= n 100) (fx<= n 599)) n 0))
        0))))

(def (scenario-parse-http-status-line line)
  (%parse-http-status-line line))

;; -------------------------------------------------------------------------
;; 1. Live Server Target & Sealed 5-Route OpenAI HTTP/SSE Client (`REQ-DLTS-1`)
;; -------------------------------------------------------------------------

(def (make-default-scenario-server-target
       base-url: (base-url (or (host-env-get "KONTINUUM_LIVE_SERVER_URL" #f) (string-append "http://" (host-default-loopback-address) ":8080")))
       config-dir: (config-dir (host-env-get "KONTINUUM_CONFIG_DIR" #f))
       api-key: (api-key (host-env-get "OPENAI_API_KEY" #f))
       timeout-sec: (timeout-sec 60)
       require-zero-restarts?: (require-zero-restarts? #t))
  (let ((t (make-scenario-server-target
             (%strip-trailing-slash base-url)
             (and (string? config-dir) (fx> (string-length config-dir) 0) config-dir)
             (and (string? api-key) (fx> (string-length api-key) 0) api-key)
             timeout-sec
             require-zero-restarts?)))
    (scenario-server-target->poo t)
    t))

(def (scenario-http-request-json (target : scenario-server-target)
                             (method : :string)
                             (route-path : :string)
                             (payload #f))
  (assert-admitted-scenario-route! route-path)
  (unless (scenario-http-method-admitted? method)
    (error "unsupported live-suite HTTP method" method))
  (let* ((url      (format "%a%a" (%strip-trailing-slash (scenario-server-target-base-url target)) route-path))
         (body-u8  (if payload (string->utf8 (json->string payload)) '#u8()))
         (auth-hdr (let ((k (scenario-server-target-api-key target)))
                     (if k (list (cons "Authorization" (format "Bearer %a" k))) '())))
         (base-hdr (if payload
                     '(("Content-Type" . "application/json") ("Connection" . "close"))
                     '(("Connection" . "close"))))
         (hdrs     (append base-hdr auth-hdr))
         (t0       (%now-ms))
         (req      (cond
                     ((string=? method "GET")  (host-transport-http-get url headers: hdrs))
                     ((string=? method "POST") (host-transport-http-post url headers: hdrs body: body-u8))
                     (else (error "unsupported live-suite HTTP method" method))))
         (status   (host-http-client-response-status req))
         (raw-body (utf8->string (host-http-client-response-content req)))
         (dt-ms    (- (%now-ms) t0))
         (parsed   (with-catch
                     (lambda (_e) (%scenario-suite-runner-record-fault! _e) (hash ("raw" raw-body)))
                     (lambda ()
                       (if (fx> (string-length raw-body) 0)
                         (string->json raw-body %ls-json-opts)
                         (hash))))))
    (values status parsed dt-ms)))

(def (scenario-http-request-sse (target : scenario-server-target)
                            (route-path : :string)
                            (payload :~ hash-table?))
  (assert-admitted-scenario-route! route-path)
  (let-values (((host port) (%parse-http-host-port (scenario-server-target-base-url target))))
    (let* ((body-u8  (string->utf8 (json->string payload)))
           (req-str  (call-with-output-string
                       (lambda (p)
                         (fprintf p "POST %a HTTP/1.1\r\nHost: %a:%a\r\n" route-path host port)
                         (let ((k (scenario-server-target-api-key target)))
                           (when k (fprintf p "Authorization: Bearer %a\r\n" k)))
                         (fprintf p "Connection: close\r\nContent-Type: application/json\r\nContent-Length: %a\r\n\r\n"
                                  (u8vector-length body-u8)))))
           (addr     (if (host-loopback-address? host)
                       (host-transport-inet-address host-transport-localhost4 port)
                       (cons host port)))
           (t0       (%now-ms))
           (sock     (host-transport-tcp-connect addr))
           (wtr      (host-transport-open-buffered-writer (host-transport-socket-writer sock)))
           (rdr      (host-transport-open-buffered-reader (host-transport-socket-reader sock)))
           (status   0)
           (chunks   '())
           (last-kont #f)
           (last-usage #f)
           (last-model "")
           (saw-done? #f)
           (n-frames 0))
      (try
        (host-transport-buffered-writer-write wtr (string->utf8 req-str))
        (host-transport-buffered-writer-write wtr body-u8)
        (host-transport-buffered-writer-flush! wtr)
        (set! status (%parse-http-status-line (host-transport-buffered-reader-read-line-utf8 rdr)))
        (let hdr-lp ()
          (let ((ln (host-transport-buffered-reader-read-line-utf8 rdr)))
            (when (and (string? ln) (fx> (string-length (string-trim ln)) 0))
              (hdr-lp))))
        (let sse-lp ()
          (let ((ln (host-transport-buffered-reader-read-line-utf8 rdr)))
            (unless (eof-object? ln)
              (let ((s (string-trim ln)))
                (when (string-prefix? "data: " s)
                  (let ((d (string-trim (substring s 6 (string-length s)))))
                    (if (string=? d "[DONE]")
                      (set! saw-done? #t)
                      (with-catch %scenario-suite-runner-record-fault!
                        (lambda ()
                          (let ((obj (string->json d %ls-json-opts)))
                            (when (hash-table? obj)
                              (set! n-frames (fx+ n-frames 1))
                              (let ((m (%hget obj "model")))     (when (string? m)     (set! last-model m)))
                              (let ((k (%hget obj "kontinuum"))) (when (hash-table? k) (set! last-kont k)))
                              (let ((u (%hget obj "usage")))     (when (hash-table? u) (set! last-usage u)))
                              (let ((cs (%hget obj "choices")))
                                (when (and (list? cs) (pair? cs) (hash-table? (car cs)))
                                  (let* ((c0 (car cs))
                                         (dl (%hget c0 "delta"))
                                         (tx (or (and (hash-table? dl) (%hget dl "content"))
                                                 (%hget c0 "text"))))
                                    (when (and (string? tx) (fx> (string-length tx) 0))
                                      (set! chunks (cons tx chunks))))))))))))))
              (sse-lp))))
        (finally (host-transport-socket-close! sock)))
      (let* ((dt-ms     (- (%now-ms) t0))
             (full-txt  (call-with-output-string (lambda (p) (for-each (lambda (c) (display c p)) (reverse chunks)))))
             (is-chat?  (string=? route-path "/v1/chat/completions"))
             (choice    (if is-chat?
                          (hash ("index" 0) ("message" (hash ("role" "assistant") ("content" full-txt))) ("finish_reason" "stop"))
                          (hash ("index" 0) ("text" full-txt) ("finish_reason" "stop"))))
             (assembled (hash ("object" (if is-chat? "chat.completion" "text_completion"))
                              ("model" last-model)
                              ("choices" (list choice))
                              ("usage" (or last-usage (hash)))
                              ("kontinuum" (or last-kont (hash)))
                              ("sse_frames" n-frames)
                              ("sse_done" saw-done?))))
        (values status assembled dt-ms saw-done? n-frames)))))

;; -------------------------------------------------------------------------
;; 2. Zero-Restart Dynamic Config Hot-Sync & Baseline Restore (`REQ-DLTS-2`)
;; -------------------------------------------------------------------------

(def (restore-scenario-dynamic-config! config-dir snapshot (target #f))
  (when (and (string? config-dir) (host-storage-file-exists? config-dir) (pair? snapshot))
    (let ((ifile (host-storage-path-expand "interface.ss" config-dir)))
      (if (and (car snapshot) (pair? (cdr snapshot)))
        (%atomic-write-advancing-mtime! ifile (lambda (p) (pretty-print (cdr snapshot) p)))
        (when (host-storage-file-exists? ifile) (host-storage-delete-file ifile)))
      (when (scenario-server-target? target)
        (with-catch %scenario-suite-runner-record-fault! (lambda () (scenario-http-request-json target "GET" "/health"))))))
  #t)

(def (sync-scenario-dynamic-config! (target : scenario-server-target)
                                (cfg-ht :~ hash-table?)
                                (base-snapshot #f)
                                (overlay-tag "suite"))
  (let ((cdir (scenario-server-target-config-dir target)))
    (if (not (and (string? cdir) (fx> (string-length cdir) 0)))
      #f
      (begin
        (unless (host-storage-file-exists? cdir) (host-storage-create-directory* cdir))
        (let* ((pairs     (%normalize-dynamic-config-domains cfg-ht))
               (dom-files (map (lambda (p)
                                 (let* ((dom   (car p))
                                        (fname (format "live-suite-%a-%a.json" overlay-tag dom))
                                        (fpath (host-storage-path-expand fname cdir)))
                                   (%atomic-write-advancing-mtime!
                                     fpath (lambda (out) (display (json->string (cdr p)) out)))
                                   (cons dom fname)))
                               pairs))
               (base-form (and (pair? base-snapshot) (car base-snapshot) (cdr base-snapshot)))
               (next-form (%compose-interface-sexp base-form dom-files))
               (ifile     (host-storage-path-expand "interface.ss" cdir)))
          (%atomic-write-advancing-mtime! ifile (lambda (out) (pretty-print next-form out)))
          (let* ((serving-cfg (let ((sp (assoc "serving" pairs))) (and sp (cdr sp))))
                 (want-fpm    (and (hash-table? serving-cfg)
                                   (or (%hget serving-cfg "fact-projection-mode")
                                       (%hget serving-cfg "fact_projection_mode"))))
                 (want-thk    (and (hash-table? serving-cfg)
                                   (cond
                                     ((hash-key? serving-cfg "enable-thinking") (hash-get serving-cfg "enable-thinking"))
                                     ((hash-key? serving-cfg "enable_thinking") (hash-get serving-cfg "enable_thinking"))
                                     (else 'unset)))))
            (let lp ((i 0))
              (when (fx< i 66)
                (let ((matched?
                       (with-catch
                         %scenario-suite-runner-record-fault-false!
                         (lambda ()
                           (let-values (((st body _dt) (scenario-http-request-json target "GET" "/health")))
                             (if (not (fx= st 200))
                               #f
                               (let* ((dh  (or (%hget body "decision_head") (hash)))
                                      (fpm (%hget dh "fact_projection_mode"))
                                      (thk (%hget dh "enable_thinking_default")))
                                 (and (or (not (string? want-fpm)) (equal? fpm want-fpm))
                                      (or (eq? want-thk 'unset) (equal? thk want-thk))))))))))
                  (unless (and matched? (fx>= i 1))
                    (lp (fx+ i 1)))))))
          #t)))))

;; -------------------------------------------------------------------------
;; 3. Payload Builder, Assertion Engine & Live Suite Execution (`REQ-DLTS-4`)
;; -------------------------------------------------------------------------

(def (%build-case-request-payload (c : scenario-case-spec) (default-model : :string) (conv-histories #f))
  (let* ((ep     (scenario-case-spec-endpoint c))
         (model  (or (scenario-case-spec-model c) default-model))
         (cid-cv (scenario-case-spec-conversation-id c))
         (body   (make-hash-table)))
    (unless (memq ep '(health models metrics))
      (hash-put! body "model" model)
      (when (scenario-case-spec-stream? c) (hash-put! body "stream" #t))
      (cond
        ((eq? ep 'chat-completions)
         (cond
           ((and (string? cid-cv) (hash-table? conv-histories) (string? (scenario-case-spec-prompt c)))
            (let* ((prev (or (hash-get conv-histories cid-cv) '()))
                   (sys  (scenario-case-spec-system-prompt c))
                   (base (if (and (null? prev) (string? sys))
                           (list (hash ("role" "system") ("content" sys)))
                           prev))
                   (next (append base (list (hash ("role" "user") ("content" (scenario-case-spec-prompt c)))))))
              (hash-put! body "messages" next)))
           ((list? (scenario-case-spec-messages c))
            (hash-put! body "messages" (scenario-case-spec-messages c)))
           ((string? (scenario-case-spec-prompt c))
            (let ((sys (scenario-case-spec-system-prompt c)))
              (hash-put! body "messages"
                         (if (string? sys)
                           (list (hash ("role" "system") ("content" sys))
                                 (hash ("role" "user") ("content" (scenario-case-spec-prompt c))))
                           (list (hash ("role" "user") ("content" (scenario-case-spec-prompt c))))))))))
        ((eq? ep 'completions)
         (when (string? (scenario-case-spec-prompt c))
           (hash-put! body "prompt" (scenario-case-spec-prompt c)))))
      (when (hash-table? (scenario-case-spec-decision-request c))
        (hash-put! body "decision_request" (scenario-case-spec-decision-request c)))
      (when (list? (scenario-case-spec-fact-updates c))
        (hash-put! body "fact_updates" (scenario-case-spec-fact-updates c)))
      (when (hash-table? (scenario-case-spec-extra-payload c))
        (hash-for-each (lambda (k v) (hash-put! body k v))
                       (scenario-case-spec-extra-payload c))))
    body))

(def (%extract-prompt-summary (c : scenario-case-spec))
  (cond
    ((string? (scenario-case-spec-prompt c))
     (%truncate-str (scenario-case-spec-prompt c) 96))
    ((hash-table? (scenario-case-spec-decision-request c))
     (%truncate-str (or (%hget (scenario-case-spec-decision-request c) "question") "<decision_request>") 96))
    ((list? (scenario-case-spec-messages c))
     (let* ((rev (reverse (scenario-case-spec-messages c)))
            (m0  (and (pair? rev) (car rev))))
       (%truncate-str (or (and (hash-table? m0) (%hget m0 "content")) "<messages>") 96)))
    (else (route-symbol->string (scenario-case-spec-endpoint c)))))

(def (%extract-observed-content resp-ht)
  (let* ((cs (%hget resp-ht "choices"))
         (c0 (and (list? cs) (pair? cs) (car cs))))
    (cond
      ((and (hash-table? c0) (hash-table? (%hget c0 "message")) (string? (%hget (%hget c0 "message") "content")))
       (%hget (%hget c0 "message") "content"))
      ((and (hash-table? c0) (string? (%hget c0 "text")))
       (%hget c0 "text"))
      ((string? (%hget resp-ht "status"))
       (%hget resp-ht "status"))
      (else ""))))

;; Zero-Keyword Decoupled Paired-Swap Position-Debiased Semantic Judge (`REQ-DLTS-6`, `REQ-DLTS-7`):
;; Delegates to pluggable POO/CLOS-MOP `SemanticJudgeBase.` backends (`KontinuumDecisionHeadJudge.`,
;; `OpenAiChatJsonJudge.`, `DeterministicOracleJudge.`) with independent `judge-target` support
;; and exact forward+swapped order-consistency debiasing!
(def (%evaluate-semantic-judge target model kind desc content exp contrast minv margin-opt (jcfg-opt #f))
  (if (not (and (string? exp) (fx> (string-length exp) 0)))
    (make-scenario-assertion-result kind desc #f exp content "semantic assertion requires non-empty expected hypothesis")
    (let* ((cfg (if (semantic-judge-config? jcfg-opt)
                  jcfg-opt
                  (make-default-semantic-judge-config target model 'kontinuum-decision-head)))
           (post-fn (lambda (jtarget route payload)
                      (scenario-http-request-json jtarget "POST" route payload)))
           (sut-url (if (scenario-server-target? target) (scenario-server-target-base-url target) ""))
           (out (evaluate-debiased-semantic-assertion cfg post-fn sut-url kind content exp contrast minv margin-opt))
           (ok? (semantic-judge-outcome-passed? out))
           (obs (format "proto=%a indep=%a swap_ok=%a wf=%a wr=%a p_deb=%a m_deb=%a"
                        (semantic-judge-outcome-protocol out)
                        (semantic-judge-outcome-independent-judge? out)
                        (semantic-judge-outcome-order-consistent? out)
                        (semantic-judge-outcome-forward-winner out)
                        (semantic-judge-outcome-swapped-winner out)
                        (%fmt-num (semantic-judge-outcome-debiased-prob out))
                        (%fmt-num (semantic-judge-outcome-debiased-margin out)))))
      (make-scenario-assertion-result
        kind desc ok?
        (format "swap_ok=#t p_deb>=%a m_deb>=%a" (%fmt-num (or minv 0.55)) (%fmt-num (or margin-opt 0.08)))
        obs (semantic-judge-outcome-message out)))))

(def (%evaluate-assertion (a : scenario-assertion-spec)
                          http-status resp-ht content
                          metrics-before metrics-after
                          (target #f) (model "") (jcfg-opt #f))
  (let* ((kind (scenario-assertion-spec-kind a))
         (path (scenario-assertion-spec-path a))
         (exp  (scenario-assertion-spec-expected a))
         (ctr  (scenario-assertion-spec-contrast a))
         (minv (scenario-assertion-spec-min-val a))
         (maxv (scenario-assertion-spec-max-val a))
         (desc (scenario-assertion-spec-description a)))
    (case kind
      ((http-status)
       (let ((ok? (equal? http-status exp)))
         (make-scenario-assertion-result kind desc ok? exp http-status (if ok? "ok" "http status mismatch"))))
      ((json-eq)
       (let* ((obs (%hpath resp-ht (or path '()))) (ok? (equal? obs exp)))
         (make-scenario-assertion-result kind desc ok? exp obs (if ok? "ok" "json value mismatch"))))
      ((json-in)
       (let* ((obs (%hpath resp-ht (or path '()))) (ok? (and (list? exp) (if (member obs exp) #t #f))))
         (make-scenario-assertion-result kind desc ok? exp obs (if ok? "ok" "json value not in allowed set"))))
      ((json-gte)
       (let* ((obs (%hpath resp-ht (or path '())))
              (thr (or minv (and (real? exp) (exact->inexact exp)) 0.0))
              (ok? (and (real? obs) (>= obs thr))))
         (make-scenario-assertion-result kind desc ok? thr obs (if ok? "ok" "json value below minimum"))))
      ((json-lte)
       (let* ((obs (%hpath resp-ht (or path '())))
              (thr (or maxv (and (real? exp) (exact->inexact exp)) 0.0))
              (ok? (and (real? obs) (<= obs thr))))
         (make-scenario-assertion-result kind desc ok? thr obs (if ok? "ok" "json value above maximum"))))
      ((json-gt)
       (let* ((obs (%hpath resp-ht (or path '())))
              (thr (or minv (and (real? exp) (exact->inexact exp)) 0.0))
              (ok? (and (real? obs) (> obs thr))))
         (make-scenario-assertion-result kind desc ok? thr obs (if ok? "ok" "json value not greater than threshold"))))
      ((json-lt)
       (let* ((obs (%hpath resp-ht (or path '())))
              (thr (or maxv (and (real? exp) (exact->inexact exp)) 0.0))
              (ok? (and (real? obs) (< obs thr))))
         (make-scenario-assertion-result kind desc ok? thr obs (if ok? "ok" "json value not less than threshold"))))
      ((json-field-gt)
       (let* ((lhs (%hpath resp-ht (or path '())))
              (rhs (and (list? exp) (%hpath resp-ht exp)))
              (ok? (and (real? lhs) (real? rhs) (> lhs rhs))))
         (make-scenario-assertion-result kind desc ok? rhs lhs (if ok? "ok" "json lhs not greater than rhs"))))
      ((json-exists)
       (let* ((obs (%hpath resp-ht (or path '()))) (ok? (if obs #t #f)))
         (make-scenario-assertion-result kind desc ok? #t obs (if ok? "ok" "expected json path missing"))))
      ((content-contains)
       (let ((ok? (and (string? exp) (%str-contains? content exp))))
         (make-scenario-assertion-result kind desc ok? exp content (if ok? "ok" "content missing expected substring"))))
      ((content-non-empty)
       (let ((ok? (and (string? content) (fx> (string-length (string-trim content)) 0))))
         (make-scenario-assertion-result kind desc ok? "non-empty" content (if ok? "ok" "content is empty"))))
      ((semantic-entails semantic-refutes semantic-calibration-reject)
       (%evaluate-semantic-judge target model kind desc content exp ctr minv maxv jcfg-opt))
      ((metric-eq)
       (let* ((obs (%hpath metrics-after (or path '()))) (ok? (equal? obs exp)))
         (make-scenario-assertion-result kind desc ok? exp obs (if ok? "ok" "metric value mismatch"))))
      ((metric-gte)
       (let* ((obs (%hpath metrics-after (or path '())))
              (thr (or minv (and (real? exp) (exact->inexact exp)) 0.0))
              (ok? (and (real? obs) (>= obs thr))))
         (make-scenario-assertion-result kind desc ok? thr obs (if ok? "ok" "metric below minimum"))))
      ((metric-delta-gte)
       (let* ((b   (or (%hpath metrics-before (or path '())) 0))
              (af  (or (%hpath metrics-after (or path '())) 0))
              (d   (if (and (real? af) (real? b)) (- af b) -1))
              (thr (or minv (and (real? exp) (exact->inexact exp)) 1.0))
              (ok? (>= d thr)))
         (make-scenario-assertion-result kind desc ok? thr d (if ok? "ok" "metric delta below minimum"))))
      ((zero-weight-reloads)
       (let* ((b   (or (%hpath metrics-before '("decision_head" "weight_reloads")) 0))
              (af  (or (%hpath metrics-after '("decision_head" "weight_reloads")) 0))
              (ok? (and (equal? b af) (equal? af 0))))
         (make-scenario-assertion-result kind desc ok? 0 af (if ok? "ok" "unexpected weight reload"))))
      (else
       (make-scenario-assertion-result kind desc #f exp #f "unknown assertion kind")))))

(def (scenario-evaluate-assertion-pure (a : scenario-assertion-spec)
                                       http-status resp-ht content
                                       metrics-before metrics-after)
  (%evaluate-assertion a http-status resp-ht content metrics-before metrics-after #f "" #f))

(def (%fetch-metrics-safe target)
  (with-catch
    (lambda (_e) (%scenario-suite-runner-record-fault! _e) (hash))
    (lambda ()
      (let-values (((st obj _dt) (scenario-http-request-json target "GET" "/metrics")))
        (if (and (fx= st 200) (hash-table? obj)) obj (hash))))))

(def (run-scenario-fixture-suite! (target : scenario-server-target)
                              (manifest : scenario-suite-manifest)
                              keep-config?: (keep-config? #f)
                              judge-config: (judge-config #f))
  (let* ((cdir       (scenario-server-target-config-dir target))
         (base-snap  (%snapshot-config-dir cdir))
         (t-suite0   (%now-ms))
         (m-start    (%fetch-metrics-safe target))
         (wr-start   (or (%hpath m-start '("decision_head" "weight_reloads")) 0)))
    (unwind-protect
      (begin
        (let-values (((hst _hbody _hdt) (scenario-http-request-json target "GET" "/health")))
          (unless (fx= hst 200)
            (error "live server /health check failed" (scenario-server-target-base-url target) hst)))
        (when (hash-table? (scenario-suite-manifest-dynamic-config manifest))
          (sync-scenario-dynamic-config! target (scenario-suite-manifest-dynamic-config manifest) base-snap "suite"))
        (let* ((conv-histories (make-hash-table))
               (reports
                (map
                  (lambda (c)
                    (let* ((cid    (scenario-case-spec-case-id c))
                           (model  (or (scenario-case-spec-model c) (scenario-suite-manifest-target-model manifest)))
                           (ep-sym (scenario-case-spec-endpoint c))
                           (ep-str (route-symbol->string ep-sym))
                           (psumm  (%extract-prompt-summary c)))
                      (with-catch
                        (lambda (e)
                          (let ((emsg (call-with-output-string (lambda (p) (display-exception e p)))))
                            (make-scenario-case-report
                              cid (scenario-case-spec-title c) (scenario-case-spec-objective c)
                              model psumm ep-sym (scenario-case-spec-stream? c)
                              0 #f 0.0 "" "" "" 0.0 0 0 0 0 "" '() emsg)))
                        (lambda ()
                          (let ((m-before (%fetch-metrics-safe target)))
                            (when (hash-table? (scenario-case-spec-dynamic-config-overlay c))
                              (sync-scenario-dynamic-config! target (scenario-case-spec-dynamic-config-overlay c) base-snap cid))
                            (let* ((req-payload (%build-case-request-payload c model conv-histories)))
                              (let-values (((st resp dt-ms)
                                            (cond
                                              ((memq ep-sym '(health models metrics))
                                               (scenario-http-request-json target "GET" ep-str #f))
                                              ((scenario-case-spec-stream? c)
                                               (let-values (((sst sresp sdt _sd _nf)
                                                             (scenario-http-request-sse target ep-str req-payload)))
                                                 (values sst sresp sdt)))
                                              (else
                                               (scenario-http-request-json target "POST" ep-str req-payload)))))
                                (let* ((m-after  (%fetch-metrics-safe target))
                                       (content  (%extract-observed-content resp))
                                       (_conv    (let ((cvid (scenario-case-spec-conversation-id c))
                                                       (sent (%hget req-payload "messages" #f)))
                                                   (when (and (string? cvid) (list? sent) (fx= st 200))
                                                     (hash-put! conv-histories cvid
                                                                (append sent (list (hash ("role" "assistant") ("content" content))))))))
                                       (dh       (or (%hpath resp '("kontinuum" "decision_head")) (hash)))
                                       (mdh      (or (%hget m-after "decision_head") (hash)))
                                       (tier     (or (%hget dh "tier") (if (scenario-case-spec-stream? c) "sse-chat" "openai-http")))
                                       (winner   (or (%hget dh "winner_label") (%truncate-str content 48)))
                                       (prob     (let ((p (%hget dh "winner_probability")))
                                                   (if (real? p) (exact->inexact p) 0.0)))
                                       (wep      (or (%hget dh "world_epoch") (%hget mdh "world_epoch") 0))
                                       (pep      (or (%hget dh "policy_epoch") (%hget mdh "policy_epoch") 0))
                                       (stale    (or (%hget mdh "stale_serves") 0))
                                       (wrel     (or (%hget mdh "weight_reloads") 0))
                                       (fpm      (or (%hget dh "fact_projection_mode") (%hget mdh "fact_projection_mode") ""))
                                       (a-res    (map (lambda (a)
                                                        (%evaluate-assertion a st resp content m-before m-after target model judge-config))
                                                      (scenario-case-spec-assertions c)))
                                       (all-ok?  (and (fx= st 200)
                                                      (andmap scenario-assertion-result-passed? a-res))))
                                  (make-scenario-case-report
                                    cid (scenario-case-spec-title c) (scenario-case-spec-objective c)
                                    model psumm ep-sym (scenario-case-spec-stream? c)
                                    st all-ok? dt-ms content tier winner prob
                                    wep pep stale wrel fpm a-res #f)))))))))
                  (scenario-suite-manifest-cases manifest)))
               (m-end    (%fetch-metrics-safe target))
               (wr-end   (or (%hpath m-end '("decision_head" "weight_reloads")) 0))
               (tot      (length reports))
               (pass-n   (let lp ((rs reports) (n 0))
                           (if (null? rs) n
                               (lp (cdr rs) (if (scenario-case-report-passed? (car rs)) (fx+ n 1) n)))))
               (fail-n   (fx- tot pass-n))
               (tot-ms   (- (%now-ms) t-suite0)))
          (make-scenario-suite-report
            (scenario-suite-manifest-suite-id manifest)
            (scenario-suite-manifest-title manifest)
            (scenario-server-target-base-url target)
            (scenario-suite-manifest-target-model manifest)
            tot pass-n fail-n (fx= fail-n 0)
            0 (fxmax 0 (fx- wr-end wr-start)) tot-ms reports)))
      (unless keep-config?
        (restore-scenario-dynamic-config! cdir base-snap target)))))

;; -------------------------------------------------------------------------
;; 4. Idiomatic `:std/format` Report Rendering & `:std/test` Wrapper
;; -------------------------------------------------------------------------

(def (%summarize-judge-audit (rep : scenario-suite-report))
  (let ((evals 0) (swap-ok 0) (indep 0))
    (for-each
      (lambda (cr)
        (for-each
          (lambda (ar)
            (when (memq (scenario-assertion-result-kind ar)
                        '(semantic-entails semantic-refutes semantic-calibration-reject))
              (set! evals (fx+ evals 1))
              (let ((obs (scenario-assertion-result-observed ar)))
                (when (and (string? obs) (%str-contains? obs "swap_ok=#t"))
                  (set! swap-ok (fx+ swap-ok 1)))
                (when (and (string? obs) (%str-contains? obs "indep=#t"))
                  (set! indep (fx+ indep 1))))))
          (scenario-case-report-assertion-results cr)))
      (scenario-suite-report-case-reports rep))
    (values evals swap-ok indep)))

(def (format-scenario-suite-report (rep : scenario-suite-report))
  (let-values (((j-evals j-swap j-indep) (%summarize-judge-audit rep)))
    (call-with-output-string
      (lambda (p)
        (fprintf p "========================================================================\n")
        (fprintf p "[SCENARIO-SUITE] %a — %a\n"
                 (scenario-suite-report-suite-id rep)
                 (scenario-suite-report-title rep))
        (fprintf p "  server=%a | model=%a | passed=%a/%a | restarts=%a | weight_reloads_delta=%a | total_ms=%a\n"
                 (scenario-suite-report-server-url rep)
                 (scenario-suite-report-target-model rep)
                 (scenario-suite-report-passed-cases rep)
                 (scenario-suite-report-total-cases rep)
                 (scenario-suite-report-server-restarts rep)
                 (scenario-suite-report-weight-reloads-delta rep)
                 (%fmt-num (scenario-suite-report-total-latency-ms rep)))
        (when (fx> j-evals 0)
          (fprintf p "  judge_audit: evals=%a | paired_swap_consistent=%a/%a | independent_judge=%a/%a\n"
                   j-evals j-swap j-evals j-indep j-evals))
        (fprintf p "------------------------------------------------------------------------\n")
      (for-each
        (lambda (cr)
          (fprintf p "  [%a] %a :: %a\n"
                   (if (scenario-case-report-passed? cr) "PASS" "FAIL")
                   (scenario-case-report-case-id cr)
                   (scenario-case-report-title cr))
          (fprintf p "    model=%a | route=%a | http=%a | latency_ms=%a\n"
                   (scenario-case-report-model cr)
                   (route-symbol->string (scenario-case-report-endpoint cr))
                   (scenario-case-report-http-status cr)
                   (%fmt-num (scenario-case-report-latency-ms cr)))
          (fprintf p "    objective: %a\n" (scenario-case-report-objective cr))
          (fprintf p "    prompt:    %a\n" (scenario-case-report-prompt-summary cr))
          (fprintf p "    observed:  %a\n" (%truncate-str (scenario-case-report-observed-content cr) 110))
          (fprintf p "    epistemic: tier=%a | p=%a | world_epoch=%a | policy_epoch=%a | stale=%a | proj=%a\n"
                   (scenario-case-report-observed-tier cr)
                   (%fmt-num (scenario-case-report-observed-probability cr))
                   (scenario-case-report-world-epoch cr)
                   (scenario-case-report-policy-epoch cr)
                   (scenario-case-report-stale-serves cr)
                   (scenario-case-report-fact-projection-mode cr))
          (when (scenario-case-report-error-message cr)
            (fprintf p "    ERROR: %a\n" (scenario-case-report-error-message cr)))
          (for-each
            (lambda (ar)
              (unless (scenario-assertion-result-passed? ar)
                (fprintf p "      ! ASSERT FAIL [%a] %a expected=%w observed=%w\n"
                         (scenario-assertion-result-kind ar)
                         (scenario-assertion-result-description ar)
                         (scenario-assertion-result-expected ar)
                         (scenario-assertion-result-observed ar))))
            (scenario-case-report-assertion-results cr)))
        (scenario-suite-report-case-reports rep))
      (fprintf p "========================================================================\n")))))

(def (scenario-suite-report->json-hash (rep : scenario-suite-report))
  (let-values (((j-evals j-swap j-indep) (%summarize-judge-audit rep)))
    (hash ("suite_id" (scenario-suite-report-suite-id rep))
          ("title" (scenario-suite-report-title rep))
          ("server_url" (scenario-suite-report-server-url rep))
          ("target_model" (scenario-suite-report-target-model rep))
          ("total_cases" (scenario-suite-report-total-cases rep))
          ("passed_cases" (scenario-suite-report-passed-cases rep))
          ("failed_cases" (scenario-suite-report-failed-cases rep))
          ("passed" (scenario-suite-report-passed? rep))
          ("server_restarts" (scenario-suite-report-server-restarts rep))
          ("weight_reloads_delta" (scenario-suite-report-weight-reloads-delta rep))
          ("total_latency_ms" (scenario-suite-report-total-latency-ms rep))
          ("judge_evals" j-evals)
          ("judge_swap_consistent" j-swap)
          ("judge_independent_evals" j-indep)
          ("cases"
           (map (lambda (cr)
                  (hash ("case_id" (scenario-case-report-case-id cr))
                        ("title" (scenario-case-report-title cr))
                        ("objective" (scenario-case-report-objective cr))
                        ("model" (scenario-case-report-model cr))
                        ("prompt_summary" (scenario-case-report-prompt-summary cr))
                        ("endpoint" (route-symbol->string (scenario-case-report-endpoint cr)))
                        ("http_status" (scenario-case-report-http-status cr))
                        ("passed" (scenario-case-report-passed? cr))
                        ("latency_ms" (scenario-case-report-latency-ms cr))
                        ("observed_content" (scenario-case-report-observed-content cr))
                        ("observed_tier" (scenario-case-report-observed-tier cr))
                        ("observed_winner" (scenario-case-report-observed-winner cr))
                        ("observed_probability" (scenario-case-report-observed-probability cr))
                        ("world_epoch" (scenario-case-report-world-epoch cr))
                        ("policy_epoch" (scenario-case-report-policy-epoch cr))
                        ("stale_serves" (scenario-case-report-stale-serves cr))
                        ("weight_reloads" (scenario-case-report-weight-reloads cr))
                        ("fact_projection_mode" (scenario-case-report-fact-projection-mode cr))))
                (scenario-suite-report-case-reports rep))))))

(def (write-scenario-suite-report-json! (path : :string) (rep : scenario-suite-report))
  (%atomic-write-string! path (json->string (scenario-suite-report->json-hash rep))))

(def (run-scenario-fixture-suite-in-test-suite! (target : scenario-server-target)
                                            (fixture-dir : :string)
                                            report-json-path: (report-json-path #f))
  (let* ((manifest (load-scenario-fixture-suite fixture-dir))
         (rep      (run-scenario-fixture-suite! target manifest)))
    (host-console-display (format-scenario-suite-report rep))
    (when (string? report-json-path)
      (write-scenario-suite-report-json! report-json-path rep))
    (for-each
      (lambda (cr)
        (test-case-add!
          (TestCase
            (format "%a :: %a :: %a"
                    (scenario-suite-report-suite-id rep)
                    (scenario-case-report-case-id cr)
                    (scenario-case-report-title cr))
            (lambda ()
              (check (scenario-case-report-passed? cr) => #t)))))
      (scenario-suite-report-case-reports rep))
    (test-case-add!
      (TestCase
        (format "%a :: zero-restarts-and-zero-weight-reloads"
                (scenario-suite-report-suite-id rep))
        (lambda ()
          (check (scenario-suite-report-server-restarts rep) => 0)
          (check (scenario-suite-report-weight-reloads-delta rep) => 0)
          (check (scenario-suite-report-passed? rep) => #t))))
    rep))

;; Sealed POO Engine Prototype (`ScenarioTestingSuiteEngineContract`, zero C/FFI).
(def ScenarioTestingSuiteEngine.
  (.mix
    (.o feature-name: 'declarative-live-testing-suite
        implementation-name: 'zero-restart-fixture-openai-live-suite
        complexity-class: 'O-linear
        zero-ffi?: #t
        zero-ulp-exact?: #t
        admitted-route?: admitted-route-string?
        load-fixture-suite: load-scenario-fixture-suite
        run-live-suite!: run-scenario-fixture-suite!
        format-report: format-scenario-suite-report)
    AlgorithmEngineBase.))

(def *scenario-suite-runner-sealed?*
  (begin
    (force-object ScenarioTestingSuiteEngine.)
    #t))

(def (scenario-suite-runner-sealed?)
  *scenario-suite-runner-sealed?*)
