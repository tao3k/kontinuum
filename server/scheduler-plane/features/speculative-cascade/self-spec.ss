;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVI-1 (ADR-0067): Actor-Fanout `:std/actor` Spec-Actor Pool & Cooperative
;;; Multi-Actor Self-Speculation Orchestrator (`server/scheduler-plane/features/speculative-cascade/self-spec.ss`).
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.
;;; Re-exports core self-speculation & metrics from `server/scheduler-plane/features/speculative-cascade/self-spec-core.ss`.

(import :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/actor
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-core
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export proto:/kontinuum-spec-actor
        (struct-out spec-actor-ctx)
        create-spec-actor-ctx
        configure-self-spec!
        self-spec-mode
        self-spec-window
        set-self-spec-window-cap!
        self-spec-margin
        self-spec-prob
        record-dynamic-depth-stats!
        compute-solo-lineage-cap
        remove-req-eq
        self-spec-target-passes
        self-spec-active-for-req?
        make-default-spec-effect-handlers
        commit-self-spec-tokens!
        record-coalesced-self-spec-wave!
        record-coalesced-t1-draft-step!
        record-multi-actor-fanout!
        record-lineage-zero-ms-hit!
        record-self-spec-req-stats!
        run-self-spec-step-with-ctx!
        run-self-spec-step!
        start-spec-actor!
        spec-actor-call-stats
        spec-actor-call-lineage-propose!
        spec-actor-call-lineage-propose-async!
        spec-actor-call-step!
        stop-spec-actor!
        ensure-spec-actor-pool!
        shutdown-spec-actor-pool!
        run-multi-actor-spec-batch!
        run-cooperative-spec-actor-wave!
        reset-self-spec-metrics!
        self-spec-health-payload
        self-spec-metrics self-spec-fault-count reset-self-spec-fault-count!)

