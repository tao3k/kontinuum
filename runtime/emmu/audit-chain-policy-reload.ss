;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0136:
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
;;;   (`Runtime.emmu +audit-chain-policy-reload`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads, ZERO OpenSSL.

(import :tao3k/kontinuum/csrc/ffi-audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain)

(export audit-chain-policy-reload-caps
        emmu-has-audit-chain-policy-reload?
        AuditChainPolicyController
        AuditChainPolicyController?
        AuditChainPolicyController-audit-dir
        AuditChainPolicyController-policy-epoch
        AuditChainPolicyController-max-sessions
        AuditChainPolicyController-max-bytes
        AuditChainPolicyController-max-tokens
        AuditChainPolicyController-max-audit-bytes
        AuditChainPolicyController-entries-total
        AuditChainPolicyController-rotations-total
        AuditChainPolicyController-reloads-applied
        AuditChainPolicyController-reloads-rejected
        make-audit-chain-policy-controller
        install-emmu-sighup-handler!
        restore-emmu-sighup-handler!
        poll-emmu-sighup-count
        reset-emmu-sighup-count!
        raise-emmu-sighup-self!
        stage-pending-sighup-policy!
        append-emmu-audit-entry!
        verify-emmu-audit-chain
        apply-emmu-policy-reload!
        poll-and-apply-sighup-policy-reload!
        audit-chain-policy-telemetry)

(def +acpr-caps-all+ 31)
(def +acpr-default-max-sessions+ 4)
(def +acpr-default-max-bytes+ (* 64 1024 1024))
(def +acpr-default-max-tokens+ 16384)
(def +acpr-default-max-audit-bytes+ (* 4 1024 1024))
(def +acpr-hex-chars+ "0123456789abcdef")

(def (audit-chain-policy-reload-caps)
  (c-kont-acpr-caps))

(def (emmu-has-audit-chain-policy-reload?)
  (= (audit-chain-policy-reload-caps) +acpr-caps-all+))

(def (%read-u32-le (buf : :u8vector) (off : :fixnum))
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (+ off 3)) 24)))

(def (%read-u64-le (buf : :u8vector) (off : :fixnum))
  (bitwise-ior
    (%read-u32-le buf off)
    (arithmetic-shift (%read-u32-le buf (+ off 4)) 32)))

