;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Split Gate+Up (`ffn_gate_exps` + `ffn_up_exps`) & Multi-Quant Superblock
;;; (`IQ4_XS`/`Q4_K`/`Q5_K`/`Q6_K`/`Q8_0`/`Q4_0`) Operations for the Law 32/36
;;; Pre-Wired Expert Slab Driver (`runtime/wavefront/pre-wired-split-moe-ops.ss`).
;;;
;;; Keeps `pre-wired-transient-staging.ss` and `pre-wired-expert-slab-driver.ss`
;;; compact while providing 0-ULP split 4-slice Gate+Up (`<= 11` buffers) and
;;; 8-slice Down-Accum (`<= 12` buffers) dispatch packing with zero monolithic
;;; expert tensor allocations.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b!
                 pack-gpu-barrier-256b!
                 tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/std/lease/belady-moe-envelope-residency belady-staging-write-safe?)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-worker-fanout
                 actor-staging-copy-inner-stripes
                 actor-staging-direct-nocache-vm-map-free?
                 actor-staging-3tensor-fanout
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count
                 staging-ring-hit-admissible?
                 staging-ring-write-slot-safe?
                 actor-staging-lookahead-admissible?
                 overram-piggyback-lookahead-cap
                 two-hop-corouter-lookahead-admissible?
                 staging-ring-lookahead-slot-safe?
                 +staging-ring-max-credits+
                 staging-ring-credit-inc
                 staging-ring-credit-decay
                 staging-ring-second-chance-action
                 staging-ring-second-chance-action-with-inflight
                 staging-ring-lookahead-credit-safe?
                 staging-ring-lookahead-async-safe?
                 async-lookahead-gpu-bind-safe?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in "./actor-staging-overlap.ss"
                 current-wave-actor-scheduler
                 actor-staging-overlap-dispatch!)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        "device-program.ss"
        "wavefront-residency-algebra.ss"
        "pre-wired-transient-staging.ss"
        "lumi-nocache-slab.ss"
        "expert-slab-split-ind.ss"
        "pre-wired-split-moe-core.ss")

