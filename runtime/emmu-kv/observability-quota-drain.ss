;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature for ADR-0134:
;;;   EMMU Cloud-Native Observability (`/v1/emmu/healthz`, `/v1/emmu/readyz`,
;;;   Prometheus `/v1/emmu/metrics`), Per-Tenant Quota Backpressure (`HTTP 429`)
;;;   & Async-Signal-Safe OS Signal Auto-Drain
;;;   (`Runtime.emmu +observability-quota-drain`).
;;;
;;; Strictly ZERO sibling static imports outside `runtime/emmu-kv/*`, ZERO server
;;; imports, ZERO hardcoded model names, ZERO env-var reads, ZERO OpenSSL.

(import (only-in :std/vector/u8vector u8vector-u32-ref u8vector-u64-ref little)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-signal-install-handler!
                 host-signal-remove-handler!
                 host-signal-raise-self!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u32-le u8-ref-u64-le)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export observability-quota-drain-caps
        emmu-has-observability-quota-drain?
        TenantQuotaUsage
        TenantQuotaUsage?
        TenantQuotaUsage-tenant-domain
        TenantQuotaUsage-active-sessions
        TenantQuotaUsage-used-bytes
        TenantQuotaUsage-used-tokens
        TenantQuotaUsage-admits-total
        TenantQuotaUsage-rejects-quota-total
        TenantQuotaUsage-rejects-drain-total
        TenantQuotaUsage-releases-total
        ObservabilityQuotaController
        ObservabilityQuotaController?
        ObservabilityQuotaController-max-sessions-per-tenant
        ObservabilityQuotaController-max-bytes-per-tenant
        ObservabilityQuotaController-max-tokens-per-tenant
        make-observability-quota-controller
        configure-tenant-quota-limits!
        install-emmu-signal-handlers!
        restore-emmu-signal-handlers!
        poll-emmu-signal-state
        emmu-signal-count
        reset-emmu-signal-latch!
        raise-emmu-self-signal!
        evaluate-emmu-probes
        admit-tenant-silicon-quota!
        release-tenant-silicon-quota!
        trigger-signal-auto-drain!
        render-emmu-prometheus-metrics
        observability-quota-telemetry)

(def +oqd-caps-all+ 31)
(def +oqd-default-max-sessions+ 4)
(def +oqd-default-max-bytes+ (* 64 1024 1024))
(def +oqd-default-max-tokens+ 16384)

(def (observability-quota-drain-caps)
  +oqd-caps-all+)

(def (emmu-has-observability-quota-drain?)
  (= (observability-quota-drain-caps) +oqd-caps-all+))

(def (%oqd-add-exceeds? cur req max-val)
  (or (> req max-val) (> cur (- max-val req))))

