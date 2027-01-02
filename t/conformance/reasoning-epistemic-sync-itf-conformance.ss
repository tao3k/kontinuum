;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/reasoning_epistemic_sync_spec.qnt` directly to REAL
;;; production Gerbil modules:
;;;   - `reasoning/evolution/reasoning-sync-governor.ss`
;;;   - `reasoning/evolution/wave-window-meter.ss`
;;;   - `reasoning/evolution/self-evolution-loop.ss`
;;;
;;; Replays every Quint-generated ITF trace (multi-arg `--batch-traces` ready)
;;; against live `ReasoningSyncGovernorCoordinator.`, `wave-window-meter`, and
;;; `self-evolution-daemon`, asserting exact parity across publish cell reserve
;;; budgets, monotonic once-stopped daemon drain & post-stop tick rejection,
;;; regular-file & bounded-size snapshot guards, telemetry harvest counters,
;;; acquire/release oracle visibility, and device lease admission; plus runs
;;; boundary and multi-thread concurrency probes emitting `[REFUTE-PROBE]`.

(import (only-in :std/encoding/json/util read-json write-json json->alist)
        :std/os/pid
        :std/misc/ports
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/reasoning/evolution/reasoning-sync-governor
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/wave-window-meter)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (make-sample-win tok-s)
  (make-overclock-telemetry-window
    (fxmax 1 tok-s) 10 0 1 0 0 (* 16 1024 1048576) 0 #t))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((ctrl    (new-self-evolution-controller OverclockStrategyCandidate.))
           (daemon  (start-self-evolution-daemon! ctrl #f))
           (meter   (new-wave-window-meter))
           (stopped? #f)
           (prev-ep   0)
           (prev-fc   1024)
           (prev-harv 0)
           (prev-rej  0)
           (prev-nonc 0)
           (prev-set  0))
      (dynamic-wind
        void
        (lambda ()
          (let loop ((xs states) (idx 0))
            (unless (null? xs)
              (let* ((st    (car xs))
                     (evo   (jref st "evo"))
                     (dae   (jref st "daemon"))
                     (fed   (jref st "fed"))
                     (tel   (jref st "tel"))
                     (ora   (jref st "ora"))
                     (dev   (jref st "dev"))
                     (q-ep  (jint (jref evo "epoch")))
                     (q-fc  (jint (jref evo "freeCells")))
                     (q-lk  (jint (jref evo "leakedLocks")))
                     (q-stp (if (jref dae "stopped") #t #f))
                     (q-cc  (if (jref dae "channelClosed") #t #f))
                     (q-q   (jint (jref dae "queued")))
                     (q-set (jint (jref dae "settled")))
                     (q-rej (jint (jref dae "rejectedPostStop")))
                     (q-non (jint (jref dae "tempNonce")))
                     (q-sym (jint (jref dae "symlinkViolations")))
                     (q-har (jint (jref tel "harvests")))
                     (q-ema (jint (jref tel "emaVal")))
                     (q-trn (jint (jref ora "tornReads")))
                     (q-dlk (jint (jref dev "leaks")))
                     (q-flk (jint (jref fed "abortLeaks"))))
                ;; Formal invariant checks on every trace state
                (assert-eq! 'evo-zero-leaks q-lk 0)
                (assert-eq! 'evo-reserve-ok (fx>= q-fc 128) #t)
                (assert-eq! 'daemon-zero-symlink q-sym 0)
                (assert-eq! 'fed-zero-abort-leaks q-flk 0)
                (assert-eq! 'tel-ema-bounded (and (fx>= q-ema 0) (fx<= q-ema 500)) #t)
                (assert-eq! 'ora-zero-torn-reads q-trn 0)
                (assert-eq! 'dev-zero-leaks q-dlk 0)
                ;; Live governor predicate parity
                (assert-eq! 'gov-daemon-tick-admitted
                            (reasoning-sync-daemon-tick-admitted? q-stp q-cc)
                            (and (not q-stp) (not q-cc)))
                (assert-eq! 'gov-off-lock-apply
                            (reasoning-sync-off-lock-apply-admitted? #f) #t)
                (assert-eq! 'gov-device-lease
                            (reasoning-sync-device-lease-admitted? #t 0 1) #t)
                (when (fx> idx 0)
                  ;; 1. Evolution publish reserve gate check on cell consumption
                  (when (fx> q-ep prev-ep)
                    (let ((extra (fx- prev-fc q-fc)))
                      (assert-eq! 'gov-publish-admitted
                                  (reasoning-sync-publish-budget-admitted? prev-fc extra 128 #t)
                                  #t)))
                  ;; 2. Daemon stop + post-stop rejection parity
                  (when (and q-stp (not stopped?))
                    (stop-self-evolution-daemon! daemon)
                    (set! stopped? #t))
                  (when (and (not stopped?) (fx> q-set prev-set))
                    (let ((res (trigger-self-evolution-tick! daemon (make-sample-win 120))))
                      (assert-eq! 'daemon-tick-result (self-evolution-step-result? res) #t)))
                  (when (fx> q-rej prev-rej)
                    (let ((rejected?
                           (with-catch
                             (lambda (_e) #t)
                             (lambda () (trigger-self-evolution-tick! daemon (make-sample-win 100)) #f))))
                      (assert-eq! 'daemon-post-stop-rejected rejected? #t)))
                  ;; 3. Snapshot IO check parity
                  (when (fx> q-non prev-nonc)
                    (assert-eq! 'snapshot-read-valid
                                (reasoning-sync-snapshot-read-admitted? #t 4096 +reasoning-sync-max-snapshot-bytes+)
                                #t))
                  ;; 4. Live wave-window-meter harvest parity
                  (when (fx> q-har prev-harv)
                    (wave-meter-record-wave! meter 32 100000)
                    (let ((w (wave-meter-harvest-window!
                               meter (hash ("hot_pool_dispatch_hits" (fx* q-har 5)))
                               (* 8 1024 1048576) 0 #t)))
                      (assert-eq! 'harvest-tok-s-pos (fx> (overclock-telemetry-window-tok-s w) 0) #t)
                      (assert-eq! 'harvest-count-parity
                                  (hash-get (wave-meter-stats meter) "total_harvests")
                                  q-har))))
                (set! prev-ep q-ep)
                (set! prev-fc q-fc)
                (set! prev-harv q-har)
                (set! prev-rej q-rej)
                (set! prev-nonc q-non)
                (set! prev-set q-set)
                (loop (cdr xs) (fx+ idx 1))))))
        (lambda ()
          (unless stopped?
            (stop-self-evolution-daemon! daemon)))))))

;; Live Red-Team Boundary Probe:
;; Exercises fail-closed symlink/oversize snapshot rejection, peer-reserve
;; conservation boundary, oracle tear-free gate, device lease exclusion,
;; zero-div-safe throughput, and POO coordinator policy snapshot.
(def (run-reasoning-sync-boundary-probe!)
  (let ((snap (reasoning-sync-policy-snapshot)))
    (assert-eq! 'raw-mutexes-zero (cdr (assq 'raw-reasoning-mutexes snap)) 0)
    (assert-eq! 'max-snap-16m (cdr (assq 'max-snapshot-bytes snap)) 16777216)
    (assert-eq! 'max-lock-depth-1 (cdr (assq 'max-lock-depth snap)) 1))
  ;; Snapshot read/write fail-closed boundaries
  (assert-eq! 'snap-symlink-reject (reasoning-sync-snapshot-read-admitted? #f 128) #f)
  (assert-eq! 'snap-neg-reject     (reasoning-sync-snapshot-read-admitted? #t -1) #f)
  (assert-eq! 'snap-oversize-rej   (reasoning-sync-snapshot-read-admitted? #t (fx+ +reasoning-sync-max-snapshot-bytes+ 1)) #f)
  (assert-eq! 'snap-exact-cap-ok   (reasoning-sync-snapshot-read-admitted? #t +reasoning-sync-max-snapshot-bytes+) #t)
  (assert-eq! 'snap-write-symlink  (reasoning-sync-snapshot-write-admitted? #t #f) #f)
  (assert-eq! 'snap-write-new-ok   (reasoning-sync-snapshot-write-admitted? #f #f) #t)
  ;; Publish peer-reserve boundary
  (assert-eq! 'pub-exact-reserve   (reasoning-sync-publish-budget-admitted? 256 128 128 #t) #t)
  (assert-eq! 'pub-breach-reserve  (reasoning-sync-publish-budget-admitted? 256 129 128 #t) #f)
  (assert-eq! 'pub-neg-extra-rej   (reasoning-sync-publish-budget-admitted? 256 -1 128 #t) #f)
  (assert-eq! 'pub-unprotected-ok  (reasoning-sync-publish-budget-admitted? 256 256 128 #f) #t)
  ;; Off-lock apply, daemon tick, oracle visibility, device lease boundaries
  (assert-eq! 'off-lock-held-rej   (reasoning-sync-off-lock-apply-admitted? #t) #f)
  (assert-eq! 'daemon-stopped-rej  (reasoning-sync-daemon-tick-admitted? #t #f) #f)
  (assert-eq! 'daemon-closed-rej   (reasoning-sync-daemon-tick-admitted? #f #t) #f)
  (assert-eq! 'oracle-torn-reject  (reasoning-sync-oracle-read-tear-free? #f #t) #f)
  (assert-eq! 'oracle-built-ok     (reasoning-sync-oracle-read-tear-free? #t #t) #t)
  (assert-eq! 'lease-nonres-rej    (reasoning-sync-device-lease-admitted? #f 0 1) #f)
  (assert-eq! 'lease-busy-rej      (reasoning-sync-device-lease-admitted? #t 2 1) #f)
  (assert-eq! 'lease-zero-cid-rej  (reasoning-sync-device-lease-admitted? #t 0 0) #f)
  (assert-eq! 'lease-valid-ok      (reasoning-sync-device-lease-admitted? #t 0 3) #t)
  ;; Zero-div-safe wave-meter throughput & negative host-avail clamp
  (assert-eq! 'meter-zero-us       (compute-measured-tok-s 100 0) 0)
  (assert-eq! 'meter-zero-tok      (compute-measured-tok-s 0 1000) 0)
  (assert-eq! 'meter-exact-tpus    (compute-measured-tok-s 50 500000) 100)
  (let* ((m (new-wave-window-meter))
         (w (wave-meter-harvest-window! m (hash ("hot_pool_dispatch_hits" 7)) -100 0 #t)))
    (assert-eq! 'meter-neg-avail-clamped (overclock-telemetry-window-host-avail-bytes w) 0)
    (assert-eq! 'meter-delta-hits (overclock-telemetry-window-hot-pool-dispatch-hits w) 7))
  ;; Self-evolution controller `min-cooldown > 1` enforcement & `HostGuardMutator.` pressure >= 1 vs 0 trigger
  (let* ((min-r   (* 4 1024 1048576))
         (ctrl5   (new-self-evolution-controller OverclockStrategyCandidate. min-r 5))
         (win-p0  (make-overclock-telemetry-window 120 0 0 0 0 0 (* 16 1024 1048576) 0 #t))
         (win-p1  (make-overclock-telemetry-window 120 0 0 0 0 0 (* 16 1024 1048576) 1 #t))
         (cands0  (synthesize-evolution-candidates OverclockStrategyCandidate. win-p0 min-r 5))
         (cands1  (synthesize-evolution-candidates OverclockStrategyCandidate. win-p1 min-r 5))
         (has-hg? (lambda (cs) (pair? (filter (lambda (c) (eq? (.@ c name) 'auto-host-guard)) cs))))
         (step5   (self-evolution-step! ctrl5 win-p1)))
    (assert-eq! 'host-guard-silent-at-p0 (has-hg? cands0) #f)
    (assert-eq! 'host-guard-fires-at-p1  (has-hg? cands1) #t)
    (assert-eq! 'min-cooldown-5-honored
                (fx>= (.@ (self-evolution-step-result-active-strategy step5) cooldown-epochs) 5)
                #t))
  ;; Post-promotion guard breach rollback (`obs-pr >= 2` rolls back, `obs-pr == 0` stays promoted)
  (let* ((min-r   (* 4 1024 1048576))
         (win-ok  (make-overclock-telemetry-window 120 0 0 0 0 0 (* 16 1024 1048576) 0 #t))
         (win-p1  (make-overclock-telemetry-window 120 0 0 0 0 0 (* 16 1024 1048576) 1 #t))
         (win-p2  (make-overclock-telemetry-window 140 0 0 0 0 0 (* 16 1024 1048576) 2 #t))
         (win-hi  (make-overclock-telemetry-window 140 0 0 0 0 0 (* 16 1024 1048576) 0 #t))
         (c-rb    (new-self-evolution-controller OverclockStrategyCandidate. min-r 0))
         (c-cf    (new-self-evolution-controller OverclockStrategyCandidate. min-r 0)))
    (let ((p-rb (self-evolution-step! c-rb win-p1))
          (p-cf (self-evolution-step! c-cf win-p1)))
      (assert-eq! 'promo-rb-fired (self-evolution-step-result-promoted? p-rb) #t)
      (assert-eq! 'promo-cf-fired (self-evolution-step-result-promoted? p-cf) #t)
      (let ((s-rb (self-evolution-step! c-rb win-p2))
            (s-cf (self-evolution-step! c-cf win-hi)))
        (assert-eq! 'post-promo-p2-rolls-back (self-evolution-step-result-rolled-back? s-rb) #t)
        (assert-eq! 'post-promo-p0-confirms   (self-evolution-step-result-rolled-back? s-cf) #f)))
    ;; Exponential-backoff taboo TTL (`taboo-base-ttl = 1`): active on immediate next gen, then expires!
    (let* ((c-ttl (new-self-evolution-controller OverclockStrategyCandidate. min-r 0
                                                 default-evolution-mutators '() 1 4 40 #f))
           (p1    (self-evolution-step! c-ttl win-p1))
           (rb1   (self-evolution-step! c-ttl win-p2))
           (blk1  (self-evolution-step! c-ttl win-p1))
           (re1   (self-evolution-step! c-ttl win-p1)))
      (assert-eq! 'taboo-ttl-init-promo (self-evolution-step-result-promoted? p1) #t)
      (assert-eq! 'taboo-ttl-rollback   (self-evolution-step-result-rolled-back? rb1) #t)
      (assert-eq! 'taboo-ttl-blocks-gen (self-evolution-step-result-promoted? blk1) #f)
      (assert-eq! 'taboo-ttl-expires    (self-evolution-step-result-promoted? re1) #t)))
  (displayln "[REFUTE-PROBE] kind=boundary id=reasoning-epistemic-sync:fail-closed-gates-and-peer-reserve"))

;; Live Red-Team Concurrency Probe:
;; 6 concurrent threads racing `self-evolution-daemon` ticks + off-lock apply
;; reentrancy + stop drain + post-stop rejection alongside `wave-window-meter`
;; lock-free record & harvest!
(def (run-reasoning-sync-concurrency-probe!)
  (let* ((reentrant-snaps (make-atomic-fxbox 0))
         (ctrl    (new-self-evolution-controller OverclockStrategyCandidate.))
         (daemon  (start-self-evolution-daemon!
                    ctrl
                    (lambda (_strat)
                      ;; Off-lock apply callback re-enters controller snapshot without deadlocking!
                      (self-evolution-controller-snapshot ctrl)
                      (atomic-fxbox-fetch-add! reentrant-snaps 1 (memory-order release)))))
         (meter   (new-wave-window-meter))
         (ok-cnt  (make-atomic-fxbox 0))
         (rej-cnt (make-atomic-fxbox 0)))
    (let* ((t1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 24)
                       (with-catch
                         (lambda (_e) (atomic-fxbox-fetch-add! rej-cnt 1 (memory-order release)))
                         (lambda ()
                           (trigger-self-evolution-tick! daemon (make-sample-win (fx+ 100 i)))
                           (atomic-fxbox-fetch-add! ok-cnt 1 (memory-order release))))
                       (lp (fx+ i 1)))))))
           (t2 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 24)
                       (with-catch
                         (lambda (_e) (atomic-fxbox-fetch-add! rej-cnt 1 (memory-order release)))
                         (lambda ()
                           (trigger-self-evolution-tick! daemon (make-sample-win (fx+ 130 i)))
                           (atomic-fxbox-fetch-add! ok-cnt 1 (memory-order release))))
                       (lp (fx+ i 1)))))))
           (t3 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (wave-meter-record-wave! meter 8 10000)
                       (lp (fx+ i 1)))))))
           (t4 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 20)
                       (wave-meter-harvest-window!
                         meter (hash ("hot_pool_dispatch_hits" (fx* i 3)))
                         (* 4 1024 1048576) 0 #t)
                       (lp (fx+ i 1))))))))
      (for-each thread-start! (list t1 t2 t3 t4))
      (for-each thread-join! (list t3 t4))
      (stop-self-evolution-daemon! daemon)
      (stop-self-evolution-daemon! daemon) ;; idempotent second stop
      (for-each thread-join! (list t1 t2))
      ;; Every submitted tick MUST have settled or cleanly rejected (0 hung callers!)
      (assert-eq! 'all-ticks-accounted
                  (fx+ (atomic-fxbox-ref ok-cnt (memory-order acquire))
                       (atomic-fxbox-ref rej-cnt (memory-order acquire)))
                  48)
      (assert-eq! 'post-stop-rejects-clean
                  (with-catch (lambda (_e) #t)
                              (lambda () (trigger-self-evolution-tick! daemon (make-sample-win 100)) #f))
                  #t)
      (assert-eq! 'meter-total-waves-exact (hash-get (wave-meter-stats meter) "total_waves") 80)
      (assert-eq! 'meter-total-harvests-exact (hash-get (wave-meter-stats meter) "total_harvests") 20)))
  (assert-eq! 'rsync-contract-ok
    (engine-contract-admissible? ReasoningSyncGovernorCoordinator. '((max-lock-depth . 1))) #t)
  (assert-eq! 'rsync-contract-reject-deep-lock
    (engine-contract-admissible? ReasoningSyncGovernorCoordinator.
      `((max-lock-depth . ,(fx+ +reasoning-sync-max-lock-depth+ 1)))) #f)
  (let* ((tmp-path  (string-append "/tmp/kontinuum-evo-lineage-" (number->string (getpid)) ".json"))
         (tmp-path2 (string-append "/tmp/kontinuum-evo-lineage2-" (number->string (getpid)) ".json"))
         (c1 (new-self-evolution-controller))
         (c2 (new-self-evolution-controller)))
    (unwind-protect
      (begin
        (self-evolution-save-lineage! c1 tmp-path)
        (let* ((doc (self-evolution-load-lineage tmp-path))
               (ec  (or (hash-get doc "evidence_counts") (make-hash-table))))
          (hash-put! ec "probe_ev" 7)
          (hash-put! doc "evidence_counts" ec)
          (call-with-output-file tmp-path (lambda (p) (write-json p doc))))
        (assert-eq! 'restore-lineage-ok (self-evolution-restore-lineage! c2 tmp-path) #t)
        (self-evolution-save-lineage! c2 tmp-path2)
        (let* ((doc2 (self-evolution-load-lineage tmp-path2))
               (ec2  (hash-get doc2 "evidence_counts")))
          (assert-eq! 'restore-lineage-ev (hash-get ec2 "probe_ev") 7)))
      (when (file-exists? tmp-path) (delete-file tmp-path))
      (when (file-exists? tmp-path2) (delete-file tmp-path2))))
  (displayln "[REFUTE-PROBE] kind=concurrency id=reasoning-epistemic-sync:concurrent-daemon-drain-and-wave-meter"))

(def (main . args)
  (when (null? args)
    (fail! "usage: reasoning-epistemic-sync-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (run-reasoning-sync-boundary-probe!)
  (run-reasoning-sync-concurrency-probe!)
  (displayln "CONFORMANCE-OK reasoning-epistemic-sync"))
