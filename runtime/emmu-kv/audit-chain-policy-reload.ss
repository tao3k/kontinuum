;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Gerbil-Scheme Runtime Feature for ADR-0136 (slimmed in ADR-0156):
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
;;;   (`Runtime.emmu +audit-chain-policy-reload`).
;;;
;;; Minimal-POSIX FFI Boundary: ONLY `sigaction(SIGHUP)` & `raise(SIGHUP)` live
;;; in C; ALL SHA-256 chaining (`:std/crypto/digest` & `:std/encoding/hex`),
;;; verification, atomic `.1` rotation planning & policy hot-reload validation
;;; run in pure Gerbil-Scheme.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed u8-ct-equal?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-put-u64-le!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-signal-install-handler!
                 host-signal-remove-handler!
                 host-signal-raise-self!)
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-path-expand host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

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
(def +acpr-min-audit-bytes+ 256)
(def +acpr-max-sessions-cap+ 1048576)
(def +acpr-max-bytes-cap+ (arithmetic-shift 1 50))
(def +acpr-max-tokens-cap+ (arithmetic-shift 1 40))
(def +acpr-max-audit-bytes-cap+ (arithmetic-shift 1 40))
(def +acpr-u64-max+ 18446744073709551615)
(def +acpr-domain-tag+ (string->utf8 "KONT-EMMU-AUDIT-CHAIN-V1"))

(def (audit-chain-policy-reload-caps)
  +acpr-caps-all+)

(def (emmu-has-audit-chain-policy-reload?)
  (= (audit-chain-policy-reload-caps) +acpr-caps-all+))

(def (%acpr-put-le32! buf off v) (u8-put-u32-le! buf off v))
(def (%acpr-put-le64! buf off v) (u8-put-u64-le! buf off v))
(def (%acpr-ct-eq32? a b)        (u8-ct-equal? a b 32))
(def (%u8vec->hex (u : :u8vector)) (hex-encode u))
(def (%hex->u8vec32 (s : :string)) (hex-decode-fixed s 32))

(def (%genesis-hash32)
  (make-u8vector 32 0))

(def (%sha256-string (s : :string))
  (host-crypto-sha256 (string->utf8 s)))

(def (%acpr-compute-entry-hash prev-hash seq policy-epoch tenant-domain
                               event-kind http-status payload-digest)
  (if (or (not (u8vector? prev-hash)) (not (= (u8vector-length prev-hash) 32))
          (not (u8vector? payload-digest)) (not (= (u8vector-length payload-digest) 32))
          (<= seq 0))
    #f
    (let ((meta (make-u8vector 28 0)))
      (%acpr-put-le64! meta 0  seq)
      (%acpr-put-le64! meta 8  policy-epoch)
      (%acpr-put-le32! meta 16 tenant-domain)
      (%acpr-put-le32! meta 20 event-kind)
      (%acpr-put-le32! meta 24 http-status)
      (host-crypto-sha256 (u8vector-append +acpr-domain-tag+ prev-hash meta payload-digest)))))

