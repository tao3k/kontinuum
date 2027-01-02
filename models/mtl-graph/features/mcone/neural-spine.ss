;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/neural-spine
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Confidence-Adaptive Neural-Spine Horizon Allocator & Persistent Block-Diffusion
;;; (`DFlash`) Handle for Leading-Spine Zero-Compaction M-Cone Search:
;;;   - Dynamically scales the contiguous leading-spine depth up to `7` inside an
;;;     `8`-slot Hybrid-GDN wave (or `12` inside `16`-slot attention) based on
;;;     neural confidence (`p1-bps`), frontier margin (`margin-bps`), and EWMA
;;;     acceptance (`ewma-bps`), while strictly preserving `K >= 2` competing roots.
;;;   - Caches loaded `dflash-block-engine` instances per `(gpu-program, path)`
;;;     and reuses preallocated `s32vector[16]` buffers (`0` per-wave heap allocs).
;;;   - Triggers 1-CB fused async ground + prefetch on every wave commit and
;;;     falls back cleanly to zero-RAM suffix drafting whenever unavailable.

(import (only-in :clan/poo/object .@ .slot? object?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        "../../func.ss"
        "../../session-lineage.ss"
        "./types.ss"
        "./calibrator.ss")

(export
  (struct-out mcone-neural-spine-handle)
  mcone-neural-spine-horizon-budget
  mcone-neural-spine-extract-forks
  mcone-neural-spine-sync-action
  mcone-neural-spine-sync-turn!
  mcone-neural-spine-sync-fn
  mcone-reset-neural-spine-cache!
  mcone-neural-spine-wrap-dflash
  mcone-neural-spine-attach-dflash!
  mcone-neural-spine-propose-fn
  mcone-neural-spine-commit-fn
  mcone-neural-spine-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; Shared GPU-resident `dflash-block-engine` cache keyed by `eq?` on mutable `gpu-program`
;; -> inner path table -> 4-slot mutable vector `#(df active-owner active-pos synced-ctx-epoch)`.
(def %mcone-neural-spine-cache (make-hash-table-eq))
(def %mcone-dflash-engine-slots (make-hash-table-eq))

(def (%spine-cache-get g (dflash-path : :string))
  (let ((sub (hash-get %mcone-neural-spine-cache g)))
    (and (hash-table? sub) (hash-get sub dflash-path))))

(def (%spine-cache-put! g (dflash-path : :string) sl)
  (let ((sub (or (hash-get %mcone-neural-spine-cache g)
                 (let ((ht (make-hash-table)))
                   (when (fx>= (hash-length %mcone-neural-spine-cache) 16)
                     (hash-clear! %mcone-neural-spine-cache))
                   (hash-put! %mcone-neural-spine-cache g ht)
                   ht))))
    (when (fx>= (hash-length sub) 8)
      (hash-clear! sub))
    (hash-put! sub dflash-path sl)))

(def (mcone-reset-neural-spine-cache!)
  (hash-clear! %mcone-neural-spine-cache)
  (hash-clear! %mcone-dflash-engine-slots)
  (void))

(def (%dflash-abs-pos df) => :fixnum
  (if (dflash-block-engine? df)
    (fx+ (dflash-block-engine-base-pos df)
         (fx+ (dflash-block-engine-ctx-len df)
              (dflash-block-engine-pending-stash df)))
    0))

(def (%get-or-create-engine-slot! df (init-owner #f) (init-pos -1) (init-epoch 0))
  (let ((hit (and (dflash-block-engine? df) (hash-get %mcone-dflash-engine-slots df))))
    (if (vector? hit)
      hit
      (let ((sl (vector df init-owner init-pos init-epoch)))
        (when (dflash-block-engine? df)
          (when (fx>= (hash-length %mcone-dflash-engine-slots) 32)
            (hash-clear! %mcone-dflash-engine-slots))
          (hash-put! %mcone-dflash-engine-slots df sl))
        sl))))

(defstruct mcone-neural-spine-handle
  ((dflash             : :t)
   (engine-slot        : :t)
   (owner-id           : :t)
   (dflash-path        : :string)
   (is-recurrent?      : :boolean)
   (draft-toks         : :s32vector)
   (draft-pars         : :s32vector)
   (acc-buf            : :s32vector)
   (proposals          : :fixnum)
   (prefetch-hits      : :fixnum)
   (fallbacks          : :fixnum)
   (fork-proposals     : :fixnum)
   (resyncs            : :fixnum)
   (max-depth-proposed : :fixnum)
   (draft-ms-total     : :flonum)
   (policy             : :t))
  final: #t)

;; Exact five-branch session-coherent `DFlash` resync classifier
;; (mirrors `classifyResyncAction` in `MconeSessionCoherentNeuralResyncSoundness.lean`):
;;   - `'noop`: same owner, contiguous, exact pos, no external epoch drift (`0` GPU work)
;;   - `'purge-reset`: unsynced cross-session switch OR `target-pos < df-base`
;;   - `'sync-prefill`: same-owner or externally prefilled with trailing rows (`df-abs < target-pos`)
;;   - `'rollback-prefix`: same-owner or externally synced rewind (`df-base <= target-pos <= df-abs`)
(def (mcone-neural-spine-sync-action
       (same-owner? : :boolean) (ext-synced? : :boolean) (contig? : :boolean)
       (df-base : :fixnum) (df-abs : :fixnum) (target-pos : :fixnum)) => :symbol
  (cond
   ((and same-owner? contig? (fx= df-abs target-pos) (not ext-synced?)) 'noop)
   ((and (not same-owner?) (not ext-synced?)) 'purge-reset)
   ((fx< df-abs target-pos) 'sync-prefill)
   ((and (fx<= df-base target-pos) (fx<= target-pos df-abs)) 'rollback-prefix)
   (else 'purge-reset)))

;; Synchronize shared `dflash-block-engine` context & prefetch epoch to `(h, target-pos, contig?)`
;; immediately after slot restoration at turn entry (`0` work on contiguous aligned turns).
(def (mcone-neural-spine-sync-turn!
       (h : mcone-neural-spine-handle) (target-pos : :fixnum) (contig? : :boolean)) => :symbol
  (let ((df (mcone-neural-spine-handle-dflash h))
        (sl (mcone-neural-spine-handle-engine-slot h)))
    (if (not (and (dflash-block-engine? df) (vector? sl)))
      'noop
      (let* ((my-owner    (mcone-neural-spine-handle-owner-id h))
             (cur-owner   (vector-ref sl 1))
             (slot-epoch  (:- (vector-ref sl 3) :fixnum))
             (same-owner? (and cur-owner (equal? cur-owner my-owner) #t))
             (df-base     (dflash-block-engine-base-pos df))
             (df-abs      (%dflash-abs-pos df))
             (df-epoch    (dflash-block-engine-ctx-epoch df))
             (ext-synced? (or (and (fx>= slot-epoch 0) (not (fx= df-epoch slot-epoch)))
                              (and (dflash-block-engine-prefill-chunk-grounded? df) #t)))
             (tp          (fxmax 0 target-pos))
             (act         (mcone-neural-spine-sync-action
                            same-owner? ext-synced? contig? df-base df-abs tp)))
        (unless (eq? act 'noop)
          (cond
           ((eq? act 'sync-prefill)
            (dflash-engine-sync-turn-prefill! df (if same-owner? df-abs 0)))
           ((eq? act 'rollback-prefix)
            (dflash-engine-rollback-ctx! df tp))
           (else
            (dflash-engine-reset! df)))
          (set! (dflash-block-engine-prefill-chunk-grounded? df) #f)
          (set! (mcone-neural-spine-handle-resyncs h)
                (fx+ (mcone-neural-spine-handle-resyncs h) 1))
          (vector-set! sl 1 my-owner)
          (vector-set! sl 2 (%dflash-abs-pos df))
          (vector-set! sl 3 (dflash-block-engine-ctx-epoch df)))
        act))))

(def (mcone-neural-spine-sync-fn (h : mcone-neural-spine-handle))
  (lambda (target-pos contig?)
    (mcone-neural-spine-sync-turn! h target-pos contig?)))

;; Exact integer/bps confidence-adaptive neural-spine horizon depth allocator
;; (mirrors `neuralHorizonDepth` in `MconeNeuralSpineHorizonAndAsyncPrefetchSoundness.lean`):
;;   - High confidence (`(p1 >= 7500 || margin >= 3000) && ewma >= 3500`): up to `7` (GDN) / `12` (Attn)
;;   - Balanced regime (`p1 >= 5000 || margin >= 1500`): up to `5` (keeps all 4 roots on GDN)
;;   - Uncertain guard: up to `4` (maximum multi-root diversity)
;; Always bounded in `[2 .. neuralDepthCap <= slotCap - 1]`, guaranteeing `K >= 2`.
(def (mcone-neural-spine-horizon-budget
       (is-recurrent? : :boolean) (p1-bps : :fixnum) (margin-bps : :fixnum)
       (ewma-bps : :fixnum) (proposed-len : :fixnum)
       policy: (policy :~ object? := MconeNeuralSpinePolicy.)) => :fixnum
  (let* ((dcap    (mcone-policy-depth-cap policy is-recurrent?))
         (hi-p1   (if (.slot? policy 'high-p1-bps) (as-fixnum-or (.@ policy high-p1-bps) 7500) 7500))
         (mid-p1  (if (.slot? policy 'mid-p1-bps) (as-fixnum-or (.@ policy mid-p1-bps) 5000) 5000))
         (hi-mg   (if (.slot? policy 'high-margin-bps) (as-fixnum-or (.@ policy high-margin-bps) 3000) 3000))
         (mid-mg  (if (.slot? policy 'mid-margin-bps) (as-fixnum-or (.@ policy mid-margin-bps) 1500) 1500))
         (min-ew  (if (.slot? policy 'min-ewma-expand-bps) (as-fixnum-or (.@ policy min-ewma-expand-bps) 3500) 3500))
         (raw     (fx+ 1 (fxmax 0 proposed-len)))
         (tier-cap
           (cond
            ((and (or (fx>= p1-bps hi-p1) (fx>= margin-bps hi-mg)) (fx>= ewma-bps min-ew)) dcap)
            ((or (fx>= p1-bps mid-p1) (fx>= margin-bps mid-mg)) (fxmin 5 dcap))
            (else (fxmin 4 dcap)))))
    (fxmax 2 (fxmin tier-cap raw))))

;; Extract validated post-spine dark-slot neural Top-2 forks `((parent-slot . alt-tok) ...)`
;; directly from `DFlash`'s already-computed `host-toks` and `host-meta` (`0` extra GPU work).
;; Mirrors `neuralForkEntryAdmissible` in `MconeConcurrentRecurrenceAndNeuralForkSoundness.lean`.
(def (mcone-neural-spine-extract-forks
       (host-toks : :u32vector) (host-meta : :f32vector)
       (chain : :list) (slot-cap : :fixnum)
       policy: (policy :~ object? := MconeNeuralSpinePolicy.)) => :list
  (let* ((en?     (if (.slot? policy 'enable-neural-forks?)
                    (and (.@ policy enable-neural-forks?) #t) #t))
         (max-f   (if (.slot? policy 'max-neural-forks)
                    (as-fixnum-or (.@ policy max-neural-forks) 2) 2))
         (min-p2  (if (.slot? policy 'fork-min-p2-bps)
                    (as-fixnum-or (.@ policy fork-min-p2-bps) 1200) 1200))
         (min-pp1 (if (.slot? policy 'fork-min-parent-p1-bps)
                    (as-fixnum-or (.@ policy fork-min-parent-p1-bps) 4000) 4000))
         (min-k   (if (.slot? policy 'min-competing-roots)
                    (fxmax 2 (as-fixnum-or (.@ policy min-competing-roots) 2)) 2))
         (p-depth (fx+ 1 (length chain)))
         (spare   (fxmax 0 (fx- (fx- slot-cap p-depth) (fx- min-k 1))))
         (budget  (fxmin max-f spare))
         (tlen    (u32vector-length host-toks))
         (mlen    (f32vector-length host-meta)))
    (if (or (not en?) (fx<= budget 0) (null? chain))
      '()
      (let* ((ch-v (list->vector chain))
             (clen (vector-length ch-v))
             (p1-1 (if (fx> mlen 4)
                     (clamp-fixnum (inexact->exact (round (fl* (f32vector-ref host-meta 4) 10000.0))) 0 10000)
                     0)))
        (let lp ((d 1) (acc '()) (cnt 0))
          (if (or (fx>= cnt budget) (fx> d clen) (fx> d 2))
            (reverse acc)
            (let* ((ti   (fx+ (fx* d 2) 1))
                   (mi   (fx+ (fx* d 4) 1))
                   (par  (fx- d 1))
                   (prim (vector-ref ch-v par)))
              (if (and (fx< ti tlen) (fx< mi mlen))
                (let* ((alt (u32vector-ref host-toks ti))
                       (p2  (clamp-fixnum (inexact->exact (round (fl* (f32vector-ref host-meta mi) 10000.0))) 0 10000)))
                  (if (and (fx>= alt 0) (not (fx= alt prim))
                           (fx>= p2 min-p2)
                           (or (fx= par 0) (fx>= p1-1 min-pp1)))
                    (lp (fx+ d 1) (cons (cons par alt) acc) (fx+ cnt 1))
                    (lp (fx+ d 1) acc cnt)))
                (lp (fx+ d 1) acc cnt)))))))))

;; Wrap an already-loaded `dflash-block-engine` in a lightweight per-session handle
;; sharing the canonical engine ownership slot (`0` weight reload across sessions).
(def (mcone-neural-spine-wrap-dflash
       df (is-recurrent? : :boolean)
       path: (path : :string := "")
       policy: (policy :~ object? := MconeNeuralSpinePolicy.)
       owner-id: (owner-id #f)) => mcone-neural-spine-handle
  (let ((oid (if owner-id owner-id (gensym 'mcone-ns-)))
        (sl  (%get-or-create-engine-slot! df)))
    (make-mcone-neural-spine-handle
      df sl oid path is-recurrent?
      (make-s32vector 16 0) (make-s32vector 16 -1) (make-s32vector 16 0)
      0 0 0 0 0 0 0.0 policy)))

;; Lazily load (or reuse cached GPU-resident) `dflash-block-engine` for `(sess, dflash-path)`,
;; install its target tap hook, and return a lightweight per-session handle (or `#f`).
(def (mcone-neural-spine-attach-dflash!
       sess (dflash-path : :string)
       policy: (policy :~ object? := MconeNeuralSpinePolicy.)
       sync-prefill?: (sync-pf? : :boolean := #t)
       owner-id: (owner-id #f))
  (if (or (not (mtl-graph-session-vector? sess)) (fx= (string-length dflash-path) 0))
    #f
    (let* ((g      (vector-ref sess 2))
           (tenc   (vector-ref sess 14))
           (has-r? (and (gpu-prog-has-recurrent? g) #t))
           (oid    (if owner-id owner-id (gensym 'mcone-ns-)))
           (hit    (%spine-cache-get g dflash-path)))
      (if (and (vector? hit) (dflash-block-engine? (vector-ref hit 0)))
        (make-mcone-neural-spine-handle
          (vector-ref hit 0) hit oid dflash-path has-r?
          (make-s32vector 16 0) (make-s32vector 16 -1) (make-s32vector 16 0)
          0 0 0 0 0 0 0.0 policy)
        (let* ((blk  (if (.slot? policy 'dflash-block-size)
                       (as-fixnum-or (.@ policy dflash-block-size) 8) 8))
               (kfr  (if (.slot? policy 'dflash-max-frspec-k)
                       (as-fixnum-or (.@ policy dflash-max-frspec-k) 8192) 8192))
               (mctx (fxmax 512 (fxmin 4096 (gpu-prog-max-seq g))))
               (df   (dflash-engine-create g block-size: blk max-ctx: mctx max-frspec-k: kfr)))
          (if (not (and df (dflash-engine-load-safetensors! df dflash-path)))
            #f
            (begin
              (dflash-engine-install-tap-hook! df tenc)
              (let ((synced? (and sync-pf? (fx> (gpu-prog-pos g) 0))))
                (when synced?
                  (dflash-engine-sync-prefill-context! df))
                (let ((sl (%get-or-create-engine-slot!
                            df
                            (if synced? oid #f)
                            (if synced? (%dflash-abs-pos df) -1)
                            (if synced? (dflash-block-engine-ctx-epoch df) 0))))
                  (%spine-cache-put! g dflash-path sl)
                  (make-mcone-neural-spine-handle
                    df sl oid dflash-path has-r?
                    (make-s32vector 16 0) (make-s32vector 16 -1) (make-s32vector 16 0)
                    0 0 0 0 0 0 0.0 policy))))))))))

;; Build zero-allocation `spine-draft-fn:` closure backed by `mcone-neural-spine-handle`.
;; Applies confidence-adaptive horizon allocation (`D <= 7` GDN / `12` Attn) and
;; tracks async 1-CB prefetch hits & zero-stall fallbacks.
(def (mcone-neural-spine-propose-fn
       (h : mcone-neural-spine-handle)
       calibrator: (cal #f)
       policy: (override-pol #f))
  (let* ((df   (mcone-neural-spine-handle-dflash h))
         (pol  (if (object? override-pol) override-pol (mcone-neural-spine-handle-policy h)))
         (rec? (mcone-neural-spine-handle-is-recurrent? h))
         (dtok (mcone-neural-spine-handle-draft-toks h))
         (dpar (mcone-neural-spine-handle-draft-pars h)))
    (lambda (r0 max-ch _ctx-p2 _ctx-p1 margin)
      (if (or (not (dflash-block-engine? df)) (fx< max-ch 1))
        '()
        (let ((pf-hit? (dflash-engine-prefetch-hit? df r0))
              (t0      (host-clock-now-s))
              (req-cap (fxmin 15 (fx+ max-ch 1))))
          (let-values (((vn _br _el)
                        (dflash-engine-propose-tree! df r0 dtok dpar req-cap #f #t)))
            (let ((dt-ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
              (set! (mcone-neural-spine-handle-draft-ms-total h)
                    (fl+ (mcone-neural-spine-handle-draft-ms-total h) dt-ms))
              (if (fx<= vn 1)
                (begin
                  (set! (mcone-neural-spine-handle-fallbacks h)
                        (fx+ (mcone-neural-spine-handle-fallbacks h) 1))
                  '())
                (let* ((prop-n  (fx- vn 1))
                       (p1-bps  (clamp-fixnum (inexact->exact (round (fl* (dflash-block-engine-last-p1-prob df) 10000.0))) 0 10000))
                       (mg-bps  (clamp-fixnum (inexact->exact (round (fl* (flmax 0.0 margin) 1000.0))) 0 10000))
                       (ew-bps  (if (mcone-calibrator-state? cal)
                                  (mcone-calibrator-state-ewma-bps cal)
                                  6000))
                       (td      (fxmin (fx+ max-ch 1)
                                       (mcone-neural-spine-horizon-budget rec? p1-bps mg-bps ew-bps prop-n policy: pol)))
                       (keep-n  (fxmin prop-n (fx- td 1))))
                  (set! (mcone-neural-spine-handle-proposals h)
                        (fx+ (mcone-neural-spine-handle-proposals h) 1))
                  (when pf-hit?
                    (set! (mcone-neural-spine-handle-prefetch-hits h)
                          (fx+ (mcone-neural-spine-handle-prefetch-hits h) 1)))
                  (when (fx> td (mcone-neural-spine-handle-max-depth-proposed h))
                    (set! (mcone-neural-spine-handle-max-depth-proposed h) td))
                  (let* ((chain (let lp ((i 1) (acc '()))
                                  (if (fx> i keep-n)
                                    (reverse acc)
                                    (lp (fx+ i 1) (cons (s32vector-ref dtok i) acc)))))
                         (htoks (dflash-block-engine-host-toks df))
                         (hmeta (dflash-block-engine-host-meta df))
                         (forks (if (and (u32vector? htoks) (f32vector? hmeta))
                                  (mcone-neural-spine-extract-forks
                                    htoks hmeta chain (mcone-policy-slot-cap pol rec?) policy: pol)
                                  '())))
                    (if (pair? forks)
                      (begin
                        (set! (mcone-neural-spine-handle-fork-proposals h)
                              (fx+ (mcone-neural-spine-handle-fork-proposals h) (length forks)))
                        (vector chain forks))
                      chain)))))))))))

;; Build zero-allocation `on-commit-fn:` closure triggering 1-CB fused async ground + prefetch
;; and keeping the shared engine ownership slot aligned for contiguous Turn-2 `noop` entry.
(def (mcone-neural-spine-commit-fn (h : mcone-neural-spine-handle))
  (let ((df   (mcone-neural-spine-handle-dflash h))
        (sl   (mcone-neural-spine-handle-engine-slot h))
        (oid  (mcone-neural-spine-handle-owner-id h))
        (abuf (mcone-neural-spine-handle-acc-buf h)))
    (lambda (n-acc acc-path next-tok)
      (when (and (dflash-block-engine? df) (fx> n-acc 0))
        (let lp ((xs acc-path) (i 0))
          (when (and (pair? xs) (fx< i 16))
            (s32vector-set! abuf i (car xs))
            (lp (cdr xs) (fx+ i 1))))
        (dflash-engine-commit-wave! df n-acc abuf next-tok)
        (when (vector? sl)
          (vector-set! sl 1 oid)
          (vector-set! sl 2 (%dflash-abs-pos df))
          (vector-set! sl 3 (dflash-block-engine-ctx-epoch df)))))))

(def (mcone-neural-spine-stats (h : mcone-neural-spine-handle))
  (let ((df (mcone-neural-spine-handle-dflash h)))
    (hash ("active"             (dflash-block-engine? df))
          ("owner_id"           (mcone-neural-spine-handle-owner-id h))
          ("dflash_path"        (mcone-neural-spine-handle-dflash-path h))
          ("proposals"          (mcone-neural-spine-handle-proposals h))
          ("prefetch_hits"      (mcone-neural-spine-handle-prefetch-hits h))
          ("fallbacks"          (mcone-neural-spine-handle-fallbacks h))
          ("fork_proposals"     (mcone-neural-spine-handle-fork-proposals h))
          ("resyncs"            (mcone-neural-spine-handle-resyncs h))
          ("max_depth_proposed" (mcone-neural-spine-handle-max-depth-proposed h))
          ("draft_ms_total"     (mcone-neural-spine-handle-draft-ms-total h))
          ("dflash_ctx_len"     (if (dflash-block-engine? df) (dflash-block-engine-ctx-len df) 0)))))
