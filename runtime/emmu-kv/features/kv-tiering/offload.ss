;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cold-KV HBM->Host DRAM Offload, Phase Q2 Group-Coherent Spine LRU Ordering
;;; (Lean Theorem 71), Host DRAM Pool Cap/Eviction, and Victim-Safe Sliced
;;; Background Offload (Quint Spec #23 & Lean Theorems 75--77).
;;;
;;; Extracted from `runtime/emmu-kv/features/kv-tiering/tiering.ss` (cutting it from 898L -> ~510L) so
;;; cold HBM->DRAM eviction/offload mechanics stay cleanly decoupled from async
;;; prefetch, DRAM->HBM restore, and joint prefill/decode slab admission control.
;;; Re-exported transparently by `runtime/emmu-kv/features/kv-tiering/tiering.ss`.
;;;
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        (only-in :tao3k/kontinuum/std/ops/clock now-s now-ms)
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-slice-worker/worker)

(export reset-kv-offload-stats!
        kv-offload-events-count
        kv-dram-evictions-count
        kv-offload-ms-total-val
        kv-offload-set-dram-floor-cap-bytes!
        kv-offload-dram-floor-cap-bytes
        kv-offload-set-host-budget-mb!
        kv-offload-host-budget-mb
        configure-kv-dram-pool!
        kv-tiering-dram-cap
        sort-lru-candidates
        sort-group-coherent-lru
        evict-dram-for-cap!
        commit-ready-offload!
        offload-pinned-entry!
        kick-sliced-offload-for-headroom!
        offload-cold-kv-for-headroom!)

(def *kv-offload-events*         (make-atomic-fxbox 0))
(def *kv-dram-evictions*         (make-atomic-fxbox 0))
;; RT-105: Lock-free floor-governed Host DRAM KV byte cap (`0` = unbound/default).
(def *kv-dram-floor-cap-bytes*   (make-atomic-box 0))
;; RT-150: Lock-free host unified memory budget (MiB) published by MemoryGovernor (0 = arena-proportional).
(def *kv-dram-host-budget-mb*    (make-atomic-fxbox 0))

(def (kv-offload-set-dram-floor-cap-bytes! (cap-bytes : :integer))
  => :void
  (atomic-box-set! *kv-dram-floor-cap-bytes*
                   (if (and (integer? cap-bytes) (> cap-bytes 0)) cap-bytes 0)
                   (memory-order release))
  (void))

(def (kv-offload-dram-floor-cap-bytes)
  => :integer
  (let ((v (atomic-box-ref *kv-dram-floor-cap-bytes* (memory-order acquire))))
    (if (and (integer? v) (> (:- v :integer) 0)) (:- v :integer) 0)))

(def (kv-offload-set-host-budget-mb! (budget-mb : :fixnum))
  => :void
  (atomic-fxbox-set! *kv-dram-host-budget-mb* (fxmax 0 budget-mb) (memory-order release))
  (void))

(def (kv-offload-host-budget-mb)
  => :fixnum
  (atomic-fxbox-ref *kv-dram-host-budget-mb* (memory-order acquire)))

(def (reset-kv-offload-stats!)
  => :void
  (atomic-fxbox-set! *kv-offload-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-dram-evictions* 0 (memory-order release))
  (delc-reset-sink-tail-transfer-stats!)
  (void))

(def (kv-offload-events-count)
  => :fixnum
  (atomic-fxbox-ref *kv-offload-events* (memory-order acquire)))

(def (kv-dram-evictions-count)
  => :fixnum
  (atomic-fxbox-ref *kv-dram-evictions* (memory-order acquire)))

(def (kv-offload-ms-total-val)
  => :flonum
  (delc-offload-ms-total))

(def (configure-kv-dram-pool! (st : server-state))
  => :void
  (using (s st :- server-state)
    ;; RT-104: Exact pure-Scheme `(max-free-blocks prewarm)` order — never pass `(1 cap)`!
    (emmu-arena-dram-set-pool-config! s.arena
                                       (if (kv-dram-pool-enabled?)
                                         (kv-tiering-dram-cap s)
                                         0)
                                       0)
    (emmu-arena-dram-set-cow-dedup! s.arena
                                     (if (kv-dram-cow-dedup-enabled?) 1 0)))
  (void))

