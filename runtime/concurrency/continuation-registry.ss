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

(import "./atomic.ss"
        "./continuation-core.ss")

(export +REGISTRY-SHARDS+
        (struct-out parked-cont-entry)
        (struct-out invalidation-decision)
        (struct-out continuation-registry)
        make-parked-continuation-registry
        registry-kt-epoch
        registry-live-count
        registry-register!
        registry-unregister!
        registry-prune-settled!
        registry-min-parked-epoch
        registry-qsbr-reclaimable?
        registry-export-ascent-edb
        registry-frontier-closed?
        dred-compute-retraction-closure
        registry-invalidate-facts!
        registry-stats)

(def +REGISTRY-SHARDS+ 16)
(def +RETRACT-LOG-CAP+ 256)

(defstruct parked-cont-entry
  ((id           : :fixnum)
   branch-id
   (epoch        : :fixnum)                  ;; 44-bit pinned QSBR epoch
   (park-kt      : :fixnum)                  ;; bi-temporal knowledge-time snapshot at capture
   (demand       : frame-demand-descriptor)
   (rewinds-used : :fixnum)
   (max-rewinds  : :fixnum)
   (state-fn     : :procedure)               ;; () -> fixnum state (0..3)
   (invalidate-fn : :procedure)              ;; () -> boolean (atomic 60-bit CAS dirty=1)
   (abort-fn     : :procedure))              ;; () -> boolean (atomic LIFO resource drop)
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
   next-id
   kt-clock
   (log-mu            : :mutex)
   (retract-log-box   : :box)      ;; list of `(kt . retracted-keys-list)` newest-first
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
        (tbls (make-vector +REGISTRY-SHARDS+ #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i +REGISTRY-SHARDS+)
        (vector-set! mus i (make-mutex 'kont-cont-reg-shard))
        (vector-set! tbls i (make-hash-table-eq))
        (lp (fx+ i 1))))
    (make-continuation-registry
      mus tbls
      (make-fx-counter 1)
      (make-fx-counter 0)
      (make-mutex 'kont-cont-reg-log)
      (box '())
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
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

(def (%record-retract-log! (r : continuation-registry) (kt : :fixnum) (keys : :list)) => :void
  (using (rg r :- continuation-registry)
    (mutex-lock! rg.log-mu)
    (let* ((cur (:- (unbox rg.retract-log-box) :list))
           (upd (cons (cons kt keys) cur)))
      (set-box! rg.retract-log-box
        (if (fx> (length upd) +RETRACT-LOG-CAP+)
          (let take-lp ((xs upd :- :list) (n +RETRACT-LOG-CAP+ :- :fixnum) (acc '() :- :list))
            => :list
            (if (or (null? xs) (fx<= n 0))
              (reverse acc)
              (take-lp (cdr xs) (fx- n 1) (cons (car xs) acc))))
          upd)))
    (mutex-unlock! rg.log-mu))
  (void))

;; Collect all retracted fact keys committed strictly AFTER `capture-kt`.
;; Closes the concurrent capture-vs-retraction registration race (`kt` snapshot!).
(def (%retracts-since (r : continuation-registry) (capture-kt : :fixnum)) => :list
  (using (rg r :- continuation-registry)
    (mutex-lock! rg.log-mu)
    (let ((log (:- (unbox rg.retract-log-box) :list)))
      (mutex-unlock! rg.log-mu)
      (let lp ((xs log :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          acc
          (let* ((ev (car xs))
                 (ekt (:- (car ev) :fixnum)))
            (if (fx<= ekt capture-kt)
              acc
              (lp (cdr xs) (append (:- (cdr ev) :list) acc)))))))))

;;; Register a parked delimited continuation carrying its pinned 44-bit QSBR
;;; `epoch` and immutable `frame-demand-descriptor`.
;;; If `capture-kt` is earlier than the registry's current `kt-clock`, any
;;; retraction in `(capture-kt .. now]` intersecting `demand` (or any retraction
;;; when `opaque-top? = #t`) atomically marks the continuation dirty immediately!
(def (registry-register! (reg : continuation-registry)
                         branch-id
                         (epoch : :fixnum)
                         (demand : frame-demand-descriptor)
                         (state-fn : :procedure)
                         (invalidate-fn : :procedure)
                         (abort-fn : :procedure)
                         (rewinds-used : :fixnum := 0)
                         (max-rewinds : :fixnum := 3)
                         (capture-kt : :fixnum := -1))
  => parked-cont-entry
  (using (r reg :- continuation-registry)
    (let* ((id     (fx-counter-add! r.next-id 1))
           (eff-kt (if (fx>= capture-kt 0) capture-kt (fx-counter-ref r.kt-clock)))
           (entry  (make-parked-cont-entry
                     id branch-id (fxand (fxmax 0 epoch) +CONT-EPOCH-MASK+)
                     eff-kt demand (fxmax 0 rewinds-used) (fxmax 0 max-rewinds)
                     state-fn invalidate-fn abort-fn))
           (si     (%shard-idx id))
           (mu     (:- (vector-ref r.shard-mus si) :mutex))
           (tbl    (vector-ref r.shard-tbls si)))
      (mutex-lock! mu)
      (hash-put! tbl id entry)
      (mutex-unlock! mu)
      (fx-counter-add! r.stat-registered 1)
      ;; Catch up if a retraction committed after `eff-kt` and before insertion.
      (let ((late-keys (%retracts-since r eff-kt)))
        (when (and (pair? late-keys) (frame-demand-pmin demand late-keys))
          (when (invalidate-fn)
            (fx-counter-add! r.stat-invalidations 1))))
      entry)))

(def (registry-unregister! (reg : continuation-registry) (id : :fixnum)) => :boolean
  (using (r reg :- continuation-registry)
    (let* ((si  (%shard-idx id))
           (mu  (:- (vector-ref r.shard-mus si) :mutex))
           (tbl (vector-ref r.shard-tbls si)))
      (mutex-lock! mu)
      (let ((had? (hash-key? tbl id)))
        (when had? (hash-remove! tbl id))
        (mutex-unlock! mu)
        (when had? (fx-counter-add! r.stat-unregistered 1))
        (and had? #t)))))

;; Remove already-settled (`RESUMED` / `ABORTED`) entries across all 16 shards.
(def (registry-prune-settled! (reg : continuation-registry)) => :fixnum
  (using (r reg :- continuation-registry)
    (let lp ((i 0 :- :fixnum) (pruned 0 :- :fixnum))
      => :fixnum
      (if (fx>= i +REGISTRY-SHARDS+)
        pruned
        (let ((mu  (:- (vector-ref r.shard-mus i) :mutex))
              (tbl (vector-ref r.shard-tbls i))
              (dead '()))
          (mutex-lock! mu)
          (hash-for-each
            (lambda (id e)
              (unless (%entry-live? (:- e parked-cont-entry))
                (set! dead (cons id dead))))
            tbl)
          (for-each (lambda (id) (hash-remove! tbl id)) dead)
          (mutex-unlock! mu)
          (let ((nd (length dead)))
            (when (fx> nd 0) (fx-counter-add! r.stat-unregistered nd))
            (lp (fx+ i 1) (fx+ pruned nd))))))))

(def (%snapshot-live-entries (reg : continuation-registry)) => :list
  (using (r reg :- continuation-registry)
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= i +REGISTRY-SHARDS+)
        acc
        (let ((mu  (:- (vector-ref r.shard-mus i) :mutex))
              (tbl (vector-ref r.shard-tbls i))
              (local '()))
          (mutex-lock! mu)
          (hash-for-each
            (lambda (_id e)
              (let ((pe (:- e parked-cont-entry)))
                (when (%entry-live? pe)
                  (set! local (cons pe local)))))
            tbl)
          (mutex-unlock! mu)
          (lp (fx+ i 1) (append local acc)))))))

(def (registry-live-count (reg : continuation-registry)) => :fixnum
  (length (%snapshot-live-entries reg)))

;;; Exact minimum pinned 44-bit QSBR epoch across all live (`PENDING`/`CLONING`)
;;; parked continuations, or `#f` if no continuations are currently parked.
(def (registry-min-parked-epoch (reg : continuation-registry))
  (let lp ((es (%snapshot-live-entries reg) :- :list) (mn #f))
    (if (null? es)
      mn
      (let ((ep (parked-cont-entry-epoch (:- (car es) parked-cont-entry))))
        (lp (cdr es) (if mn (fxmin (:- mn :fixnum) ep) ep))))))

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
      ;; Phase 1 (Over-delete reachability from `retracted-roots`) to size `|A|`.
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

;;; Surgical multi-branch invalidation over `retracted-roots`:
;;;   1. Advances monotonic bi-temporal `kt-clock` & appends retraction log.
;;;   2. Computes cycle-safe closure via adaptive DRed / batch LFP when `deriv-edges` given.
;;;   3. Atomically marks `dirty = 1` via 60-bit inline atomic CAS ONLY on live parked
;;;      continuations parked BEFORE `new-kt` whose `cone` intersects `lost-facts`
;;;      (immune siblings stay completely untouched with `dirty = 0`!).
;;;   4. Computes exact `p_min`, checks `unified-barrier-floor(sse, tool-floor)`
;;;      and `rewinds-used < max-rewinds`, computes QSA `(complete-blocks, tail-tokens)`,
;;;      and optionally auto-aborts `'rewind-to` entries (`auto-abort? = #t`).
(def (registry-invalidate-facts! (reg : continuation-registry)
                                 (retracted-roots : :list)
                                 (auto-abort? : :boolean := #f)
                                 (remaining-base-seeds : :list := '())
                                 (deriv-edges : :list := '())
                                 (prev-live : :list := '()))
  (if (null? retracted-roots)
    (values '() '() 'noop)
    (using (r reg :- continuation-registry)
      (let-values (((lost _live mode)
                    (dred-compute-retraction-closure
                      retracted-roots remaining-base-seeds deriv-edges prev-live)))
        (if (eq? mode 'dred)
          (fx-counter-add! r.stat-dred-inc 1)
          (fx-counter-add! r.stat-dred-batch 1))
        (if (null? lost)
          (values '() '() mode)
          (let ((new-kt (fx+ (fx-counter-add! r.kt-clock 1) 1))
                (decisions '())
                (immune-ids '()))
            (%record-retract-log! r new-kt lost)
            (for-each
              (lambda (item)
                (let* ((e (:- item parked-cont-entry))
                       (d (parked-cont-entry-demand e)))
                  (if (fx>= (parked-cont-entry-park-kt e) new-kt)
                    (set! immune-ids (cons (parked-cont-entry-id e) immune-ids))
                    (let ((pmin (frame-demand-pmin d lost)))
                      (if (not pmin)
                        (set! immune-ids (cons (parked-cont-entry-id e) immune-ids))
                        (let* ((pm (:- pmin :fixnum))
                               (fl (frame-demand-descriptor-barrier-floor d))
                               (marked? (if ((parked-cont-entry-invalidate-fn e)) #t #f))
                               (action
                                (cond
                                 ((fx< pm fl)
                                  (fx-counter-add! r.stat-escalations 1)
                                  'escalate-unresolved)
                                 ((fx>= (parked-cont-entry-rewinds-used e)
                                        (parked-cont-entry-max-rewinds e))
                                  (fx-counter-add! r.stat-budget-exhausted 1)
                                  'rewind-budget-exhausted)
                                 (else 'rewind-to)))
                               (ab? (and auto-abort?
                                         (eq? action 'rewind-to)
                                         (if ((parked-cont-entry-abort-fn e)) #t #f))))
                          (when marked? (fx-counter-add! r.stat-invalidations 1))
                          (when ab?
                            (fx-counter-add! r.stat-auto-aborts 1)
                            (registry-unregister! reg (parked-cont-entry-id e)))
                          (set! decisions
                                (cons (make-invalidation-decision
                                        (parked-cont-entry-id e)
                                        (parked-cont-entry-branch-id e)
                                        action
                                        pm
                                        fl
                                        (qsa-rewind-complete-blocks pm)
                                        (qsa-rewind-tail-tokens pm)
                                        marked?
                                        ab?
                                        (frame-demand-descriptor-opaque-top? d))
                                      decisions))))))))
              (%snapshot-live-entries reg))
            (values (reverse decisions) (reverse immune-ids) mode)))))))

(def (registry-stats (reg : continuation-registry))
  (using (r reg :- continuation-registry)
    (let ((mp (registry-min-parked-epoch reg)))
      `((live_count . ,(registry-live-count reg))
        (kt_epoch . ,(fx-counter-ref r.kt-clock))
        (min_parked_epoch . ,mp)
        (registered_total . ,(fx-counter-ref r.stat-registered))
        (unregistered_total . ,(fx-counter-ref r.stat-unregistered))
        (invalidations_total . ,(fx-counter-ref r.stat-invalidations))
        (escalations_total . ,(fx-counter-ref r.stat-escalations))
        (budget_exhausted_total . ,(fx-counter-ref r.stat-budget-exhausted))
        (auto_aborts_total . ,(fx-counter-ref r.stat-auto-aborts))
        (dred_incremental_runs . ,(fx-counter-ref r.stat-dred-inc))
        (dred_batch_fallbacks . ,(fx-counter-ref r.stat-dred-batch))))))
