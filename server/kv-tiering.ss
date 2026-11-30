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
        :std/sync/atom
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types)

(export reset-kv-tiering-stats!
        configure-kv-dram-pool!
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
;; Uses upstream Gerbil v0.19 `:std/sync/channel`, `:std/sync/completion`, and `:std/sync/atom`
;; (zero manual mutexes for hints, completion waits, or EWMA telemetry).
(def *kv-pf-chan*            #f)
(def *kv-pf-hint-ch*         (make-channel 64))
(def *kv-pf-started*         (make-atomic-fxbox 0))
(def *kv-pf-commits*         (make-atomic-fxbox 0))
(def *kv-pf-zero-stall-hits* (make-atomic-fxbox 0))
(def *kv-pf-partial-waits*   (make-atomic-fxbox 0))
(def *kv-pf-hint-count*      (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-victim* (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-heavy*  (make-atomic-fxbox 0))
(def *kv-pf-cost-bypasses-fast* (make-atomic-fxbox 0))
(def *kv-pf-bg-copy-ms*      (atom 0.0))
(def *kv-copy-rate-state*    (atom (cons 0.03 0))) ;; (ewma-ms-per-slab . sample-count)

(def (kv-prefetch-gate-mode)
  => :string
  (let ((v (getenv "KONTINUUM_KV_PREFETCH_GATE" #f)))
    (cond
     ((and v (or (string=? v "always") (string=? v "blind"))) "always")
     ((and v (or (string=? v "hint") (string=? v "hint-only"))) "hint")
     (else "cost"))))

(def (current-copy-ms-per-blk)
  => :flonum
  (:- (car (atom-deref *kv-copy-rate-state*)) :flonum))

;; Phase O1 (Lean Thm 64 & Quint #19): bounded 70/30 EWMA copy-rate estimator in [0.004, 2.0] ms/slab.
(def (record-copy-rate-obs! (nblks : :fixnum) (dt-ms : :flonum))
  => :void
  (when (and (fx> nblks 0) (fl> dt-ms 0.05) (fl< dt-ms 10000.0))
    (let* ((raw (fl/ dt-ms (fixnum->flonum nblks)))
           (clamped (flmax 0.004 (flmin 2.0 raw))))
      (atom-swap! *kv-copy-rate-state*
        (lambda (st)
          (let ((cur (:- (car st) :flonum))
                (n   (:- (cdr st) :fixnum)))
            (cons (if (fx= n 0)
                    clamped
                    (flmax 0.004 (flmin 2.0 (fl+ (fl* 0.70 cur) (fl* 0.30 clamped)))))
                  (fx+ n 1)))))))
  (void))

(def (kv-dram-pool-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_DRAM_POOL" #f)))
    (and (kv-tiering-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (kv-dram-cow-dedup-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_DRAM_COW_DEDUP" #f)))
    (and (kv-dram-pool-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (configure-kv-dram-pool! (st : server-state))
  => :void
  (using (s st :- server-state)
    (c-kont-arena-set-dram-pool-config s.arena
                                       (if (kv-dram-pool-enabled?) 1 0)
                                       (kv-tiering-dram-cap s))
    (c-kont-arena-set-dram-cow-dedup s.arena
                                     (if (kv-dram-cow-dedup-enabled?) 1 0)))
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
                       (comp (:- (vector-ref msg 3) Completion))
                       (t0 (now-s))
                       (rc (c-kont-seq-copy-dram-into-reserved dst-seq off))
                       (dt (* (- (now-s) t0) 1000.0))
                       (next-st (if (fx= rc 1) 2 3)))
                  (atom-swap! *kv-pf-bg-copy-ms*
                    (lambda ((cur :- :flonum)) (fl+ cur dt)))
                  ;; Note: do NOT feed GPU-contended background copy time into `*kv-copy-rate-state*`;
                  ;; doing so on unified-memory GPUs inflates quiescent `T_sync_copy` estimates 3x
                  ;; and creates a positive feedback loop into `by-heavy?` deferrals.
                  (using (p ps :- pinned-session)
                    (atomic-fxbox-set! p.pf-state next-st (memory-order release))
                    (completion-post! comp next-st))))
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
    (channel-try-put *kv-pf-hint-ch* (vector sid spine-hash producer-key))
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
  (atom-reset! *kv-pf-bg-copy-ms* 0.0)
  (atom-reset! *kv-copy-rate-state* (cons 0.03 0))
  (let drain ()
    (when (channel-try-get *kv-pf-hint-ch*)
      (drain)))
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

;; Sort `(kind key ps last-access-ms)` candidate tuples ascending by `last-access-ms` (LRU)
;; using Gerbil Core O(N log N) `list-sort`.
(def (sort-lru-candidates (xs : :list))
  => :list
  (list-sort (lambda (a b) (< (vector-ref a 3) (vector-ref b 3))) xs))

;; Phase Q2 (Lean Theorem 71): Group-Coherent Cold-Spine LRU ordering.
;; Groups all HBM-resident entries sharing the same `spine-hash > 0` (global spine + sibling
;; sessions) by the group's max `last-access-ms` (coldest spine group first) and orders members
;; contiguously (spine first, then sibling sessions) so one spill sweep drops shared HBM refcounts
;; to 0 and immediately reclaims all shared prefix slabs with 0 duplicate DRAM copies!
(def (sort-group-coherent-lru (xs : :list))
  => :list
  (let ((grp-max (make-hash-table)))
    (for-each
      (lambda (it)
        (let* ((ps (:- (vector-ref it 2) pinned-session))
               (sh (pinned-session-spine-hash ps))
               (ts (vector-ref it 3)))
          (when (> sh 0)
            (let ((cur (hash-ref grp-max sh -1)))
              (when (> ts cur)
                (hash-put! grp-max sh ts))))))
      xs)
    (list-sort
      (lambda (a b)
        (let* ((pa (:- (vector-ref a 2) pinned-session))
               (pb (:- (vector-ref b 2) pinned-session))
               (sha (pinned-session-spine-hash pa))
               (shb (pinned-session-spine-hash pb))
               (ga (if (> sha 0) (hash-ref grp-max sha (vector-ref a 3)) (vector-ref a 3)))
               (gb (if (> shb 0) (hash-ref grp-max shb (vector-ref b 3)) (vector-ref b 3))))
          (cond
           ((< ga gb) #t)
           ((> ga gb) #f)
           ((< sha shb) #t)
           ((> sha shb) #f)
           ((and (eq? (vector-ref a 0) 'spine) (not (eq? (vector-ref b 0) 'spine))) #t)
           ((and (eq? (vector-ref b 0) 'spine) (not (eq? (vector-ref a 0) 'spine))) #f)
           (else (< (vector-ref a 3) (vector-ref b 3))))))
      xs)))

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
            (let ((t0 (now-s))
                  (off0 (c-kont-arena-offloaded-blocks s.arena)))
              ;; Mandatory radix root refcount release BEFORE freeing HBM blocks (Quint Spec #17).
              (when is-session?
                (c-kont-radix-release s.radix ps.phash))
              (let ((off (c-kont-seq-offload-to-dram ps.seq)))
                (if off
                  (let ((dt (* (- (now-s) t0) 1000.0))
                        (phys-copied (fxmax 0 (- (c-kont-arena-offloaded-blocks s.arena) off0))))
                    (set! ps.seq #f)
                    (set! ps.offload off)
                    (set! ps.block-count nblks)
                    (set! *kv-offload-ms-total* (+ *kv-offload-ms-total* dt))
                    (when (fx> phys-copied 0)
                      (record-copy-rate-obs! phys-copied dt))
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
          (let lp ((xs (if (kv-dram-cow-dedup-enabled?)
                         (sort-group-coherent-lru cands)
                         (sort-lru-candidates cands))
                       :- :list))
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
                           (set! ps.pf-done #f)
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
          (set! ps.pf-done #f)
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
        (set! ps.pf-done #f)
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
             (new-need (c-kont-offload-seq-restore-new-hbm-blocks s.arena ps.offload))
             (headroom (fx+ new-need extra-reserve 2)))
        (when (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) headroom)
          (offload-cold-kv-for-headroom! s headroom))
        (if (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) (fx+ new-need extra-reserve))
          #f
          (let ((res (c-kont-seq-reserve-for-restore s.arena ps.offload (fxmax max-blks need))))
            (if (not res)
              #f
              (let ((comp (make-completion)))
                (set! ps.pf-seq res)
                (set! ps.pf-done comp)
                (atomic-fxbox-set! ps.pf-state 1 (memory-order release))
                (atomic-fxbox-fetch-add! *kv-pf-started* 1 (memory-order relaxed))
                (channel-put *kv-pf-chan* (vector ps res ps.offload comp))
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
             (act-rem (active-list-remaining-slabs s active)))
        (def (maybe-kick! sid sh prod-key)
          (let ((sess-matched? #f))
            (when (and (string? sid) (fx> (string-length sid) 0))
              (let ((ps (hash-get s.session-seqs sid)))
                (when (and ps (< now (pinned-session-expire-ms ps))
                           (or (not prod-key)
                               (string=? (pinned-session-producer-key ps) prod-key)))
                  (set! sess-matched? #t)
                  (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                    (cond
                     ((fx= pst 0) (schedule-async-prefetch-for-entry! s ps max-blks act-rem))
                     ((fx= pst 3) (commit-ready-prefetch! s ps #t now)))))))
            ;; Only prefetch global spine when no live matching session exists (avoids double-prefetching
            ;; both session + spine under tight HBM!).
            (when (and (not sess-matched?) (integer? sh) (> sh 0))
              (let ((ps (hash-get s.spine-seqs sh)))
                (when (and ps (< now (pinned-session-expire-ms ps))
                           (or (not prod-key)
                               (string=? (pinned-session-producer-key ps) prod-key)))
                  (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                    (cond
                     ((fx= pst 0) (schedule-async-prefetch-for-entry! s ps max-blks act-rem))
                     ((fx= pst 3) (commit-ready-prefetch! s ps #f now)))))))))
        (let drain ()
          (let ((h (channel-try-get *kv-pf-hint-ch*)))
            (when (vector? h)
              (maybe-kick! (vector-ref h 0) (vector-ref h 1) (vector-ref h 2))
              (drain))))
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
              (set! ps.pf-done #f)
              (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
              (values #f #f 0.0)))))
       (ps.offload
        (let* ((need (c-kont-offload-seq-block-count ps.offload))
               (new-need (c-kont-offload-seq-restore-new-hbm-blocks s.arena ps.offload)))
          (when (fx> new-need 0)
            (offload-cold-kv-for-headroom! s (fx+ new-need 2)))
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
                (when (fx> new-need 0)
                  (record-copy-rate-obs! new-need dt))
                (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
                (values #t #t dt))
              (values #f #f 0.0)))))
       (else
        (values #f #f 0.0))))))

;; Estimate remaining unallocated HBM slabs needed by a currently active request,
;; deduplicating shared C4 single-flight leader spines so followers do not double-count
;; the leader's full spine slab reservation under tight HBM (Quint #17 / Lean Thm 58).
(def (active-req-remaining-slabs (st : server-state) (req : gen-req) (spine-credited? : :boolean))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (total-need (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (have (if r.seq (c-kont-seq-block-count r.seq) 0))
           (eff-have (if (and spine-credited? (not r.disable-sharing?) (fx> r.spine-tok-len 0))
                       (fxmax have (fxquotient r.spine-tok-len tpb))
                       have)))
      (fxmax 0 (fx- total-need eff-have)))))

(def (active-list-remaining-slabs (st : server-state) (active : :list))
  => :fixnum
  (let lp ((xs active :- :list) (seen '() :- :list) (acc 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      acc
      (let* ((r (:- (car xs) gen-req))
             (sh (gen-req-spine-hash r))
             (pk (gen-req-producer-key r))
             (shareable? (and (not (gen-req-disable-sharing? r)) (> sh 0) (fx> (gen-req-spine-tok-len r) 0)))
             (already? (and shareable?
                            (let slp ((ys seen :- :list))
                              => :boolean
                              (cond
                               ((null? ys) #f)
                               ((and (= (caar ys) sh) (string=? (cdar ys) pk)) #t)
                               (else (slp (cdr ys)))))))
             (next-seen (if (and shareable? (not already?)) (cons (cons sh pk) seen) seen)))
        (lp (cdr xs) next-seen (fx+ acc (active-req-remaining-slabs st r already?)))))))

;; Estimate NEW HBM slabs required to admit `req` cleanly (crediting already-HBM-resident
;; COW-shared prefixes and active single-flight leader spines).
(def (req-estimated-hbm-need (st : server-state) (req : gen-req) (active : :list) (now : :integer))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (full-slabs (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (shared-hbm-toks 0))
      (let ((reconv-blks 0))
        (unless r.disable-sharing?
          (let ((sess (and r.session-id (hash-get s.session-seqs r.session-id))))
            (when (and sess
                       (using (ps sess :- pinned-session)
                         (and (< now ps.expire-ms)
                              (string=? ps.producer-key r.producer-key))))
              (using (ps sess :- pinned-session)
                (cond
                 ((or ps.seq ps.pf-seq)
                  (set! shared-hbm-toks
                        (fxmax shared-hbm-toks (shared-prefix-len ps.pvec r.pvec))))
                 (ps.offload
                  (let* ((tot (c-kont-offload-seq-block-count ps.offload))
                         (new-b (c-kont-offload-seq-restore-new-hbm-blocks s.arena ps.offload)))
                    (set! reconv-blks (fxmax reconv-blks (fxmax 0 (fx- tot new-b)))))))))
            (let ((gsp (lookup-longest-shared-prefix s r now)))
              (when gsp
                (using (gp gsp :- pinned-session)
                  (cond
                   ((or gp.seq gp.pf-seq)
                    (set! shared-hbm-toks
                          (fxmax shared-hbm-toks (shared-prefix-len gp.pvec r.pvec))))
                   (gp.offload
                    (let* ((tot (c-kont-offload-seq-block-count gp.offload))
                           (new-b (c-kont-offload-seq-restore-new-hbm-blocks s.arena gp.offload)))
                      (set! reconv-blks (fxmax reconv-blks (fxmax 0 (fx- tot new-b))))))))))
            ;; Credit in-flight active requests ONLY when `a` is an active single-flight spine
            ;; leader (`a.prefill-pos < a.spine-tok-len`) and `r` will not perform a flat unshared
            ;; DRAM session restore (prevents flat-mode oversubscription OOM when siblings resume).
            (let ((flat-dram-sess?
                   (and sess (not (kv-dram-cow-dedup-enabled?))
                        (using (ps sess :- pinned-session)
                          (and (not ps.seq) ps.offload (< now ps.expire-ms)
                               (string=? ps.producer-key r.producer-key))))))
              (when (and (not flat-dram-sess?) (> r.spine-hash 0) (fx> r.spine-tok-len 0))
                (for-each
                  (lambda ((a :- gen-req))
                    (when (and (not a.disable-sharing?)
                               (fx< a.prefill-pos a.spine-tok-len)
                               (= a.spine-hash r.spine-hash)
                               (string=? a.producer-key r.producer-key))
                      (set! shared-hbm-toks (fxmax shared-hbm-toks r.spine-tok-len))))
                  active)))))
        (let ((shared-blks (fxmax reconv-blks (fxquotient shared-hbm-toks tpb))))
          (fxmax 2 (fx- full-slabs shared-blks)))))))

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
        (let* ((act-rem (active-list-remaining-slabs s active))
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
                                               (let* ((nblks (c-kont-offload-seq-restore-new-hbm-blocks s.arena p.offload))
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
                       (let ((sess (and r.session-id (hash-get s.session-seqs r.session-id))))
                         (if (and sess
                                  (using (p sess :- pinned-session)
                                    (and (< now p.expire-ms)
                                         (string=? p.producer-key r.producer-key))))
                           (check-entry! sess)
                           (and (> r.spine-hash 0)
                                (check-entry! (hash-get s.spine-seqs r.spine-hash)))))))))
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
           (dram-live (c-kont-arena-dram-live-blocks s.arena))
           (pool-alloc (c-kont-arena-dram-pool-alloc-blocks s.arena))
           (pool-free (c-kont-arena-dram-pool-free-blocks s.arena))
           (dedup-hits (c-kont-arena-dram-dedup-offload-hits s.arena))
           (reconv-hits (c-kont-arena-dram-reconverge-restore-hits s.arena)))
      (hash ("enabled" (kv-tiering-enabled?))
            ("dram_max_blocks" (kv-tiering-dram-cap s))
            ("dram_live_slabs" dram-live)
            ("dram_live_bytes" (* dram-live bpb))
            ("dram_pool_enabled" (kv-dram-pool-enabled?))
            ("dram_cow_dedup_enabled" (kv-dram-cow-dedup-enabled?))
            ("dram_dedup_offload_hits" dedup-hits)
            ("dram_reconverge_restore_hits" reconv-hits)
            ("dram_dedup_saved_bytes" (* dedup-hits bpb))
            ("dram_reconverge_saved_bytes" (* reconv-hits bpb))
            ("dram_pool_alloc_slabs" pool-alloc)
            ("dram_pool_free_slabs" pool-free)
            ("dram_pool_alloc_bytes" (* pool-alloc bpb))
            ("dram_pool_hits" (c-kont-arena-dram-pool-hits s.arena))
            ("dram_pool_misses" (c-kont-arena-dram-pool-misses s.arena))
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
            ("async_prefetch_bg_copy_ms_total" (atom-deref *kv-pf-bg-copy-ms*))))))