(def (%oqd-evaluate-probes-pure alive? sig-code drain-code lock-held? bank-ok?)
  (cond
   ((not alive?) (values #f 503 #f 503 'not-ready-degraded #f))
   ((not (= sig-code 0))
    (values #t 200 #f 503 'not-ready-signal (= drain-code 0)))
   ((not (= drain-code 0))
    (values #t 200 #f 503 'not-ready-draining #f))
   ((not lock-held?)
    (values #t 200 #f 503 'not-ready-unlocked #f))
   ((not bank-ok?)
    (values #t 200 #f 503 'not-ready-degraded #f))
   (else
    (values #t 200 #t 200 'ready #f))))

(def (%oqd-admit-quota-pure ten drain-code sig-code lock-held?
                            cur-s rs max-s cur-b rb max-b cur-t rt max-t)
  (cond
   ((= ten 0)
    (values #f 'reject-tenant 403 0 cur-s cur-b cur-t))
   ((or (= max-s 0) (= max-b 0) (= max-t 0) (= rs 0))
    (values #f 'reject-invalid 400 0 cur-s cur-b cur-t))
   ((or (not (= sig-code 0)) (not (= drain-code 0)) (not lock-held?))
    (values #f 'reject-draining 503 5 cur-s cur-b cur-t))
   ((%oqd-add-exceeds? cur-s rs max-s)
    (values #f 'reject-sessions 429 2 cur-s cur-b cur-t))
   ((%oqd-add-exceeds? cur-b rb max-b)
    (values #f 'reject-bytes 429 3 cur-s cur-b cur-t))
   ((%oqd-add-exceeds? cur-t rt max-t)
    (values #f 'reject-tokens 429 1 cur-s cur-b cur-t))
   (else
    (values #t 'admit 200 0 (+ cur-s rs) (+ cur-b rb) (+ cur-t rt)))))

(def (%oqd-release-quota-pure cur-s rs cur-b rb cur-t rt)
  (let* ((cs? (> rs cur-s)) (ns (if cs? 0 (- cur-s rs)))
         (cb? (> rb cur-b)) (nb (if cb? 0 (- cur-b rb)))
         (ct? (> rt cur-t)) (nt (if ct? 0 (- cur-t rt))))
    (values (or cs? cb? ct?) ns nb nt)))

(def (%read-u32-le (buf : :u8vector) (off : :fixnum))
  (u8-ref-u32-le buf off))

(def (%read-u64-le (buf : :u8vector) (off : :fixnum))
  (u8-ref-u64-le buf off))

(def (%signal-code->sym (code : :fixnum))
  (cond
   ((= code 1) 'sigterm)
   ((= code 2) 'sigint)
   (else 'armed)))

(def (%signal-sym->code sym)
  (cond
   ((or (eq? sym 'sigterm) (equal? sym "sigterm") (equal? sym "SIGTERM")) 1)
   ((or (eq? sym 'sigint)  (equal? sym "sigint")  (equal? sym "SIGINT"))  2)
   (else 0)))

(def (%drain-sym->code sym)
  (cond
   ((eq? sym 'active)   0)
   ((eq? sym 'draining) 1)
   ((eq? sym 'sealed)   2)
   ((eq? sym 'stopped)  3)
   (else 3)))

(def (%probe-code->sym (code : :fixnum))
  (cond
   ((= code 0) 'ready)
   ((= code 1) 'not-ready-signal)
   ((= code 2) 'not-ready-draining)
   ((= code 3) 'not-ready-unlocked)
   (else 'not-ready-degraded)))

(def (%quota-code->sym (code : :fixnum))
  (cond
   ((= code 0) 'admit)
   ((= code 1) 'reject-tenant)
   ((= code 2) 'reject-draining)
   ((= code 3) 'reject-sessions)
   ((= code 4) 'reject-bytes)
   ((= code 5) 'reject-tokens)
   (else 'reject-invalid)))

(def (%sort-ints xs) (list-sort < xs))

(defstruct TenantQuotaUsage
  (tenant-domain
   active-sessions
   used-bytes
   used-tokens
   admits-total
   rejects-quota-total
   rejects-drain-total
   releases-total)
  transparent: #t)

(defstruct ObservabilityQuotaController
  (mu
   max-sessions-per-tenant
   max-bytes-per-tenant
   max-tokens-per-tenant
   tenants
   healthz-probes-total
   readyz-ok-total
   readyz-unavailable-total
   metrics-scrapes-total
   quota-admits-total
   quota-reject-quota-total
   quota-reject-drain-total
   quota-reject-tenant-total
   quota-releases-total
   auto-drain-triggers-total
   last-auto-drain-sealed
   last-auto-drain-ticket)
  transparent: #t)

(def (make-observability-quota-controller
       max-sessions: (max-sessions +oqd-default-max-sessions+)
       max-bytes: (max-bytes +oqd-default-max-bytes+)
       max-tokens: (max-tokens +oqd-default-max-tokens+))
  (make-ObservabilityQuotaController
    (make-completion-fifo-gate 'emmu-observability-quota-drain)
    (if (and (integer? max-sessions) (> max-sessions 0)) max-sessions +oqd-default-max-sessions+)
    (if (and (integer? max-bytes) (> max-bytes 0)) max-bytes +oqd-default-max-bytes+)
    (if (and (integer? max-tokens) (> max-tokens 0)) max-tokens +oqd-default-max-tokens+)
    (make-hash-table)
    0 0 0 0 0 0 0 0 0 0 0 #f))

(def (%with-oqd-lock (ctrl : ObservabilityQuotaController) thunk)
  (with-completion-fifo-gate (ObservabilityQuotaController-mu ctrl)
    (thunk)))

(def (%get-or-init-tenant-usage! (ctrl : ObservabilityQuotaController) tenant)
  (let ((tbl (ObservabilityQuotaController-tenants ctrl)))
    (or (hash-get tbl tenant)
        (let ((u (make-TenantQuotaUsage tenant 0 0 0 0 0 0 0)))
          (hash-put! tbl tenant u)
          u))))

(def (configure-tenant-quota-limits! (ctrl : ObservabilityQuotaController)
                                     max-sessions max-bytes max-tokens)
  (if (not (and (integer? max-sessions) (> max-sessions 0)
                (integer? max-bytes) (> max-bytes 0)
                (integer? max-tokens) (> max-tokens 0)))
    #f
    (%with-oqd-lock ctrl
      (lambda ()
        (set! (ObservabilityQuotaController-max-sessions-per-tenant ctrl) max-sessions)
        (set! (ObservabilityQuotaController-max-bytes-per-tenant ctrl) max-bytes)
        (set! (ObservabilityQuotaController-max-tokens-per-tenant ctrl) max-tokens)
        #t))))

;; Lock-free SRFI-230 atomic OS signal latch (truly async-signal-safe; zero mutex inside handlers).
(def %oqd-sig-installed-b (make-atomic-fxbox 0))
(def %oqd-stop-signal-b   (make-atomic-fxbox 0))
(def %oqd-signal-count-b  (make-atomic-fxbox 0))

(def (%oqd-record-signal! (code : :fixnum))
  (atomic-fxbox-compare-and-swap! %oqd-stop-signal-b 0 code)
  (when (fx< (atomic-fxbox-ref %oqd-signal-count-b) 1000000)
    (atomic-fxbox-fetch-add! %oqd-signal-count-b 1)))

(def (%oqd-poll-signal-code)
  (atomic-fxbox-ref %oqd-stop-signal-b))

(def (%oqd-poll-signal-count)
  (atomic-fxbox-ref %oqd-signal-count-b))

(def (install-emmu-signal-handlers!)
  (if (fx= (atomic-fxbox-compare-and-swap! %oqd-sig-installed-b 0 1) 0)
    (begin
      (host-signal-install-handler! 'sigterm (lambda () (%oqd-record-signal! 1)))
      (host-signal-install-handler! 'sigint  (lambda () (%oqd-record-signal! 2)))
      #t)
    #t))

(def (restore-emmu-signal-handlers!)
  (if (fx= (atomic-fxbox-compare-and-swap! %oqd-sig-installed-b 1 0) 1)
    (begin
      (host-signal-remove-handler! 'sigterm)
      (host-signal-remove-handler! 'sigint)
      #t)
    #t))

(def (poll-emmu-signal-state)
  (%signal-code->sym (%oqd-poll-signal-code)))

(def (emmu-signal-count)
  (%oqd-poll-signal-count))

(def (reset-emmu-signal-latch!)
  (atomic-fxbox-set! %oqd-stop-signal-b 0)
  (atomic-fxbox-set! %oqd-signal-count-b 0)
  #t)

(def (raise-emmu-self-signal! sig-kind)
  (let ((code (%signal-sym->code sig-kind)))
    (if (= code 0)
      #f
      (begin
        (install-emmu-signal-handlers!)
        (let ((before (%oqd-poll-signal-count))
              (sig-sym (if (= code 1) 'sigterm 'sigint))
              (wait-c (make-completion 'oqd-signal-wait))
              (sentinel '#(oqd-timeout)))
          (host-signal-raise-self! sig-sym)
          (let wait ((i 0))
            (when (and (= (%oqd-poll-signal-count) before) (< i 100))
              (%completion-wait-deadline!
                wait-c (+ (exact->inexact (host-clock-now-s)) 0.001) sentinel)
              (wait (+ i 1))))
          #t)))))

(def (evaluate-emmu-probes (ctrl : ObservabilityQuotaController) coord bank
                           probe-kind: (probe-kind 'readyz))
  (let* ((sig-code (%oqd-poll-signal-code))
         (sig-cnt  (%oqd-poll-signal-count))
         (has-coord? (GracefulDrainCoordinator? coord))
         (drain-sym (if has-coord? (GracefulDrainCoordinator-drain-state coord) 'stopped))
         (drain-code (if has-coord? (%drain-sym->code drain-sym) 3))
         (lock-held? (and has-coord? (GracefulDrainCoordinator-lock-held? coord)))
         (btel (if (DualSiliconBank? bank) (dual-silicon-bank-telemetry bank) #f))
         (bank-ok? (if btel (if (cdr (assq 'conservation-ok? btel)) #t #f) #t)))
    (let-values (((live? liveness-http ready? readiness-http probe-stat should-drain?)
                  (%oqd-evaluate-probes-pure #t sig-code drain-code lock-held? bank-ok?)))
      (%with-oqd-lock ctrl
        (lambda ()
          (cond
           ((eq? probe-kind 'healthz)
            (set! (ObservabilityQuotaController-healthz-probes-total ctrl)
                  (+ (ObservabilityQuotaController-healthz-probes-total ctrl) 1)))
           (else
            (if ready?
              (set! (ObservabilityQuotaController-readyz-ok-total ctrl)
                    (+ (ObservabilityQuotaController-readyz-ok-total ctrl) 1))
              (set! (ObservabilityQuotaController-readyz-unavailable-total ctrl)
                    (+ (ObservabilityQuotaController-readyz-unavailable-total ctrl) 1)))))))
      `((liveness-ok? . ,live?)
        (liveness-http . ,liveness-http)
        (readiness-ok? . ,ready?)
        (readiness-http . ,readiness-http)
        (probe-status . ,probe-stat)
        (should-trigger-auto-drain? . ,should-drain?)
        (signal-state . ,(%signal-code->sym sig-code))
        (signal-count . ,sig-cnt)
        (drain-state . ,drain-sym)
        (lock-held? . ,lock-held?)
        (bank-conservation-ok? . ,bank-ok?)))))

(def (admit-tenant-silicon-quota! (ctrl : ObservabilityQuotaController)
                                  coord
                                  tenant
                                  req-sessions
                                  req-bytes
                                  req-tokens)
  (let* ((ten-u32 (if (and (integer? tenant) (exact? tenant) (>= tenant 0) (<= tenant #xffffffff))
                    tenant 0))
         (args-valid? (and (integer? req-sessions) (exact? req-sessions) (> req-sessions 0)
                           (integer? req-bytes) (exact? req-bytes) (>= req-bytes 0)
                           (integer? req-tokens) (exact? req-tokens) (>= req-tokens 0)))
         (rs (if args-valid? req-sessions 0))
         (rb (if args-valid? req-bytes 0))
         (rt (if args-valid? req-tokens 0)))
    (%with-oqd-lock ctrl
      (lambda ()
        ;; Re-read signal/drain/lock state inside `ctrl.mu` to close drain-vs-admit TOCTOU.
        (let* ((sig-code (%oqd-poll-signal-code))
               (has-coord? (GracefulDrainCoordinator? coord))
               (drain-code (if has-coord? (%drain-sym->code (GracefulDrainCoordinator-drain-state coord)) 3))
               (lock-held? (and has-coord? (GracefulDrainCoordinator-lock-held? coord)))
               (max-s (ObservabilityQuotaController-max-sessions-per-tenant ctrl))
               (max-b (ObservabilityQuotaController-max-bytes-per-tenant ctrl))
               (max-t (ObservabilityQuotaController-max-tokens-per-tenant ctrl))
               (usage (if (and (> ten-u32 0) args-valid?) (%get-or-init-tenant-usage! ctrl ten-u32) #f))
               (cur-s (if usage (TenantQuotaUsage-active-sessions usage) 0))
               (cur-b (if usage (TenantQuotaUsage-used-bytes usage) 0))
               (cur-t (if usage (TenantQuotaUsage-used-tokens usage) 0)))
          (let-values (((admitted? stat-sym http-st retry-s next-s next-b next-t)
                        (cond
                         ((= ten-u32 0)
                          (values #f 'reject-tenant 403 0 cur-s cur-b cur-t))
                         ((not args-valid?)
                          (values #f 'reject-invalid 400 0 cur-s cur-b cur-t))
                         (else
                          (%oqd-admit-quota-pure
                            ten-u32 drain-code sig-code lock-held?
                            cur-s rs max-s cur-b rb max-b cur-t rt max-t)))))
            (cond
             (admitted?
              (set! (TenantQuotaUsage-active-sessions usage) next-s)
              (set! (TenantQuotaUsage-used-bytes usage) next-b)
              (set! (TenantQuotaUsage-used-tokens usage) next-t)
              (set! (TenantQuotaUsage-admits-total usage)
                    (+ (TenantQuotaUsage-admits-total usage) 1))
              (set! (ObservabilityQuotaController-quota-admits-total ctrl)
                    (+ (ObservabilityQuotaController-quota-admits-total ctrl) 1)))
             ((= http-st 429)
              (when usage
                (set! (TenantQuotaUsage-rejects-quota-total usage)
                      (+ (TenantQuotaUsage-rejects-quota-total usage) 1)))
              (set! (ObservabilityQuotaController-quota-reject-quota-total ctrl)
                    (+ (ObservabilityQuotaController-quota-reject-quota-total ctrl) 1)))
             ((= http-st 503)
              (when usage
                (set! (TenantQuotaUsage-rejects-drain-total usage)
                      (+ (TenantQuotaUsage-rejects-drain-total usage) 1)))
              (set! (ObservabilityQuotaController-quota-reject-drain-total ctrl)
                    (+ (ObservabilityQuotaController-quota-reject-drain-total ctrl) 1)))
             ((= http-st 403)
              (set! (ObservabilityQuotaController-quota-reject-tenant-total ctrl)
                    (+ (ObservabilityQuotaController-quota-reject-tenant-total ctrl) 1))))
            (values
              admitted?
              http-st
              `((admitted? . ,admitted?)
                (status . ,stat-sym)
                (http-status . ,http-st)
                (retry-after-secs . ,retry-s)
                (tenant-domain . ,ten-u32)
                (active-sessions . ,next-s)
                (used-bytes . ,next-b)
                (used-tokens . ,next-t)
                (max-sessions . ,max-s)
                (max-bytes . ,max-b)
                (max-tokens . ,max-t)))))))))

(def (release-tenant-silicon-quota! (ctrl : ObservabilityQuotaController)
                                    tenant
                                    rel-sessions
                                    rel-bytes
                                    rel-tokens)
  (let ((args-valid? (and (integer? rel-sessions) (exact? rel-sessions) (>= rel-sessions 0)
                          (integer? rel-bytes) (exact? rel-bytes) (>= rel-bytes 0)
                          (integer? rel-tokens) (exact? rel-tokens) (>= rel-tokens 0))))
    (%with-oqd-lock ctrl
      (lambda ()
        (let* ((usage (hash-get (ObservabilityQuotaController-tenants ctrl) tenant))
               (cur-s (if usage (TenantQuotaUsage-active-sessions usage) 0))
               (cur-b (if usage (TenantQuotaUsage-used-bytes usage) 0))
               (cur-t (if usage (TenantQuotaUsage-used-tokens usage) 0)))
          (if (not args-valid?)
            `((tenant-domain . ,tenant)
              (valid? . #f)
              (active-sessions . ,cur-s)
              (used-bytes . ,cur-b)
              (used-tokens . ,cur-t)
              (underflow-clamped? . #f))
            (let-values (((clamped? next-s next-b next-t)
                          (%oqd-release-quota-pure cur-s rel-sessions cur-b rel-bytes cur-t rel-tokens)))
              (when usage
                (set! (TenantQuotaUsage-active-sessions usage) next-s)
                (set! (TenantQuotaUsage-used-bytes usage) next-b)
                (set! (TenantQuotaUsage-used-tokens usage) next-t)
                (set! (TenantQuotaUsage-releases-total usage)
                      (+ (TenantQuotaUsage-releases-total usage) 1)))
              (set! (ObservabilityQuotaController-quota-releases-total ctrl)
                    (+ (ObservabilityQuotaController-quota-releases-total ctrl) 1))
              `((tenant-domain . ,tenant)
                (active-sessions . ,next-s)
                (used-bytes . ,next-b)
                (used-tokens . ,next-t)
                (underflow-clamped? . ,clamped?)))))))))

(def (trigger-signal-auto-drain! (ctrl : ObservabilityQuotaController)
                                 coord
                                 store
                                 bank
                                 sig-kind: (sig-kind 'sigterm))
  (let ((raised? (raise-emmu-self-signal! sig-kind)))
    (if (not raised?)
      (values #f 400 `((error . "invalid-signal-kind")))
      (let ((pre-probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'readyz)))
        (if (not (and (GracefulDrainCoordinator? coord)
                      (DurableCheckpointStore? store)
                      (DualSiliconBank? bank)))
          (values #f 503
                  `((error . "drain-coordinator-not-active")
                    (probe . ,pre-probe)))
          (if (not (eq? (GracefulDrainCoordinator-drain-state coord) 'active))
            (values #t 200
                    `((already-drained? . #t)
                      (signal-state . ,(poll-emmu-signal-state))
                      (signal-count . ,(emmu-signal-count))
                      (probe . ,pre-probe)))
            (let-values (((dok? dcode dinfo)
                          (begin-graceful-drain-and-seal! coord store bank)))
              (when dok?
                (%with-oqd-lock ctrl
                  (lambda ()
                    (set! (ObservabilityQuotaController-auto-drain-triggers-total ctrl)
                          (+ (ObservabilityQuotaController-auto-drain-triggers-total ctrl) 1))
                    (set! (ObservabilityQuotaController-last-auto-drain-sealed ctrl)
                          (let ((p (assq 'sealed-sessions-count dinfo)))
                            (if p (cdr p) 0)))
                    (set! (ObservabilityQuotaController-last-auto-drain-ticket ctrl)
                          (let ((p (assq 'ticket dinfo)))
                            (if p (cdr p) #f)))
                    ;; Zero active reservations after DualSiliconBank reaches 0 active slots.
                    (hash-for-each
                      (lambda (_k u)
                        (set! (TenantQuotaUsage-active-sessions u) 0)
                        (set! (TenantQuotaUsage-used-bytes u) 0)
                        (set! (TenantQuotaUsage-used-tokens u) 0))
                      (ObservabilityQuotaController-tenants ctrl)))))
              (let ((post-probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'readyz)))
                (values dok?
                        dcode
                        `((auto-drained? . ,dok?)
                          (signal-state . ,(poll-emmu-signal-state))
                          (signal-count . ,(emmu-signal-count))
                          (pre-probe . ,pre-probe)
                          (post-probe . ,post-probe)
                          (drain-result . ,dinfo)))))))))))

(def (observability-quota-telemetry (ctrl : ObservabilityQuotaController) coord bank)
  (let* ((probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'readyz))
         (snap
          (%with-oqd-lock ctrl
            (lambda ()
              (let* ((tbl (ObservabilityQuotaController-tenants ctrl))
                     (keys (%sort-ints (hash-keys tbl)))
                     (tlist
                      (map (lambda (k)
                             (let ((u (hash-get tbl k)))
                               `((tenant-domain . ,k)
                                 (active-sessions . ,(TenantQuotaUsage-active-sessions u))
                                 (used-bytes . ,(TenantQuotaUsage-used-bytes u))
                                 (used-tokens . ,(TenantQuotaUsage-used-tokens u))
                                 (admits-total . ,(TenantQuotaUsage-admits-total u))
                                 (rejects-quota-total . ,(TenantQuotaUsage-rejects-quota-total u))
                                 (rejects-drain-total . ,(TenantQuotaUsage-rejects-drain-total u))
                                 (releases-total . ,(TenantQuotaUsage-releases-total u)))))
                           keys)))
                `((max-sessions-per-tenant . ,(ObservabilityQuotaController-max-sessions-per-tenant ctrl))
                  (max-bytes-per-tenant . ,(ObservabilityQuotaController-max-bytes-per-tenant ctrl))
                  (max-tokens-per-tenant . ,(ObservabilityQuotaController-max-tokens-per-tenant ctrl))
                  (healthz-probes-total . ,(ObservabilityQuotaController-healthz-probes-total ctrl))
                  (readyz-ok-total . ,(ObservabilityQuotaController-readyz-ok-total ctrl))
                  (readyz-unavailable-total . ,(ObservabilityQuotaController-readyz-unavailable-total ctrl))
                  (metrics-scrapes-total . ,(ObservabilityQuotaController-metrics-scrapes-total ctrl))
                  (quota-admits-total . ,(ObservabilityQuotaController-quota-admits-total ctrl))
                  (quota-reject-quota-total . ,(ObservabilityQuotaController-quota-reject-quota-total ctrl))
                  (quota-reject-drain-total . ,(ObservabilityQuotaController-quota-reject-drain-total ctrl))
                  (quota-reject-tenant-total . ,(ObservabilityQuotaController-quota-reject-tenant-total ctrl))
                  (quota-releases-total . ,(ObservabilityQuotaController-quota-releases-total ctrl))
                  (auto-drain-triggers-total . ,(ObservabilityQuotaController-auto-drain-triggers-total ctrl))
                  (last-auto-drain-sealed . ,(ObservabilityQuotaController-last-auto-drain-sealed ctrl))
                  (tenants . ,tlist)))))))
    (append `((caps . ,(observability-quota-drain-caps))) probe snap)))

(def (%prom-line name val)
  (string-append name " " (number->string val) "\n"))

(def (%prom-metric name type help val)
  (string-append
    "# HELP " name " " help "\n"
    "# TYPE " name " " type "\n"
    (%prom-line name val)))

(def (render-emmu-prometheus-metrics (ctrl : ObservabilityQuotaController) coord store bank)
  (%with-oqd-lock ctrl
    (lambda ()
      (set! (ObservabilityQuotaController-metrics-scrapes-total ctrl)
            (+ (ObservabilityQuotaController-metrics-scrapes-total ctrl) 1))))
  (let* ((probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'healthz))
         (sig-code (%oqd-poll-signal-code))
         (sig-cnt  (%oqd-poll-signal-count))
         (has-coord? (GracefulDrainCoordinator? coord))
         (drain-code (if has-coord? (%drain-sym->code (GracefulDrainCoordinator-drain-state coord)) 3))
         (lock-u32 (if (and has-coord? (GracefulDrainCoordinator-lock-held? coord)) 1 0))
         (fence-ep (if has-coord? (GracefulDrainCoordinator-writer-fence-epoch coord) 0))
         (btel (if (DualSiliconBank? bank) (dual-silicon-bank-telemetry bank) #f))
         (rem-slots (if btel
                      (+ (cdr (assq 'active-slots btel))
                         (cdr (assq 'opening-slots btel))
                         (cdr (assq 'idle-slots btel)))
                      0))
         (rem-handles (if btel
                        (max 0 (- (cdr (assq 'opened-total btel))
                                  (cdr (assq 'closed-total btel))))
                        0))
         (bank-ok-u32 (if (and btel (cdr (assq 'conservation-ok? btel))) 1 0))
         (stel (if (DurableCheckpointStore? store) (durable-checkpoint-store-telemetry store) #f))
         (saved-tot (if stel (cdr (assq 'seals-written stel)) 0))
         (live-sess (if stel (cdr (assq 'live-session-count stel)) 0))
         (tel (observability-quota-telemetry ctrl coord bank))
         (tenants (cdr (assq 'tenants tel)))
         (sp (open-output-string)))
    (display (%prom-metric "kontinuum_emmu_liveness_up" "gauge"
                           "EMMU process liveness probe status (1=alive)."
                           (if (cdr (assq 'liveness-ok? probe)) 1 0)) sp)
    (display (%prom-metric "kontinuum_emmu_readiness_up" "gauge"
                           "EMMU serving readiness probe status (1=ready, 0=503)."
                           (if (cdr (assq 'readiness-ok? probe)) 1 0)) sp)
    (display (%prom-metric "kontinuum_emmu_signal_stop_latched" "gauge"
                           "Async-signal-safe OS stop latch state (0=armed, 1=SIGTERM, 2=SIGINT)."
                           sig-code) sp)
    (display (%prom-metric "kontinuum_emmu_signal_received_total" "counter"
                           "Total OS stop signals observed by async-signal-safe handler."
                           sig-cnt) sp)
    (display (%prom-metric "kontinuum_emmu_drain_state" "gauge"
                           "Graceful drain FSM state (0=active, 1=draining, 2=sealed, 3=stopped)."
                           drain-code) sp)
    (display (%prom-metric "kontinuum_emmu_writer_lock_held" "gauge"
                           "Kernel POSIX flock single-writer lock state (1=held, 0=released)."
                           lock-u32) sp)
    (display (%prom-metric "kontinuum_emmu_writer_fence_epoch" "gauge"
                           "Monotone single-writer fencing epoch."
                           fence-ep) sp)
    (display (%prom-metric "kontinuum_emmu_bank_active_slots" "gauge"
                           "Active/opening/idle resident DualSiliconBank slots."
                           rem-slots) sp)
    (display (%prom-metric "kontinuum_emmu_bank_open_handles" "gauge"
                           "Open Metal 3 + ARM64 I8MM handle pairs."
                           rem-handles) sp)
    (display (%prom-metric "kontinuum_emmu_bank_conservation_ok" "gauge"
                           "DualSiliconBank slot conservation invariant (1=ok)."
                           bank-ok-u32) sp)
    (display (%prom-metric "kontinuum_emmu_durable_checkpoints_saved_total" "counter"
                           "Total crash-resumable dual-slot checkpoints sealed."
                           saved-tot) sp)
    (display (%prom-metric "kontinuum_emmu_durable_checkpoints_live_sessions" "gauge"
                           "Live durable streaming sessions tracked in checkpoint store."
                           live-sess) sp)
    (display (%prom-metric "kontinuum_emmu_quota_admits_total" "counter"
                           "Total per-tenant silicon quota admissions (HTTP 200)."
                           (cdr (assq 'quota-admits-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_quota_reject_backpressure_total" "counter"
                           "Total per-tenant silicon quota rejections (HTTP 429)."
                           (cdr (assq 'quota-reject-quota-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_quota_reject_draining_total" "counter"
                           "Total quota rejections due to drain/signal/unlock (HTTP 503)."
                           (cdr (assq 'quota-reject-drain-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_quota_reject_tenant_total" "counter"
                           "Total fail-closed zero-tenant rejections (HTTP 403)."
                           (cdr (assq 'quota-reject-tenant-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_quota_releases_total" "counter"
                           "Total saturating tenant quota releases."
                           (cdr (assq 'quota-releases-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_auto_drain_triggers_total" "counter"
                           "Total OS-signal auto-drain executions completed."
                           (cdr (assq 'auto-drain-triggers-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_probe_healthz_total" "counter"
                           "Total liveness probe evaluations."
                           (cdr (assq 'healthz-probes-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_probe_readyz_ok_total" "counter"
                           "Total readiness probes returning HTTP 200."
                           (cdr (assq 'readyz-ok-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_probe_readyz_unavailable_total" "counter"
                           "Total readiness probes returning HTTP 503."
                           (cdr (assq 'readyz-unavailable-total tel))) sp)
    (display (%prom-metric "kontinuum_emmu_metrics_scrapes_total" "counter"
                           "Total Prometheus metrics scrapes served."
                           (cdr (assq 'metrics-scrapes-total tel))) sp)
    (unless (null? tenants)
      (display "# HELP kontinuum_emmu_tenant_active_sessions Active silicon sessions per tenant.\n" sp)
      (display "# TYPE kontinuum_emmu_tenant_active_sessions gauge\n" sp)
      (for-each
        (lambda (t)
          (let ((tid (number->string (cdr (assq 'tenant-domain t))))
                (val (cdr (assq 'active-sessions t))))
            (display (string-append "kontinuum_emmu_tenant_active_sessions{tenant=\"" tid "\"} "
                                    (number->string val) "\n") sp)))
        tenants)
      (display "# HELP kontinuum_emmu_tenant_quota_rejects_total Per-tenant HTTP 429 backpressure rejections.\n" sp)
      (display "# TYPE kontinuum_emmu_tenant_quota_rejects_total counter\n" sp)
      (for-each
        (lambda (t)
          (let ((tid (number->string (cdr (assq 'tenant-domain t))))
                (val (cdr (assq 'rejects-quota-total t))))
            (display (string-append "kontinuum_emmu_tenant_quota_rejects_total{tenant=\"" tid "\"} "
                                    (number->string val) "\n") sp)))
        tenants))
    (get-output-string sp)))
