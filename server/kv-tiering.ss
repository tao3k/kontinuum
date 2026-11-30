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
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/serve-types)

(export reset-kv-tiering-stats!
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

(def (reset-kv-tiering-stats!)
  => :void
  (atomic-fxbox-set! *kv-offload-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-restore-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-dram-evictions* 0 (memory-order release))
  (atomic-fxbox-set! *kv-admission-defers* 0 (memory-order release))
  (set! *kv-offload-ms-total* 0.0)
  (set! *kv-restore-ms-total* 0.0)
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
              (when (and (not ps.seq) ps.offload)
                (set! cands (cons (vector 'session sid ps ps.last-access-ms) cands))))
            s.session-seqs)
          (hash-for-each
            (lambda (sh (ps :- pinned-session))
              (when (and (not ps.seq) ps.offload)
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
          moved)))))

;; Transparent lossless DRAM->HBM restore on session/spine resume (Lean Thm 57 & Quint #17).
;; Returns `(values ok? restored-from-dram? restore-ms)`.
(def (restore-pinned-entry-to-hbm! (st : server-state) (entry : pinned-session)
                                   (is-session? : :boolean) (max-blks : :fixnum)
                                   (now : :integer))
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (cond
     (ps.seq
      (set! ps.last-access-ms now)
      (values #t #f 0.0))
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
              (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
              (values #t #t dt))
            (values #f #f 0.0)))))
     (else
      (values #f #f 0.0)))))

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
                       (and ps.seq (< now ps.expire-ms)
                            (string=? ps.producer-key r.producer-key))))
            (set! shared-hbm-toks
                  (fxmax shared-hbm-toks
                         (shared-prefix-len (pinned-session-pvec sess) r.pvec)))))
        (let ((gsp (lookup-longest-shared-prefix s r now)))
          (when (and gsp (pinned-session-seq gsp))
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

;; Joint Prefill/Decode Slab Admission Gate (Lean Theorem 58 & Quint Spec #17):
;; Returns `'admit`, `'defer` (bounded backpressure while active requests drain), or `'oom`.
(def (admit-headroom-check! (st : server-state) (req : gen-req) (active : :list) (now : :integer))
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
               (req-need (req-estimated-hbm-need s r active now))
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
              'admit))))))))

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
            ("restore_ms_total" *kv-restore-ms-total*)))))
