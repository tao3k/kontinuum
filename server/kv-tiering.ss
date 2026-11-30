;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase M1 (ADR-0010):
;;;   Two-Tier HBM<->Host DRAM Cold-KV Offload/Restore & Joint Prefill/Decode
;;;   Slab Admission Control.
;;;
;;; Formal grounding:
;;;   - Quint Spec #17 (`kv_tiering_closed_loop_itl.qnt`, 7 adversarial mutants)
;;;   - Lean 4 Theorems 57 (`two_tier_kv_conservation_and_0ulp_roundtrip`) &
;;;     58 (`joint_slab_admission_no_oom_and_progress`).
;;;
;;; Guarantees:
;;;   1. Strict GPU-quiescent offload (`inflight_engine_slots == 0` at Step 1 /
;;;      pre-wave boundaries in `scheduler-loop!`).
;;;   2. Mandatory `c-kont-radix-release` before `c-kont-seq-offload-to-dram`
;;;      on session entries so block-0 refcounts never leak in HBM.
;;;   3. Immediate `c-kont-offload-seq-destroy` on transparent DRAM->HBM restore
;;;      so Host DRAM never leaks (`hbm_live == 0 && dram_live == 0` on drain).
;;;   4. Joint Prefill/Decode slab admission backpressure under tight `arena_blocks`
;;;      preventing concurrent OOM storms while guaranteeing single-request progress.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/sync/channel
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/serve-types)

(export reset-kv-tiering-stats!
        start-kv-prefetch-worker!
        kv-tiering-hint-prefetch!
        drive-async-prefetches!
        kv-tiering-dram-cap
        offload-pinned-entry!
        offload-cold-kv-for-headroom!
        restore-pinned-entry-to-hbm!
        admit-headroom-check!
        kv-tiering-metrics)

(def *kv-offload-events*     (make-atomic-fxbox 0))
(def *kv-restore-events*     (make-atomic-fxbox 0))
(def *kv-dram-evictions*     (make-atomic-fxbox 0))
(def *kv-admission-defers*   (make-atomic-fxbox 0))
(def *kv-offload-ms-total*   0.0)
(def *kv-restore-ms-total*   0.0)