(def (%u8vec->hex (u : :u8vector))
  (let* ((n (u8vector-length u))
         (out (make-string (* 2 n) #\0)))
    (let loop ((i 0))
      (if (>= i n)
        out
        (let ((b (u8vector-ref u i)))
          (string-set! out (* 2 i) (string-ref +acpr-hex-chars+ (arithmetic-shift b -4)))
          (string-set! out (+ (* 2 i) 1) (string-ref +acpr-hex-chars+ (bitwise-and b 15)))
          (loop (+ i 1)))))))

(def (%hex-nibble (ch : :char))
  (let ((c (char->integer ch)))
    (cond
     ((and (>= c 48) (<= c 57)) (- c 48))
     ((and (>= c 97) (<= c 102)) (+ 10 (- c 97)))
     ((and (>= c 65) (<= c 70)) (+ 10 (- c 65)))
     (else #f))))

(def (%hex->u8vec32 (s : :string))
  (if (not (= (string-length s) 64))
    #f
    (let ((out (make-u8vector 32 0)))
      (let loop ((i 0))
        (if (>= i 32)
          out
          (let ((hi (%hex-nibble (string-ref s (* 2 i))))
                (lo (%hex-nibble (string-ref s (+ (* 2 i) 1)))))
            (if (and hi lo)
              (begin
                (u8vector-set! out i (bitwise-ior (arithmetic-shift hi 4) lo))
                (loop (+ i 1)))
              #f)))))))

(def (%genesis-hash32)
  (make-u8vector 32 0))

(def (%sha256-string (s : :string))
  (let ((in  (string->bytes s))
        (out (make-u8vector 32 0)))
    (c-kont-acpr-sha256-bytes in out)
    out))

(def (%event-kind->code sym)
  (cond
   ((or (eq? sym 'quota-admit)   (equal? sym "quota-admit"))   1)
   ((or (eq? sym 'quota-reject)  (equal? sym "quota-reject"))  2)
   ((or (eq? sym 'policy-reload) (equal? sym "policy-reload")) 3)
   ((or (eq? sym 'sighup-reload) (equal? sym "sighup-reload")) 4)
   ((or (eq? sym 'drain-seal)    (equal? sym "drain-seal"))    5)
   ((or (eq? sym 'operator-note) (equal? sym "operator-note")) 6)
   (else 0)))

(def (%code->event-kind (code : :fixnum))
  (cond
   ((= code 1) 'quota-admit)
   ((= code 2) 'quota-reject)
   ((= code 3) 'policy-reload)
   ((= code 4) 'sighup-reload)
   ((= code 5) 'drain-seal)
   ((= code 6) 'operator-note)
   (else 'invalid)))

(def (%verify-code->sym (code : :fixnum))
  (cond
   ((= code 0) 'ok)
   ((= code 1) 'seq-gap)
   ((= code 2) 'prev-mismatch)
   ((= code 3) 'hash-tamper)
   (else 'invalid)))

(def (%reload-code->sym (code : :fixnum))
  (cond
   ((= code 0) 'applied)
   ((= code 1) 'stale-epoch)
   (else 'invalid-limits)))

;; Sanitize detail string to single-line safe JSON characters (no CR/LF/quote/backslash).
(def (%sanitize-detail (s : :string))
  (let* ((n (string-length s))
         (out (make-string n #\space)))
    (let loop ((i 0))
      (if (>= i n)
        out
        (let ((ch (string-ref s i)))
          (string-set!
            out i
            (if (or (char=? ch #\newline)
                    (char=? ch #\return)
                    (char=? ch #\")
                    (char=? ch #\\)
                    (< (char->integer ch) 32))
              #\_
              ch))
          (loop (+ i 1)))))))

(def (%format-audit-jsonl (seq : :integer)
                          (epoch : :integer)
                          (tenant : :integer)
                          (kind-sym : :symbol)
                          (http-status : :integer)
                          (payload-hex : :string)
                          (prev-hex : :string)
                          (entry-hex : :string)
                          (detail : :string))
  (string-append
    "{\"seq\":" (number->string seq)
    ",\"policy_epoch\":" (number->string epoch)
    ",\"tenant_domain\":" (number->string tenant)
    ",\"event_kind\":\"" (symbol->string kind-sym) "\""
    ",\"http_status\":" (number->string http-status)
    ",\"payload_digest\":\"" payload-hex "\""
    ",\"prev_hash\":\"" prev-hex "\""
    ",\"entry_hash\":\"" entry-hex "\""
    ",\"detail\":\"" detail "\"}\n"))

(def (%find-substr (hay : :string) (needle : :string) (start : :fixnum))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let loop ((i start))
      (cond
       ((> (+ i nlen) hlen) #f)
       ((let match ((j 0))
          (cond
           ((>= j nlen) #t)
           ((char=? (string-ref hay (+ i j)) (string-ref needle j))
            (match (+ j 1)))
           (else #f)))
        i)
       (else (loop (+ i 1)))))))

(def (%extract-json-int-field (line : :string) (key : :string))
  (let* ((pat (string-append "\"" key "\":"))
         (pos (%find-substr line pat 0)))
    (if (not pos)
      #f
      (let* ((s (+ pos (string-length pat)))
             (n (string-length line)))
        (let loop ((i s))
          (if (and (< i n)
                   (let ((ch (string-ref line i)))
                     (and (char>=? ch #\0) (char<=? ch #\9))))
            (loop (+ i 1))
            (if (> i s)
              (string->number (substring line s i))
              #f)))))))

(def (%extract-json-str-field (line : :string) (key : :string))
  (let* ((pat (string-append "\"" key "\":\""))
         (pos (%find-substr line pat 0)))
    (if (not pos)
      #f
      (let* ((s (+ pos (string-length pat)))
             (n (string-length line)))
        (let loop ((i s))
          (cond
           ((>= i n) #f)
           ((char=? (string-ref line i) #\") (substring line s i))
           (else (loop (+ i 1)))))))))

(def (%parse-audit-jsonl-line (line : :string))
  (let ((seq    (%extract-json-int-field line "seq"))
        (epoch  (%extract-json-int-field line "policy_epoch"))
        (tenant (%extract-json-int-field line "tenant_domain"))
        (kind-s (%extract-json-str-field line "event_kind"))
        (hstat  (%extract-json-int-field line "http_status"))
        (pdig-s (%extract-json-str-field line "payload_digest"))
        (prev-s (%extract-json-str-field line "prev_hash"))
        (hash-s (%extract-json-str-field line "entry_hash"))
        (detail (%extract-json-str-field line "detail")))
    (if (and (integer? seq) (integer? epoch) (integer? tenant)
             (string? kind-s) (integer? hstat)
             (string? pdig-s) (string? prev-s) (string? hash-s)
             (string? detail))
      (let ((pdig (%hex->u8vec32 pdig-s))
            (prev (%hex->u8vec32 prev-s))
            (eh   (%hex->u8vec32 hash-s))
            (kcd  (%event-kind->code kind-s)))
        (if (and pdig prev eh (> kcd 0))
          (list seq epoch tenant kcd hstat pdig prev eh detail)
          #f))
      #f)))

(def (%read-file-lines (path : :string))
  (if (not (file-exists? path))
    '()
    (call-with-input-file path
      (lambda (port)
        (let loop ((acc '()))
          (let ((line (read-line port)))
            (if (eof-object? line)
              (reverse acc)
              (if (> (string-length line) 0)
                (loop (cons line acc))
                (loop acc)))))))))

(def (%ensure-dir! (dir : :string))
  (unless (file-exists? dir)
    (create-directory* dir)))

(def (%active-audit-path (dir : :string))
  (path-expand "emmu-audit.jsonl" dir))

(def (%rotated-audit-path (dir : :string))
  (path-expand "emmu-audit.jsonl.1" dir))

(defstruct AuditChainPolicyController
  (mu
   audit-dir
   policy-epoch
   max-sessions
   max-bytes
   max-tokens
   max-audit-bytes
   cur-file-bytes
   entries-total
   rotations-total
   reloads-applied
   reloads-rejected
   sighup-seen-count
   last-seq
   tail-hash
   active-start-seq
   active-start-prev-hash
   rotated-start-seq
   rotated-start-prev-hash
   pending-policy)
  transparent: #t)

(def (make-audit-chain-policy-controller
       (audit-dir : :string)
       policy-epoch: (policy-epoch 1)
       max-sessions: (max-sessions +acpr-default-max-sessions+)
       max-bytes: (max-bytes +acpr-default-max-bytes+)
       max-tokens: (max-tokens +acpr-default-max-tokens+)
       max-audit-bytes: (max-audit-bytes +acpr-default-max-audit-bytes+))
  (%ensure-dir! audit-dir)
  (let ((gen (%genesis-hash32)))
    (make-AuditChainPolicyController
      (make-mutex 'emmu-audit-chain-policy-controller)
      audit-dir
      policy-epoch
      max-sessions
      max-bytes
      max-tokens
      max-audit-bytes
      0
      0
      0
      0
      0
      (c-kont-acpr-poll-sighup-count)
      0
      gen
      1
      gen
      0
      #f
      #f)))

(def (install-emmu-sighup-handler!)
  (= (c-kont-acpr-install-sighup) 1))

(def (restore-emmu-sighup-handler!)
  (= (c-kont-acpr-restore-sighup) 1))

(def (poll-emmu-sighup-count)
  (c-kont-acpr-poll-sighup-count))

(def (reset-emmu-sighup-count!)
  (c-kont-acpr-reset-sighup-count)
  #t)

(def (raise-emmu-sighup-self!)
  (= (c-kont-acpr-raise-sighup-self) 1))

(def (stage-pending-sighup-policy! (ctrl : AuditChainPolicyController)
                                   (max-sessions : :integer)
                                   (max-bytes : :integer)
                                   (max-tokens : :integer)
                                   (max-audit-bytes : :integer))
  (let ((mu (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (set! (AuditChainPolicyController-pending-policy ctrl)
              (list max-sessions max-bytes max-tokens max-audit-bytes))
        (mutex-unlock! mu)
        #t))))

(def (%append-unlocked! (ctrl : AuditChainPolicyController)
                        (tenant-domain : :integer)
                        (event-kind : :symbol)
                        (http-status : :integer)
                        (detail-raw : :string))
  (let* ((kind-code (%event-kind->code event-kind)))
    (when (= kind-code 0)
      (error "invalid audit event kind" event-kind))
    (let* ((detail      (%sanitize-detail detail-raw))
           (payload-dig (%sha256-string detail))
           (seq         (+ (AuditChainPolicyController-last-seq ctrl) 1))
           (epoch       (AuditChainPolicyController-policy-epoch ctrl))
           (prev-hash   (AuditChainPolicyController-tail-hash ctrl))
           (entry-hash  (make-u8vector 32 0))
           (ok-hash     (c-kont-acpr-compute-entry-hash
                          prev-hash seq epoch tenant-domain
                          kind-code http-status payload-dig entry-hash)))
      (unless (= ok-hash 1)
        (error "Plane-1 SHA-256 chain computation failed"))
      (let* ((prev-hex   (%u8vec->hex prev-hash))
             (entry-hex  (%u8vec->hex entry-hash))
             (pdig-hex   (%u8vec->hex payload-dig))
             (line       (%format-audit-jsonl
                           seq epoch tenant-domain (%code->event-kind kind-code)
                           http-status pdig-hex prev-hex entry-hex detail))
             (line-bytes (u8vector-length (string->bytes line)))
             (rot-buf    (make-u8vector 32 0))
             (_rot-rc    (c-kont-acpr-plan-audit-rotation
                           (AuditChainPolicyController-cur-file-bytes ctrl)
                           line-bytes
                           (AuditChainPolicyController-max-audit-bytes ctrl)
                           (AuditChainPolicyController-rotations-total ctrl)
                           rot-buf))
             (should-rot (= (%read-u32-le rot-buf 0) 1))
             (next-bytes (%read-u64-le rot-buf 16))
             (next-rots  (%read-u64-le rot-buf 24))
             (dir        (AuditChainPolicyController-audit-dir ctrl))
             (active-p   (%active-audit-path dir))
             (rot-p      (%rotated-audit-path dir)))
        (%ensure-dir! dir)
        (when should-rot
          (when (file-exists? rot-p)
            (delete-file rot-p))
          (when (file-exists? active-p)
            (rename-file active-p rot-p))
          ;; Carry rotated archive anchor from previous active anchor, and advance
          ;; new active anchor to the rotated entry's `(seq, prev-hash)`.
          (set! (AuditChainPolicyController-rotated-start-seq ctrl)
                (AuditChainPolicyController-active-start-seq ctrl))
          (set! (AuditChainPolicyController-rotated-start-prev-hash ctrl)
                (AuditChainPolicyController-active-start-prev-hash ctrl))
          (set! (AuditChainPolicyController-active-start-seq ctrl) seq)
          (set! (AuditChainPolicyController-active-start-prev-hash ctrl) prev-hash))
        (call-with-output-file [path: active-p create: 'maybe append: #t]
          (lambda (port)
            (display line port)
            (force-output port)))
        (set! (AuditChainPolicyController-cur-file-bytes ctrl) next-bytes)
        (set! (AuditChainPolicyController-rotations-total ctrl) next-rots)
        (set! (AuditChainPolicyController-entries-total ctrl)
              (+ (AuditChainPolicyController-entries-total ctrl) 1))
        (set! (AuditChainPolicyController-last-seq ctrl) seq)
        (set! (AuditChainPolicyController-tail-hash ctrl) entry-hash)
        `((seq . ,seq)
          (policy-epoch . ,epoch)
          (tenant-domain . ,tenant-domain)
          (event-kind . ,(%code->event-kind kind-code))
          (http-status . ,http-status)
          (payload-digest . ,pdig-hex)
          (prev-hash . ,prev-hex)
          (entry-hash . ,entry-hex)
          (rotated? . ,should-rot)
          (rotations-total . ,next-rots)
          (file-bytes . ,next-bytes))))))

(def (append-emmu-audit-entry! (ctrl : AuditChainPolicyController)
                               (tenant-domain : :integer)
                               (event-kind : :symbol)
                               (http-status : :integer)
                               (detail : :string))
  (let ((mu (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let ((res (%append-unlocked! ctrl tenant-domain event-kind http-status detail)))
          (mutex-unlock! mu)
          res)))))

(def (verify-emmu-audit-chain (ctrl : AuditChainPolicyController))
  (let ((mu (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((dir      (AuditChainPolicyController-audit-dir ctrl))
               (rot-p    (%rotated-audit-path dir))
               (act-p    (%active-audit-path dir))
               (rot-ls   (%read-file-lines rot-p))
               (act-ls   (%read-file-lines act-p))
               (all-ls   (append rot-ls act-ls))
               (has-rot? (not (null? rot-ls)))
               (start-seq
                 (if (and has-rot?
                          (> (AuditChainPolicyController-rotated-start-seq ctrl) 0))
                   (AuditChainPolicyController-rotated-start-seq ctrl)
                   (AuditChainPolicyController-active-start-seq ctrl)))
               (start-prev
                 (if (and has-rot?
                          (u8vector? (AuditChainPolicyController-rotated-start-prev-hash ctrl)))
                   (AuditChainPolicyController-rotated-start-prev-hash ctrl)
                   (AuditChainPolicyController-active-start-prev-hash ctrl)))
               (expected-last-seq (AuditChainPolicyController-last-seq ctrl))
               (vbuf (make-u8vector 24 0)))
          (let loop ((rest all-ls)
                     (exp-seq start-seq)
                     (exp-prev start-prev)
                     (verified 0))
            (cond
             ((null? rest)
              (let ((truncated? (and (> expected-last-seq 0)
                                     (not (= (- exp-seq 1) expected-last-seq)))))
                (mutex-unlock! mu)
                (if truncated?
                  `((valid? . #f)
                    (status . seq-gap)
                    (http-status . 422)
                    (entries-verified . ,verified)
                    (failed-seq . ,exp-seq)
                    (tail-hash . ,(%u8vec->hex exp-prev)))
                  `((valid? . #t)
                    (status . ok)
                    (http-status . 200)
                    (entries-verified . ,verified)
                    (failed-seq . 0)
                    (tail-hash . ,(%u8vec->hex exp-prev))))))
             (else
              (let ((parsed (%parse-audit-jsonl-line (car rest))))
                (if (not parsed)
                  (begin
                    (mutex-unlock! mu)
                    `((valid? . #f)
                      (status . invalid)
                      (http-status . 422)
                      (entries-verified . ,verified)
                      (failed-seq . ,exp-seq)
                      (tail-hash . ,(%u8vec->hex exp-prev))))
                  (let* ((ent-seq  (list-ref parsed 0))
                         (ent-ep   (list-ref parsed 1))
                         (ent-ten  (list-ref parsed 2))
                         (ent-kind (list-ref parsed 3))
                         (ent-hst  (list-ref parsed 4))
                         (ent-pdig (list-ref parsed 5))
                         (ent-prev (list-ref parsed 6))
                         (ent-hash (list-ref parsed 7))
                         (ent-det  (list-ref parsed 8))
                         (det-dig  (%sha256-string ent-det)))
                    (if (not (equal? det-dig ent-pdig))
                      (begin
                        (mutex-unlock! mu)
                        `((valid? . #f)
                          (status . hash-tamper)
                          (http-status . 422)
                          (entries-verified . ,verified)
                          (failed-seq . ,ent-seq)
                          (tail-hash . ,(%u8vec->hex exp-prev))))
                      (begin
                        (c-kont-acpr-verify-chain-link
                          exp-seq exp-prev ent-seq ent-prev
                          ent-ep ent-ten ent-kind ent-hst
                          ent-pdig ent-hash vbuf)
                        (let ((ok?  (= (%read-u32-le vbuf 0) 1))
                              (st   (%verify-code->sym (%read-u32-le vbuf 4)))
                              (hst  (%read-u32-le vbuf 8))
                              (nseq (%read-u64-le vbuf 16)))
                          (if (not ok?)
                            (begin
                              (mutex-unlock! mu)
                              `((valid? . #f)
                                (status . ,st)
                                (http-status . ,hst)
                                (entries-verified . ,verified)
                                (failed-seq . ,ent-seq)
                                (tail-hash . ,(%u8vec->hex exp-prev))))
                            (loop (cdr rest) nseq ent-hash (+ verified 1)))))))))))))))))

(def (apply-emmu-policy-reload! (ctrl : AuditChainPolicyController)
                                (tenant-domain : :integer)
                                (new-epoch : :integer)
                                (new-max-sessions : :integer)
                                (new-max-bytes : :integer)
                                (new-max-tokens : :integer)
                                (new-max-audit-bytes : :integer)
                                quota-ctrl: (quota-ctrl #f)
                                event-kind: (event-kind 'policy-reload)
                                detail: (detail "policy-hot-reload"))
  (let ((mu (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let* ((out (make-u8vector 56 0))
               (cur-ep (AuditChainPolicyController-policy-epoch ctrl))
               (cur-ms (AuditChainPolicyController-max-sessions ctrl))
               (cur-mb (AuditChainPolicyController-max-bytes ctrl))
               (cur-mt (AuditChainPolicyController-max-tokens ctrl))
               (cur-ma (AuditChainPolicyController-max-audit-bytes ctrl))
               (_rc (c-kont-acpr-validate-policy-reload
                      cur-ep new-epoch
                      cur-ms cur-mb cur-mt cur-ma
                      new-max-sessions new-max-bytes new-max-tokens new-max-audit-bytes
                      out))
               (applied? (= (%read-u32-le out 0) 1))
               (st-sym   (%reload-code->sym (%read-u32-le out 4)))
               (http-st  (%read-u32-le out 8))
               (eff-ep   (%read-u64-le out 16))
               (eff-ms   (%read-u64-le out 24))
               (eff-mb   (%read-u64-le out 32))
               (eff-mt   (%read-u64-le out 40))
               (eff-ma   (%read-u64-le out 48)))
          (if applied?
            (begin
              (set! (AuditChainPolicyController-policy-epoch ctrl) eff-ep)
              (set! (AuditChainPolicyController-max-sessions ctrl) eff-ms)
              (set! (AuditChainPolicyController-max-bytes ctrl) eff-mb)
              (set! (AuditChainPolicyController-max-tokens ctrl) eff-mt)
              (set! (AuditChainPolicyController-max-audit-bytes ctrl) eff-ma)
              (set! (AuditChainPolicyController-reloads-applied ctrl)
                    (+ (AuditChainPolicyController-reloads-applied ctrl) 1))
              (when (ObservabilityQuotaController? quota-ctrl)
                (configure-tenant-quota-limits!
                  quota-ctrl eff-ms eff-mb eff-mt))
              (let ((audit-rec
                      (%append-unlocked! ctrl tenant-domain event-kind http-st detail)))
                (mutex-unlock! mu)
                `((applied? . #t)
                  (status . ,st-sym)
                  (http-status . ,http-st)
                  (policy-epoch . ,eff-ep)
                  (max-sessions . ,eff-ms)
                  (max-bytes . ,eff-mb)
                  (max-tokens . ,eff-mt)
                  (max-audit-bytes . ,eff-ma)
                  (audit-seq . ,(cdr (assq 'seq audit-rec)))
                  (audit-hash . ,(cdr (assq 'entry-hash audit-rec))))))
            (begin
              (set! (AuditChainPolicyController-reloads-rejected ctrl)
                    (+ (AuditChainPolicyController-reloads-rejected ctrl) 1))
              (let ((audit-rec
                      (%append-unlocked! ctrl tenant-domain event-kind http-st
                                         (string-append detail ":" (symbol->string st-sym)))))
                (mutex-unlock! mu)
                `((applied? . #f)
                  (status . ,st-sym)
                  (http-status . ,http-st)
                  (policy-epoch . ,eff-ep)
                  (max-sessions . ,eff-ms)
                  (max-bytes . ,eff-mb)
                  (max-tokens . ,eff-mt)
                  (max-audit-bytes . ,eff-ma)
                  (audit-seq . ,(cdr (assq 'seq audit-rec)))
                  (audit-hash . ,(cdr (assq 'entry-hash audit-rec))))))))))))

(def (poll-and-apply-sighup-policy-reload! (ctrl : AuditChainPolicyController)
                                           (tenant-domain : :integer)
                                           quota-ctrl: (quota-ctrl #f))
  (let* ((cur-sig (c-kont-acpr-poll-sighup-count))
         (mu      (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (let* ((prev-seen (AuditChainPolicyController-sighup-seen-count ctrl))
           (cls-buf   (make-u8vector 24 0))
           (_rc       (c-kont-acpr-classify-sighup-latch prev-seen cur-sig cls-buf))
           (pending?  (= (%read-u32-le cls-buf 0) 1))
           (next-seen (%read-u64-le cls-buf 8))
           (delta     (%read-u64-le cls-buf 16))
           (staged    (AuditChainPolicyController-pending-policy ctrl))
           (cur-ep    (AuditChainPolicyController-policy-epoch ctrl))
           (ms        (if staged (list-ref staged 0) (AuditChainPolicyController-max-sessions ctrl)))
           (mb        (if staged (list-ref staged 1) (AuditChainPolicyController-max-bytes ctrl)))
           (mt        (if staged (list-ref staged 2) (AuditChainPolicyController-max-tokens ctrl)))
           (ma        (if staged (list-ref staged 3) (AuditChainPolicyController-max-audit-bytes ctrl))))
      (when pending?
        (set! (AuditChainPolicyController-sighup-seen-count ctrl) next-seen)
        (set! (AuditChainPolicyController-pending-policy ctrl) #f))
      (mutex-unlock! mu)
      (if (not pending?)
        `((triggered? . #f)
          (delta-signals . 0)
          (sighup-count . ,cur-sig)
          (policy-epoch . ,cur-ep))
        (let ((res (apply-emmu-policy-reload!
                     ctrl tenant-domain (+ cur-ep 1) ms mb mt ma
                     quota-ctrl: quota-ctrl
                     event-kind: 'sighup-reload
                     detail: (string-append "posix-sighup-reload:delta=" (number->string delta)))))
          (cons (cons 'triggered? #t)
                (cons (cons 'delta-signals delta)
                      (cons (cons 'sighup-count cur-sig) res))))))))

(def (audit-chain-policy-telemetry (ctrl : AuditChainPolicyController))
  (let ((mu (AuditChainPolicyController-mu ctrl)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let ((res
               `((hardware-acpr-caps . ,(audit-chain-policy-reload-caps))
                 (policy-epoch . ,(AuditChainPolicyController-policy-epoch ctrl))
                 (max-sessions . ,(AuditChainPolicyController-max-sessions ctrl))
                 (max-bytes . ,(AuditChainPolicyController-max-bytes ctrl))
                 (max-tokens . ,(AuditChainPolicyController-max-tokens ctrl))
                 (max-audit-bytes . ,(AuditChainPolicyController-max-audit-bytes ctrl))
                 (cur-file-bytes . ,(AuditChainPolicyController-cur-file-bytes ctrl))
                 (entries-total . ,(AuditChainPolicyController-entries-total ctrl))
                 (rotations-total . ,(AuditChainPolicyController-rotations-total ctrl))
                 (reloads-applied . ,(AuditChainPolicyController-reloads-applied ctrl))
                 (reloads-rejected . ,(AuditChainPolicyController-reloads-rejected ctrl))
                 (sighup-count . ,(c-kont-acpr-poll-sighup-count))
                 (sighup-seen-count . ,(AuditChainPolicyController-sighup-seen-count ctrl))
                 (last-seq . ,(AuditChainPolicyController-last-seq ctrl))
                 (tail-hash . ,(%u8vec->hex (AuditChainPolicyController-tail-hash ctrl))))))
          (mutex-unlock! mu)
          res)))))