(def (%acpr-verify-chain-link exp-seq exp-prev ent-seq ent-prev
                              policy-epoch tenant-domain event-kind http-status
                              payload-digest claimed-hash)
  (cond
   ((or (not (u8vector? exp-prev)) (not (u8vector? ent-prev))
        (not (u8vector? payload-digest)) (not (u8vector? claimed-hash))
        (<= exp-seq 0) (< event-kind 1) (> event-kind 6))
    (values #f 'invalid 422 exp-seq))
   ((not (= ent-seq exp-seq))
    (values #f 'seq-gap 422 exp-seq))
   ((not (%acpr-ct-eq32? ent-prev exp-prev))
    (values #f 'prev-mismatch 422 exp-seq))
   (else
    (let ((recomputed (%acpr-compute-entry-hash
                        ent-prev ent-seq policy-epoch tenant-domain
                        event-kind http-status payload-digest)))
      (cond
       ((not recomputed) (values #f 'invalid 422 exp-seq))
       ((not (%acpr-ct-eq32? recomputed claimed-hash))
        (values #f 'hash-tamper 422 exp-seq))
       (else
        (values #t 'ok 200 (if (< exp-seq +acpr-u64-max+) (+ exp-seq 1) +acpr-u64-max+))))))))

(def (%acpr-plan-audit-rotation cur-bytes entry-bytes max-audit-bytes cur-rotations)
  (cond
   ((or (<= entry-bytes 0) (< max-audit-bytes +acpr-min-audit-bytes+))
    (values #f cur-bytes cur-rotations))
   ((and (> cur-bytes 0)
         (or (> cur-bytes max-audit-bytes)
             (> entry-bytes (- max-audit-bytes cur-bytes))))
    (values #t entry-bytes
            (if (< cur-rotations +acpr-u64-max+) (+ cur-rotations 1) +acpr-u64-max+)))
   (else
    (values #f (min (+ cur-bytes entry-bytes) +acpr-u64-max+) cur-rotations))))

(def (%acpr-validate-policy-reload cur-ep new-ep cur-ms cur-mb cur-mt cur-ma
                                   new-ms new-mb new-mt new-ma)
  (cond
   ((or (<= new-ms 0) (> new-ms +acpr-max-sessions-cap+)
        (<= new-mb 0) (> new-mb +acpr-max-bytes-cap+)
        (<= new-mt 0) (> new-mt +acpr-max-tokens-cap+)
        (< new-ma +acpr-min-audit-bytes+) (> new-ma +acpr-max-audit-bytes-cap+))
    (values #f 'invalid-limits 400 cur-ep cur-ms cur-mb cur-mt cur-ma))
   ((<= new-ep cur-ep)
    (values #f 'stale-epoch 409 cur-ep cur-ms cur-mb cur-mt cur-ma))
   (else
    (values #t 'applied 200 new-ep new-ms new-mb new-mt new-ma))))

(def (%acpr-classify-sighup-latch prev-seen cur-sig)
  (if (> cur-sig prev-seen)
    (values #t cur-sig (- cur-sig prev-seen))
    (values #f prev-seen 0)))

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
  (if (not (host-storage-file-exists? path))
    '()
    (host-storage-call-with-input-file path
      (lambda (port)
        (let loop ((acc '()))
          (let ((line (read-line port)))
            (if (eof-object? line)
              (reverse acc)
              (if (> (string-length line) 0)
                (loop (cons line acc))
                (loop acc)))))))))

(def (%ensure-dir! (dir : :string))
  (unless (host-storage-file-exists? dir)
    (host-storage-create-directory* dir)))

(def (%active-audit-path (dir : :string))
  (host-storage-path-expand "emmu-audit.jsonl" dir))

(def (%rotated-audit-path (dir : :string))
  (host-storage-path-expand "emmu-audit.jsonl.1" dir))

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
      (make-completion-fifo-gate 'emmu-audit-chain-policy-controller)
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
      (poll-emmu-sighup-count)
      0
      gen
      1
      gen
      0
      #f
      #f)))

;; Lock-free SRFI-230 atomic SIGHUP latch (async-signal-safe; zero mutex inside signal handler).
(def %acpr-sighup-installed-b (make-atomic-fxbox 0))
(def %acpr-sighup-count-b     (make-atomic-fxbox 0))

(def (install-emmu-sighup-handler!)
  (atomic-fxbox-set! %acpr-sighup-installed-b 1)
  (host-signal-install-handler! 'sighup
    (lambda ()
      (when (fx< (atomic-fxbox-ref %acpr-sighup-count-b) #x3fffffff)
        (atomic-fxbox-fetch-add! %acpr-sighup-count-b 1))))
  #t)

(def (restore-emmu-sighup-handler!)
  (if (fx= (atomic-fxbox-compare-and-swap! %acpr-sighup-installed-b 1 0) 1)
    (begin
      (host-signal-remove-handler! 'sighup)
      #t)
    #t))

(def (poll-emmu-sighup-count)
  (atomic-fxbox-ref %acpr-sighup-count-b))

(def (reset-emmu-sighup-count!)
  (atomic-fxbox-set! %acpr-sighup-count-b 0)
  #t)

(def (raise-emmu-sighup-self!)
  (when (fx= (atomic-fxbox-ref %acpr-sighup-installed-b) 0)
    (install-emmu-sighup-handler!))
  (let ((before (poll-emmu-sighup-count))
        (wait-c (make-completion 'acpr-sighup-wait))
        (sentinel '#(acpr-timeout)))
    (host-signal-raise-self! 'sighup)
    (let wait ((i 0))
      (when (and (= (poll-emmu-sighup-count) before) (< i 100))
        (%completion-wait-deadline!
          wait-c (+ (exact->inexact (host-clock-now-s)) 0.001) sentinel)
        (wait (+ i 1))))
    #t))

(def (stage-pending-sighup-policy! (ctrl : AuditChainPolicyController)
                                   (max-sessions : :integer)
                                   (max-bytes : :integer)
                                   (max-tokens : :integer)
                                   (max-audit-bytes : :integer))
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
      (set! (AuditChainPolicyController-pending-policy ctrl)
            (list max-sessions max-bytes max-tokens max-audit-bytes))
      #t))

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
           (entry-hash  (%acpr-compute-entry-hash
                          prev-hash seq epoch tenant-domain
                          kind-code http-status payload-dig)))
      (unless entry-hash
        (error "Pure Gerbil-Scheme SHA-256 chain computation failed"))
      (let* ((prev-hex   (%u8vec->hex prev-hash))
             (entry-hex  (%u8vec->hex entry-hash))
             (pdig-hex   (%u8vec->hex payload-dig))
             (line       (%format-audit-jsonl
                           seq epoch tenant-domain (%code->event-kind kind-code)
                           http-status pdig-hex prev-hex entry-hex detail))
             (line-bytes (u8vector-length (string->bytes line))))
        (let-values (((should-rot next-bytes next-rots)
                      (%acpr-plan-audit-rotation
                        (AuditChainPolicyController-cur-file-bytes ctrl)
                        line-bytes
                        (AuditChainPolicyController-max-audit-bytes ctrl)
                        (AuditChainPolicyController-rotations-total ctrl))))
          (let* ((dir        (AuditChainPolicyController-audit-dir ctrl))
                 (active-p   (%active-audit-path dir))
                 (rot-p      (%rotated-audit-path dir)))
            (%ensure-dir! dir)
            (when should-rot
              (when (host-storage-file-exists? rot-p)
                (host-storage-delete-file rot-p))
              (when (host-storage-file-exists? active-p)
                (host-storage-rename-file active-p rot-p)))
            (host-storage-call-with-output-file [path: active-p create: 'maybe append: #t]
              (lambda (port)
                (display line port)
                (force-output port)))
            (when should-rot
              ;; Advance rotation anchors only after active-p write succeeds.
              (set! (AuditChainPolicyController-rotated-start-seq ctrl)
                    (AuditChainPolicyController-active-start-seq ctrl))
              (set! (AuditChainPolicyController-rotated-start-prev-hash ctrl)
                    (AuditChainPolicyController-active-start-prev-hash ctrl))
              (set! (AuditChainPolicyController-active-start-seq ctrl) seq)
              (set! (AuditChainPolicyController-active-start-prev-hash ctrl) prev-hash))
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
              (file-bytes . ,next-bytes))))))))

(def (append-emmu-audit-entry! (ctrl : AuditChainPolicyController)
                               (tenant-domain : :integer)
                               (event-kind : :symbol)
                               (http-status : :integer)
                               (detail : :string))
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
      (%append-unlocked! ctrl tenant-domain event-kind http-status detail)))

(def (verify-emmu-audit-chain (ctrl : AuditChainPolicyController))
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
      (let* ((dir      (AuditChainPolicyController-audit-dir ctrl))
             (rot-p    (%rotated-audit-path dir))
             (act-p    (%active-audit-path dir))
             (rot-ls   (%read-file-lines rot-p))
             (act-ls   (%read-file-lines act-p))
             (rot-exp? (> (AuditChainPolicyController-rotations-total ctrl) 0))
             (has-rot? (not (null? rot-ls))))
        (if (and rot-exp? (not has-rot?))
          `((valid? . #f)
            (status . rotated-archive-missing)
            (http-status . 422)
            (entries-verified . 0)
            (failed-seq . ,(AuditChainPolicyController-rotated-start-seq ctrl))
            (tail-hash . ,(%u8vec->hex (AuditChainPolicyController-tail-hash ctrl))))
          (let* ((all-ls   (append rot-ls act-ls))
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
                 (expected-tail     (AuditChainPolicyController-tail-hash ctrl)))
            (let loop ((rest all-ls)
                       (exp-seq start-seq)
                       (exp-prev start-prev)
                       (verified 0))
              (cond
               ((null? rest)
                (let ((truncated? (and (> expected-last-seq 0)
                                       (not (= (- exp-seq 1) expected-last-seq))))
                      (tail-bad?  (and (> expected-last-seq 0)
                                       (not (%acpr-ct-eq32? exp-prev expected-tail)))))
                  (cond
                   (truncated?
                    `((valid? . #f)
                      (status . seq-gap)
                      (http-status . 422)
                      (entries-verified . ,verified)
                      (failed-seq . ,exp-seq)
                      (tail-hash . ,(%u8vec->hex exp-prev))))
                   (tail-bad?
                    `((valid? . #f)
                      (status . hash-tamper)
                      (http-status . 422)
                      (entries-verified . ,verified)
                      (failed-seq . ,expected-last-seq)
                      (tail-hash . ,(%u8vec->hex exp-prev))))
                   (else
                    `((valid? . #t)
                      (status . ok)
                      (http-status . 200)
                      (entries-verified . ,verified)
                      (failed-seq . 0)
                      (tail-hash . ,(%u8vec->hex exp-prev)))))))
               (else
                (let ((parsed (%parse-audit-jsonl-line (car rest))))
                  (if (not parsed)
                    `((valid? . #f)
                      (status . invalid)
                      (http-status . 422)
                      (entries-verified . ,verified)
                      (failed-seq . ,exp-seq)
                      (tail-hash . ,(%u8vec->hex exp-prev)))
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
                      (if (not (%acpr-ct-eq32? det-dig ent-pdig))
                        `((valid? . #f)
                          (status . hash-tamper)
                          (http-status . 422)
                          (entries-verified . ,verified)
                          (failed-seq . ,ent-seq)
                          (tail-hash . ,(%u8vec->hex exp-prev)))
                        (let-values (((ok? st hst nseq)
                                      (%acpr-verify-chain-link
                                        exp-seq exp-prev ent-seq ent-prev
                                        ent-ep ent-ten ent-kind ent-hst
                                        ent-pdig ent-hash)))
                          (if (not ok?)
                            `((valid? . #f)
                              (status . ,st)
                              (http-status . ,hst)
                              (entries-verified . ,verified)
                              (failed-seq . ,ent-seq)
                              (tail-hash . ,(%u8vec->hex exp-prev)))
                            (loop (cdr rest) nseq ent-hash (+ verified 1))))))))))))))))

(def (%apply-policy-reload-unlocked! (ctrl : AuditChainPolicyController)
                                     (tenant-domain : :integer)
                                     (new-epoch : :integer)
                                     (new-max-sessions : :integer)
                                     (new-max-bytes : :integer)
                                     (new-max-tokens : :integer)
                                     (new-max-audit-bytes : :integer)
                                     quota-ctrl event-kind detail)
  (let* ((cur-ep (AuditChainPolicyController-policy-epoch ctrl))
         (cur-ms (AuditChainPolicyController-max-sessions ctrl))
         (cur-mb (AuditChainPolicyController-max-bytes ctrl))
         (cur-mt (AuditChainPolicyController-max-tokens ctrl))
         (cur-ma (AuditChainPolicyController-max-audit-bytes ctrl)))
    (let-values (((applied? st-sym http-st eff-ep eff-ms eff-mb eff-mt eff-ma)
                  (%acpr-validate-policy-reload
                    cur-ep new-epoch
                    cur-ms cur-mb cur-mt cur-ma
                    new-max-sessions new-max-bytes new-max-tokens new-max-audit-bytes)))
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
            `((applied? . #f)
              (status . ,st-sym)
              (http-status . ,http-st)
              (policy-epoch . ,eff-ep)
              (max-sessions . ,eff-ms)
              (max-bytes . ,eff-mb)
              (max-tokens . ,eff-mt)
              (max-audit-bytes . ,eff-ma)
              (audit-seq . ,(cdr (assq 'seq audit-rec)))
              (audit-hash . ,(cdr (assq 'entry-hash audit-rec))))))))))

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
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
      (%apply-policy-reload-unlocked!
        ctrl tenant-domain new-epoch
        new-max-sessions new-max-bytes new-max-tokens new-max-audit-bytes
        quota-ctrl event-kind detail)))

(def (poll-and-apply-sighup-policy-reload! (ctrl : AuditChainPolicyController)
                                           (tenant-domain : :integer)
                                           quota-ctrl: (quota-ctrl #f))
  ;; Single atomic lock acquisition closes SIGHUP TOCTOU stale-epoch policy loss.
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
      (let* ((cur-sig   (poll-emmu-sighup-count))
             (prev-seen (AuditChainPolicyController-sighup-seen-count ctrl)))
        (let-values (((pending? next-seen delta)
                      (%acpr-classify-sighup-latch prev-seen cur-sig)))
          (let* ((staged (AuditChainPolicyController-pending-policy ctrl))
                 (cur-ep (AuditChainPolicyController-policy-epoch ctrl))
                 (ms     (if staged (list-ref staged 0) (AuditChainPolicyController-max-sessions ctrl)))
                 (mb     (if staged (list-ref staged 1) (AuditChainPolicyController-max-bytes ctrl)))
                 (mt     (if staged (list-ref staged 2) (AuditChainPolicyController-max-tokens ctrl)))
                 (ma     (if staged (list-ref staged 3) (AuditChainPolicyController-max-audit-bytes ctrl))))
            (if (not pending?)
              `((triggered? . #f)
                (delta-signals . 0)
                (sighup-count . ,cur-sig)
                (policy-epoch . ,cur-ep))
              (begin
                (set! (AuditChainPolicyController-sighup-seen-count ctrl) next-seen)
                (set! (AuditChainPolicyController-pending-policy ctrl) #f)
                (let ((res (%apply-policy-reload-unlocked!
                             ctrl tenant-domain (+ cur-ep 1) ms mb mt ma
                             quota-ctrl 'sighup-reload
                             (string-append "posix-sighup-reload:delta=" (number->string delta)))))
                  (cons (cons 'triggered? #t)
                        (cons (cons 'delta-signals delta)
                              (cons (cons 'sighup-count cur-sig) res)))))))))))

(def (audit-chain-policy-telemetry (ctrl : AuditChainPolicyController))
  (with-completion-fifo-gate (AuditChainPolicyController-mu ctrl)
    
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
        (sighup-count . ,(poll-emmu-sighup-count))
        (sighup-seen-count . ,(AuditChainPolicyController-sighup-seen-count ctrl))
        (last-seq . ,(AuditChainPolicyController-last-seq ctrl))
        (tail-hash . ,(%u8vec->hex (AuditChainPolicyController-tail-hash ctrl))))))
