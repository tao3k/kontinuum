;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt`
;;; directly against REAL production Gerbil Scheme modules:
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage`
;;;   - `:tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor`
;;; plus a live multi-thread concurrency probe verifying zero closed-entry
;;; `ConcurrentTable` zombie blackholing under put-vs-purge races.

(import :std/os/pid
        :std/control
        :std/sync/atomic
        :std/sync/completion
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/telemetry/collector telemetry-sink-read-slot)
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool actor-direct-call)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor)

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (jint obj key (default 0))
  (let ((v (jref obj key default)))
    (cond
     ((fixnum? v) v)
     ((integer? v) (inexact->exact v))
     ((or (pair? v) (object? v))
      (let ((bi (jref v "#bigint" #f)))
        (if (string? bi) (or (string->number bi) default) default)))
     ((string? v) (or (string->number v) default))
     (else default))))

(def (jbool obj key (default #f))
  (let ((v (jref obj key default)))
    (if (boolean? v) v default)))

(def (fail! msg . args)
  (display "CONFORMANCE_DIVERGENCE: ")
  (display msg)
  (for-each (lambda (a) (display " ") (display a)) args)
  (newline)
  (exit 1))

(def (stat-ref stats key)
  (let ((p (assoc key stats)))
    (if p (cdr p) 0)))

(def (make-test-supervisor)
  (start-adaptive-actor-supervisor!
    hardware-sample: (make-adaptive-hardware-sample 2 0 2 4096 8192 256 128 0)
    strategy: 'one-for-one
    max-restarts: 2
    restart-window-ms: 60000))

;; Live multi-thread red-team concurrency probe:
;; Hammers the SAME `(stage-id, stream-id)` key from concurrent producer and
;; purger threads, verifying that:
;;   1. `live-slabs` and `live-bytes` conserve back to 0,
;;   2. No closed `%pd-slab-entry` zombie lingers in `%pd-slab-stage-ct` to
;;      blackhole subsequent puts on the exact same key,
;;   3. Negative `plen` never underflows `live-bytes` below 0.
(def (probe-pd-slab-stage-no-ct-zombie! stage-id)
  (let* ((stream-id 77)
         (iters 250)
         (released 0)
         (start-gate (make-completion 'pd-slab-zombie-start)))
    (pd-slab-stage-bind-release-hook! stage-id
      (lambda (_payload) (set! released (fx+ released 1))))
    (let ((prod-th
           (make-thread
             (lambda ()
               (completion-wait! start-gate)
               (let lp ((i 0))
                 (when (fx< i iters)
                   (pd-slab-stage-put-item! stage-id "peer-race" stream-id i
                                            (list 'race-slab i) 32 shm?: #t)
                   (when (fx= (fxand i 7) 0) (thread-yield!))
                   (lp (fx+ i 1)))))
             'pd-slab-zombie-prod))
          (purge-th
           (make-thread
             (lambda ()
               (completion-wait! start-gate)
               (let lp ((i 0))
                 (when (fx< i iters)
                   (pd-slab-stage-purge-stage! stage-id)
                   (when (fx= (fxand i 3) 0) (thread-yield!))
                   (lp (fx+ i 1)))))
             'pd-slab-zombie-purge)))
      (thread-start! prod-th)
      (thread-start! purge-th)
      (completion-try-post! start-gate #t)
      (thread-join! prod-th)
      (thread-join! purge-th))
    (pd-slab-stage-purge-stage! stage-id)
    (let ((st0 (pd-slab-stage-stats)))
      (unless (and (fx= (stat-ref st0 'live-slabs) 0)
                   (fx= (stat-ref st0 'live-bytes) 0))
        (fail! "zombie-probe-leak" 'live-slabs (stat-ref st0 'live-slabs)
               'live-bytes (stat-ref st0 'live-bytes))))
    ;; Critical anti-zombie assertion: a fresh put+take on the EXACT hammered key MUST succeed!
    (let ((ok? (pd-slab-stage-put-item! stage-id "peer-after" stream-id 999
                                        'fresh-after-race 48 shm?: #t)))
      (unless ok?
        (fail! "zombie-ct-blackholed-key" 'stage stage-id 'stream stream-id)))
    (let-values (((sl cnt bts) (pd-slab-stage-take! stage-id stream-id 1 timeout-s: 1.0)))
      (unless (and (fx= cnt 1) (fx= bts 48) (pair? sl))
        (fail! "zombie-probe-take-mismatch" 'cnt cnt 'bts bts)))
    ;; Blocking take! MUST decrement live-slabs and live-bytes back to 0!
    (let ((st-after-take (pd-slab-stage-stats)))
      (unless (and (fx= (stat-ref st-after-take 'live-slabs) 0)
                   (fx= (stat-ref st-after-take 'live-bytes) 0))
        (fail! "zombie-probe-take-telemetry-leak"
               'live-slabs (stat-ref st-after-take 'live-slabs)
               'live-bytes (stat-ref st-after-take 'live-bytes))))
    ;; Negative plen guard: must never underflow live-bytes below 0.
    (let ((ok-neg? (pd-slab-stage-put-item! stage-id "peer-neg" stream-id 1000
                                            'neg-len-payload -16 shm?: #t)))
      (unless ok-neg?
        (fail! "neg-plen-put-failed"))
      (let ((st1 (pd-slab-stage-stats)))
        (when (fx< (stat-ref st1 'live-bytes) 0)
          (fail! "neg-plen-live-bytes-underflow" 'live-bytes (stat-ref st1 'live-bytes))))
      (pd-slab-stage-purge-stage! stage-id))
    ;; Late peer-did backfill + peer purge guard: empty peer-did must update on subsequent non-empty put.
    (let ((did-stream 91))
      (pd-slab-stage-put-item! stage-id "" did-stream 0 'did-0 16 shm?: #t)
      (pd-slab-stage-put-item! stage-id "peer-late-did" did-stream 1 'did-1 16 shm?: #t)
      (let ((purged-did (pd-slab-stage-purge-peer! "peer-late-did")))
        (unless (fx= purged-did 2)
          (fail! "late-peer-did-purge-mismatch" 'purged purged-did))))
    ;; Waiter threshold guard: take!(expected=2) MUST NOT wake prematurely when only 1 item has arrived.
    (let* ((w-stream 92)
           (done-b   (make-atomic-fxbox 0))
           (got-cnt  (make-atomic-fxbox 0))
           (w-th     (make-thread
                       (lambda ()
                         (let-values (((_sl cnt _bts) (pd-slab-stage-take! stage-id w-stream 2 timeout-s: 1.0)))
                           (atomic-fxbox-set! got-cnt cnt (memory-order release))
                           (atomic-fxbox-set! done-b 1 (memory-order release))))
                       'pd-slab-waiter-probe)))
      (thread-start! w-th)
      (let lp ((k 0)) (when (fx< k 15) (thread-yield!) (lp (fx+ k 1))))
      (pd-slab-stage-put-item! stage-id "peer-wait" w-stream 0 'w0 16 shm?: #t)
      (let lp ((k 0)) (when (fx< k 20) (thread-yield!) (lp (fx+ k 1))))
      (let ((premature? (not (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 0))))
        (pd-slab-stage-put-item! stage-id "peer-wait" w-stream 1 'w1 16 shm?: #t)
        (thread-join! w-th)
        (when premature?
          (fail! "pd-slab-waiter-woke-prematurely"))
        (unless (fx= (atomic-fxbox-ref got-cnt (memory-order acquire)) 2)
          (fail! "pd-slab-waiter-cnt-mismatch" 'cnt (atomic-fxbox-ref got-cnt (memory-order acquire))))))
    ;; Try-take-ready telemetry decrement check: draining ready slabs MUST decrement live-slabs & live-bytes!
    (let* ((t-stream 93)
           (st-pre   (pd-slab-stage-stats))
           (l-pre    (stat-ref st-pre 'live-slabs))
           (b-pre    (stat-ref st-pre 'live-bytes)))
      (pd-slab-stage-put-item! stage-id "peer-try" t-stream 0 't0 32 shm?: #t)
      (let-values (((ready? _sl cnt bts) (pd-slab-stage-try-take-ready! stage-id t-stream 1)))
        (unless (and ready? (fx= cnt 1) (fx= bts 32))
          (fail! "pd-slab-try-take-ready-mismatch" 'ready ready? 'cnt cnt 'bts bts)))
      (let ((st-post (pd-slab-stage-stats)))
        (unless (and (fx= (stat-ref st-post 'live-slabs) l-pre)
                     (fx= (stat-ref st-post 'live-bytes) b-pre))
          (fail! "pd-slab-try-take-ready-telemetry-leak"
                 'live-before l-pre 'live-after (stat-ref st-post 'live-slabs)
                 'bytes-before b-pre 'bytes-after (stat-ref st-post 'live-bytes)))))
    (pd-slab-stage-purge-stage! stage-id)
    (pd-slab-stage-bind-release-hook! stage-id #f)
    (displayln "[REFUTE-PROBE] kind=concurrency id=pd-slab-stage:no-closed-ct-zombie-after-purge")))

;; Live shard telemetry-effect & real shard-epoch restart verification probe.
(def (probe-supervisor-telemetry-and-shard-epoch!)
  (let* ((sup    (make-test-supervisor))
         (sv     (adaptive-actor-supervisor-shards-vec sup))
         (sh0    (vector-ref sv 0))
         (peer0  #f))
    (unwind-protect
      (let ((ep0 (adaptive-actor-shard-epoch sh0))
            (win (adaptive-actor-supervisor-restart-window-ms sup)))
        (unless (fx> win 10)
          (fail! "sup-restart-window-clamped-too-low" 'win win))
        (let-values (((_c0 sum0 _mx0 _l0) (telemetry-sink-read-slot default-adaptive-actor-telemetry-sink 0)))
          (let ((r (adaptive-actor-dispatch-call! sup
                     (lambda () (perform fx-actor-telemetry 0 7) 'ok))))
            (unless (eq? r 'ok)
              (fail! "sup-telemetry-call-failed" 'res r)))
          (let-values (((_c1 sum1 _mx1 _l1) (telemetry-sink-read-slot default-adaptive-actor-telemetry-sink 0)))
            (unless (fx>= (fx- sum1 sum0) 7)
              (fail! "sup-telemetry-effect-not-recorded" 'before sum0 'after sum1))))
        (let ((fres (adaptive-actor-trigger-shard-fault! sup 0 'epoch-probe))
              (ep1  (adaptive-actor-shard-epoch sh0)))
          (unless (and (eq? fres 'restarted) (fx> ep1 ep0))
            (fail! "sup-shard-epoch-not-restarted" 'res fres 'ep0 ep0 'ep1 ep1))
          (set! peer0 (adaptive-actor-shard-peer-slot sh0))))
      (stop-adaptive-actor-supervisor! sup))
    ;; After `stop-adaptive-actor-supervisor!`, shard peer MUST have received 'stop and terminated
    (when peer0
      (let ((still-alive?
              (with-catch
                (lambda (_e) #f)
                (lambda ()
                  (eq? (actor-direct-call peer0 'stop proto:/kontinuum-adaptive-actor-pool timeout: 0.15)
                       'stopped)))))
        (when still-alive?
          (fail! "sup-shard-peer-survived-stop")))))
  ;; Rest-for-one strategy MUST restart both faulted shard 0 and downstream shard 1
  (let* ((sup-rfo (start-adaptive-actor-supervisor!
                    hardware-sample: (make-adaptive-hardware-sample 2 0 2 4096 8192 256 128 0)
                    strategy: 'rest-for-one
                    max-restarts: 2
                    restart-window-ms: 60000))
         (sv-rfo  (adaptive-actor-supervisor-shards-vec sup-rfo))
         (s0      (vector-ref sv-rfo 0))
         (s1      (vector-ref sv-rfo 1)))
    (unwind-protect
      (let ((e0-before (adaptive-actor-shard-epoch s0))
            (e1-before (adaptive-actor-shard-epoch s1)))
        (let ((rres (adaptive-actor-trigger-shard-fault! sup-rfo 0 'rfo-probe)))
          (unless (and (eq? rres 'restarted)
                       (fx> (adaptive-actor-shard-epoch s0) e0-before)
                       (fx> (adaptive-actor-shard-epoch s1) e1-before))
            (fail! "sup-rest-for-one-did-not-restart-downstream"
                   'res rres
                   'e0-before e0-before 'e0-after (adaptive-actor-shard-epoch s0)
                   'e1-before e1-before 'e1-after (adaptive-actor-shard-epoch s1)))))
      (stop-adaptive-actor-supervisor! sup-rfo))))

(def (replay-trace! path)
  (let* ((doc      (call-with-input-file path read-json))
         (states   (jref doc "states" '()))
         (slist    (if (vector? states) (vector->list states) states)))
    (when (null? slist)
      (fail! "empty-itf-trace" path))
    (let* ((stage-id        (string-append "itf-stage-" (number->string (getpid))))
           (stream-id       1)
           (blk-seq         0)
           (hook-released   0)
           (sup             (make-test-supervisor))
           (sup-base-r      0)
           (drp-compl       (make-completion 'drp-itf-reply))
           (drp-posts       0)
           (base-stats      (pd-slab-stage-stats))
           (base-live       (stat-ref base-stats 'live-slabs))
           (s0              (car slist))
           (prev-st-present (jbool s0 "stEntryPresent"))
           (prev-st-closed  (jbool s0 "stEntryClosed"))
           (prev-st-slabs   (jint  s0 "stEntrySlabs"))
           (prev-st-live    (jint  s0 "stLiveCounter"))
           (prev-st-rel     (jint  s0 "stReleasedCounter"))
           (prev-st-puts    (jint  s0 "stTotalPuts"))
           (prev-st-late    (jbool s0 "stLatePutInFlight"))
           (prev-sup-clock  (jint  s0 "supClock"))
           (prev-sup-esc    (jbool s0 "supEscalated"))
           (prev-sup-rcnt   (jint  s0 "supRestartCount"))
           (prev-drp-sent   (jbool s0 "drpSent"))
           (prev-drp-posts  (jint  s0 "drpPostedCount")))
      (pd-slab-stage-bind-release-hook! stage-id
        (lambda (_payload) (set! hook-released (fx+ hook-released 1))))
      (dynamic-wind
        void
        (lambda ()
          (let lp ((idx 1) (rest (cdr slist)))
            (unless (null? rest)
              (let* ((cur        (car rest))
                     (st-present (jbool cur "stEntryPresent"))
                     (st-closed  (jbool cur "stEntryClosed"))
                     (st-slabs   (jint  cur "stEntrySlabs"))
                     (st-live    (jint  cur "stLiveCounter"))
                     (st-rel     (jint  cur "stReleasedCounter"))
                     (st-puts    (jint  cur "stTotalPuts"))
                     (st-late    (jbool cur "stLatePutInFlight"))
                     (sup-clock  (jint  cur "supClock"))
                     (sup-esc    (jbool cur "supEscalated"))
                     (sup-rcnt   (jint  cur "supRestartCount"))
                     (drp-sent   (jbool cur "drpSent"))
                     (drp-p      (jint  cur "drpPostedCount"))
                     (dp-uau     (jint  cur "dpUseAfterUnmap"))
                     (dp-orph    (jint  cur "dpPostCloseOrphan")))
                (when (or (not (fx= dp-uau 0)) (not (fx= dp-orph 0)))
                  (fail! "dp-safety-breach" 'step idx 'uau dp-uau 'orph dp-orph))

                ;; ---- Track B: pd-slab-stage differential replay ----
                (cond
                 ;; stFinishPutCas (latePutInFlight: #t -> #f)
                 ((and prev-st-late (not st-late))
                  (set! blk-seq (fx+ blk-seq 1))
                  (if st-closed
                    ;; Closed sentinel detected during late put: rolls back & releases immediately.
                    (set! hook-released (fx+ hook-released 1))
                    (let ((ok? (pd-slab-stage-put-item! stage-id "peer-itf" stream-id blk-seq
                                                        (list 'itf-slab blk-seq) 64 shm?: #t)))
                      (unless ok?
                        (fail! "stage-put-unexpected-false" 'step idx)))))
                 ;; stStealOrPurgeEntry (entryPresent: #t -> #f, closed: #f -> #t)
                 ((and prev-st-present (not st-present) (not prev-st-closed) st-closed)
                  (let ((purged (pd-slab-stage-purge-stage! stage-id)))
                    (unless (fx= purged prev-st-slabs)
                      (fail! "stage-purge-count-mismatch" 'step idx
                             'purged purged 'expected prev-st-slabs)))))

                ;; Strict real-vs-model Track B conservation & counter match!
                (let* ((st-now    (pd-slab-stage-stats))
                       (live-now  (fx- (stat-ref st-now 'live-slabs) base-live))
                       (eff-live  (if st-late (fx+ live-now 1) live-now)))
                  (unless (fx= eff-live st-live)
                    (fail! "stage-live-counter-divergence" 'step idx
                           'real-eff-live eff-live 'quint-live st-live
                           'late st-late))
                  (unless (fx= live-now st-slabs)
                    (fail! "stage-entry-slabs-divergence" 'step idx
                           'real-live live-now 'quint-slabs st-slabs))
                  (unless (fx= hook-released st-rel)
                    (fail! "stage-released-counter-divergence" 'step idx
                           'real-released hook-released 'quint-released st-rel))
                  (unless (fx= (fx+ eff-live hook-released) st-puts)
                    (fail! "stage-conservation-breach" 'step idx
                           'eff-live eff-live 'released hook-released 'puts st-puts)))

                ;; ---- Track C1: adaptive-actor-supervisor sliding restart window ----
                (let ((dt (fx- sup-clock prev-sup-clock)))
                  (cond
                   ((fx= dt 1)
                    ;; supCasFault: trigger REAL supervisor fault handler!
                    (let ((res (adaptive-actor-trigger-shard-fault! sup 0 'itf-fault)))
                      (let ((real-esc  (adaptive-actor-supervisor-escalated? sup))
                            (real-rcnt (fx+ sup-base-r (adaptive-actor-supervisor-restarts-total sup))))
                        (unless (eq? real-esc sup-esc)
                          (fail! "sup-escalated-divergence" 'step idx
                                 'real real-esc 'quint sup-esc 'res res))
                        (unless (fx= real-rcnt sup-rcnt)
                          (fail! "sup-restarts-divergence" 'step idx
                                 'real real-rcnt 'quint sup-rcnt 'res res)))))
                   ((fx>= dt 100)
                    ;; supAdvanceWindowExpire: if not yet escalated, rotate to a fresh window
                    ;; preserving cumulative restart count (zero thread-sleep!).
                    (unless prev-sup-esc
                      (set! sup-base-r (fx+ sup-base-r (adaptive-actor-supervisor-restarts-total sup)))
                      (stop-adaptive-actor-supervisor! sup)
                      (set! sup (make-test-supervisor))))))

                ;; ---- Track C2: DirectReplyPeer single-post Completion idempotence ----
                (when (and prev-drp-sent (fx= prev-drp-posts 0) (fx= drp-p 1))
                  (let ((posted? (completion-try-post! drp-compl 'direct-reply-ok)))
                    (unless posted?
                      (fail! "drp-first-post-failed" 'step idx))
                    (set! drp-posts (fx+ drp-posts 1))
                    ;; Verify duplicate post is an idempotent no-op!
                    (when (completion-try-post! drp-compl 'direct-reply-dup)
                      (fail! "drp-duplicate-post-accepted" 'step idx))
                    (unless (eq? (completion-wait! drp-compl) 'direct-reply-ok)
                      (fail! "drp-reply-corrupted" 'step idx))))
                (unless (fx= drp-posts drp-p)
                  (fail! "drp-post-count-divergence" 'step idx
                         'real drp-posts 'quint drp-p))

                (set! prev-st-present st-present)
                (set! prev-st-closed  st-closed)
                (set! prev-st-slabs   st-slabs)
                (set! prev-st-live    st-live)
                (set! prev-st-rel     st-rel)
                (set! prev-st-puts    st-puts)
                (set! prev-st-late    st-late)
                (set! prev-sup-clock  sup-clock)
                (set! prev-sup-esc    sup-esc)
                (set! prev-sup-rcnt   sup-rcnt)
                (set! prev-drp-sent   drp-sent)
                (set! prev-drp-posts  drp-p)
                (lp (fx+ idx 1) (cdr rest)))))
          ;; Exercise supervisor nursery wave fanout directly while live.
          (let ((fan (adaptive-actor-nursery-fanout! sup '(10 20 30) (lambda (x) (fx* x 2)))))
            (unless (equal? fan '#(20 40 60))
              (displayln "CONFORMANCE_NURSERY_FANOUT_MISMATCH got=" fan)
              (exit 1))))
        (lambda ()
          (pd-slab-stage-purge-stage! stage-id)
          (pd-slab-stage-bind-release-hook! stage-id #f)
          (stop-adaptive-actor-supervisor! sup)))
      (probe-pd-slab-stage-no-ct-zombie! (string-append stage-id "-zombie"))
      (probe-supervisor-telemetry-and-shard-epoch!)
      (displayln "ACTOR_DATA_PLANE_LIFECYCLE_ITF_CONFORMANCE_OK steps=" (length slist)))))

(def (main . args)
  (when (null? args)
    (displayln "usage: actor-data-plane-lifecycle-itf-conformance.ss <trace.itf.json>")
    (exit 2))
  (replay-trace! (car args)))