(export
  +split-ggml-q4-0+
  +split-ggml-q5-0+
  +split-ggml-q8-0+
  +split-ggml-q4-k+
  +split-ggml-q5-k+
  +split-ggml-q6-k+
  +split-ggml-iq4-xs+
  split-gu-dtype-supported?
  split-dn-dtype-supported?
  pre-wired-ndb1-min-stage-cap
  pre-wired-select-adaptive-stage-cap
  pre-wired-select-overram-l2-stage-cap
  (struct-out pre-wired-split-up-staging)
  pre-wired-split-up-staging-create!
  pre-wired-split-up-staging-close!
  pre-wired-split-up-staging-set-layer-stride!
  pre-wired-split-up-staging-stage-chunk!
  pre-wired-split-reap-pending-lookahead!
  pre-wired-split-stage-chunk-with-preadvise!
  current-wave-actor-scheduler
  pre-wired-split-stage-chunk-overlap-actor!
  pre-wired-split-up-advise-expert!
  pre-wired-split-resolve-layer-psos
  pre-wired-split-build-4args
  pre-wired-split-pack-b1-dispatches!
  pre-wired-split-pack-batch-dispatches!
  pre-wired-split-pack-concurrent-grouped-moe!
  pre-wired-split-pack-grouped-dispatches!
  pre-wired-split-attach-ind!
  pre-wired-split-attach-t2-ring!
  pre-wired-split-sync-ind-t2-unbind-slot!
  pre-wired-split-sync-ind-t2-bind-slot!
  pre-wired-split-sync-ind-unbind!
  pre-wired-split-sync-ind-bind!
  pre-wired-split-sync-ind-bind-u64!
  pre-wired-split-sync-ind-bind-surge-u64!
  pre-wired-split-sync-ind-unbind-eid!
  pre-wired-split-set-surge-cap-extra!
  pre-wired-split-set-q2-surge-cap-extra!
  pre-wired-split-try-ind!
  pre-wired-split-try-ind-b1!
  pre-wired-split-ind-batch-ready?
  pre-wired-split-t2-direct-ready?
  pre-wired-split-ind-batch-1cb-hits
  pre-wired-split-ind-batch-sb-compiles
  pre-wired-split-ind-sb-misses
  pre-wired-split-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; Synchronize `O(1)` Tier-2 reverse map `ring-le2s` on slot replacement (`0 B` extra GPU RAM).
(def (%t2-ring-replace-slot-map!
       (rlayer : :s32vector) (reid : :s32vector) (rcred : :s32vector) (rle2s : :vector)
       (slot : :fixnum) (new-li : :fixnum) (new-eid : :fixnum)) => :void
  (let ((ol (s32vector-ref rlayer slot))
        (oe (s32vector-ref reid slot))
        (nl (vector-length rle2s)))
    (when (and (fx>= ol 0) (fx< ol nl) (fx>= oe 0))
      (let ((ov (:- (vector-ref rle2s ol) :s32vector)))
        (when (and (fx< oe (s32vector-length ov)) (fx= (s32vector-ref ov oe) slot))
          (s32vector-set! ov oe -1))))
    (s32vector-set! rlayer slot new-li)
    (s32vector-set! reid slot new-eid)
    (s32vector-set! rcred slot 0)
    (when (and (fx>= new-li 0) (fx< new-li nl) (fx>= new-eid 0))
      (let ((nv (:- (vector-ref rle2s new-li) :s32vector)))
        (when (fx< new-eid (s32vector-length nv))
          (s32vector-set! nv new-eid slot)))))
  (void))

;; Unified 1-pass 3-tensor (`gate` + `up` + `down`) N:M Multicore Actor staging
;; with zero-extra-RAM Cross-Layer Tier-2 Staging Ring L2 Victim Cache (`SMH-1c`/`SMH-1d`):
;;   - Pass 1: Zero-copy L2 ring lookup (`ring-slot-layer[s] == li && ring-slot-eid[s] == e`);
;;             ring hits pay `0` NVMe faults, `0` `memcpy`, `0` `madvise`, `0 B` extra RAM!
;;   - Pass 2: 3-domain QSBR WAR-safe clock slot allocation for misses (`slot-gpu-ep <= completed-ep`).
;;   - Pass 3: Flattens misses into `3 * miss-cnt` disjoint `(gate, up, down)` tensor slices via
;;             `actor-staging-3tensor-fanout` with `miss-cnt >= 1` async `MADV_DONTNEED` decoupling
;;             onto the single-writer VM-map Actor (`CE-8` serialized `vm_map_lock`, `ΔSwapouts = 0`).
(def (%find-free-pla (pla : :vector)) => :fixnum
  (let ((n (vector-length pla)))
    (let lp ((i 0))
      (cond ((fx>= i n) -1)
            ((not (vector-ref pla i)) i)
            (else (lp (fx+ i 1)))))))

;; Reap completed (or `target-li`-matching) decoupled async `F_NOCACHE` lookahead
;; DMA tickets and publish their GPU indirection bindings strictly after release
;; (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §12).
(def (pre-wired-split-reap-pending-lookahead!
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       prog
       pool-opt
       (target-li : :fixnum := -1)) => :fixnum
  (let* ((pla  (pre-wired-transient-staging-pending-la-entries stg))
         (rinf (pre-wired-transient-staging-ring-slot-inflight stg))
         (n    (vector-length pla))
         (reaped 0))
    (do ((j 0 (fx+ j 1))) ((fx>= j n))
      (let ((ent (vector-ref pla j)))
        (when (vector? ent)
          (let* ((s    (:- (vector-ref ent 0) :fixnum))
                 (tli  (:- (vector-ref ent 1) :fixnum))
                 (te   (:- (vector-ref ent 2) :fixnum))
                 (tks  (vector-ref ent 3))
                 (nt   (:- (vector-ref ent 4) :fixnum))
                 (done?
                   (if (and (fx>= target-li 0) (fx= tli target-li))
                     (let ((rc (gpu-prog-await-async-io-tickets! prog tks nt)))
                       (when (not (fx= rc 0))
                         (error "pre-wired-split-reap-pending-lookahead!: async lookahead failed" tli te rc))
                       #t)
                     (let ((pr (gpu-prog-poll-async-io-tickets! prog tks nt)))
                       (when (fx< pr 0)
                         (error "pre-wired-split-reap-pending-lookahead!: async lookahead poll error" tli te pr))
                       (fx= pr 0)))))
            (when done?
              (u8vector-set! rinf s 0)
              (vector-set! pla j #f)
              (when (and pool-opt (async-lookahead-gpu-bind-safe? #t #f))
                (let* ((lslab (pre-wired-transient-staging-lumi-slab stg))
                       (sg-fn (and (lumi-nocache-slab? lslab)
                                   (lambda (l e) (lumi-nocache-slab-lookup-surge-slot lslab l e))))
                       (q2-rf (and (lumi-nocache-slab? lslab)
                                   (lambda (l e)
                                     (let ((q2s (lumi-nocache-slab-lookup-q2-surge-slot lslab l e)))
                                       (if (fx>= q2s 0)
                                         (let-values (((ga ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs lslab l q2s)))
                                           (pre-wired-split-sync-ind-bind-surge-u64! stg-up prog l e ga ua da)
                                           #t)
                                         #f))))))
                  (pre-wired-split-sync-ind-t2-bind-slot! stg-up prog pool-opt s tli te sg-fn q2-rf)))
              (set! (pre-wired-transient-staging-madvise-prefetches stg)
                (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
              (set! (pre-wired-transient-staging-async-la-reaped stg)
                (fx+ (pre-wired-transient-staging-async-la-reaped stg) 1))
              (set! reaped (fx+ reaped 1)))))))
    reaped))

(def (pre-wired-split-stage-chunk-with-preadvise!
       (stg : pre-wired-transient-staging)
       sup-opt
       (sp? : :boolean)
       (gu-path : :string) (gu-base-off : :integer)
       (up-path : :string) (up-base-off : :integer)
       (dn-path : :string) (dn-base-off : :integer)
       (li : :fixnum)
       (chunk-eids : :list)
       (completed-epoch : :fixnum)
       (pool-opt #f)
       (lookahead-spec #f)) => :s32vector
  (let* ((cnt (length chunk-eids))
         (sc  (pre-wired-transient-staging-stage-cap stg))
         (has-up? (and sp? (pre-wired-split-up-staging? sup-opt))))
    (if (not has-up?)
      (begin
        (when (and (not (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg)))
                   (ect-moe-stage-chunk-preadvise? cnt sc))
          (let ((prog (pre-wired-transient-staging-prog stg))
                (fgs  (pre-wired-transient-layer-gu-stride stg li))
                (fds  (pre-wired-transient-layer-dn-stride stg li)))
            (for-each
              (lambda (e-raw)
                (let ((e (:- e-raw :fixnum)))
                  (gpu-prog-advise-file-range! prog gu-path (+ gu-base-off (* e fgs)) fgs)
                  (gpu-prog-advise-file-range! prog dn-path (+ dn-base-off (* e fds)) fds)))
              chunk-eids)))
        (pre-wired-transient-stage-chunk!
          stg gu-base-off dn-base-off chunk-eids completed-epoch layer-idx: li pool-opt: pool-opt))
      (let* ((stg-up (:- sup-opt pre-wired-split-up-staging))
             (prog   (pre-wired-transient-staging-prog stg))
             (mi     (pre-wired-transient-staging-mmap-idx stg))
             (sgu    (pre-wired-transient-staging-stage-gu-buf stg))
             (sdn    (pre-wired-transient-staging-stage-dn-buf stg))
             (sup    (pre-wired-split-up-staging-stage-up-buf stg-up))
             (gs     (pre-wired-transient-staging-gu-stride stg))
             (ds     (pre-wired-transient-staging-dn-stride stg))
             (us     (pre-wired-split-up-staging-up-stride stg-up))
             (fgs    (if (fx>= li 0) (pre-wired-transient-layer-gu-stride stg li) gs))
             (fds    (if (fx>= li 0) (pre-wired-transient-layer-dn-stride stg li) ds))
             (uv     (pre-wired-split-up-staging-layer-up-strides stg-up))
             (fus    (if (and (fx>= li 0) (fx< li (vector-length uv))) (vector-ref uv li) us))
             (E      (pre-wired-transient-staging-n-experts stg))
             (e2s    (pre-wired-transient-staging-stage-e2s stg)))
        (when (fx> cnt sc)
          (error "pre-wired-split-stage-chunk-with-preadvise!: BE-1b staging overflow" cnt sc))
        (pre-wired-split-reap-pending-lookahead! stg stg-up prog pool-opt li)
        (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! e2s e -1))
        (set! (pre-wired-transient-staging-ring-used-cnt stg) 0)
        (when (fx> cnt 0)
            (let* ((rlayer   (pre-wired-transient-staging-ring-slot-layer stg))
                   (reid     (pre-wired-transient-staging-ring-slot-eid stg))
                   (rep      (pre-wired-transient-staging-ring-slot-gpu-ep stg))
                   (rcred    (pre-wired-transient-staging-ring-slot-credits stg))
                   (rinf     (pre-wired-transient-staging-ring-slot-inflight stg))
                   (pla      (pre-wired-transient-staging-pending-la-entries stg))
                   (lslab    (pre-wired-transient-staging-lumi-slab stg))
                   (sg-fn    (and (lumi-nocache-slab? lslab)
                                  (lambda (l e) (lumi-nocache-slab-lookup-surge-slot lslab l e))))
                   (q2-rf    (and (lumi-nocache-slab? lslab)
                                  (lambda (l e)
                                    (let ((q2s (lumi-nocache-slab-lookup-q2-surge-slot lslab l e)))
                                      (if (fx>= q2s 0)
                                        (let-values (((ga ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs lslab l q2s)))
                                          (pre-wired-split-sync-ind-bind-surge-u64! stg-up prog l e ga ua da)
                                          #t)
                                        #f)))))
                   (rle2s    (pre-wired-transient-staging-ring-le2s stg))
                   (rle2s-li (and (fx>= li 0) (fx< li (vector-length rle2s))
                                  (:- (vector-ref rle2s li) :s32vector)))
                   (rused    (pre-wired-transient-staging-ring-used-slots stg))
                   (pinned   (make-u8vector sc 0))
                   (used-n   0)
                   (miss-e   (make-s32vector cnt 0))
                   (miss-s   (make-s32vector cnt 0))
                   (miss-n   0)
                   (hit-n    0))
              ;; Pass 1: O(1) zero-copy Surge + L2 ring lookup across `stage-cap` pre-wired slots;
              ;; boosts bounded second-chance hit credit so warm Tier-2 experts survive cold bursts.
              (for-each
                (lambda (e-raw)
                  (let* ((e (:- e-raw :fixnum))
                         (sg-hit? (and sg-fn (fx>= (:- (sg-fn li e) :fixnum) 0)))
                         (s (if (and (not sg-hit?) rle2s-li (fx>= e 0) (fx< e (s32vector-length rle2s-li)))
                              (s32vector-ref rle2s-li e)
                              -1)))
                    (cond
                      (sg-hit?
                       (set! hit-n (fx+ hit-n 1)))
                      ((and (fx>= s 0) (fx< s sc)
                            (fx= (u8vector-ref pinned s) 0)
                            (fx= (u8vector-ref rinf s) 0)
                            (staging-ring-hit-admissible? (s32vector-ref rlayer s) (s32vector-ref reid s) li e))
                       (u8vector-set! pinned s 1)
                       (s32vector-set! rcred s (staging-ring-credit-inc (s32vector-ref rcred s) +staging-ring-max-credits+))
                       (s32vector-set! e2s e s)
                       (s32vector-set! rused used-n s)
                       (when pool-opt
                         (pre-wired-split-sync-ind-t2-bind-slot! stg-up prog pool-opt s li e sg-fn q2-rf))
                       (set! used-n (fx+ used-n 1))
                       (set! hit-n (fx+ hit-n 1)))
                      (else
                       (s32vector-set! miss-e miss-n e)
                       (set! miss-n (fx+ miss-n 1))))))
                chunk-eids)
            (when (fx> hit-n 0)
              (set! (pre-wired-transient-staging-stage-ring-hits stg)
                (fx+ (pre-wired-transient-staging-stage-ring-hits stg) hit-n)))
            ;; Pass 2: Single-pass bounded Shannon second-chance (`CLOCK-Pro / LFU-Credit`)
            ;; 3-domain QSBR WAR-safe + inflight-safe slot allocation (`<= sc` steps).
            (let ((hand (pre-wired-transient-staging-ring-clock-hand stg)))
              (do ((mi-i 0 (fx+ mi-i 1))) ((fx>= mi-i miss-n))
                (let ((e (s32vector-ref miss-e mi-i)))
                  (let scan ((tries 0) (cur hand) (best-fb -1) (best-cr 999))
                    (if (fx>= tries sc)
                      (if (fx< best-fb 0)
                        (error "pre-wired-split-stage-chunk-with-preadvise!: BE-1b/SMH-1d ring WAR race"
                               miss-n sc completed-epoch)
                        (begin
                          (when pool-opt
                            (pre-wired-split-sync-ind-t2-unbind-slot! stg-up prog pool-opt best-fb sg-fn q2-rf))
                          (u8vector-set! pinned best-fb 1)
                          (%t2-ring-replace-slot-map! rlayer reid rcred rle2s best-fb li e)
                          (s32vector-set! e2s e best-fb)
                          (s32vector-set! miss-s mi-i best-fb)
                          (s32vector-set! rused used-n best-fb)
                          (set! used-n (fx+ used-n 1))
                          (set! hand (fxremainder (fx+ best-fb 1) sc))))
                      (let* ((cr  (s32vector-ref rcred cur))
                             (act (staging-ring-second-chance-action-with-inflight
                                    (not (fx= (u8vector-ref pinned cur) 0))
                                    (not (fx= (u8vector-ref rinf cur) 0))
                                    (s32vector-ref rep cur)
                                    completed-epoch
                                    cr)))
                        (cond
                          ((eq? act 'evict)
                           (when pool-opt
                             (pre-wired-split-sync-ind-t2-unbind-slot! stg-up prog pool-opt cur sg-fn q2-rf))
                           (u8vector-set! pinned cur 1)
                           (%t2-ring-replace-slot-map! rlayer reid rcred rle2s cur li e)
                           (s32vector-set! e2s e cur)
                           (s32vector-set! miss-s mi-i cur)
                           (s32vector-set! rused used-n cur)
                           (set! used-n (fx+ used-n 1))
                           (set! hand (fxremainder (fx+ cur 1) sc)))
                          ((eq? act 'decay)
                           (let ((ncr (staging-ring-credit-decay cr)))
                             (s32vector-set! rcred cur ncr)
                             (if (fx< ncr best-cr)
                               (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) cur ncr)
                               (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) best-fb best-cr))))
                          (else
                           (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) best-fb best-cr))))))))
              (set! (pre-wired-transient-staging-ring-clock-hand stg) hand))
            (set! (pre-wired-transient-staging-ring-used-cnt stg) used-n)
            ;; Pass 3: Direct `F_NOCACHE` async sub-stripe DMA (when `ev-chunk? = #t`: ZERO
            ;; `MADV_WILLNEED`/`MADV_DONTNEED`, ZERO `vm_map_lock`) or warm in-RAM `memcpy`
            ;; strictly for ring misses (`miss-n`), ZERO work on ring hits!
            (when (fx> miss-n 0)
              (let* ((ev-chunk? (or (fx> cnt 8) (pre-wired-transient-staging-cold-dontneed? stg)))
                     (direct?   (actor-staging-direct-nocache-vm-map-free? ev-chunk? #t)))
                (if direct?
                  ;; True N:M non-blocking async Direct `F_NOCACHE` sub-stripe staging
                  ;; (`ActorStagingAndDelimitedContinuationOverlapLaw.lean` §9-§10):
                  ;; splits each `(gate, up, down)` slice into `640 KiB` NVMe-aligned stripes
                  ;; via unified `gpu-prog-copy-mmap-stripes-async!` (unbounded by SMP carrier
                  ;; count `M`, ZERO global `dispatch-mu` lock, ZERO SMP carrier pinning!),
                  ;; and optionally bundles up to `2` evidence-gated Co-Router lookahead cold
                  ;; experts for `li + 1` into the exact same parallel NVMe wave (`0 B` page
                  ;; cache bloat, Belady `slot-layer < li` non-clobber!).
                  (let* ((st-sz  +actor-staging-nvme-stripe-bytes+)
                         (mh?    (and (vector? lookahead-spec) (fx>= (vector-length lookahead-spec) 3) (eq? (vector-ref lookahead-spec 0) 'multi-hop)))
                         (la-nl  (cond (mh? (:- (vector-ref lookahead-spec 1) :fixnum))
                                       ((and (vector? lookahead-spec) (fx>= (vector-length lookahead-spec) 6)) (:- (vector-ref lookahead-spec 1) :fixnum))
                                       (else 0)))
                         (la-its (cond (mh? (vector-ref lookahead-spec 2))
                                       ((and (vector? lookahead-spec) (fx>= (vector-length lookahead-spec) 6))
                                        (let ((nli (:- (vector-ref lookahead-spec 0) :fixnum))
                                              (gb  (vector-ref lookahead-spec 3)) (ub (vector-ref lookahead-spec 4)) (db (vector-ref lookahead-spec 5)))
                                          (map (lambda (pr) (vector nli (:- (car pr) :fixnum) (:- (cdr pr) :fixnum) gb ub db))
                                               (vector-ref lookahead-spec 2))))
                                       (else '())))
                         (la-cap (overram-piggyback-lookahead-cap miss-n))
                         (la-li  (make-s32vector 3 -1)) (la-e (make-s32vector 3 0)) (la-s (make-s32vector 3 0))
                         (la-gbv (make-vector 3 0)) (la-ubv (make-vector 3 0)) (la-dbv (make-vector 3 0))
                         (la-n   0))
                    ;; Select up to `la-cap <= 3` Belady-safe, credit-safe (`credits == 0`), evidence-gated 2-hop lookahead slots.
                    (when (and pool-opt (pair? la-its) (fx> la-cap 0))
                      (let ((lhand (pre-wired-transient-staging-ring-clock-hand stg)))
                        (for-each
                          (lambda (it)
                            (let* ((tli    (:- (vector-ref it 0) :fixnum))
                                   (cand-e (:- (vector-ref it 1) :fixnum))
                                   (cand-f (:- (vector-ref it 2) :fixnum))
                                   (lfgs   (if (and (fx>= tli 0) (fx< tli la-nl)) (pre-wired-transient-layer-gu-stride stg tli) 0))
                                   (lfds   (if (and (fx>= tli 0) (fx< tli la-nl)) (pre-wired-transient-layer-dn-stride stg tli) 0))
                                   (lfus   (if (and (fx>= tli 0) (fx< tli (vector-length uv))) (vector-ref uv tli) 0))
                                   (in-t1? (and (fx>= tli 0) (fx< tli la-nl)
                                                (or (fx>= (pre-wired-pool-lookup-slot pool-opt tli cand-e) 0)
                                                    (and sg-fn (fx>= (:- (sg-fn tli cand-e) :fixnum) 0)))))
                                   (rle2-t (and (fx>= tli 0) (fx< tli (vector-length rle2s)) (:- (vector-ref rle2s tli) :s32vector)))
                                   (t2s    (if (and rle2-t (fx>= cand-e 0) (fx< cand-e (s32vector-length rle2-t))) (s32vector-ref rle2-t cand-e) -1))
                                   (in-t2? (and (fx>= t2s 0) (fx< t2s sc)
                                                (staging-ring-hit-admissible? (s32vector-ref rlayer t2s) (s32vector-ref reid t2s) tli cand-e))))
                              (when (and (> lfgs 0) (> lfus 0) (> lfds 0)
                                         (two-hop-corouter-lookahead-admissible? #t in-t1? in-t2? li tli la-nl miss-n la-n la-cap cand-f 2))
                                (let lscan ((tries 0) (cur lhand))
                                  (when (fx< tries sc)
                                    (if (staging-ring-lookahead-async-safe?
                                          (not (fx= (u8vector-ref pinned cur) 0)) (not (fx= (u8vector-ref rinf cur) 0))
                                          (s32vector-ref rep cur) completed-epoch (s32vector-ref rlayer cur) li (s32vector-ref rcred cur))
                                      (begin
                                        (pre-wired-split-sync-ind-t2-unbind-slot! stg-up prog pool-opt cur sg-fn q2-rf)
                                        (u8vector-set! pinned cur 1)
                                        (%t2-ring-replace-slot-map! rlayer reid rcred rle2s cur tli cand-e)
                                        (when (fx< used-n sc) (s32vector-set! rused used-n cur) (set! used-n (fx+ used-n 1)))
                                        (s32vector-set! la-li la-n tli) (s32vector-set! la-e la-n cand-e) (s32vector-set! la-s la-n cur)
                                        (vector-set! la-gbv la-n (vector-ref it 3)) (vector-set! la-ubv la-n (vector-ref it 4)) (vector-set! la-dbv la-n (vector-ref it 5))
                                        (set! la-n (fx+ la-n 1))
                                        (set! lhand (fxremainder (fx+ cur 1) sc)))
                                      (lscan (fx+ tries 1) (fxremainder (fx+ cur 1) sc))))))))
                          la-its)
                        (when (fx> la-n 0)
                          (set! (pre-wired-transient-staging-ring-clock-hand stg) lhand)
                          (set! (pre-wired-transient-staging-ring-used-cnt stg) used-n))))
                    ;; Co-batch `li` required misses (`miss-n`) and confident `li+1`/`li+2` lookahead experts
                    ;; into ONE parallel `F_NOCACHE` NVMe queue, await completion strictly before GPU `e2addr` bind.
                    (let* ((ng (actor-staging-stripe-count fgs st-sz)) (nu (actor-staging-stripe-count fus st-sz)) (nd (actor-staging-stripe-count fds st-sz))
                           (la-io (let ilp ((i 0) (acc 0))
                                    (if (fx>= i la-n) acc
                                      (let ((tli (s32vector-ref la-li i)))
                                        (ilp (fx+ i 1)
                                             (fx+ acc (fx+ (actor-staging-stripe-count (pre-wired-transient-layer-gu-stride stg tli) st-sz)
                                                           (fx+ (actor-staging-stripe-count (vector-ref uv tli) st-sz)
                                                                (actor-staging-stripe-count (pre-wired-transient-layer-dn-stride stg tli) st-sz)))))))))
                           (tks   (make-s32vector (fxmax 1 (fx+ (fx* miss-n (fx+ ng (fx+ nu nd))) la-io)) -1))
                           (n-tks 0))
                      (do ((i 0 (fx+ i 1))) ((fx>= i miss-n))
                        (let ((e (s32vector-ref miss-e i)) (s (s32vector-ref miss-s i)))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs tks n-tks st-sz))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ up-base-off (* e fus)) sup (* s us) fus tks n-tks st-sz))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds tks n-tks st-sz))))
                      (do ((i 0 (fx+ i 1))) ((fx>= i la-n))
                        (let* ((tli (s32vector-ref la-li i)) (e (s32vector-ref la-e i)) (s (s32vector-ref la-s i))
                               (lfgs (pre-wired-transient-layer-gu-stride stg tli)) (lfus (vector-ref uv tli)) (lfds (pre-wired-transient-layer-dn-stride stg tli)))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ (vector-ref la-gbv i) (* e lfgs)) sgu (* s gs) lfgs tks n-tks st-sz))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ (vector-ref la-ubv i) (* e lfus)) sup (* s us) lfus tks n-tks st-sz))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! prog mi (+ (vector-ref la-dbv i) (* e lfds)) sdn (* s ds) lfds tks n-tks st-sz))))
                      (when (fx> n-tks 0)
                        (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
                          (when (not (fx= arc 0))
                            (error "pre-wired-split-stage-chunk-with-preadvise!: async direct staging failed" li n-tks arc))))
                      (when (and (fx> la-n 0) pool-opt (async-lookahead-gpu-bind-safe? #t #f))
                        (do ((i 0 (fx+ i 1))) ((fx>= i la-n))
                          (pre-wired-split-sync-ind-t2-bind-slot! stg-up prog pool-opt (s32vector-ref la-s i) (s32vector-ref la-li i) (s32vector-ref la-e i) sg-fn q2-rf))
                        (set! (pre-wired-transient-staging-madvise-prefetches stg)
                          (fx+ (pre-wired-transient-staging-madvise-prefetches stg) la-n)))))
                  ;; Warm in-RAM page-cache memcpy path (`ev-chunk? = #f`) via N:M Actor pool.
                  (let* ((procs     (fxmax 1 (host-os-port-processor-count)))
                         (stripes   (actor-staging-copy-inner-stripes (max fgs (max fus fds))))
                         (n-slices  (fx* 3 miss-n))
                         (eff-w     (actor-staging-3tensor-fanout miss-n procs stripes #f))
                         (stage-1slice!
                           (lambda (t)
                             (let* ((idx  (fxquotient t 3))
                                    (kind (fxremainder t 3))
                                    (e    (s32vector-ref miss-e idx))
                                    (s    (s32vector-ref miss-s idx))
                                    (rc   (case kind
                                            ((0) (gpu-prog-copy-mmap-to-buf! prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs #f))
                                            ((1) (gpu-prog-copy-mmap-to-buf! prog mi (+ up-base-off (* e fus)) sup (* s us) fus #f))
                                            (else (gpu-prog-copy-mmap-to-buf! prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds #f)))))
                               (when (not (fx= rc 0))
                                 (error "pre-wired-split-stage-chunk-with-preadvise!: 3-tensor mmap-to-buf copy failed"
                                        e s kind rc))))))
                    (if (fx<= eff-w 1)
                      (let lp ((t 0))
                        (when (fx< t n-slices)
                          (stage-1slice! t)
                          (lp (fx+ t 1))))
                      (pre-wired-split-stage-chunk-overlap-actor!
                        #f n-slices
                        (lambda (_tid _scratch lo hi)
                          (let lp ((t lo))
                            (when (fx< t hi)
                              (stage-1slice! t)
                              (lp (fx+ t 1)))))
                        #f
                        eff-workers: eff-w))))
                (when pool-opt
                  (do ((i 0 (fx+ i 1))) ((fx>= i miss-n))
                    (pre-wired-split-sync-ind-t2-bind-slot!
                      stg-up prog pool-opt (s32vector-ref miss-s i) li (s32vector-ref miss-e i) sg-fn q2-rf)))
                (set! (pre-wired-transient-staging-stage-copies stg)
                  (fx+ (pre-wired-transient-staging-stage-copies stg) miss-n))))))
        e2s))))

;; Delegate to unified `actor-staging-overlap.ss` SSOT (zero duplicated overlap code).
(def (pre-wired-split-stage-chunk-overlap-actor!
       (sched-opt : :t)
       (n-items : :fixnum)
       (worker-fn : :procedure)
       (evict-mmap? : :boolean := #f)
       eff-workers: (eff-w-opt : :fixnum := 0)) => :fixnum
  (actor-staging-overlap-dispatch! sched-opt n-items worker-fn evict-mmap? eff-workers: eff-w-opt))

;; Pack B>1 split Gate+Up (`groups-4` × 4-slice batch) + Down (`groups-8` × 8-slice batch).
;; Returns total MoE dispatch records packed (`ng4 + ng8`).
(def (pre-wired-split-pack-batch-dispatches!
       prog (tape : :u8vector)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum) (B : :fixnum) (E : :fixnum) (K : :fixnum)
       (H : :fixnum) (ff-e : :fixnum) (act : :fixnum)
       (pso-gub : :fixnum) (pso-dnb : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t) (w-eids : :list) (ids-u32 : :u32vector)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (bks : :u32vector)
       (bk-id : :fixnum) (h-bks : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum)
       (wi : :fixnum)) => :fixnum
  (let* ((tot-p   (fx* B K))
         (gx-gu   (%ceil-div ff-e 4))
         (gx-dn   (%ceil-div H 4))
         (g4s     (pre-wired-transient-chunk-by-n w-eids 4))
         (g8s     (pre-wired-transient-chunk-by-n w-eids 8))
         (ng4     (length g4s))
         (ng8     (length g8s))
         (all-gs  (append g4s g8s)))
    (pre-wired-transient-pack-batch-bks! all-gs ids-u32 tot-p E pstr-u32 gmap bks)
    (when (fx> (fx+ ng4 ng8) 0)
      (gpu-prog-write-u32! prog bk-id 0 bks (fx* (fx+ ng4 ng8) pstr-u32)))
    (let lp4 ((gs g4s) (gi 0))
      (when (pair? gs)
        (let* ((gv   (list->vector (car gs)))
               (boff (fx* gi pstr-u32 4)))
          (pack-gpu-dispatch-256b!
            tape gi +dev-disp-tg+ pso-gub gx-gu tot-p 1 32 1 1
            (pre-wired-split-build-4args
              pool stg stg-up li slot-g-wids slot-u-wids stage-e2s gv 0 (vector-length gv)
              (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks boff)))
            (list (list 11 H) (list 12 ff-e) (list 13 K) (list 14 act)))
          (lp4 (cdr gs) (fx+ gi 1)))))
    (let lp8 ((gs g8s) (gi 0))
      (when (pair? gs)
        (let* ((gv    (list->vector (car gs)))
               (boff  (fx* (fx+ ng4 gi) pstr-u32 4))
               (aflag (if (and (fx= wi 0) (fx= gi 0)) 0 1)))
          (pack-gpu-dispatch-256b!
            tape (fx+ ng4 gi) +dev-disp-tg+ pso-dnb gx-dn B 1 256 1 1
            (pre-wired-transient-build-8args
              pool stg li slot-d-wids stage-e2s gv #f
              (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym) (list 11 h-bks boff)))
            (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 aflag)))
          (lp8 (cdr gs) (fx+ gi 1)))))
    (fx+ ng4 ng8)))

;; Pack B>1 split Gate+Up (`groups-4` grouped) + Down (`groups-8` grouped) +
;; optional final `mg_moe_reduce_k_f32` under `MTLDispatchTypeConcurrent`:
;;   Wave 0: `GU_0 || ... || GU_{act-ng4-1}` (disjoint rows of `h-ma`, 0 intra-wave barriers)
;;   BARRIER (`+gpu-disp-barrier+`, when both GU and DN waves are non-empty)
;;   Wave 1: `DN_0 || ... || DN_{act-ng8-1}` (disjoint rows of `h-ymp`, 0 intra-wave barriers)
;;   [last?: BARRIER -> `redk` (concurrent flag `#t` for single-encoder stitch into `tail-u8`)]
;; Returns exact packed record count `mnd`.
(def (pre-wired-split-pack-concurrent-grouped-moe!
       (tape : :u8vector)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t)
       (all-gs : :list) (nt-list : :list) (ng4 : :fixnum)
       (pso-gug : :fixnum) (pso-dng : :fixnum) (pso-redk : :fixnum)
       (gx-gu : :fixnum) (gx-dn : :fixnum) (gx-rd : :fixnum) (dn-tg : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum) (K : :fixnum) (act : :fixnum)
       (pstr-u32 : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-ymp : :fixnum)
       (h-tw : :fixnum) (h-ym : :fixnum) (h-bks : :fixnum)
       (last? : :boolean)) => :fixnum
  (let ((ri 0) (has-gu? #f) (has-dn? #f))
    ;; Wave 0: all active 4-expert split Gate+Up groups in parallel (`0` barriers).
    (let lp-gu ((gs all-gs) (ns nt-list) (gi 0))
      (when (and (pair? gs) (fx< gi ng4))
        (let ((nt (:- (car ns) :fixnum)))
          (when (fx> nt 0)
            (let* ((gv   (list->vector (car gs)))
                   (moff (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                   (boff (fx+ moff (fx* pstr-u32 4))))
              (pack-gpu-dispatch-256b!
                tape ri +dev-disp-tg+ pso-gug gx-gu nt 1 32 1 1
                (pre-wired-split-build-4args
                  pool stg stg-up li slot-g-wids slot-u-wids stage-e2s gv 0 (vector-length gv)
                  (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks moff) (list 11 h-bks boff)))
                (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 act)))
              (tape-record-set-concurrent! tape ri #t)
              (set! has-gu? #t)
              (set! ri (fx+ ri 1))))
          (lp-gu (cdr gs) (cdr ns) (fx+ gi 1)))))
    ;; Wave 1: 1 barrier after GU wave (if any DN follows), then all active 8-expert Down groups in parallel.
    (let lp-dn ((gs all-gs) (ns nt-list) (gi 0))
      (when (pair? gs)
        (if (fx< gi ng4)
          (lp-dn (cdr gs) (cdr ns) (fx+ gi 1))
          (let ((nt (:- (car ns) :fixnum)))
            (when (fx> nt 0)
              (when (and has-gu? (not has-dn?))
                (pack-gpu-barrier-256b! tape ri)
                (set! ri (fx+ ri 1)))
              (let* ((gv   (list->vector (car gs)))
                     (moff (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                     (boff (fx+ moff (fx* pstr-u32 4))))
                (pack-gpu-dispatch-256b!
                  tape ri +dev-disp-tg+ pso-dng gx-dn nt 1 dn-tg 1 1
                  (pre-wired-transient-build-8args
                    pool stg li slot-d-wids stage-e2s gv #f
                    (list (list 8 h-ma) (list 9 h-ymp) (list 10 h-bks moff) (list 11 h-bks boff)))
                  (list (list 12 H) (list 13 ff-e)))
                (tape-record-set-concurrent! tape ri #t)
                (set! has-dn? #t)
                (set! ri (fx+ ri 1))))
            (lp-dn (cdr gs) (cdr ns) (fx+ gi 1))))))
    ;; Optional Wave 2 (`last?`): 1 barrier -> `mg_moe_reduce_k_f32` (concurrent flag `#t`).
    (when last?
      (when (or has-gu? has-dn?)
        (pack-gpu-barrier-256b! tape ri)
        (set! ri (fx+ ri 1)))
      (pack-gpu-dispatch-256b!
        tape ri +dev-disp-tg+ pso-redk gx-rd B 1 256 1 1
        (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
        (list (list 4 H) (list 5 K)))
      (tape-record-set-concurrent! tape ri #t)
      (set! ri (fx+ ri 1)))
    ri))

;; Pack B>1 split Gate+Up (`groups-4` grouped) + Down (`groups-8` grouped) +
;; optional final `mg_moe_reduce_k_f32` (`MGS-2`: 12 bufs <= 12 ABI, 0 dead launches!).
;; Promotes multi-group waves (`act-ng4 >= 2` or `act-ng8 >= 2`) into `MTLDispatchTypeConcurrent`
;; saving `(act-ng4 - 1) + (act-ng8 - 1)` barriers per layer + single-encoder tail stitch.
;; Returns `(values total-moe-dispatches total-tiles)`.
(def (pre-wired-split-pack-grouped-dispatches!
       prog (ensure-tape! : :procedure) (tail-nd : :fixnum)
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (stg-up : pre-wired-split-up-staging)
       (li : :fixnum) (B : :fixnum) (E : :fixnum) (K : :fixnum)
       (H : :fixnum) (ff-e : :fixnum) (act : :fixnum) (dn-type : :fixnum)
       (pso-gug : :fixnum) (pso-dng : :fixnum) (pso-redk : :fixnum)
       (slot-g-wids : :s32vector) (slot-u-wids : :s32vector) (slot-d-wids : :s32vector)
       (stage-e2s : :t) (w-eids : :list) (ids-u32 : :u32vector)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (bks : :u32vector)
       (bk-id : :fixnum) (h-bks : :fixnum)
       (h-hm : :fixnum) (h-ma : :fixnum) (h-tw : :fixnum) (h-ym : :fixnum) (h-ymp : :fixnum)
       (wi : :fixnum) (last? : :boolean))
  (let* ((tot-p  (fx* B K))
         (gx-gu  (%ceil-div ff-e 4))
         (gx-dn  (%ceil-div H 4))
         (gx-rd  (%ceil-div H 256))
         (dn-tg  (if (or (fx= dn-type +split-ggml-q4-k+)
                         (fx= dn-type +split-ggml-q5-k+)
                         (fx= dn-type +split-ggml-q6-k+))
                   32 64))
         (g4s    (pre-wired-transient-chunk-by-n w-eids 4))
         (g8s    (pre-wired-transient-chunk-by-n w-eids 8))
         (ng4    (length g4s))
         (all-gs (append g4s g8s)))
    (let-values (((tot-u32 nt-list tot-t)
                  (pre-wired-transient-pack-grouped-tiles!
                    all-gs ids-u32 tot-p E pstr-u32 gmap bks (fx= wi 0))))
      (gpu-prog-write-u32! prog bk-id 0 bks tot-u32)
      (let-values (((act-ng4 act-ng8)
                    (let c ((ns nt-list) (gi 0) (a4 0) (a8 0))
                      (if (null? ns)
                        (values a4 a8)
                        (let ((pos? (fx> (:- (car ns) :fixnum) 0)))
                          (c (cdr ns) (fx+ gi 1)
                             (if (and pos? (fx< gi ng4)) (fx+ a4 1) a4)
                             (if (and pos? (fx>= gi ng4)) (fx+ a8 1) a8)))))))
        (let* ((act-n  (fx+ act-ng4 act-ng8))
               (use-c? (and (wavefront-inram-concurrent-dag-enabled?)
                            (or (fx>= act-ng4 2) (fx>= act-ng8 2)))))
          (if use-c?
            (let* ((b-cap (fx+ (if (and (fx> act-ng4 0) (fx> act-ng8 0)) 1 0)
                               (if (and last? (fx> act-n 0)) 1 0)))
                   (mnd-c (fx+ act-n (fx+ b-cap (if last? 1 0))))
                   (tape  (ensure-tape! (fx+ mnd-c (fx+ tail-nd 2))))
                   (mnd   (pre-wired-split-pack-concurrent-grouped-moe!
                            tape pool stg stg-up li slot-g-wids slot-u-wids slot-d-wids
                            stage-e2s all-gs nt-list ng4 pso-gug pso-dng pso-redk
                            gx-gu gx-dn gx-rd dn-tg B H ff-e K act pstr-u32
                            h-hm h-ma h-ymp h-tw h-ym h-bks last?)))
              (values mnd tot-t))
            (let* ((mnd  (fx+ act-n (if last? 1 0)))
                   (tape (ensure-tape! (fx+ mnd tail-nd))))
              (let lp ((gs all-gs) (ns nt-list) (gi 0) (ri 0))
                (when (pair? gs)
                  (let ((nt (:- (car ns) :fixnum)))
                    (if (fx<= nt 0)
                      (lp (cdr gs) (cdr ns) (fx+ gi 1) ri)
                      (let* ((gv   (list->vector (car gs)))
                             (moff (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                             (boff (fx+ moff (fx* pstr-u32 4))))
                        (if (fx< gi ng4)
                          (pack-gpu-dispatch-256b!
                            tape ri +dev-disp-tg+ pso-gug gx-gu nt 1 32 1 1
                            (pre-wired-split-build-4args
                              pool stg stg-up li slot-g-wids slot-u-wids stage-e2s gv 0 (vector-length gv)
                              (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks moff) (list 11 h-bks boff)))
                            (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 act)))
                          (pack-gpu-dispatch-256b!
                            tape ri +dev-disp-tg+ pso-dng gx-dn nt 1 dn-tg 1 1
                            (pre-wired-transient-build-8args
                              pool stg li slot-d-wids stage-e2s gv #f
                              (list (list 8 h-ma) (list 9 h-ymp) (list 10 h-bks moff) (list 11 h-bks boff)))
                            (list (list 12 H) (list 13 ff-e))))
                        (lp (cdr gs) (cdr ns) (fx+ gi 1) (fx+ ri 1)))))))
              (when last?
                (pack-gpu-dispatch-256b!
                  tape act-n +dev-disp-tg+ pso-redk gx-rd B 1 256 1 1
                  (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                  (list (list 4 H) (list 5 K))))
              (values mnd tot-t))))))))
