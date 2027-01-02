;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-3 Persistent NVMe/Disk KV Prefix Store Shared State, Sync Persist,
;;; Actor-Fanout Helpers, and Metrics (`runtime/residency/features/kv-disk-store/store-state.ss`).

(import :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :std/sync/atomic
        :std/sync/atom
        :std/sync/completion
        :std/sync/concurrent
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/lease/dispatch-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        "./cot-span-sidecar.ss")

(export
  (struct-out kv-disk-config)
  %disk-config-box
  %current-disk-config
  *disk-restore-hits*
  *disk-persist-calls*
  *disk-cartridge-hits*
  *disk-cartridge-tokens*
  *disk-cartridge-persists*
  *disk-fanout-persist-waves*
  *disk-fanout-hydrate-waves*
  *disk-restore-ms*
  %disk-floor-pressure-fn
  *disk-floor-skips*
  *disk-dup-hyd-skips*
  *disk-completion-wait-faults*
  kv-disk-completion-wait-fault-count
  reset-kv-disk-completion-wait-fault-count!
  %disk-await-comp!
  kv-disk-set-floor-pressure-fn!
  %disk-floor-pressure-level
  %disk-floor-allows-hbm-hydrate?
  *disk-req-inflight*
  *disk-all-inflight*
  *disk-ready-snaps*
  *disk-async-sub*
  *disk-async-zero-wt*
  *disk-async-waited*
  *disk-async-released*
  *disk-async-bg-us*
  *disk-async-wait-us*
  *disk-hydrate-ct*
  *disk-all-hydrates*
  *disk-hyd-sub*
  *disk-hyd-zero-wt*
  *disk-hyd-waited*
  *disk-hyd-discarded*
  *disk-hyd-bg-us*
  *disk-hyd-wait-us*
  record-disk-cartridge-hit!
  record-disk-cartridge-persist!
  fanout-disk-persist-waves-count
  fanout-disk-hydrate-waves-count
  reset-kv-disk-store-stats!
  kv-disk-store-enabled?
  %pvec->u32vector
  %full-domain-key
  fanout-disk-persist-prefix!
  fanout-disk-hydrate-prefix!
  %persist-u32-with-optional-ssm!
  %hydrate-u32-with-optional-ssm!
  %seq-retracted-cot-spans
  %persist-cot-spans-sidecar!
  %attach-hydrated-cot-spans!
  kv-disk-persist-prefix!
  kv-disk-store-metrics)