;; Phase N2 + O1 (Quint Specs #18--#19 & Lean Thms 61--64): True-SMP Disjoint-Slab Cost-Gated Async Prefetch.
(def *kv-pf-chan*            #f)
(def *kv-pf-hint-mu*         (make-mutex 'kv-pf-hints))
(def *kv-pf-hints*           '())
(def *kv-pf-started*         (make-atomic-fxbox 0))
(def *kv-pf-commits*         (make-atomic-fxbox 0))
(def *kv-pf-zero-stall-hits* (make-atomic-fxbox 0))
(def *kv-pf-partial-waits*   (make-atomic-fxbox 0))
(def *kv-pf-hint-count*      (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-victim* (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-heavy*  (make-atomic-fxbox 0))
(def *kv-pf-cost-bypasses-fast* (make-atomic-fxbox 0))
(def *kv-pf-bg-copy-ms*      0.0)
(def *kv-copy-ms-per-blk*    0.03)
(def *kv-copy-rate-samples*  0)
(def *kv-pf-bg-mu*           (make-mutex 'kv-pf-bg-ms))

(def (kv-prefetch-gate-mode)
  => :string
  (let ((v (getenv "KONTINUUM_KV_PREFETCH_GATE" #f)))
    (cond
     ((and v (or (string=? v "always") (string=? v "blind"))) "always")
     ((and v (or (string=? v "hint") (string=? v "hint-only"))) "hint")
     (else "cost"))))

(def (current-copy-ms-per-blk)
  => :flonum
  (mutex-lock! *kv-pf-bg-mu*)
  (let ((v *kv-copy-ms-per-blk*))
    (mutex-unlock! *kv-pf-bg-mu*)
    v))

;; Phase O1 (Lean Thm 64 & Quint #19): bounded 70/30 EWMA copy-rate estimator in [0.004, 2.0] ms/slab.
(def (record-copy-rate-obs! (nblks : :fixnum) (dt-ms : :flonum))
  => :void
  (when (and (fx> nblks 0) (fl> dt-ms 0.05) (fl< dt-ms 10000.0))
    (let* ((raw (fl/ dt-ms (fixnum->flonum nblks)))
           (clamped (flmax 0.004 (flmin 2.0 raw))))
      (mutex-lock! *kv-pf-bg-mu*)
      (set! *kv-copy-ms-per-blk*
            (if (fx= *kv-copy-rate-samples* 0)
              clamped
              (flmax 0.004 (flmin 2.0 (fl+ (fl* 0.70 *kv-copy-ms-per-blk*) (fl* 0.30 clamped))))))
      (set! *kv-copy-rate-samples* (fx+ *kv-copy-rate-samples* 1))
      (mutex-unlock! *kv-pf-bg-mu*)))
  (void))

(def (kv-async-prefetch-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_ASYNC_PREFETCH" #f)))
    (and (kv-tiering-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (start-kv-prefetch-worker!)
  => :void
  (unless *kv-pf-chan*
    (let ((ch (make-channel 256)))
      (set! *kv-pf-chan* ch)
      (spawn
        (lambda ()
          (let loop ()
            (let ((msg (channel-get ch)))
              (when (vector? msg)
                (let* ((ps (:- (vector-ref msg 0) pinned-session))
                       (dst-seq (vector-ref msg 1))
                       (off (vector-ref msg 2))
                       (nblks (c-kont-offload-seq-block-count off))
                       (t0 (now-s))
                       (rc (c-kont-seq-copy-dram-into-reserved dst-seq off))
                       (dt (* (- (now-s) t0) 1000.0)))
                  (mutex-lock! *kv-pf-bg-mu*)
                  (set! *kv-pf-bg-copy-ms* (+ *kv-pf-bg-copy-ms* dt))
                  (mutex-unlock! *kv-pf-bg-mu*)
                  ;; Note: do NOT feed GPU-contended background copy time into `*kv-copy-ms-per-blk*`;
                  ;; doing so on unified-memory GPUs inflates quiescent `T_sync_copy` estimates 3x
                  ;; and creates a positive feedback loop into `by-heavy?` deferrals.
                  (using (p ps :- pinned-session)
                    (mutex-lock! p.pf-mu)
                    (atomic-fxbox-set! p.pf-state (if (fx= rc 1) 2 3) (memory-order release))
                    (condition-variable-broadcast! p.pf-cv)
                    (mutex-unlock! p.pf-mu))))
              (loop)))))))
  (void))

;; Thread-safe hint posted by HTTP worker threads BEFORE BPE tokenization finishes,
;; waking the scheduler so Stage-1 slab reserve + Stage-2 SMP copy overlap tokenization & GPU!
;; Carries optional `producer-key` so stale-ProducerDigest DRAM entries are never prefetched.
(def (kv-tiering-hint-prefetch! (st : server-state) (sid :? :string) (spine-hash :? :integer)
                                (producer-key :? :string := #f))
  => :void
  (when (and (kv-async-prefetch-enabled?) *kv-pf-chan*
             (or (and (string? sid) (fx> (string-length sid) 0))
                 (and (integer? spine-hash) (> spine-hash 0))))
    (mutex-lock! *kv-pf-hint-mu*)
    (when (fx< (length *kv-pf-hints*) 64)
      (set! *kv-pf-hints* (cons (vector sid spine-hash producer-key) *kv-pf-hints*)))
    (mutex-unlock! *kv-pf-hint-mu*)
    (atomic-fxbox-fetch-add! *kv-pf-hint-count* 1 (memory-order relaxed))
    (using (s st :- server-state)
      (mutex-lock! s.q-mutex)
      (condition-variable-signal! s.q-cv)
      (mutex-unlock! s.q-mutex)))
  (void))

(def (reset-kv-tiering-stats!)
  => :void
  (atomic-fxbox-set! *kv-offload-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-restore-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-dram-evictions* 0 (memory-order release))
  (atomic-fxbox-set! *kv-admission-defers* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-started* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-commits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-zero-stall-hits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-partial-waits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-hint-count* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-defers-victim* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-defers-heavy* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-bypasses-fast* 0 (memory-order release))
  (set! *kv-offload-ms-total* 0.0)
  (set! *kv-restore-ms-total* 0.0)
  (mutex-lock! *kv-pf-bg-mu*)
  (set! *kv-pf-bg-copy-ms* 0.0)
  (set! *kv-copy-ms-per-blk* 0.03)
  (set! *kv-copy-rate-samples* 0)
  (mutex-unlock! *kv-pf-bg-mu*)
  (void))

(def (kv-tiering-dram-cap (st : server-state))
  => :fixnum
  (using (s st :- server-state)
    (let ((env-cap (env-int "KONTINUUM_KV_DRAM_MAX_BLOCKS" 0)))
      (if (fx> env-cap 0)
        env-cap
        (fxmax 4096 (fx* 4 s.arena-blocks))))))

(def (kv-tiering-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_OFFLOAD" #f)))
    (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off"))))))

;; Sort `(kind key ps last-access-ms)` candidate tuples ascending by `last-access-ms` (LRU).
(def (sort-lru-candidates (xs : :list))
  => :list
  (let lp ((rest xs :- :list) (acc '() :- :list))
    => :list
    (if (null? rest)
      acc
      (let* ((it (car rest))
             (ts (vector-ref it 3)))
        (lp (cdr rest)
            (let ins ((ys acc :- :list))
              => :list
              (if (or (null? ys) (<= ts (vector-ref (car ys) 3)))
                (cons it ys)
                (cons (car ys) (ins (cdr ys))))))))))

;; Evict oldest Host DRAM-resident cached entries when `dram_live_blocks + need > cap`.
(def (evict-dram-for-cap! (st : server-state) (need-blks : :fixnum))
  => :void
  (using (s st :- server-state)
    (let ((cap (kv-tiering-dram-cap s)))
      (when (fx> (fx+ (c-kont-arena-dram-live-blocks s.arena) need-blks) cap)
        (let ((cands '()))
          (hash-for-each
            (lambda (sid (ps :- pinned-session))
              (when (and (not ps.seq) ps.offload
                         (fx= (atomic-fxbox-ref ps.pf-state (memory-order acquire)) 0))
                (set! cands (cons (vector 'session sid ps ps.last-access-ms) cands))))
            s.session-seqs)
          (hash-for-each
            (lambda (sh (ps :- pinned-session))
              (when (and (not ps.seq) ps.offload
                         (fx= (atomic-fxbox-ref ps.pf-state (memory-order acquire)) 0))
                (set! cands (cons (vector 'spine sh ps ps.last-access-ms) cands))))
            s.spine-seqs)
          (let evlp ((xs (sort-lru-candidates cands) :- :list))
            (when (and (pair? xs)
                       (fx> (fx+ (c-kont-arena-dram-live-blocks s.arena) need-blks) cap))
              (let* ((it (car xs))
                     (kind (vector-ref it 0))
                     (key (vector-ref it 1))
                     (ps (vector-ref it 2)))
                (release-pinned-entry! s ps (eq? kind 'session))
                (if (eq? kind 'session)
                  (hash-remove! s.session-seqs key)
                  (hash-remove! s.spine-seqs key))
                (atomic-fxbox-fetch-add! *kv-dram-evictions* 1 (memory-order relaxed)))
              (evlp (cdr xs)))))))))

;; Offload one HBM-resident `pinned-session` to Host DRAM (GPU-quiescent, radix-safe).
;; Returns offloaded block count (> 0 on success, 0 if skipped/failed).
(def (offload-pinned-entry! (st : server-state) (entry : pinned-session) (is-session? : :boolean))
  => :fixnum
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (if (not ps.seq)
      0
      (let ((nblks (c-kont-seq-block-count ps.seq)))
        (if (fx<= nblks 0)
          0
          (begin
            (evict-dram-for-cap! s nblks)
            (let ((t0 (now-s)))
              ;; Mandatory radix root refcount release BEFORE freeing HBM blocks (Quint Spec #17).
              (when is-session?
                (c-kont-radix-release s.radix ps.phash))
              (let ((off (c-kont-seq-offload-to-dram ps.seq)))
                (if off
                  (let ((dt (* (- (now-s) t0) 1000.0)))
                    (set! ps.seq #f)
                    (set! ps.offload off)
                    (set! ps.block-count nblks)
                    (set! *kv-offload-ms-total* (+ *kv-offload-ms-total* dt))
                    (record-copy-rate-obs! nblks dt)
                    (atomic-fxbox-fetch-add! *kv-offload-events* 1 (memory-order relaxed))
                    nblks)
                  (begin
                    ;; Offload malloc failure fallback: re-pin radix block 0 so state stays consistent.
                    (when is-session?
                      (let ((bid0 (c-kont-seq-block-at ps.seq 0)))
                        (when (fx>= bid0 0)
                          (let ((now (now-ms)))
                            (c-kont-radix-insert s.radix ps.phash bid0 now)
                            (when (> ps.expire-ms now)
                              (c-kont-radix-pin-ttl s.radix ps.phash now (- ps.expire-ms now)))))))
                    0))))))))))

;; Pressure-driven GPU-quiescent LRU offload across BOTH `s.session-seqs` and `s.spine-seqs`
;; until at least `need-free` HBM slabs are available (or no HBM-resident caches remain).
;; When `KONTINUUM_KV_OFFLOAD=0`, falls back to hard LRU eviction (useful for ablation).
(def (offload-cold-kv-for-headroom! (st : server-state) (need-free : :fixnum))
  => :fixnum
  (using (s st :- server-state)
    (let* ((live0 (c-kont-arena-live-blocks s.arena))
           (free0 (fxmax 0 (fx- s.arena-blocks live0))))
      (if (fx>= free0 need-free)
        0
        (let ((cands '())
              (offload-on? (kv-tiering-enabled?))
              (moved 0))
          (hash-for-each
            (lambda (sid (ps :- pinned-session))
              (when ps.seq
                (set! cands (cons (vector 'session sid ps ps.last-access-ms) cands))))
            s.session-seqs)
          (hash-for-each
            (lambda (sh (ps :- pinned-session))
              (when ps.seq
                (set! cands (cons (vector 'spine sh ps ps.last-access-ms) cands))))
            s.spine-seqs)
          (let lp ((xs (sort-lru-candidates cands) :- :list))
            (when (and (pair? xs)
                       (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) need-free))
              (let* ((it (car xs))
                     (kind (vector-ref it 0))
                     (key (vector-ref it 1))
                     (ps (vector-ref it 2))
                     (is-sess? (eq? kind 'session)))
                (if offload-on?
                  (set! moved (fx+ moved (offload-pinned-entry! s ps is-sess?)))
                  (begin
                    (set! moved (fx+ moved (pinned-session-block-count ps)))
                    (release-pinned-entry! s ps is-sess?)
                    (if is-sess?
                      (hash-remove! s.session-seqs key)
                      (hash-remove! s.spine-seqs key)))))
              (lp (cdr xs))))
          ;; Secondary safety reclamation: if HBM is still short after offloading all `ps.seq`,
          ;; drop any already-completed (`pf-state == 2`) unclaimed speculative `pf-seq`
          ;; (keeping its intact DRAM `ps.offload` copy for safe synchronous/next restore).
          (when (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) need-free)
            (let ((reclaim-ready!
                   (lambda (tbl)
                     (hash-for-each
                       (lambda (_k (ps :- pinned-session))
                         (when (and (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) need-free)
                                    (not ps.seq) ps.pf-seq
                                    (fx= (atomic-fxbox-ref ps.pf-state (memory-order acquire)) 2))
                           (set! moved (fx+ moved (c-kont-seq-block-count ps.pf-seq)))
                           (c-kont-seq-release-all ps.pf-seq)
                           (set! ps.pf-seq #f)
                           (atomic-fxbox-set! ps.pf-state 0 (memory-order release))))
                       tbl))))
              (reclaim-ready! s.session-seqs)
              (reclaim-ready! s.spine-seqs)))
          moved)))))

;; Stage 3 O(1) Commit of a finished async prefetch (destroys DRAM copy & re-pins radix).
(def (commit-ready-prefetch! (st : server-state) (entry : pinned-session)
                             (is-session? : :boolean) (now : :integer))
  => :boolean
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((pstate (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
      (cond
       ((and (fx= pstate 2) ps.pf-seq)
        (let ((restored ps.pf-seq)
              (need (c-kont-seq-block-count ps.pf-seq)))
          (set! ps.pf-seq #f)
          (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
          (when ps.offload
            (c-kont-offload-seq-destroy ps.offload)
            (set! ps.offload #f))
          (set! ps.seq restored)
          (set! ps.last-access-ms now)
          (set! ps.block-count need)
          (when is-session?
            (let ((bid0 (c-kont-seq-block-at restored 0)))
              (when (fx>= bid0 0)
                (c-kont-radix-insert s.radix ps.phash bid0 now)
                (when (> ps.expire-ms now)
                  (c-kont-radix-pin-ttl s.radix ps.phash now (- ps.expire-ms now))))))
          (atomic-fxbox-fetch-add! *kv-pf-commits* 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
          #t))
       ((fx= pstate 3)
        (when ps.pf-seq
          (c-kont-seq-release-all ps.pf-seq)
          (set! ps.pf-seq #f))
        (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
        #f)
       (else #f)))))

;; Stage 1 (Scheduler-Thread < 15 us): reserve disjoint HBM slabs & dispatch SMP copy worker!
(def (schedule-async-prefetch-for-entry! (st : server-state) (entry : pinned-session)
                                         (max-blks : :fixnum) (extra-reserve : :fixnum))
  => :boolean
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (if (not (and (kv-async-prefetch-enabled?) *kv-pf-chan*
                  (not ps.seq) ps.offload
                  (fx= (atomic-fxbox-ref ps.pf-state (memory-order acquire)) 0)))
      #f
      (let* ((need (c-kont-offload-seq-block-count ps.offload))
             (headroom (fx+ need extra-reserve 2)))
        (when (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) headroom)
          (offload-cold-kv-for-headroom! s headroom))
        (if (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) (fx+ need extra-reserve))
          #f
          (let ((res (c-kont-seq-reserve-for-restore s.arena ps.offload (fxmax max-blks need))))
            (if (not res)
              #f
              (begin
                (set! ps.pf-seq res)
                (atomic-fxbox-set! ps.pf-state 1 (memory-order release))
                (atomic-fxbox-fetch-add! *kv-pf-started* 1 (memory-order relaxed))
                (channel-put *kv-pf-chan* (vector ps res ps.offload))
                #t))))))))

;; Drain HTTP arrival prefetch hints & queued requests on the scheduler thread,
;; reserving disjoint HBM slabs and kicking background SMP copies to overlap active GPU waves!
(def (drive-async-prefetches! (st : server-state) (active : :list))
  => :void
  (when (and (kv-async-prefetch-enabled?) *kv-pf-chan*)
    (using (s st :- server-state)
      (let* ((tpb (fxmax 1 s.tokens-per-block))
             (max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2))
             (now (now-ms))
             (act-rem (let lp ((xs active :- :list) (acc 0 :- :fixnum))
                        => :fixnum
                        (if (null? xs)
                          acc
                          (lp (cdr xs) (fx+ acc (active-req-remaining-slabs s (car xs)))))))
             (hints (begin
                      (mutex-lock! *kv-pf-hint-mu*)
                      (let ((h (reverse *kv-pf-hints*)))
                        (set! *kv-pf-hints* '())
                        (mutex-unlock! *kv-pf-hint-mu*)
                        h))))
        (def (maybe-kick! sid sh prod-key)
          (when (and (string? sid) (fx> (string-length sid) 0))
            (let ((ps (hash-get s.session-seqs sid)))
              (when (and ps (< now (pinned-session-expire-ms ps))
                         (or (not prod-key)
                             (string=? (pinned-session-producer-key ps) prod-key)))
                (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                  (cond
                   ((fx= pst 0) (schedule-async-prefetch-for-entry! s ps max-blks act-rem))
                   ((fx= pst 3) (commit-ready-prefetch! s ps #t now)))))))
          (when (and (integer? sh) (> sh 0))
            (let ((ps (hash-get s.spine-seqs sh)))
              (when (and ps (< now (pinned-session-expire-ms ps))
                         (or (not prod-key)
                             (string=? (pinned-session-producer-key ps) prod-key)))
                (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                  (cond
                   ((fx= pst 0) (schedule-async-prefetch-for-entry! s ps max-blks act-rem))
                   ((fx= pst 3) (commit-ready-prefetch! s ps #f now))))))))
        (for-each (lambda (h) (maybe-kick! (vector-ref h 0) (vector-ref h 1) (vector-ref h 2))) hints)
        ;; Also look ahead into currently queued/deferred requests!
        (mutex-lock! s.q-mutex)
        (let ((pend s.pending-reqs))
          (mutex-unlock! s.q-mutex)
          (for-each
            (lambda ((r :- gen-req))
              (unless r.disable-sharing?
                (maybe-kick! r.session-id (if (> r.spine-hash 0) r.spine-hash #f) r.producer-key)))
            pend)))))
  (void))

;; Transparent lossless DRAM->HBM restore on session/spine resume (Lean Thms 57, 61--62).
;; Commits ready async prefetches in O(1) (0 ms copy stall), joins in-flight tail if copying,
;; or falls back to synchronous restore. Returns `(values ok? restored-from-dram? restore-ms)`.
(def (restore-pinned-entry-to-hbm! (st : server-state) (entry : pinned-session)
                                   (is-session? : :boolean) (max-blks : :fixnum)
                                   (now : :integer))
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((pstate (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
      (cond
       (ps.seq
        (set! ps.last-access-ms now)
        (values #t #f 0.0))
       ((fx= pstate 2)
        (let ((t0 (now-s)))
          (if (commit-ready-prefetch! s ps is-session? now)
            (let ((dt (* (- (now-s) t0) 1000.0)))
              (set! *kv-restore-ms-total* (+ *kv-restore-ms-total* dt))
              (atomic-fxbox-fetch-add! *kv-pf-zero-stall-hits* 1 (memory-order relaxed))
              (values #t #t dt))
            (values #f #f 0.0))))
       ((fx= pstate 1)
        (let* ((t0 (now-s))
               (fin (await-pinned-prefetch! ps)))
          (atomic-fxbox-fetch-add! *kv-pf-partial-waits* 1 (memory-order relaxed))
          (if (and (fx= fin 2) (commit-ready-prefetch! s ps is-session? now))
            (let ((dt (* (- (now-s) t0) 1000.0)))
              (set! *kv-restore-ms-total* (+ *kv-restore-ms-total* dt))
              (values #t #t dt))
            (begin
              (when ps.pf-seq (c-kont-seq-release-all ps.pf-seq) (set! ps.pf-seq #f))
              (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
              (values #f #f 0.0)))))
       (ps.offload
        (let ((need (c-kont-offload-seq-block-count ps.offload)))
          (offload-cold-kv-for-headroom! s (fx+ need 2))
          (let* ((t0 (now-s))
                 (restored (c-kont-seq-restore-from-dram s.arena ps.offload (fxmax max-blks need))))
            (if restored
              (let ((dt (* (- (now-s) t0) 1000.0)))
                ;; Mandatory DRAM cleanup immediately upon restore -> 0 leaked DRAM slabs!
                (c-kont-offload-seq-destroy ps.offload)
                (set! ps.offload #f)
                (set! ps.seq restored)
                (set! ps.last-access-ms now)
                (set! ps.block-count need)
                (when is-session?
                  (let ((bid0 (c-kont-seq-block-at restored 0)))
                    (when (fx>= bid0 0)
                      (c-kont-radix-insert s.radix ps.phash bid0 now)
                      (when (> ps.expire-ms now)
                        (c-kont-radix-pin-ttl s.radix ps.phash now (- ps.expire-ms now))))))
                (set! *kv-restore-ms-total* (+ *kv-restore-ms-total* dt))
                (record-copy-rate-obs! need dt)
                (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
                (values #t #t dt))
              (values #f #f 0.0)))))
       (else
        (values #f #f 0.0))))))

;; Estimate remaining unallocated HBM slabs needed by a currently active request.
(def (active-req-remaining-slabs (st : server-state) (req : gen-req))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (total-need (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (have (if r.seq (c-kont-seq-block-count r.seq) 0)))
      (fxmax 0 (fx- total-need have)))))

;; Estimate NEW HBM slabs required to admit `req` cleanly (crediting already-HBM-resident
;; COW-shared prefixes and active single-flight leader spines).
(def (req-estimated-hbm-need (st : server-state) (req : gen-req) (active : :list) (now : :integer))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (full-slabs (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (shared-hbm-toks 0))
      (unless r.disable-sharing?
        (let ((sess (and r.session-id (hash-get s.session-seqs r.session-id))))
          (when (and sess
                     (using (ps sess :- pinned-session)
                       (and (or ps.seq ps.pf-seq) (< now ps.expire-ms)
                            (string=? ps.producer-key r.producer-key))))
            (set! shared-hbm-toks
                  (fxmax shared-hbm-toks
                         (shared-prefix-len (pinned-session-pvec sess) r.pvec)))))
        (let ((gsp (lookup-longest-shared-prefix s r now)))
          (when (and gsp (or (pinned-session-seq gsp) (pinned-session-pf-seq gsp)))
            (set! shared-hbm-toks
                  (fxmax shared-hbm-toks
                         (shared-prefix-len (pinned-session-pvec gsp) r.pvec)))))
        ;; Credit in-flight active requests sharing the same C4 spine (single-flight followers).
        (when (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
          (for-each
            (lambda ((a :- gen-req))
              (when (and (not a.disable-sharing?)
                         (= a.spine-hash r.spine-hash)
                         (string=? a.producer-key r.producer-key))
                (set! shared-hbm-toks (fxmax shared-hbm-toks r.spine-tok-len))))
            active)))
      (let ((shared-blks (fxquotient shared-hbm-toks tpb)))
        (fxmax 2 (fx- full-slabs shared-blks))))))

;; Joint Prefill/Decode Slab Admission Gate (Lean Theorems 58, 61--65 & Quint Specs #17--#19):
;; Returns `'admit`, `'defer` (bounded backpressure or O1 cost-gated 1-wave async prefetch
;; overlap protecting streaming victims & heavy 12K+/PCIe restores), or `'oom`.
(def (admit-headroom-check! (st : server-state) (req : gen-req) (active : :list) (now : :integer)
                            (active-wave-ms 15.0) (itl-budget-ms 55.0))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (min-prompt-slabs (fxquotient (fx+ r.plen tpb) tpb)))
      (if (fx> min-prompt-slabs s.arena-blocks)
        'oom
        (let* ((act-rem (let lp ((xs active :- :list) (acc 0 :- :fixnum))
                          => :fixnum
                          (if (null? xs)
                            acc
                            (lp (cdr xs) (fx+ acc (active-req-remaining-slabs s (car xs)))))))
               (has-victim?
                (let vlp ((xs active :- :list))
                  => :boolean
                  (cond
                   ((null? xs) #f)
                   ((using (a (car xs) :- gen-req)
                      (or a.stream?
                          (and a.deadline-ms (< (- a.deadline-ms now) 2000))))
                    #t)
                   (else (vlp (cdr xs))))))
               (gate-mode (kv-prefetch-gate-mode))
               (rate-ms (current-copy-ms-per-blk))
               (wave-ms (flmax 4.0 (if (flonum? active-wave-ms) active-wave-ms 15.0)))
               (victim-floor (flmin 1.5 (fl* 0.12 (flmax 10.0 (if (flonum? itl-budget-ms) itl-budget-ms 55.0)))))
               ;; Phase O1 Cost-Gated Async Prefetch Overlap (Quint #19 & Lean Thm 63):
               ;;   - pf-state == 1 (already copying in background): ALWAYS defer 1 wave (free overlap).
               ;;   - pf-state == 0: defer 1 wave IFF streaming victim protected (est_copy >= victim_floor)
               ;;     OR heavy copy (2 * est_copy >= T_wave); fast non-streaming batch copies bypass!
               ;;   - Deadlock-free: strictly bypassed whenever `active` is empty.
               (pf-defer?
                (and (pair? active)
                     (kv-async-prefetch-enabled?)
                     *kv-pf-chan*
                     (not r.disable-sharing?)
                     (let* ((max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2))
                            (check-entry!
                             (lambda (ps)
                               (and ps
                                    (using (p ps :- pinned-session)
                                      (and (not p.seq) p.offload
                                           (< now p.expire-ms)
                                           (string=? p.producer-key r.producer-key)
                                           (let ((pst (atomic-fxbox-ref p.pf-state (memory-order acquire))))
                                             (cond
                                              ((fx= pst 1) #t)
                                              ((fx= pst 0)
                                               (let* ((nblks (c-kont-offload-seq-block-count p.offload))
                                                      (est-copy (fl* (fixnum->flonum nblks) rate-ms))
                                                      (by-victim? (and has-victim? (fl>= est-copy victim-floor)))
                                                      (by-heavy? (fl>= (fl* 2.0 est-copy) wave-ms)))
                                                 (cond
                                                  ((string=? gate-mode "always")
                                                   (and (schedule-async-prefetch-for-entry! s p max-blks act-rem)
                                                        (begin
                                                          (atomic-fxbox-fetch-add! *kv-pf-cost-defers-heavy* 1 (memory-order relaxed))
                                                          #t)))
                                                  ((string=? gate-mode "hint")
                                                   (atomic-fxbox-fetch-add! *kv-pf-cost-bypasses-fast* 1 (memory-order relaxed))
                                                   #f)
                                                  ((or by-victim? by-heavy?)
                                                   (and (schedule-async-prefetch-for-entry! s p max-blks act-rem)
                                                        (begin
                                                          (if by-victim?
                                                            (atomic-fxbox-fetch-add! *kv-pf-cost-defers-victim* 1 (memory-order relaxed))
                                                            (atomic-fxbox-fetch-add! *kv-pf-cost-defers-heavy* 1 (memory-order relaxed)))
                                                          #t)))
                                                  (else
                                                   (atomic-fxbox-fetch-add! *kv-pf-cost-bypasses-fast* 1 (memory-order relaxed))
                                                   #f))))
                                              (else #f)))))))))
                       (or (and r.session-id (check-entry! (hash-get s.session-seqs r.session-id)))
                           (and (> r.spine-hash 0) (check-entry! (hash-get s.spine-seqs r.spine-hash))))))))
          (if pf-defer?
            'defer
            (let* ((req-need (req-estimated-hbm-need s r active now))
                   (need-free (fx+ act-rem req-need))
                   (free0 (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena)))))
              (when (fx< free0 need-free)
                (offload-cold-kv-for-headroom! s need-free))
              (let ((free1 (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena)))))
                (cond
                 ((fx>= free1 need-free) 'admit)
                 ((pair? active)
                  (atomic-fxbox-fetch-add! *kv-admission-defers* 1 (memory-order relaxed))
                  'defer)
                 (else
                  ;; Active set is empty & prompt fits in arena: offload all remaining cold HBM caches
                  ;; and admit unconditionally (Theorem 58 progress / deadlock-freedom).
                  (offload-cold-kv-for-headroom! s s.arena-blocks)
                  'admit))))))))))

;; Separate, non-conflated Two-Tier HBM<->DRAM memory accounting for `/metrics`.
(def (kv-tiering-metrics (st : server-state))
  (using (s st :- server-state)
    (let* ((bpb s.bytes-per-block)
           (dram-live (c-kont-arena-dram-live-blocks s.arena)))
      (hash ("enabled" (kv-tiering-enabled?))
            ("dram_max_blocks" (kv-tiering-dram-cap s))
            ("dram_live_slabs" dram-live)
            ("dram_live_bytes" (* dram-live bpb))
            ("offloaded_blocks_total" (c-kont-arena-offloaded-blocks s.arena))
            ("restored_blocks_total" (c-kont-arena-restored-blocks s.arena))
            ("offload_events" (atomic-fxbox-ref *kv-offload-events* (memory-order acquire)))
            ("restore_events" (atomic-fxbox-ref *kv-restore-events* (memory-order acquire)))
            ("dram_evictions" (atomic-fxbox-ref *kv-dram-evictions* (memory-order acquire)))
            ("admission_defers" (atomic-fxbox-ref *kv-admission-defers* (memory-order acquire)))
            ("offload_ms_total" *kv-offload-ms-total*)
            ("restore_ms_total" *kv-restore-ms-total*)
            ("async_prefetch_enabled" (kv-async-prefetch-enabled?))
            ("prefetch_gate_mode" (kv-prefetch-gate-mode))
            ("copy_ms_per_slab_ewma" (current-copy-ms-per-blk))
            ("async_prefetch_hints" (atomic-fxbox-ref *kv-pf-hint-count* (memory-order acquire)))
            ("async_prefetch_started" (atomic-fxbox-ref *kv-pf-started* (memory-order acquire)))
            ("async_prefetch_commits" (atomic-fxbox-ref *kv-pf-commits* (memory-order acquire)))
            ("async_prefetch_zero_stall_hits" (atomic-fxbox-ref *kv-pf-zero-stall-hits* (memory-order acquire)))
            ("async_prefetch_partial_waits" (atomic-fxbox-ref *kv-pf-partial-waits* (memory-order acquire)))
            ("async_prefetch_cost_defers_victim" (atomic-fxbox-ref *kv-pf-cost-defers-victim* (memory-order acquire)))
            ("async_prefetch_cost_defers_heavy" (atomic-fxbox-ref *kv-pf-cost-defers-heavy* (memory-order acquire)))
            ("async_prefetch_cost_bypasses_fast" (atomic-fxbox-ref *kv-pf-cost-bypasses-fast* (memory-order acquire)))
            ("async_prefetch_bg_copy_ms_total"
             (begin
               (mutex-lock! *kv-pf-bg-mu*)
               (let ((v *kv-pf-bg-copy-ms*))
                 (mutex-unlock! *kv-pf-bg-mu*)
                 v)))))))