(def *self-spec-fault-count* (make-atomic-fxbox 0))
(def (self-spec-fault-count) => :fixnum (atomic-fxbox-ref *self-spec-fault-count* (memory-order acquire)))
(def (reset-self-spec-fault-count!) => :void (atomic-fxbox-set! *self-spec-fault-count* 0 (memory-order release)) (void))
(def (%self-spec-record-fault! _e) (atomic-fxbox-fetch-add! *self-spec-fault-count* 1 (memory-order relaxed)) (void))
(def (%self-spec-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *self-spec-fault-count* 1 (memory-order relaxed)) #f)

;;; =========================================================================
;;; Actor-Fanout Gerbil `:std/actor` Spec-Slice Worker (`proto:/kontinuum-spec-actor`)
;;; =========================================================================

;;; Start a dedicated Actor-Fanout `:std/actor` worker owning an isolated `spec-actor-ctx`.
;;; Returns `(values peer thread)` so callers can cleanly `stop-spec-actor!`.
(def (start-spec-actor! (actor-name : :symbol := 'kont-spec-actor))
  (let* ((ctx         (create-spec-actor-ctx))
         (ready-compl (make-completion 'spec-actor-ready))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready-compl #t)
              (let serve ()
                (<- protocol: proto:/kontinuum-spec-actor
                    (['stats]
                     (using (c ctx :- spec-actor-ctx)
                       (--> (hash ("actor_id"           c.actor-id)
                                  ("waves"              (fx-counter-ref c.waves))
                                  ("yields"             (fx-counter-ref c.yields))
                                  ("coda_amortizations" (fx-counter-ref c.coda-amortizations)))))
                     (serve))
                    (['propose-lineage req max-w]
                     (let* ((r (:- req gen-req))
                            (w (:- max-w :fixnum))
                            (n (%propose-lineage-into-ctx! r w ctx))
                            (out (make-s32vector n 0)))
                       (using (c ctx :- spec-actor-ctx)
                         (let cp ((i 0))
                           (when (fx< i n)
                             (s32vector-set! out i (s32vector-ref c.pf-buf i))
                             (cp (fx+ i 1)))))
                       (--> (cons n out)))
                     (serve))
                    (['step st req eos]
                     (let ((res
                            (actor-exec-with-tail-effect-handlers
                              (make-default-spec-effect-handlers)
                              (lambda ()
                                (run-self-spec-step-with-ctx!
                                  (:- st server-state)
                                  (:- req gen-req)
                                  (:- eos :fixnum)
                                  ctx))
                              'kont-actor-spec-effect)))
                       (--> res))
                     (serve))
                    ('stop
                     (--> 'stopped)))))
            '()
            actor-name
            #f)))
    (completion-wait! ready-compl)
    (values (LocalActor th) th)))

(def (spec-actor-call-stats (peer : Peer))
  (actor-call peer ['stats] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-lineage-propose! (peer : Peer) (req : gen-req) (max-w : :fixnum))
  (actor-call peer ['propose-lineage req max-w] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-lineage-propose-async! (peer : Peer) (req : gen-req) (max-w : :fixnum))
  => Completion
  (actor-call-async peer ['propose-lineage req max-w] proto:/kontinuum-spec-actor timeout: 10.0))

(def (spec-actor-call-step! (peer : Peer) (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (:- (actor-call peer ['step st req eos] proto:/kontinuum-spec-actor timeout: 60.0) :symbol))

(def (stop-spec-actor! (peer : Peer) th) => :void
  (with-catch %self-spec-record-fault! (lambda () (actor-call peer 'stop proto:/kontinuum-spec-actor timeout: 5.0)))
  (when (thread? th)
    (with-catch %self-spec-record-fault! (lambda () (host-thread-join! th))))
  (void))

;;; Lazily initialize a supervised Actor-Fanout pool of `n` `:std/actor` Spec-Slice
;;; workers, each owning a strictly isolated `spec-actor-ctx` (zero mutexes via
;;; immutable atomic snapshot CAS with exact-once rollback on CAS loss).
(defstruct %ss-pool-snap
  ((peers : :vector)
   (ths   : :vector)
   (size  : :fixnum))
  final: #t)

(def %ss-pool-snap-box (make-atomic-box #f))

(def (%ss-stop-range! (peers : :vector) (ths : :vector) (lo : :fixnum) (hi : :fixnum)) => :void
  (let lp ((i lo))
    (when (fx< i hi)
      (let ((p (vector-ref peers i))
            (t (vector-ref ths i)))
        (when p (stop-spec-actor! p t)))
      (lp (fx+ i 1))))
  (void))

(def (ensure-spec-actor-pool! (n-workers : :fixnum := 4))
  (let ((n (fxmax 1 (fxmin 8 n-workers))))
    (let cas ()
      (let ((cur (atomic-box-ref %ss-pool-snap-box (memory-order acquire))))
        (if (and (%ss-pool-snap? cur)
                 (fx>= (%ss-pool-snap-size (:- cur %ss-pool-snap)) n))
          (%ss-pool-snap-peers (:- cur %ss-pool-snap))
          (let* ((old-s     (and (%ss-pool-snap? cur) (:- cur %ss-pool-snap)))
                 (old-peers (and old-s (%ss-pool-snap-peers old-s)))
                 (old-ths   (and old-s (%ss-pool-snap-ths old-s)))
                 (old-sz    (if old-s (%ss-pool-snap-size old-s) 0))
                 (peers     (make-vector n #f))
                 (ths       (make-vector n #f))
                 (spawned   old-sz)
                 (committed? #f))
            (let cp ((i 0))
              (when (fx< i old-sz)
                (vector-set! peers i (vector-ref old-peers i))
                (vector-set! ths   i (vector-ref old-ths   i))
                (cp (fx+ i 1))))
            (try
              (begin
                (let lp ((i old-sz))
                  (when (fx< i n)
                    (let-values (((p th) (start-spec-actor! 'kont-spec-pool-actor)))
                      (vector-set! peers i p)
                      (vector-set! ths i th)
                      (set! spawned (fx+ i 1)))
                    (lp (fx+ i 1))))
                (let* ((nxt  (make-%ss-pool-snap peers ths n))
                       (prev (atomic-box-compare-and-swap! %ss-pool-snap-box cur nxt (memory-order acquire-release))))
                  (if (eq? prev cur)
                    (begin
                      (atomic-fxbox-set! %ss-pool-size-box n (memory-order release))
                      (set! committed? #t)
                      peers)
                    ;; CAS lost: stop newly spawned [old-sz..spawned) and retry!
                    (begin
                      (%ss-stop-range! peers ths old-sz spawned)
                      (set! committed? #t)
                      (cas)))))
              (finally
                ;; Clean up any partially spawned actors on unwind to prevent leaks.
                (unless committed?
                  (%ss-stop-range! peers ths old-sz spawned))))))))))

(def (shutdown-spec-actor-pool!) => :void
  (let ((cur (atomic-box-swap! %ss-pool-snap-box #f (memory-order acquire-release))))
    (atomic-fxbox-set! %ss-pool-size-box 0 (memory-order release))
    (when (%ss-pool-snap? cur)
      (let ((s (:- cur %ss-pool-snap)))
        (%ss-stop-range! (%ss-pool-snap-peers s) (%ss-pool-snap-ths s) 0 (%ss-pool-snap-size s)))))
  (void))

(def (remove-req-eq (target : gen-req) (xs : :list))
  => :list
  (let lp ((cur xs) (acc '()))
    (cond
      ((null? cur) (reverse acc))
      ((eq? (car cur) target) (lp (cdr cur) acc))
      (else (lp (cdr cur) (cons (car cur) acc))))))

;;; Actor-Fanout Multi-Actor Concurrent `Looped T=3` Self-Spec / Dynamic-Depth Batch Driver:
;;;   1. Fans out parallel `:std/actor` async Lineage proposals across the supervised
;;;      Actor-Fanout actor pool (`actor-call-async`, zero `(thread-sleep!`).
;;;   2. Executes each request's Spec-Slice step inside `with-effect-handlers` using
;;;      its pre-proposed Lineage drafts and isolated context, cleanly finishing any
;;;      completed requests and returning the updated `active` list.
(def (run-multi-actor-spec-batch! (st : server-state)
                                  (elig : :list)
                                  (active : :list)
                                  (eos : :fixnum)
                                  (finish-fn : :procedure))
  => :list
  (using (s st :- server-state)
    (let*-values (((rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
      (let* ((spec-ok? (wave-horizon-spec-admissible? rwg-admit? rwg-lvl))
             (_ (unless spec-ok?
                  (.call (default-wave-horizon-governor) record-pressure-collapse!)))
             (n (length elig))
             (peers (ensure-spec-actor-pool! (fxmin 4 (fxmax 1 n))))
             (psz   (vector-length peers))
             (looped? (and spec-ok? (string=? (self-spec-mode) "looped")))
             (comps (make-vector n #f))
             (reqs  (list->vector elig))
             (n-layers (c-kont-model-n-layers s.model))
             (cuts     (active-layer-slice-cuts s.model s.engine))
             ;; Never prefetch cold layers while breaker is OPEN / memory critical!
             (has-wave-coda? (and spec-ok?
                                  (fx>= n 2) (pair? cuts)
                                  (fx> (:- (car cuts) :fixnum) 0)
                                  (fx< (:- (car cuts) :fixnum) n-layers)))
             (coda-lo  (if has-wave-coda? (:- (car cuts) :fixnum) 0))
             ;; Wave-level async Lane-B Coda prefetch: overlaps with BOTH parallel
             ;; `:std/actor` Lineage proposals AND Request #0's 72-layer Prelude+3xCore!
             (wave-pf-comp (if has-wave-coda?
                             (submit-cold-layer-prefetch! s.engine coda-lo n-layers)
                             #f))
             (wave-rows 0))
        (atomic-fxbox-fetch-add! %ss-multi-actor-batches 1 (memory-order relaxed))
        ;; Stage 1: Fan out parallel Actor-Fanout `:std/actor` async Lineage proposals!
        (when looped?
          (let* ((is-ssm? (fx= (c-kont-model-state-kind s.model) 2))
                 (solo-cap (compute-solo-lineage-cap is-ssm? (memory-governor-budget-mb) s.max-batch rwg-lvl)))
            (let fan ((i 0))
              (when (fx< i n)
                (let* ((r (:- (vector-ref reqs i) gen-req))
                       (cur-pos (using (rq r :- gen-req) (fx+ rq.plen rq.decode-step -1)))
                       (rem-cap (using (rq r :- gen-req)
                                  (fxmin (fxmax 0 (fx- s.max-seq-len cur-pos 1))
                                         (fxmax 0 (fx- rq.max-tokens rq.decode-step 1)))))
                       (lin-w (fxmin solo-cap rem-cap)))
                  (set! wave-rows (fx+ wave-rows (fx+ 1 lin-w)))
                  (when (fx> lin-w 0)
                    (atomic-fxbox-fetch-add! %ss-multi-actor-proposals 1 (memory-order relaxed))
                    (vector-set! comps i
                      (spec-actor-call-lineage-propose-async!
                        (:- (vector-ref peers (fxmodulo i psz)) Peer) r lin-w))))
                (fan (fx+ i 1))))))
        ;; Stage 2: Collect parallel actor completions & run cooperative SRFI-226 Spec-Slice
        ;; steps sharing ONE resident Coda window across all `R` concurrent requests!
        (try
          (let lp ((i 0 :- :fixnum) (act active :- :list))
            => :list
            (if (fx>= i n)
              act
              (let* ((r    (:- (vector-ref reqs i) gen-req))
                     (comp (vector-ref comps i))
                     (_    (vector-set! comps i #f))
                     (pr   (if (Completion? comp)
                             (with-catch %self-spec-record-fault-false! (lambda () (completion-wait! comp)))
                             #f))
                     (plen (if (and (pair? pr) (fixnum? (car pr))) (:- (car pr) :fixnum) -1))
                     (pbuf (if (pair? pr) (cdr pr) #f))
                     (st-sym
                      (:- (actor-exec-with-tail-effect-handlers
                            (make-default-spec-effect-handlers)
                            (lambda ()
                              (run-self-spec-step-with-ctx!
                                st r eos %default-spec-ctx plen pbuf (not has-wave-coda?)))
                            'kont-multi-actor-spec-effect)
                          :symbol)))
                (if (eq? st-sym 'continue)
                  (lp (fx+ i 1) act)
                  (begin
                    (finish-fn st r st-sym)
                    (lp (fx+ i 1) (remove-req-eq r act)))))))
          (finally
            ;; Drain any unawaited async actor completions on unwind before evicting cold layers.
            (let drain ((j 0))
              (when (fx< j n)
                (let ((c (vector-ref comps j)))
                  (when (Completion? c)
                    (vector-set! comps j #f)
                    (with-catch %self-spec-record-fault! (lambda () (completion-wait! c)))))
                (drain (fx+ j 1))))
            (when (Completion? wave-pf-comp)
              (completion-wait! wave-pf-comp))
            (when has-wave-coda?
              (atomic-fxbox-fetch-add! %ss-coda-amortizations 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ss-coda-amortized-rows (fxmax n wave-rows) (memory-order relaxed))
              (let ((ev (submit-cold-layer-evict! s.engine coda-lo n-layers)))
                (when (Completion? ev) (completion-wait! ev))))))))))

;;; Cooperative Hot+Spec-Slice SRFI-226 actor Wave Driver:
;;; Runs a speculative/dynamic-depth thunk inside `with-effect-handlers` while
;;; interleaving priority=1 `hot-thunks` directly on every `'spec-slice-yield`
;;; effect so short hot requests NEVER starve behind long Looped `T=3` waves!
(def (run-cooperative-spec-actor-wave! (sched : kont-actor-scheduler)
                                       (spec-thunk : :procedure)
                                       (hot-thunks : :list))
  (let* ((pending-hot hot-thunks)
         (hot-results '())
         (interleaves 0)
         (run-one-hot!
          (lambda ()
            (when (pair? pending-hot)
              (let ((ht (:- (car pending-hot) :procedure)))
                (set! pending-hot (cdr pending-hot))
                (let-values (((hst hval) (actor-exec-run-actor! sched 1 ht)))
                  (unless (eq? hst 'done)
                    (error "Hot priority=1 actor unexpectedly suspended during spec-slice" hst))
                  (set! hot-results (cons hval hot-results))
                  (set! interleaves (fx+ interleaves 1)))))))
         (handlers (make-default-spec-effect-handlers (lambda (_pay) (run-one-hot!))))
         (spec-res (actor-exec-with-tail-effect-handlers handlers spec-thunk 'kont-coop-spec-actor)))
    (let drain ()
      (when (pair? pending-hot)
        (run-one-hot!)
        (drain)))
    (values spec-res (reverse hot-results) interleaves)))