;; Sealed immutable Tier-3 disk configuration snapshot published atomically so
;; concurrent callers never observe torn `(store, engine-prefix, tokens-per-block)`
;; or shutdown use-after-free (`atomic-box-swap! #f` precedes drain & destroy).
(defstruct kv-disk-config
  (store root-dir engine-prefix ssm-decoupled? tokens-per-block)
  final: #t)

(def %disk-config-box        (make-atomic-box #f))
(def (%current-disk-config)  (atomic-box-ref %disk-config-box (memory-order acquire)))
(def *disk-restore-hits*     (make-atomic-fxbox 0))
(def *disk-persist-calls* (make-atomic-fxbox 0))
(def *disk-cartridge-hits* (make-atomic-fxbox 0))
(def *disk-cartridge-tokens* (make-atomic-fxbox 0))
(def *disk-cartridge-persists* (make-atomic-fxbox 0))
(def *disk-fanout-persist-waves* (make-fx-counter 0))
(def *disk-fanout-hydrate-waves* (make-fx-counter 0))
;; Lock-free atom for `*disk-restore-ms*` and atomic `concurrent-table-update!`
;; for `*disk-req-inflight*` RMW and `*disk-hydrate-ct*` insert-once (0 mutexes).
(def *disk-restore-ms*    (atom 0.0))
(def %disk-floor-pressure-fn (make-atomic-box #f))
(def *disk-floor-skips*   (make-atomic-fxbox 0))
(def *disk-dup-hyd-skips* (make-atomic-fxbox 0))
(def *disk-completion-wait-faults* (make-atomic-fxbox 0))
(def (kv-disk-completion-wait-fault-count) => :fixnum
  (atomic-fxbox-ref *disk-completion-wait-faults* (memory-order acquire)))
(def (reset-kv-disk-completion-wait-fault-count!) => :void
  (atomic-fxbox-set! *disk-completion-wait-faults* 0 (memory-order release)) (void))
(def (%disk-await-comp! (comp : Completion)) => :void
  (with-catch
    (lambda (_e) (atomic-fxbox-fetch-add! *disk-completion-wait-faults* 1 (memory-order relaxed)) (void))
    (lambda () (completion-wait! comp) (void))))

(def (kv-disk-set-floor-pressure-fn! fn) => :void
  (atomic-box-set! %disk-floor-pressure-fn (and (procedure? fn) fn) (memory-order release))
  (void))

(def (%disk-floor-pressure-level) => :fixnum
  (let ((fn (atomic-box-ref %disk-floor-pressure-fn (memory-order acquire))))
    (if (not (procedure? fn))
      0
      (let ((res (with-catch
                   (lambda (_e) (atomic-fxbox-fetch-add! *disk-completion-wait-faults* 1 (memory-order relaxed)) 3)
                   (lambda ()
                     (let ((lvl (fn)))
                       (if (fixnum? lvl) lvl 3))))))
        (if (fixnum? res) (:- res :fixnum) 3)))))

(def (%disk-floor-allows-hbm-hydrate?) => :boolean
  (:- (dispatch-residency-disk-hydrate-admissible? #t (%disk-floor-pressure-level)) :boolean))
;; Zero-bubble async COW Tier-3 NVMe prefix persist state (Lane B overlap).
;; Completed COW `kont_seq_t*` snapshots are returned on `*disk-ready-snaps*`
;; so `c-kont-seq-release-all` executes strictly single-owner on the scheduler thread!
(def *disk-req-inflight*   (make-concurrent-table 128 equal? equal?-hash))
(def *disk-all-inflight*   (make-lf-queue))
(def *disk-ready-snaps*    (make-lf-queue))
(def *disk-async-sub*      (make-atomic-fxbox 0))
(def *disk-async-zero-wt*  (make-atomic-fxbox 0))
(def *disk-async-waited*   (make-atomic-fxbox 0))
(def *disk-async-released* (make-atomic-fxbox 0))
(def *disk-async-bg-us*    (make-atomic-fxbox 0))
(def *disk-async-wait-us*  (make-atomic-fxbox 0))
;; Zero-bubble async Tier-3 NVMe prefix hydrate prefetch (Lane B, lock-free CAS `kont_slab_alloc`).
;; Entry vector: `#(comp done-b claimed-b res-box req-id)`.
(def *disk-hydrate-ct*     (make-concurrent-table 128 equal? equal?-hash))
(def *disk-all-hydrates*   (make-lf-queue))
(def *disk-hyd-sub*        (make-atomic-fxbox 0))
(def *disk-hyd-zero-wt*    (make-atomic-fxbox 0))
(def *disk-hyd-waited*     (make-atomic-fxbox 0))
(def *disk-hyd-discarded*  (make-atomic-fxbox 0))
(def *disk-hyd-bg-us*      (make-atomic-fxbox 0))
(def *disk-hyd-wait-us*    (make-atomic-fxbox 0))

(def (record-disk-cartridge-hit! (tokens : :fixnum))
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-hits* 1 (memory-order relaxed))
  (when (fx> tokens 0)
    (atomic-fxbox-fetch-add! *disk-cartridge-tokens* tokens (memory-order relaxed)))
  (void))

(def (record-disk-cartridge-persist!)
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-persists* 1 (memory-order relaxed))
  (void))

(def (fanout-disk-persist-waves-count) => :fixnum
  (fx-counter-ref *disk-fanout-persist-waves*))

(def (fanout-disk-hydrate-waves-count) => :fixnum
  (fx-counter-ref *disk-fanout-hydrate-waves*))

(def (reset-kv-disk-store-stats!)
  => :void
  (atomic-fxbox-set! *disk-restore-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-persist-calls* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-tokens* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-persists* 0 (memory-order release))
  (fx-counter-set! *disk-fanout-persist-waves* 0)
  (fx-counter-set! *disk-fanout-hydrate-waves* 0)
  (atomic-fxbox-set! *disk-async-sub* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-zero-wt* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-waited* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-released* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-bg-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-wait-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-sub* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-zero-wt* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-waited* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-discarded* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-bg-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-wait-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-floor-skips* 0 (memory-order release))
  (atomic-fxbox-set! *disk-dup-hyd-skips* 0 (memory-order release))
  (atom-reset! *disk-restore-ms* 0.0)
  (reset-kv-disk-cot-span-metrics!)
  (void))

(def (kv-disk-store-enabled?)
  => :boolean
  (if (kv-disk-config? (%current-disk-config)) #t #f))


(def (%pvec->u32vector (pvec : :vector) (n : :fixnum))
  (let ((u32 (make-u32vector n 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((v (:- (vector-ref pvec i) :fixnum)))
          (u32vector-set! u32 i (if (fx>= v 0) v 0)))
        (lp (fx+ i 1))))
    u32))

(def (%full-domain-key (cfg : kv-disk-config) (scope-key : :string))
  => :string
  (string-append (:- (kv-disk-config-engine-prefix cfg) :string) scope-key))

;; Persistent-pool Actor-Fanout parallel Tier-3 block persist: derives the `n_full`
;; 32-byte Merkle chain keys once, then executes FIPS 180-4 SHA-256 + atomic
;; temp-file write + POSIX rename across disjoint `[lo, hi)` block ranges.
(def (fanout-disk-persist-prefix! ds
                                        (seq : :t)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := -1))
  => :fixnum
  (let ((seq-blks (emmu-seq-block-count seq)))
    (if (or (not ds) (fx<= n-tokens 0) (fx<= seq-blks 0))
      0
      (let* ((keys-u8 (make-u8vector (fx* seq-blks 32) 0))
             (n-full  (emmu-disk-store-derive-chain-keys! ds tok-u32 n-tokens dom-key keys-u8 seq-blks)))
        (if (fx<= n-full 0)
          0
          (let* ((rc-s32 (make-s32vector n-full 0))
                 (ran-p? (actor-exec-parallel-range!
                           'disk-io n-full
                           (lambda (_tid _sbuf lo hi)
                             (let lp ((b lo))
                               (when (fx< b hi)
                                 (s32vector-set! rc-s32 b
                                   (emmu-disk-store-put-block-keyed! ds seq b keys-u8 (fx* b 32)))
                                 (lp (fx+ b 1)))))
                           min-parallel workers)))
            (when ran-p? (fx-counter-add! *disk-fanout-persist-waves* 1))
            (let lp ((b 0) (written 0) (err? #f))
              (if (fx>= b n-full)
                (if err? -1 written)
                (let ((rc (s32vector-ref rc-s32 b)))
                  (lp (fx+ b 1)
                      (if (fx> rc 0) (fx+ written 1) written)
                      (or err? (fx< rc 0))))))))))))

;; Persistent-pool Actor-Fanout parallel Tier-3 block hydrate: derives the `n_full`
;; 32-byte Merkle chain keys once, concurrently verifies `O_NOFOLLOW` + header +
;; FIPS 180-4 SHA-256 into disjoint `bids-s32[b]` slabs across `W` workers, then
;; assembles ONLY the contiguous verified prefix `[0..k-1]` and releases all
;; trailing speculative blocks `[k..n_full-1]` fail-closed with zero HBM leaks.
(def (fanout-disk-hydrate-prefix! ds
                                        (arena : :t)
                                        (max-blocks : :fixnum)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := -1))
  (if (or (not ds) (fx<= n-tokens 0) (fx<= max-blocks 0))
    (values #f 0)
    (let* ((keys-u8 (make-u8vector (fx* max-blocks 32) 0))
           (n-full  (emmu-disk-store-derive-chain-keys! ds tok-u32 n-tokens dom-key keys-u8 max-blocks)))
      (if (fx<= n-full 0)
        (values #f 0)
        (let* ((bids-s32 (make-s32vector n-full -1))
               (ran-p?   (actor-exec-parallel-range!
                           'disk-io n-full
                           (lambda (_tid _sbuf lo hi)
                             (let lp ((b lo))
                               (when (fx< b hi)
                                 (s32vector-set! bids-s32 b
                                   (emmu-disk-store-load-block-keyed! ds arena keys-u8 (fx* b 32)))
                                 (lp (fx+ b 1)))))
                           min-parallel workers)))
          (when ran-p? (fx-counter-add! *disk-fanout-hydrate-waves* 1))
          (let ((seq (emmu-seq-assemble-from-blocks arena max-blocks bids-s32 n-full)))
            (if seq
              (values seq (emmu-seq-block-count seq))
              (values #f 0))))))))

(def (%persist-u32-with-optional-ssm! (cfg : kv-disk-config) (seq : :t) (u32 : :u32vector)
                                      (lim : :fixnum) (dom : :string) (workers : :fixnum))
  => :fixnum
  (let* ((ds (kv-disk-config-store cfg))
         (tpb (:- (kv-disk-config-tokens-per-block cfg) :fixnum))
         (n (fanout-disk-persist-prefix! ds seq u32 lim dom 4 workers)))
    (if (fx< n 0)
      -1
      (if (and (kv-disk-config-ssm-decoupled? cfg)
               (fx> tpb 0)
               (fx= (fxmodulo lim tpb) 0))
        (let ((s (emmu-disk-store-put-seq-prefix! ds seq u32 lim dom)))
          (if (fx< s 0) -1 (fx+ n s)))
        n))))

(def (%hydrate-u32-with-optional-ssm! (cfg : kv-disk-config) (arena : :t) (max-blocks : :fixnum)
                                      (u32 : :u32vector) (lim : :fixnum)
                                      (dom : :string) (workers : :fixnum))
  (let ((ds (kv-disk-config-store cfg)))
    (if (kv-disk-config-ssm-decoupled? cfg)
      (let* ((out (make-u32vector 1 0))
             (seq (emmu-disk-store-load-prefix! ds arena max-blocks u32 lim dom out))
             (cnt (u32vector-ref out 0)))
        (if (and seq (fx> cnt 0))
          (values seq cnt)
          (values #f 0)))
      (fanout-disk-hydrate-prefix! ds arena max-blocks u32 lim dom 4 workers))))

(def (%seq-retracted-cot-spans seq) => :list
  (let ((lay (and seq (seq-block-isolated-layout seq))))
    (if (block-isolated-kv-layout? lay)
      (block-isolated-retracted-think-spans (:- lay block-isolated-kv-layout))
      '())))

(def (%persist-cot-spans-sidecar! cfg spans u32 lim dom)
  (when (pair? spans)
    (let* ((tpb (fxmax 1 (:- (kv-disk-config-tokens-per-block cfg) :fixnum)))
           (full-toks (fx* (fxquotient lim tpb) tpb))
           (rdir (:- (kv-disk-config-root-dir cfg) :string)))
      (when (fx> full-toks 0)
        (kv-disk-persist-cot-spans! rdir dom u32 full-toks spans)
        (let ((max-end (let lp ((xs spans) (mx 0))
                         (if (null? xs) mx (lp (cdr xs) (fxmax mx (:- (cdar xs) :fixnum)))))))
          (let ((min-full (fx* (fxquotient (fx+ max-end tpb -1) tpb) tpb)))
            (when (and (fx> min-full 0) (fx< min-full full-toks))
              (kv-disk-persist-cot-spans! rdir dom u32 min-full spans)))))))
  (void))

;; Restores and attaches archived `<think>` spans onto a disk-hydrated `seq`.
;; Returns `#f` (and releases `seq`!) fail-closed if the sidecar is corrupt/tampered.
(def (%attach-hydrated-cot-spans! cfg seq u32 loaded-blks dom)
  (let* ((tpb (fxmax 1 (:- (kv-disk-config-tokens-per-block cfg) :fixnum)))
         (htoks (fx* loaded-blks tpb))
         (rdir (:- (kv-disk-config-root-dir cfg) :string))
         (res (kv-disk-load-cot-spans rdir dom u32 htoks)))
    (cond
      ((eq? res 'corrupt)
       (emmu-seq-release-all! seq)
       #f)
      ((pair? res)
       (let ((lay (create-block-isolated-kv-layout 0 '() audit-view?: #f)))
         (for-each
           (lambda (sp)
             (block-isolated-begin-think-span! lay (:- (car sp) :fixnum))
             (block-isolated-close-think-span! lay (:- (cdr sp) :fixnum))
             (block-isolated-archive-think-span! lay))
           res)
         (attach-seq-block-isolated-layout! seq lay))
       #t)
      (else #t))))

(def (kv-disk-persist-prefix! (seq : :t)
                              (pvec : :vector)
                              (n-tokens : :fixnum)
                              (scope-key : :string))
  => :fixnum
  (let ((cfg (%current-disk-config)))
    (if (or (not (kv-disk-config? cfg)) (fx<= n-tokens 0))
      0
      (let* ((lim (fxmin n-tokens (vector-length pvec)))
             (u32 (%pvec->u32vector pvec lim))
             (dom (%full-domain-key cfg scope-key))
             (spans (%seq-retracted-cot-spans seq))
             (n   (%persist-u32-with-optional-ssm! cfg seq u32 lim dom 4)))
        (when (fx>= n 0)
          (%persist-cot-spans-sidecar! cfg spans u32 lim dom)
          (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
        (if (fx> n 0) n 0)))))


(def (kv-disk-store-metrics)
  (let* ((cfg (%current-disk-config))
         (ds (and (kv-disk-config? cfg) (kv-disk-config-store cfg))))
    (if (not ds)
      (hash ("enabled" #f)
            ("ssm_decoupled_cartridge" #f)
            ("used_bytes" 0)
            ("max_bytes" 0)
            ("entries" 0)
            ("put_blocks" 0)
            ("hit_blocks" 0)
            ("miss_lookups" 0)
            ("dedup_skips" 0)
            ("evictions" 0)
            ("corrupt_rejects" 0)
            ("restore_hits" 0)
            ("persist_calls" 0)
            ("cartridge_hits" 0)
            ("cartridge_tokens" 0)
            ("cartridge_persists" 0)
            ("fanout_persist_waves" 0)
            ("fanout_hydrate_waves" 0)
            ("async_persists_submitted" 0)
            ("async_persists_overlapped_zero_wait" 0)
            ("async_persists_waited" 0)
            ("async_snaps_released" 0)
            ("async_persist_bg_ms" 0.0)
            ("async_persist_wait_ms" 0.0)
            ("async_hydrates_submitted" 0)
            ("async_hydrates_zero_wait" 0)
            ("async_hydrates_partial_wait" 0)
            ("async_hydrates_discarded" 0)
            ("async_hydrate_bg_ms" 0.0)
            ("async_hydrate_wait_ms" 0.0)
            ("floor_pressure_skips" 0)
            ("dup_hydrate_skips" 0)
            ("restore_ms_total" 0.0))
      (hash ("enabled" #t)
            ("ssm_decoupled_cartridge" (kv-disk-config-ssm-decoupled? cfg))
            ("used_bytes" (emmu-disk-store-used-bytes ds))
            ("max_bytes" (emmu-disk-store-max-bytes ds))
            ("entries" (emmu-disk-store-entry-count ds))
            ("put_blocks" (emmu-disk-store-put-blocks ds))
            ("hit_blocks" (emmu-disk-store-hit-blocks ds))
            ("miss_lookups" (emmu-disk-store-miss-lookups ds))
            ("dedup_skips" (emmu-disk-store-dedup-skips ds))
            ("evictions" (emmu-disk-store-evictions ds))
            ("corrupt_rejects" (emmu-disk-store-corrupt-rejects ds))
            ("restore_hits" (atomic-fxbox-ref *disk-restore-hits* (memory-order acquire)))
            ("persist_calls" (atomic-fxbox-ref *disk-persist-calls* (memory-order acquire)))
            ("cartridge_hits" (atomic-fxbox-ref *disk-cartridge-hits* (memory-order acquire)))
            ("cartridge_tokens" (atomic-fxbox-ref *disk-cartridge-tokens* (memory-order acquire)))
            ("cartridge_persists" (atomic-fxbox-ref *disk-cartridge-persists* (memory-order acquire)))
            ("fanout_persist_waves" (fanout-disk-persist-waves-count))
            ("fanout_hydrate_waves" (fanout-disk-hydrate-waves-count))
            ("async_persists_submitted" (atomic-fxbox-ref *disk-async-sub* (memory-order acquire)))
            ("async_persists_overlapped_zero_wait" (atomic-fxbox-ref *disk-async-zero-wt* (memory-order acquire)))
            ("async_persists_waited" (atomic-fxbox-ref *disk-async-waited* (memory-order acquire)))
            ("async_snaps_released" (atomic-fxbox-ref *disk-async-released* (memory-order acquire)))
            ("async_persist_bg_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-async-bg-us* (memory-order acquire))) 1000.0))
            ("async_persist_wait_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-async-wait-us* (memory-order acquire))) 1000.0))
            ("async_hydrates_submitted" (atomic-fxbox-ref *disk-hyd-sub* (memory-order acquire)))
            ("async_hydrates_zero_wait" (atomic-fxbox-ref *disk-hyd-zero-wt* (memory-order acquire)))
            ("async_hydrates_partial_wait" (atomic-fxbox-ref *disk-hyd-waited* (memory-order acquire)))
            ("async_hydrates_discarded" (atomic-fxbox-ref *disk-hyd-discarded* (memory-order acquire)))
            ("async_hydrate_bg_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-hyd-bg-us* (memory-order acquire))) 1000.0))
            ("async_hydrate_wait_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-hyd-wait-us* (memory-order acquire))) 1000.0))
            ("floor_pressure_skips" (atomic-fxbox-ref *disk-floor-skips* (memory-order acquire)))
            ("dup_hydrate_skips" (atomic-fxbox-ref *disk-dup-hyd-skips* (memory-order acquire)))
            ("completion_wait_faults" (kv-disk-completion-wait-fault-count))
            ("cot_span_sidecar" (kv-disk-cot-span-metrics-hash))
            ("restore_ms_total" (atom-deref *disk-restore-ms*))))))

