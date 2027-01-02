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

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-signal-install-handler!
                 host-signal-remove-handler!
                 host-signal-raise-self!)
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        ./audit-chain-codec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file))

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
        audit-chain-policy-telemetry
        audit-chain-event-kind-valid?
        audit-chain-policy-limits-valid?
        audit-chain-policy-reload-sealed?)

;; Pure SHA-256 chain codec, link verifier, rotation/reload validators, and JSONL parser
;; live in `./audit-chain-codec.ss` and are re-exported above for 100% interface parity.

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
  (when (fx= (string-length audit-dir) 0)
    (error "make-audit-chain-policy-controller: audit-dir must be non-empty"))
  (unless (and (exact-integer? policy-epoch) (> policy-epoch 0))
    (error "make-audit-chain-policy-controller: policy-epoch must be positive" policy-epoch))
  (unless (audit-chain-policy-limits-valid? max-sessions max-bytes max-tokens max-audit-bytes)
    (error "make-audit-chain-policy-controller: invalid policy limits"
           max-sessions max-bytes max-tokens max-audit-bytes))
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

(def (%utf8-byte-length (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((cp (char->integer (string-ref s i))))
          (lp (fx+ i 1)
              (fx+ acc (cond
                         ((fx< cp #x80) 1)
                         ((fx< cp #x800) 2)
                         ((fx< cp #x10000) 3)
                         (else 4)))))))))

(def (%append-unlocked! (ctrl : AuditChainPolicyController)
                        (tenant-domain : :integer)
                        (event-kind : :symbol)
                        (http-status : :integer)
                        (detail-raw : :string))
  (when (< tenant-domain 0)
    (error "append-emmu-audit-entry!: tenant-domain must be non-negative" tenant-domain))
  (when (< http-status 0)
    (error "append-emmu-audit-entry!: http-status must be non-negative" http-status))
  (let* ((kind-code (%event-kind->code event-kind)))
    (when (fx= kind-code 0)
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
             (line-bytes (%utf8-byte-length line)))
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