(def (kv-tiering-dram-cap (st : server-state))
  => :fixnum
  (using (s st :- server-state)
    (let* ((slab-b    (fxmax 1 s.bytes-per-block))
           (env-cap   (env-int "KONTINUUM_KV_DRAM_MAX_BLOCKS" 0))
           ;; RT-105 / RT-150: Hardware-proportional Shadow-DRAM cap via `WaveHorizonGovernor`
           ;; (eradicates static 2048 MiB cliff while respecting explicit floor/env overrides).
           (floor-b   (kv-offload-dram-floor-cap-bytes))
           (host-mb   (kv-offload-host-budget-mb))
           (cap-bytes (wave-horizon-dram-cap-bytes floor-b host-mb (* s.arena-blocks slab-b)))
           (hw-blks   (fxmax 4 (quotient cap-bytes slab-b))))
      (if (fx> env-cap 0)
        (if (> floor-b 0)
          (fxmin env-cap (fxmax 4 (quotient floor-b slab-b)))
          env-cap)
        hw-blks))))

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

;; RT-112: Two-stage DRAM cap reclamation:
;;   Stage 1: Shed dual-resident clean CoW DRAM shadows (`ps.seq && ps.offload`) FIRST
;;            at ZERO recompute loss (HBM copy stays 100% live!).
;;   Stage 2: Only if still over `cap`, evict oldest DRAM-only cold entries.
(def (evict-dram-for-cap! (st : server-state) (need-blks : :fixnum))
  => :void
  (using (s st :- server-state)
    (let ((cap (kv-tiering-dram-cap s)))
      (when (fx> (fx+ (emmu-arena-dram-live-blocks s.arena) need-blks) cap)
        (let ((shadows '())
              (cands '()))
          (def (scan-tbl! tbl kind)
            (hash-for-each
              (lambda (key (ps :- pinned-session))
                (when (and ps.offload
                           (fx= (atomic-fxbox-ref ps.pf-state (memory-order acquire)) 0)
                           (fx= (atomic-fxbox-ref ps.off-state (memory-order acquire)) 0))
                  (if ps.seq
                    (set! shadows (cons (vector kind key ps ps.last-access-ms) shadows))
                    (set! cands (cons (vector kind key ps ps.last-access-ms) cands)))))
              tbl))
          (scan-tbl! s.session-seqs 'session)
          (scan-tbl! s.spine-seqs 'spine)
          ;; Stage 1: Zero-loss dual-resident shadow shedding.
          (let shlp ((xs (sort-lru-candidates shadows) :- :list))
            (when (and (pair? xs)
                       (fx> (fx+ (emmu-arena-dram-live-blocks s.arena) need-blks) cap))
              (let ((ps (:- (vector-ref (car xs) 2) pinned-session)))
                (when (and (pinned-session-seq ps) (pinned-session-offload ps))
                  (emmu-offload-seq-destroy! (pinned-session-offload ps))
                  (set! (pinned-session-offload ps) #f)
                  (atomic-fxbox-fetch-add! *kv-dram-shadow-sheds* 1 (memory-order relaxed))))
              (shlp (cdr xs))))
          ;; Stage 2: Cold DRAM-only LRU eviction if still over cap.
          (let evlp ((xs (sort-lru-candidates cands) :- :list))
            (when (and (pair? xs)
                       (fx> (fx+ (emmu-arena-dram-live-blocks s.arena) need-blks) cap))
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

;; Stage-3 O(1) Commit of a finished sliced HBM->DRAM offload (`off-state == 2`, < 15 us!).
(def (commit-ready-offload! (st : server-state) (entry : pinned-session))
  => :fixnum
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((ost (atomic-fxbox-ref ps.off-state (memory-order acquire))))
      (cond
       ((and (fx= ost 2) ps.off-pending ps.seq)
        (let ((off ps.off-pending)
              (nblks ps.off-total)
              (is-sess? ps.off-is-session?))
          (set! ps.off-pending #f)
          (set! ps.off-done #f)
          (set! ps.off-cursor 0)
          (set! ps.off-total 0)
          (atomic-fxbox-set! ps.off-state 0 (memory-order release))
          (when is-sess?
            (radix-release! s.radix ps.phash))
          (if (fx= (emmu-seq-offload-commit! off ps.seq) 1)
            (begin
              ;; RT-112: Destroy any superseded prior shadow before publishing `off` (0 leaks!).
              (when (and ps.offload (not (eq? ps.offload off)))
                (emmu-offload-seq-destroy! ps.offload))
              (set! ps.seq #f)
              (set! ps.offload off)
              (set! ps.block-count nblks)
              (atomic-fxbox-fetch-add! *kv-offload-events* 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! *kv-sliced-offload-commits* 1 (memory-order relaxed))
              nblks)
            (begin
              (when is-sess?
                (let ((bid0 (emmu-seq-block-at ps.seq 0)))
                  (when (fx>= bid0 0)
                    (let ((now (now-ms)))
                      (radix-insert! s.radix ps.phash bid0 now)
                      (when (> ps.expire-ms now)
                        (radix-pin-ttl! s.radix ps.phash now (- ps.expire-ms now)))))))
              (emmu-offload-seq-destroy! off)
              0))))
       ((fx= ost 3)
        (abort-pinned-offload! ps)
        0)
       (else 0)))))

;; Offload one HBM-resident `pinned-session` to Host DRAM (GPU-quiescent, radix-safe).
;; Finishes any in-flight sliced offload cleanly rather than double-offloading!
;; Returns offloaded block count (> 0 on success, 0 if skipped/failed).
(def (offload-pinned-entry! (st : server-state) (entry : pinned-session) (is-session? : :boolean))
  => :fixnum
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (if (or (not ps.seq) (fx= (c-kont-model-ssm-decoupled s.model) 1))
      0
      (let ((ost (await-pinned-offload! ps)))
        (cond
         ((fx= ost 2) (commit-ready-offload! s ps))
         ((and (fx= ost 4) ps.off-pending)
          (let* ((rem (fxmax 0 (fx- ps.off-total ps.off-cursor)))
                 (rc (if (fx> rem 0)
                       (emmu-seq-offload-copy-slice! ps.off-pending ps.seq ps.off-cursor rem)
                       0)))
            (if (fx>= rc 0)
              (begin
                (set! ps.off-cursor ps.off-total)
                (atomic-fxbox-set! ps.off-state 2 (memory-order release))
                (commit-ready-offload! s ps))
              (begin (abort-pinned-offload! ps) 0))))
         (else
          (when (fx= ost 3) (abort-pinned-offload! ps))
          (let ((nblks (emmu-seq-block-count ps.seq)))
            (if (fx<= nblks 0)
              0
              ;; RT-112: Zero-Copy Instant Shadow Re-Drop when clean retained DRAM shadow
              ;; matches live HBM `ps.seq` block-for-block (`0` DRAM bytes copied!).
              (if (and ps.offload
                       (emmu-offload-seq-matches-hbm-seq? s.arena ps.offload ps.seq))
                (begin
                  (when is-session?
                    (radix-release! s.radix ps.phash))
                  (emmu-seq-release-all! ps.seq)
                  (set! ps.seq #f)
                  (set! ps.block-count nblks)
                  (atomic-fxbox-fetch-add! *kv-dram-shadow-redrops* 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! *kv-offload-events* 1 (memory-order relaxed))
                  nblks)
                (begin
                  ;; Stale/mismatched shadow must be destroyed before re-offload (0 leaks, 0 corruption!).
                  (when ps.offload
                    (emmu-offload-seq-destroy! ps.offload)
                    (set! ps.offload #f))
                  (evict-dram-for-cap! s nblks)
                  (let ((t0 (now-s))
                        (off0 (emmu-arena-dram-offloaded-blocks s.arena)))
                    ;; Mandatory radix root refcount release BEFORE freeing HBM blocks (Quint Spec #17).
                    (when is-session?
                      (radix-release! s.radix ps.phash))
                    (let ((off (emmu-seq-offload-to-dram ps.seq)))
                      (if off
                        (let ((dt (fl* (fl- (now-s) t0) 1000.0))
                              (phys-copied (fxmax 0 (- (emmu-arena-dram-offloaded-blocks s.arena) off0))))
                          (set! ps.seq #f)
                          (set! ps.offload off)
                          (set! ps.block-count nblks)
                          (delc-record-offload-ms! dt)
                          (when (fx> phys-copied 0)
                            (record-copy-rate-obs! phys-copied dt))
                          (atomic-fxbox-fetch-add! *kv-offload-events* 1 (memory-order relaxed))
                          nblks)
                        (begin
                          ;; Offload malloc failure fallback: re-pin radix block 0 so state stays consistent.
                          (when is-session?
                            (let ((bid0 (emmu-seq-block-at ps.seq 0)))
                              (when (fx>= bid0 0)
                                (let ((now (now-ms)))
                                  (radix-insert! s.radix ps.phash bid0 now)
                                  (when (> ps.expire-ms now)
                                    (radix-pin-ttl! s.radix ps.phash now (- ps.expire-ms now)))))))
                          0))))))))))))))

;; Victim-safe non-blocking sliced offload kickoff (Quint Spec #23 & Lean Thms 75--77):
;; Commits ready sliced offloads, offloads O(1) COW-dedup siblings (whose spine is already in DRAM)
;; immediately (< 0.2 ms), and kicks at most ONE bounded-slice background offload for heavy (> slice-sz)
;; cold entries so the streaming victim NEVER stalls on a monolithic 476 MB scheduler-thread memcpy!
(def (kick-sliced-offload-for-headroom! (st : server-state) (need-free : :fixnum) (slice-sz : :fixnum))
  => :boolean
  (using (s st :- server-state)
    (if (or (fx= (c-kont-model-ssm-decoupled s.model) 1)
            (not (and (kv-tiering-enabled?) *kv-pf-chan* (fx> slice-sz 0))))
      #f
      (let ((in-flight? #f)
            (cands '()))
        (def (scan-tbl! tbl kind)
          (hash-for-each
            (lambda (key (ps :- pinned-session))
              (when ps.seq
                (let ((ost (atomic-fxbox-ref ps.off-state (memory-order acquire))))
                  (cond
                   ((fx= ost 2) (commit-ready-offload! s ps))
                   ((or (fx= ost 1) (fx= ost 4)) (set! in-flight? #t))
                   ((fx= ost 3) (abort-pinned-offload! ps))
                   (else (set! cands (cons (vector kind key ps ps.last-access-ms) cands)))))))
            tbl))
        (scan-tbl! s.spine-seqs 'spine)
        (scan-tbl! s.session-seqs 'session)
        (cond
         ((fx>= (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free) #t)
         (in-flight? #f)
         (else
          (let lp ((xs (if (kv-dram-cow-dedup-enabled?)
                         (sort-group-coherent-lru cands)
                         (sort-lru-candidates cands))
                       :- :list))
            => :boolean
            (cond
             ((fx>= (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free) #t)
             ((null? xs) #f)
             (else
              (let* ((it (car xs))
                     (is-sess? (eq? (vector-ref it 0) 'session))
                     (ps (:- (vector-ref it 2) pinned-session))
                     (nblks (if (pinned-session-seq ps)
                              (emmu-seq-block-count (pinned-session-seq ps))
                              0))
                     ;; If this session's shared spine already offloaded under COW dedup,
                     ;; almost all blocks are 0-copy dedup hits -> finish immediately!
                     (spine-already-dram?
                      (and is-sess? (kv-dram-cow-dedup-enabled?) (> (pinned-session-spine-hash ps) 0)
                           (let ((sp (hash-get s.spine-seqs (pinned-session-spine-hash ps))))
                             (and sp (not (pinned-session-seq sp)) (pinned-session-offload sp) #t)))))
                (cond
                 ((fx<= nblks 0) (lp (cdr xs)))
                 ((or (fx<= nblks slice-sz) spine-already-dram?)
                  (offload-pinned-entry! s ps is-sess?)
                  (lp (cdr xs)))
                 (else
                  (let ((ost (atomic-fxbox-ref (pinned-session-off-state ps) (memory-order acquire)))
                        (pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                    (if (not (emmu-dram-slice-can-begin-offload? (delc-kv-transfer-closed?) ost pst))
                      (lp (cdr xs))
                      (begin
                        (evict-dram-for-cap! s nblks)
                        (let ((off (emmu-seq-offload-begin (pinned-session-seq ps))))
                          (if (not off)
                            #f
                            (let ((comp (make-completion)))
                              (using (p ps :- pinned-session)
                                (set! p.off-pending off)
                                (set! p.off-done comp)
                                (set! p.off-cursor 0)
                                (set! p.off-total nblks)
                                (set! p.off-is-session? is-sess?)
                                (atomic-fxbox-set! p.off-state 1 (memory-order release))
                                (kv-mark-scan-needed!)
                                (channel-put *kv-pf-chan*
                                  (vector 'offload-slice p off p.seq 0 (fxmin slice-sz nblks) nblks comp)))
                              #f))))))))))))))))))

;; Pressure-driven GPU-quiescent LRU offload across BOTH `s.session-seqs` and `s.spine-seqs`
;; until at least `need-free` HBM slabs are available (or no HBM-resident caches remain).
;; When `KONTINUUM_KV_OFFLOAD=0`, falls back to hard LRU eviction (useful for ablation).
(def (offload-cold-kv-for-headroom! (st : server-state) (need-free : :fixnum))
  => :fixnum
  (using (s st :- server-state)
    (let* ((live0 (emmu-arena-live-blocks s.arena))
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
          (let ((sorted (if (kv-dram-cow-dedup-enabled?)
                          (sort-group-coherent-lru cands)
                          (sort-lru-candidates cands))))
            ;; RT-150: Zero-Copy Shadow-First Reclamation Pass!
            ;; Before stalling on any synchronous HBM->DRAM memcpy, instantly redrop HBM blocks
            ;; for entries already carrying a matching clean retained Shadow-DRAM copy (0 bytes copied!).
            (when (and offload-on? (not (fx= (c-kont-model-ssm-decoupled s.model) 1)))
              (let sh-lp ((xs sorted :- :list))
                (when (and (pair? xs)
                           (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free))
                  (let* ((it (car xs))
                         (is-sess? (eq? (vector-ref it 0) 'session))
                         (ps (:- (vector-ref it 2) pinned-session))
                         (has-shadow?
                          (and (pinned-session-seq ps) (pinned-session-offload ps)
                               (emmu-offload-seq-matches-hbm-seq?
                                 s.arena (pinned-session-offload ps) (pinned-session-seq ps)))))
                    (when (eq? (wave-horizon-select-reclaim-tier has-shadow? offload-on?)
                               'zero-copy-shadow-redrop)
                      (let ((freed (offload-pinned-entry! s ps is-sess?)))
                        (when (fx> freed 0)
                          (set! moved (fx+ moved freed))
                          (.call (default-wave-horizon-governor) record-shadow-first-redrop!)))))
                  (sh-lp (cdr xs)))))
            ;; Pass 2: Fallback to synchronous HBM->DRAM offload or hard LRU eviction only if still needed.
            (let lp ((xs sorted :- :list))
              (when (and (pair? xs)
                         (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free))
                (let* ((it (car xs))
                       (kind (vector-ref it 0))
                       (key (vector-ref it 1))
                       (ps (:- (vector-ref it 2) pinned-session))
                       (is-sess? (eq? kind 'session)))
                  (when (pinned-session-seq ps)
                    (if offload-on?
                      (set! moved (fx+ moved (offload-pinned-entry! s ps is-sess?)))
                      (begin
                        (set! moved (fx+ moved (pinned-session-block-count ps)))
                        (release-pinned-entry! s ps is-sess?)
                        (if is-sess?
                          (hash-remove! s.session-seqs key)
                          (hash-remove! s.spine-seqs key))))))
                (lp (cdr xs)))))
          ;; Secondary safety reclamation: if HBM is still short after offloading all `ps.seq`,
          ;; drop any already-completed (`pf-state == 2`) unclaimed speculative `pf-seq`
          ;; (keeping its intact DRAM `ps.offload` copy for safe synchronous/next restore).
          (when (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free)
            (let ((reclaim-ready!
                   (lambda (tbl)
                     (hash-for-each
                       (lambda (_k (ps :- pinned-session))
                         (when (and (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) need-free)
                                    (not ps.seq) ps.pf-seq
                                    (let ((pst (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
                                      (or (fx= pst 2) (fx= pst 4))))
                           (set! moved (fx+ moved (emmu-seq-block-count ps.pf-seq)))
                           (emmu-seq-release-all! ps.pf-seq)
                           (set! ps.pf-seq #f)
                           (set! ps.pf-done #f)
                           (set! ps.pf-cursor 0)
                           (set! ps.pf-total 0)
                           (atomic-fxbox-fetch-add! *kv-sliced-aborts* 1 (memory-order relaxed))
                           (atomic-fxbox-set! ps.pf-state 0 (memory-order release))))
                       tbl))))
              (reclaim-ready! s.session-seqs)
              (reclaim-ready! s.spine-seqs)))
          moved)))))
