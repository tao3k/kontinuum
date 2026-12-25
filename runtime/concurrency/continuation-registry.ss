;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sharded Parked Continuation, Tri-Domain QSBR Epoch & Bi-Temporal
;;; Demand Registry (`runtime/concurrency/continuation-registry.ss`).
;;;
;;; Zero dependency on `server/` or `csrc/` FFI (Lever E compliant).
;;; Mechanizes the unified continuation and atomic epoch reclamation invariants verified by:
;;;   - `ContinuationEpochHeaderSafety.lean` (Thms 2, 3, 7)
;;;   - `dev/proofs/cbmc/continuation-epoch-header-pso/harness.c` (6/6 PSO mutants)
;;;   - `dev/proofs/quint/continuation-epoch-reclamation/` (7/7 mutants + 500k steps)
;;;   - `BiTemporalIncrementalLatticeAscent.lean` (DRed cycle-safe `lfp`)
;;;   - `ArchitecturalGainBounds.lean` (Thm 5 `2*|A| + c < |E|` DRed crossover)

(import :std/sync/atomic (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "./continuation-core.ss"
        "./continuation-watch-index.ss")

(export +REGISTRY-SHARDS+
        +RETRACT-LOG-CAP+
        (struct-out parked-cont-entry)
        (struct-out invalidation-decision)
        (struct-out continuation-registry)
        make-parked-continuation-registry
        registry-kt-epoch
        registry-retracts-since
        registry-live-count
        registry-pinned-count
        registry-watch-only-count
        registry-register!
        registry-unregister!
        registry-detach-epoch-pin!
        registry-reattach-epoch-pin!
        registry-entry-pin-info
        registry-watches-fact?
        registry-prune-settled!
        registry-min-parked-epoch
        registry-qsbr-reclaimable?
        registry-export-ascent-edb
        registry-frontier-closed?
        dred-compute-retraction-closure
        registry-invalidate-facts!
        registry-invalidate-facts-fast!
        registry-stats
        make-mailbox-wake-fn
        watch-index-has-key?)

(def +REGISTRY-SHARDS+ 64)
(def +RETRACT-LOG-CAP+ 256)

(defstruct parked-cont-entry
  ((id            : :fixnum)
   branch-id
   (epoch         : :fixnum)                  ;; initial 44-bit pinned QSBR epoch
   (park-kt       : :fixnum)                  ;; bi-temporal knowledge-time snapshot at capture
   (demand        : frame-demand-descriptor)
   (rewinds-used  : :fixnum)
   (max-rewinds   : :fixnum)
   (state-fn      : :procedure)               ;; () -> fixnum state (0..3)
   (invalidate-fn : :procedure)               ;; () -> boolean (atomic 60-bit CAS dirty=1)
   (abort-fn      : :procedure)               ;; () -> boolean (atomic LIFO resource drop)
   pin-state-box                              ;; atomic fx-counter: 1 = pinned, 0 = watch-only
   pinned-epoch-box                           ;; atomic fx-counter: active pinned 44-bit epoch
   wake-cell                                  ;; atomic fx-counter: 0 = unclaimed, 1 = won
   wake-fn)                                   ;; #f or (lambda (decision) ...)
  final: #t
  id: tao3k/kontinuum#parked-cont-entry)

(defstruct invalidation-decision
  ((cont-id             : :fixnum)
   branch-id
   (action              : :symbol)   ;; 'rewind-to | 'escalate-unresolved | 'rewind-budget-exhausted
   (p-min               : :fixnum)
   (barrier-floor       : :fixnum)
   (qsa-complete-blocks : :fixnum)
   (qsa-tail-tokens     : :fixnum)
   (marked-dirty?       : :boolean)
   (aborted?            : :boolean)
   (opaque-top?         : :boolean))
  final: #t
  id: tao3k/kontinuum#invalidation-decision)

(defstruct continuation-registry
  ((shard-mus         : :vector)
   (shard-tbls        : :vector)
   (shard-epochs      : :vector)   ;; vector[16] of `shard-epoch-tracker` (O(1) min epoch!)
   (watch-idx         : fact-watch-index)
   next-id
   kt-clock
   (log-mu            : :t)
   (retract-log-box   : :t)      ;; list of `(kt . retracted-keys-list)` newest-first
   stat-live
   stat-pinned
   stat-watch-only
   stat-wakes-sent
   stat-epoch-detaches
   stat-registered
   stat-unregistered
   stat-invalidations
   stat-escalations
   stat-budget-exhausted
   stat-auto-aborts
   stat-dred-inc
   stat-dred-batch)
  final: #t
  id: tao3k/kontinuum#continuation-registry)

(def (make-parked-continuation-registry) => continuation-registry
  (let ((mus  (make-vector +REGISTRY-SHARDS+ #f))
        (tbls (make-vector +REGISTRY-SHARDS+ #f))
        (eps  (make-vector +REGISTRY-SHARDS+ #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i +REGISTRY-SHARDS+)
        (vector-set! mus i (make-completion-fifo-gate 'kont-cont-reg-shard))
        (vector-set! tbls i (make-hash-table-eq))
        (vector-set! eps i (new-shard-epoch-tracker))
        (lp (fx+ i 1))))
    (make-continuation-registry
      mus tbls eps (new-fact-watch-index)
      (make-fx-counter 1) (make-fx-counter 0) (make-completion-fifo-gate 'kont-cont-reg-log) (make-atomic-box '())
      (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
      (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
      (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
      (make-fx-counter 0))))

(def (%shard-idx (id : :fixnum)) => :fixnum
  (fxand id (fx- +REGISTRY-SHARDS+ 1)))

(def (%entry-live? (e : parked-cont-entry)) => :boolean
  (let ((st (:- ((parked-cont-entry-state-fn e)) :fixnum)))
    (or (fx= st +CONT-STATE-PENDING+)
        (fx= st +CONT-STATE-CLONING+))))

(def (registry-kt-epoch (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (fx-counter-ref r.kt-clock)))

;; Linearizable retraction-log publication under `log-mu`:
;; Assigns `next-kt = kt-clock + 1`, prepends `(next-kt . keys)` in strict descending
;; `kt` order (`ConsecDesc`), truncates to `+RETRACT-LOG-CAP+`, and ONLY THEN
;; release-stores `kt-clock = next-kt`. Closes both publish-before-log visibility
;; and concurrent out-of-order early-stop races (`ContinuationEpochHeaderSafety.lean` Thm 9).
(def (%publish-retract-log! (r : continuation-registry) (keys : :list)) => :fixnum
  (using (rg r :- continuation-registry)
    (:-
      (with-completion-fifo-gate rg.log-mu
        (let* ((next-kt (fx+ (fx-counter-ref rg.kt-clock) 1))
               (cur     (:- (atomic-box-ref rg.retract-log-box) :list))
               (upd     (cons (cons next-kt keys) cur)))
          (atomic-box-set! rg.retract-log-box
            (if (fx> (length upd) +RETRACT-LOG-CAP+)
              (let take-lp ((xs upd :- :list) (n +RETRACT-LOG-CAP+ :- :fixnum) (acc '() :- :list))
                => :list
                (if (or (null? xs) (fx<= n 0))
                  (reverse acc)
                  (take-lp (cdr xs) (fx- n 1) (cons (car xs) acc))))
              upd))
          (fx-counter-set! rg.kt-clock next-kt)
          next-kt))
      :fixnum)))

(def (%dedup-fact-keys (xs : :list)) => :list
  (let lp ((rest xs :- :list) (acc '() :- :list))
    => :list
    (cond
     ((null? rest) (reverse acc))
     ((member (car rest) acc) (lp (cdr rest) acc))
     (else (lp (cdr rest) (cons (car rest) acc))))))

;;; Collect all deduplicated retracted fact keys committed strictly AFTER `since-kt`.
;;; Lock-free fast path (single acquire load, zero mutex/alloc) when `kt-clock <= since-kt`.
;;; Returns `(values cur-kt keys overflowed?)`; `overflowed? = #t` means more than
;;; `+RETRACT-LOG-CAP+` retractions occurred since `since-kt` so callers MUST fail closed
;;; (`ContinuationEpochHeaderSafety.lean` Thm 9).
(def (registry-retracts-since (reg : continuation-registry) (since-kt : :fixnum))
  (using (rg reg :- continuation-registry)
    (let ((fast-kt (fx-counter-ref rg.kt-clock)))
      (if (fx<= fast-kt since-kt)
        (values fast-kt '() #f)
        (let-values (((cur-kt log)
                      (with-completion-fifo-gate rg.log-mu
                        (values (fx-counter-ref rg.kt-clock)
                                (:- (atomic-box-ref rg.retract-log-box) :list)))))
          (let* ((log-len    (length log))
                 (overflowed? (fx> (fx- cur-kt since-kt) log-len))
                 (raw-keys
                  (let lp ((xs log :- :list) (acc '() :- :list))
                    => :list
                    (if (null? xs)
                      acc
                      (let* ((ev  (car xs))
                             (ekt (:- (car ev) :fixnum)))
                        (if (fx<= ekt since-kt)
                          acc
                          (lp (cdr xs) (append (:- (cdr ev) :list) acc))))))))
            (values cur-kt (%dedup-fact-keys raw-keys) overflowed?)))))))

(def (%demand-watch-keys (d : frame-demand-descriptor)) => :list
  (using (dm d :- frame-demand-descriptor)
    (let ((rs dm.read-set)
          (dp dm.dep-positions))
      (if (null? dp)
        rs
        (let lp ((xs dp :- :list) (acc rs :- :list))
          => :list
          (if (null? xs)
            acc
            (let ((k (caar xs)))
              (lp (cdr xs) (if (member k acc) acc (cons k acc))))))))))

(def (%remove-entry-watch! (r : continuation-registry) (pe : parked-cont-entry)) => :void
  (let ((d (parked-cont-entry-demand pe)))
    (watch-index-remove! (continuation-registry-watch-idx r)
                         (parked-cont-entry-id pe)
                         (%demand-watch-keys d)
                         (frame-demand-descriptor-opaque-top? d))))

;; Called strictly while holding `shard-mus[si]`.
(def (%release-entry-locked! (r : continuation-registry)
                             (ep-tr : shard-epoch-tracker)
                             (pe : parked-cont-entry))
  => :void
  (using (rg r :- continuation-registry)
    (if (fx= (fx-counter-ref (parked-cont-entry-pin-state-box pe)) 1)
      (begin
        (fx-counter-set! (parked-cont-entry-pin-state-box pe) 0)
        (epoch-tracker-remove-locked! ep-tr (fx-counter-ref (parked-cont-entry-pinned-epoch-box pe)))
        (fx-counter-add! rg.stat-pinned -1))
      (fx-counter-add! rg.stat-watch-only -1))
    ;; Claim `wake-cell` so settled entries never receive stale push wakeups.
    (fx-counter-cas! (parked-cont-entry-wake-cell pe) 0 1)
    (fx-counter-add! rg.stat-live -1))
  (void))

;;; Register a parked delimited continuation carrying its 44-bit QSBR `epoch`,
;;; immutable `frame-demand-descriptor`, optional zero-hop push `wake-fn`
;;; `(lambda (decision) ...)`, and tri-state lease `pin-epoch?` (`#t` = pinned
;;; `HOT/WARM-PINNED`, `#f` = `WATCH-ONLY` without blocking slab reclamation).
;;; Inserts into `watch-idx` BEFORE publishing in `shard-tbls[si]` so any
;;; subsequent `registry-unregister!` runs strictly after `watch-index-add!`.
;;; If `capture-kt` is earlier than the registry's current `kt-clock`, any
;;; retraction in `(capture-kt .. now]` intersecting `demand` (or any retraction
;;; when `opaque-top? = #t`) atomically marks dirty & fires single-winner `wake-fn`.
(def (registry-register! (reg : continuation-registry)
                         branch-id
                         (epoch : :fixnum)
                         (demand : frame-demand-descriptor)
                         (state-fn : :procedure)
                         (invalidate-fn : :procedure)
                         (abort-fn : :procedure)
                         (rewinds-used : :fixnum := 0)
                         (max-rewinds : :fixnum := 3)
                         (capture-kt : :fixnum := -1)
                         (wake-fn #f)
                         (pin-epoch? : :boolean := #t))
  => parked-cont-entry
  (using (r reg :- continuation-registry)
    (let* ((id      (fx-counter-add! r.next-id 1))
           (eff-kt  (if (fx>= capture-kt 0) capture-kt (fx-counter-ref r.kt-clock)))
           (ep-mask (fxand (fxmax 0 epoch) +CONT-EPOCH-MASK+))
           (entry   (make-parked-cont-entry
                      id branch-id ep-mask
                      eff-kt demand (fxmax 0 rewinds-used) (fxmax 0 max-rewinds)
                      state-fn invalidate-fn abort-fn
                      (make-fx-counter (if pin-epoch? 1 0))
                      (make-fx-counter ep-mask)
                      (make-fx-counter 0)
                      wake-fn))
           (si      (%shard-idx id))
           (mu      (:- (vector-ref r.shard-mus si) :t))
           (tbl     (vector-ref r.shard-tbls si))
           (ep-tr   (:- (vector-ref r.shard-epochs si) shard-epoch-tracker)))
      ;; 1. Index watches BEFORE exposing `id` in shard table (zero ghost race).
      (watch-index-add! r.watch-idx id entry
                        (%demand-watch-keys demand)
                        (frame-demand-descriptor-opaque-top? demand))
      ;; 2. Publish in shard table + O(1) epoch bucket tracker.
      (with-completion-fifo-gate mu
        (hash-put! tbl id entry)
        (if pin-epoch?
          (begin
            (epoch-tracker-add-locked! ep-tr ep-mask)
            (fx-counter-add! r.stat-pinned 1))
          (fx-counter-add! r.stat-watch-only 1))
        (fx-counter-add! r.stat-live 1))
      (fx-counter-add! r.stat-registered 1)
      ;; 3. Catch up if a retraction committed after `eff-kt` and before indexing
      ;;    (fail-closed if bounded ring log overflowed past `+RETRACT-LOG-CAP+`!).
      (let-values (((_kt late-keys overflowed?) (registry-retracts-since r eff-kt)))
        (let* ((ov-hit? (and overflowed?
                             (or (frame-demand-descriptor-opaque-top? demand)
                                 (pair? (frame-demand-descriptor-read-set demand)))))
               (pmin    (and (not ov-hit?) (pair? late-keys)
                             (frame-demand-pmin demand late-keys))))
          (when (or ov-hit? pmin)
            (when (invalidate-fn)
              (fx-counter-add! r.stat-invalidations 1)
              (when (and (procedure? wake-fn)
                         (fx= (fx-counter-cas! (parked-cont-entry-wake-cell entry) 0 1) 0))
                (let* ((pm  (if ov-hit? 0 (:- pmin :fixnum)))
                       (fl  (frame-demand-descriptor-barrier-floor demand))
                       (act (%classify-action pm fl (parked-cont-entry-rewinds-used entry)
                                              (parked-cont-entry-max-rewinds entry))))
                  (fx-counter-add! r.stat-wakes-sent 1)
                  ((:- wake-fn :procedure)
                   (%build-decision entry act pm fl #t #f
                                    (or ov-hit? (frame-demand-descriptor-opaque-top? demand))))))))))
      entry)))

(def (registry-unregister! (reg : continuation-registry) (id : :fixnum)) => :boolean
  (using (r reg :- continuation-registry)
    (let* ((si    (%shard-idx id))
           (mu    (:- (vector-ref r.shard-mus si) :t))
           (tbl   (vector-ref r.shard-tbls si))
           (ep-tr (:- (vector-ref r.shard-epochs si) shard-epoch-tracker)))
      (let ((removed
             (with-completion-fifo-gate mu
               (let ((raw (hash-get tbl id)))
                 (if (parked-cont-entry? raw)
                   (let ((pe (:- raw parked-cont-entry)))
                     (hash-remove! tbl id)
                     (%release-entry-locked! r ep-tr pe)
                     pe)
                   #f)))))
        (if (parked-cont-entry? removed)
          (begin
            (fx-counter-add! r.stat-unregistered 1)
            (%remove-entry-watch! r (:- removed parked-cont-entry))
            #t)
          #f)))))

(def (%classify-action (pm : :fixnum) (fl : :fixnum) (used : :fixnum) (mx : :fixnum)) => :symbol
  (cond
   ((fx< pm fl) 'escalate-unresolved)
   ((fx>= used mx) 'rewind-budget-exhausted)
   (else 'rewind-to)))

(def (%build-decision (e : parked-cont-entry) (action : :symbol) (pm : :fixnum) (fl : :fixnum)
                      (marked? : :boolean) (ab? : :boolean) (opaque? : :boolean))
  => invalidation-decision
  (make-invalidation-decision
    (parked-cont-entry-id e) (parked-cont-entry-branch-id e) action pm fl
    (qsa-rewind-complete-blocks pm) (qsa-rewind-tail-tokens pm) marked? ab? opaque?))

(def (%set-pin-state-locked! (r : continuation-registry) (id : :fixnum)
                             (want-pin? : :boolean) (new-epoch : :fixnum))
  => :boolean
  (using (rg r :- continuation-registry)
    (let* ((si    (%shard-idx id))
           (mu    (:- (vector-ref rg.shard-mus si) :t))
           (tbl   (vector-ref rg.shard-tbls si))
           (ep-tr (:- (vector-ref rg.shard-epochs si) shard-epoch-tracker))
           (want  (if want-pin? 0 1)))
      (if (with-completion-fifo-gate mu
            (let ((raw (hash-get tbl id)))
              (if (and (parked-cont-entry? raw)
                       (fx= (fx-counter-ref (parked-cont-entry-pin-state-box (:- raw parked-cont-entry))) want))
                (let ((pe (:- raw parked-cont-entry)))
                  (if want-pin?
                    (let ((ep (fxand (fxmax 0 new-epoch) +CONT-EPOCH-MASK+)))
                      (fx-counter-set! (parked-cont-entry-pinned-epoch-box pe) ep)
                      (fx-counter-set! (parked-cont-entry-pin-state-box pe) 1)
                      (epoch-tracker-add-locked! ep-tr ep)
                      (fx-counter-add! rg.stat-watch-only -1)
                      (fx-counter-add! rg.stat-pinned 1))
                    (begin
                      (fx-counter-set! (parked-cont-entry-pin-state-box pe) 0)
                      (epoch-tracker-remove-locked! ep-tr (fx-counter-ref (parked-cont-entry-pinned-epoch-box pe)))
                      (fx-counter-add! rg.stat-pinned -1)
                      (fx-counter-add! rg.stat-watch-only 1)
                      (fx-counter-add! rg.stat-epoch-detaches 1)))
                  #t)
                #f)))
        #t #f))))

;;; Tri-State QSBR Lease (`REQ-ANIP-7`, `InvertedWatchIndexSafety.lean` Thm 3):
;;; Detach (`PINNED -> WATCH-ONLY`) releases slab reclamation while keeping watch active.
(def (registry-detach-epoch-pin! (reg : continuation-registry) (id : :fixnum)) => :boolean
  (%set-pin-state-locked! reg id #f 0))

;;; Re-attach a fresh 44-bit QSBR epoch pin (`WATCH-ONLY -> PINNED`) on wakeup.
(def (registry-reattach-epoch-pin! (reg : continuation-registry) (id : :fixnum) (new-epoch : :fixnum))
  => :boolean
  (%set-pin-state-locked! reg id #t new-epoch))

;; Query current `(values pinned? pinned-epoch)` for an entry under its shard mutex.
(def (registry-entry-pin-info (reg : continuation-registry) (id : :fixnum))
  (using (rg reg :- continuation-registry)
    (let* ((si  (%shard-idx id))
           (mu  (:- (vector-ref rg.shard-mus si) :t))
           (tbl (vector-ref rg.shard-tbls si)))
      (with-completion-fifo-gate mu
        (let ((raw (hash-get tbl id)))
          (if (parked-cont-entry? raw)
            (let* ((pe (:- raw parked-cont-entry))
                   (p? (fx= (fx-counter-ref (parked-cont-entry-pin-state-box pe)) 1))
                   (ep (fx-counter-ref (parked-cont-entry-pinned-epoch-box pe))))
              (values p? ep))
            (values #f -1)))))))

;;; Wait-free subscription probe (`ConcurrentTable` single-acquire load).
(def (registry-watches-fact? (reg : continuation-registry) key) => :boolean
  (using (r reg :- continuation-registry)
    (watch-index-has-key? r.watch-idx key)))

;; Remove already-settled (`RESUMED` / `ABORTED`) entries across all 16 shards.
(def (registry-prune-settled! (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (let lp ((i 0 :- :fixnum) (pruned 0 :- :fixnum))
      => :fixnum
      (if (fx>= i +REGISTRY-SHARDS+)
        pruned
        (let ((mu    (:- (vector-ref r.shard-mus i) :t))
              (tbl   (vector-ref r.shard-tbls i))
              (ep-tr (:- (vector-ref r.shard-epochs i) shard-epoch-tracker))
              (dead  '()))
          (with-completion-fifo-gate mu
            (hash-for-each
              (lambda (_id e)
                (let ((pe (:- e parked-cont-entry)))
                  (unless (%entry-live? pe)
                    (set! dead (cons pe dead)))))
              tbl)
            (for-each
              (lambda (item)
                (let ((pe (:- item parked-cont-entry)))
                  (hash-remove! tbl (parked-cont-entry-id pe))
                  (%release-entry-locked! r ep-tr pe)))
              dead))
          (for-each (lambda (item) (%remove-entry-watch! r (:- item parked-cont-entry))) dead)
          (let ((nd (length dead)))
            (when (fx> nd 0) (fx-counter-add! r.stat-unregistered nd))
            (lp (fx+ i 1) (fx+ pruned nd))))))))

(def (%snapshot-live-entries (reg : continuation-registry)) => :list
  (using (r reg :- continuation-registry)
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= i +REGISTRY-SHARDS+)
        acc
        (let ((mu  (:- (vector-ref r.shard-mus i) :t))
              (tbl (vector-ref r.shard-tbls i))
              (local '()))
          (with-completion-fifo-gate mu
            (hash-for-each
              (lambda (_id e)
                (let ((pe (:- e parked-cont-entry)))
                  (when (%entry-live? pe)
                    (set! local (cons pe local)))))
              tbl))
          (lp (fx+ i 1) (append local acc)))))))

(def (registry-live-count (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (fx-counter-ref r.stat-live)))

(def (registry-pinned-count (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (fx-counter-ref r.stat-pinned)))

(def (registry-watch-only-count (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (fx-counter-ref r.stat-watch-only)))

;;; Strict O(1) wait-free minimum pinned 44-bit QSBR epoch across all 16 shards
;;; (`InvertedWatchIndexSafety.lean` Thm 2; zero mutexes, zero heap allocations).
;;; Long-wait `WATCH-ONLY` actors are excluded (`REQ-ANIP-7`). Returns `#f` if none pinned.
(def (registry-min-parked-epoch (reg : continuation-registry))
  (using (r reg :- continuation-registry)
    (let lp ((i 0 :- :fixnum) (mn -1 :- :fixnum))
      (if (fx>= i +REGISTRY-SHARDS+)
        (if (fx< mn 0) #f mn)
        (let ((sm (epoch-tracker-min-fast
                    (:- (vector-ref r.shard-epochs i) shard-epoch-tracker))))
          (lp (fx+ i 1)
              (cond
               ((fx< sm 0) mn)
               ((fx< mn 0) sm)
               (else (fxmin mn sm)))))))))

;;; Tri-Domain QSBR Reclamation Gate (`C5 x C6`, Lean Thm 3):
;;;   `cpu-safe-ep > retire-ep ∧ gpu-fence-ep > retire-ep ∧ min-parked-ep > retire-ep`.
(def (registry-qsbr-reclaimable? (reg : continuation-registry)
                                 (retire-ep : :fixnum)
                                 (cpu-safe-ep : :fixnum)
                                 (gpu-fence-ep : :fixnum))
  => :boolean
  (let ((mp (registry-min-parked-epoch reg)))
    (qsbr-tri-domain-reclaimable? retire-ep cpu-safe-ep gpu-fence-ep (and mp (:- mp :fixnum)))))

;;; Zero-resume batch ASCENT EDB projection across all live parked continuations.
(def (registry-export-ascent-edb (reg : continuation-registry)) => :list
  (let ((reads '()) (rpos '()) (opaques '()) (barriers '())
        (res '()) (stamps '()) (epochs '()) (live '()))
    (for-each
      (lambda (item)
        (let* ((e    (:- item parked-cont-entry))
               (kid  (parked-cont-entry-id e))
               (rows (frame-demand->ascent-rows kid (parked-cont-entry-demand e))))
          (set! live     (cons (list kid (parked-cont-entry-branch-id e)) live))
          (set! epochs   (cons (list kid (parked-cont-entry-epoch e)) epochs))
          (set! reads    (append (:- (cdr (assq 'cont_read rows)) :list) reads))
          (set! rpos     (append (:- (cdr (assq 'cont_read_pos rows)) :list) rpos))
          (set! opaques  (append (:- (cdr (assq 'cont_opaque rows)) :list) opaques))
          (set! barriers (append (:- (cdr (assq 'cont_barrier rows)) :list) barriers))
          (set! res      (append (:- (cdr (assq 'cont_resource rows)) :list) res))
          (set! stamps   (append (:- (cdr (assq 'cont_stamp rows)) :list) stamps))))
      (%snapshot-live-entries reg))
    (:- `((cont_live     . ,live)
          (cont_epoch    . ,epochs)
          (cont_read     . ,reads)
          (cont_read_pos . ,rpos)
          (cont_opaque   . ,opaques)
          (cont_barrier  . ,barriers)
          (cont_resource . ,res)
          (cont_stamp    . ,stamps))
        :list)))

;;; Stratified-negation frontier closure check (`C7 x C5`): returns `#t` iff
;;; EVERY live parked continuation (optionally filtered to `cont-ids`) has
;;; `opaque-top? = #f` and every key in `read-set` inside `closed-facts`.
(def (registry-frontier-closed? (reg : continuation-registry)
                                (closed-facts : :list)
                                (cont-ids :? :list := #f))
  => :boolean
  (let lp ((es (%snapshot-live-entries reg) :- :list))
    => :boolean
    (if (null? es)
      #t
      (let* ((e (:- (car es) parked-cont-entry))
             (check? (or (not cont-ids) (memv (parked-cont-entry-id e) cont-ids))))
        (if (and check?
                 (not (frame-demand-frontier-closed? (parked-cont-entry-demand e) closed-facts)))
          #f
          (lp (cdr es)))))))

;; ============================================================================
;; Cycle-Safe DRed / Adaptive Batch LFP (`C7` Thm 4 + `C9b` Thm 5)
;; ============================================================================

;; `base-seeds`: currently valid base EDB fact keys (AFTER removing `retracted-roots`).
;; `deriv-edges`: list of `(src . dst)` meaning `src` derives/supports `dst` (may be cyclic!).
;; `prev-derived`: list of previously valid facts (for DRed over-delete).
;; Returns `(values lost-facts new-live-facts mode-sym)` where `mode-sym` is `'dred` or `'batch-lfp`.
;; Correctly drops self-supporting ghost cycles like `0 -> 1 -> 2 -> 0` when seed `0` is retracted!
(def (%ht-keys ht) => :list
  (let ((acc '()))
    (hash-for-each (lambda (k _v) (set! acc (cons k acc))) ht)
    acc))

(def (%batch-lfp-reach (seeds : :list) (adj :~ hash-table?))
  (let ((live (make-hash-table))
        (wl   '()))
    (for-each
      (lambda (s)
        (unless (hash-get live s)
          (hash-put! live s #t)
          (set! wl (cons s wl))))
      seeds)
    (let lp ((q wl :- :list))
      (unless (null? q)
        (let* ((u (car q))
               (rest (cdr q))
               (nxts (or (hash-get adj u) '())))
          (let add-lp ((ns nxts :- :list) (nq rest :- :list))
            (if (null? ns)
              (lp nq)
              (let ((v (car ns)))
                (if (hash-get live v)
                  (add-lp (cdr ns) nq)
                  (begin
                    (hash-put! live v #t)
                    (add-lp (cdr ns) (cons v nq))))))))))
    live))

(def (dred-compute-retraction-closure (retracted-roots : :list)
                                      (remaining-base-seeds : :list)
                                      (deriv-edges : :list)
                                      (prev-live : :list := '())
                                      (track-overhead : :fixnum := 0))
  (if (null? deriv-edges)
    (values retracted-roots remaining-base-seeds 'dred)
    (let ((adj (make-hash-table))
          (rev (make-hash-table))
          (total-edges (length deriv-edges)))
      (for-each
        (lambda (ed)
          (let ((u (car ed)) (v (cdr ed)))
            (hash-put! adj u (cons v (or (hash-get adj u) '())))
            (hash-put! rev v (cons u (or (hash-get rev v) '())))))
        deriv-edges)
      ;; Stage 1 (Over-delete reachability from `retracted-roots`) to size `|A|`.
      (let ((over-del (make-hash-table))
            (aff-edges 0))
        (let seed-lp ((rs retracted-roots :- :list) (wl '() :- :list))
          (if (null? rs)
            (let bfs ((q wl :- :list))
              (unless (null? q)
                (let* ((u (car q))
                       (ns (or (hash-get adj u) '())))
                  (set! aff-edges (fx+ aff-edges (length ns)))
                  (let push ((xs ns :- :list) (nq (cdr q) :- :list))
                    (if (null? xs)
                      (bfs nq)
                      (let ((v (car xs)))
                        (if (hash-get over-del v)
                          (push (cdr xs) nq)
                          (begin
                            (hash-put! over-del v #t)
                            (push (cdr xs) (cons v nq))))))))))
            (let ((r (car rs)))
              (if (hash-get over-del r)
                (seed-lp (cdr rs) wl)
                (begin
                  (hash-put! over-del r #t)
                  (seed-lp (cdr rs) (cons r wl)))))))
        (if (and (pair? prev-live)
                 (dred-should-use-incremental? aff-edges total-edges track-overhead))
          ;; True Incremental DRed: survivor = prev-live \ over-del, then re-derive inside over-del!
          (let ((live (make-hash-table))
                (re-wl '()))
            (for-each
              (lambda (x)
                (unless (hash-get over-del x)
                  (hash-put! live x #t)))
              prev-live)
            (for-each
              (lambda (s)
                (unless (hash-get live s)
                  (hash-put! live s #t)
                  (when (hash-get over-del s)
                    (set! re-wl (cons s re-wl)))))
              remaining-base-seeds)
            ;; Direct external support from surviving nodes outside `over-del`.
            (hash-for-each
              (lambda (cand _v)
                (unless (hash-get live cand)
                  (let chk ((ps (or (hash-get rev cand) '()) :- :list))
                    (when (pair? ps)
                      (if (hash-get live (car ps))
                        (begin
                          (hash-put! live cand #t)
                          (set! re-wl (cons cand re-wl)))
                        (chk (cdr ps)))))))
              over-del)
            ;; Monotone re-derivation restricted strictly to `over-del`.
            (let rbfs ((q re-wl :- :list))
              (unless (null? q)
                (let* ((u (car q))
                       (ns (or (hash-get adj u) '())))
                  (let rpush ((xs ns :- :list) (nq (cdr q) :- :list))
                    (if (null? xs)
                      (rbfs nq)
                      (let ((v (car xs)))
                        (if (and (hash-get over-del v) (not (hash-get live v)))
                          (begin
                            (hash-put! live v #t)
                            (rpush (cdr xs) (cons v nq)))
                          (rpush (cdr xs) nq))))))))
            (let ((lost '()))
              (hash-for-each
                (lambda (cand _v)
                  (unless (hash-get live cand)
                    (set! lost (cons cand lost))))
                over-del)
              (values lost (%ht-keys live) 'dred)))
          ;; Adaptive C9b Batch LFP fallback (`2*|A| + c >= |E|` or no `prev-live` cache).
          (let ((live (%batch-lfp-reach remaining-base-seeds adj))
                (lost '()))
            (hash-for-each
              (lambda (cand _v)
                (unless (hash-get live cand)
                  (set! lost (cons cand lost))))
              over-del)
            (values lost (%ht-keys live) 'batch-lfp)))))))

(def (%invalidate-facts-core! (reg : continuation-registry)
                              (retracted-roots : :list)
                              (auto-abort? : :boolean)
                              (remaining-base-seeds : :list)
                              (deriv-edges : :list)
                              (prev-live : :list)
                              (return-immune-ids? : :boolean))
  (if (null? retracted-roots)
    (values '() (if return-immune-ids? '() (registry-live-count reg)) 'noop)
    (using (r reg :- continuation-registry)
      (let-values (((lost _live mode)
                    (dred-compute-retraction-closure
                      retracted-roots remaining-base-seeds deriv-edges prev-live)))
        (if (eq? mode 'dred)
          (fx-counter-add! r.stat-dred-inc 1)
          (fx-counter-add! r.stat-dred-batch 1))
        (if (null? lost)
          (values '() (if return-immune-ids? '() (registry-live-count reg)) mode)
          (let* ((live-before (fx-counter-ref r.stat-live))
                 (new-kt      (%publish-retract-log! r lost))
                 ;; Exact `O(|lost| + |cone(lost)| + |opaque|)` inverted lookup (`REQ-ANIP-4`)!
                 (candidates  (watch-index-collect-candidates r.watch-idx lost))
                 (aff-ids     (and return-immune-ids? (make-hash-table-eq)))
                 (decisions   '())
                 (aff-count   0))
            (for-each
              (lambda (item)
                (let* ((e (:- item parked-cont-entry))
                       (d (parked-cont-entry-demand e)))
                  (when (and (%entry-live? e)
                             (fx< (parked-cont-entry-park-kt e) new-kt))
                    (let ((pmin (frame-demand-pmin d lost)))
                      (when pmin
                        (let* ((pm      (:- pmin :fixnum))
                               (fl      (frame-demand-descriptor-barrier-floor d))
                               (marked? (if ((parked-cont-entry-invalidate-fn e)) #t #f))
                               (wfn     (parked-cont-entry-wake-fn e))
                               ;; Claim single-winner CAS BEFORE optional `abort-fn` (which unregisters).
                               (won-wk? (and marked?
                                             (procedure? wfn)
                                             (fx= (fx-counter-cas! (parked-cont-entry-wake-cell e) 0 1) 0)))
                               (action  (%classify-action pm fl (parked-cont-entry-rewinds-used e)
                                                          (parked-cont-entry-max-rewinds e)))
                               (ab?     (and auto-abort?
                                             (eq? action 'rewind-to)
                                             (if ((parked-cont-entry-abort-fn e)) #t #f)))
                               (dec     (%build-decision e action pm fl marked? ab?
                                                         (frame-demand-descriptor-opaque-top? d))))
                          (cond
                           ((eq? action 'escalate-unresolved) (fx-counter-add! r.stat-escalations 1))
                           ((eq? action 'rewind-budget-exhausted) (fx-counter-add! r.stat-budget-exhausted 1)))
                          (when marked? (fx-counter-add! r.stat-invalidations 1))
                          (when ab?
                            (fx-counter-add! r.stat-auto-aborts 1)
                            (registry-unregister! reg (parked-cont-entry-id e)))
                          (when won-wk?
                            (fx-counter-add! r.stat-wakes-sent 1)
                            ((:- wfn :procedure) dec))
                          (when aff-ids
                            (hash-put! aff-ids (parked-cont-entry-id e) #t))
                          (set! aff-count (fx+ aff-count 1))
                          (set! decisions (cons dec decisions))))))))
              candidates)
            (let ((immune
                   (if return-immune-ids?
                     (let ((ids '()))
                       (for-each
                         (lambda (item)
                           (let ((eid (parked-cont-entry-id (:- item parked-cont-entry))))
                             (unless (hash-key? aff-ids eid)
                               (set! ids (cons eid ids)))))
                         (%snapshot-live-entries reg))
                       (reverse ids))
                     (fxmax 0 (fx- live-before aff-count)))))
              (values (reverse decisions) immune mode))))))))

;;; Strict `O(|lost| + |cone(lost)| + |opaque|)` push invalidation (`REQ-ANIP-4`).
;;; Returns `(values decisions immune-count mode)` without scanning immune actors.
(def (registry-invalidate-facts-fast! (reg : continuation-registry)
                                      (retracted-roots : :list)
                                      (auto-abort? : :boolean := #f)
                                      (remaining-base-seeds : :list := '())
                                      (deriv-edges : :list := '())
                                      (prev-live : :list := '()))
  (%invalidate-facts-core! reg retracted-roots auto-abort?
                           remaining-base-seeds deriv-edges prev-live #f))

;;; Surgical multi-branch invalidation over `retracted-roots` (backwards-compatible
;;; signature; pass `return-immune-ids? = #f` or call `registry-invalidate-facts-fast!`
;;; on hot paths to avoid scanning immune IDs at N = 100k..1M).
(def (registry-invalidate-facts! (reg : continuation-registry)
                                 (retracted-roots : :list)
                                 (auto-abort? : :boolean := #f)
                                 (remaining-base-seeds : :list := '())
                                 (deriv-edges : :list := '())
                                 (prev-live : :list := '())
                                 (return-immune-ids? : :boolean := #t))
  (%invalidate-facts-core! reg retracted-roots auto-abort?
                           remaining-base-seeds deriv-edges prev-live return-immune-ids?))

(def (registry-stats (reg : continuation-registry))
  (using (r reg :- continuation-registry)
    (let ((mp (registry-min-parked-epoch reg)))
      `((live_count . ,(registry-live-count reg))
        (pinned_count . ,(fx-counter-ref r.stat-pinned))
        (watch_only_count . ,(fx-counter-ref r.stat-watch-only))
        (kt_epoch . ,(fx-counter-ref r.kt-clock))
        (min_parked_epoch . ,mp)
        (watch_keys_count . ,(watch-index-key-count r.watch-idx))
        (watch_opaque_count . ,(watch-index-opaque-count r.watch-idx))
        (wakes_sent_total . ,(fx-counter-ref r.stat-wakes-sent))
        (epoch_detaches_total . ,(fx-counter-ref r.stat-epoch-detaches))
        (registered_total . ,(fx-counter-ref r.stat-registered))
        (unregistered_total . ,(fx-counter-ref r.stat-unregistered))
        (invalidations_total . ,(fx-counter-ref r.stat-invalidations))
        (escalations_total . ,(fx-counter-ref r.stat-escalations))
        (budget_exhausted_total . ,(fx-counter-ref r.stat-budget-exhausted))
        (auto_aborts_total . ,(fx-counter-ref r.stat-auto-aborts))
        (dred_incremental_runs . ,(fx-counter-ref r.stat-dred-inc))
        (dred_batch_fallbacks . ,(fx-counter-ref r.stat-dred-batch))))))
