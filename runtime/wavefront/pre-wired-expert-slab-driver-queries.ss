;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Read-Only Residency Predicates, Telemetry Queries, Cache Prewarmers &
;;; Promotion Hook Dispatchers for `pre-wired-expert-slab-driver`
;;; (`runtime/wavefront/pre-wired-expert-slab-driver-queries.ss`).

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-kernel-pressure-level host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 shannon-adaptive-gg-batch-cap)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-inram-strided.ss"
        "residency-stratum-governor.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table?
                 expert-slab-ind-table-coal-st expert-slab-ind-table-t2-ready?
                 expert-slab-ind-table-e2addr-gu-bufs expert-slab-ind-table-e2addr-dn-bufs
                 expert-slab-ind-table-top-k expert-slab-ind-table-superblock-misses)
        (only-in "expert-slab-coalesced-ind.ss"
                 expert-slab-coal-ind-state expert-slab-coal-ind-state?
                 expert-slab-coal-ind-state-ready? expert-slab-coal-ind-state-pf-amx-ready?
                 expert-slab-coal-ind-compile-pf-template!
                 expert-slab-coal-ind-clone-pf-cache-slot!)
        (only-in "expert-slab-hot-swizzle-arena.ss"
                 expert-slab-hot-swizzle-arena expert-slab-hot-swizzle-arena?
                 expert-slab-hot-swizzle-arena-populated?
                 expert-slab-hot-swizzle-arena-for-coal
                 expert-slab-hot-swizzle-arena-observe-top-ids!
                 expert-slab-hot-swizzle-arena-pack-top-k!
                 expert-slab-hot-swizzle-arena-quiescent-refresh-admissible?
                 expert-slab-hot-swizzle-arena-stats)
        "./pre-wired-expert-slab-driver-core.ss"
        (only-in "./pre-wired-expert-slab-driver-finalize.ss"
                 pre-wired-expert-slab-driver-inram-strided?))

(export
  pre-wired-expert-slab-driver-for-prog
  pre-wired-expert-slab-driver-coal-ready?
  pre-wired-expert-slab-driver-surge-coal-ready?
  pre-wired-expert-slab-driver-surge-dflash-fastpath?
  pre-wired-expert-slab-driver-full-pyramid-live?
  pre-wired-expert-slab-driver-gg-batch-cap
  pre-wired-expert-slab-driver-ind-sbm-count
  pre-wired-expert-slab-driver-surge-healed-count
  pre-wired-expert-slab-driver-split-ind-batch-ready?
  pre-wired-expert-slab-driver-split-ind-batch-1cb-hits
  pre-wired-expert-slab-driver-split-ind-batch-sb-compiles
  pre-wired-expert-slab-driver-split-ind-sb-misses
  pre-wired-expert-slab-driver-handoff-ops
  pre-wired-expert-slab-driver-prewarm-inram-ind-cache!
  pre-wired-expert-slab-driver-prewarm-coal-pf-cache!
  pre-wired-expert-slab-driver-refresh-hot-swizzle!
  pre-wired-expert-slab-driver-swizzle-stats
  pre-wired-expert-slab-driver-quiescent-promote!
  pre-wired-expert-slab-driver-maybe-midturn-promote!)

(declare (block) (standard-bindings) (extended-bindings))

(def (pre-wired-expert-slab-driver-for-prog prog)
  (concurrent-table-ref +pool-drivers-by-prog+ prog #f))

(def (pre-wired-expert-slab-driver-coal-ready? drv) => :boolean
  (and (pre-wired-expert-slab-driver-inram-strided? drv)
       (let* ((d   (:- drv pre-wired-expert-slab-driver))
              (foc (:- (pre-wired-expert-slab-driver-residency-stratum d) pre-wired-residency-stratum-ctx))
              (ic  (:- (pre-wired-residency-stratum-ctx-inram-strided foc) pre-wired-inram-strided-ctx))
              (stg (pre-wired-expert-slab-driver-staging d)))
         (and (not (pre-wired-inram-strided-ctx-split-gu? ic))
              (pre-wired-transient-staging? stg)
              (let* ((tf (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))
                     (cs (and (expert-slab-ind-table? tf)
                              (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table)))))
                (and (expert-slab-coal-ind-state? cs)
                     (expert-slab-coal-ind-state-ready? (:- cs expert-slab-coal-ind-state))
                     #t))))))

(def (pre-wired-expert-slab-driver-surge-coal-ready? drv) => :boolean
  (and (pre-wired-expert-slab-driver? drv)
       (let* ((d   (:- drv pre-wired-expert-slab-driver))
              (stg (pre-wired-expert-slab-driver-staging d)))
         (and (pre-wired-transient-staging? stg)
              (let* ((tf (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))
                     (cs (and (expert-slab-ind-table? tf)
                              (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table)))))
                (and (expert-slab-coal-ind-state? cs)
                     (expert-slab-coal-ind-state-ready? (:- cs expert-slab-coal-ind-state))
                     #t))))))

(def (pre-wired-expert-slab-driver-surge-dflash-fastpath?
       drv caller-floor-rank: (caller-rk : :fixnum := -1)) => :boolean
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let* ((d   (:- drv pre-wired-expert-slab-driver))
           (ir? (and (pre-wired-expert-slab-driver-inram-strided? d) #t)))
      (if ir?
        #t
        (let* ((stg   (pre-wired-expert-slab-driver-staging d))
               (pool  (pre-wired-expert-slab-driver-pool d))
               (lslab (and (pre-wired-transient-staging? stg)
                           (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging))))
               (cfrk  (if (fx>= caller-rk 0)
                        caller-rk
                        (pre-wired-expert-slab-driver-caller-floor-rank d)))
               (q2ok? (fx< cfrk 2))
               (q4-l  (lumi-nocache-slab-surge-live-at lslab 0))
               (q2-l  (if q2ok? (lumi-nocache-slab-q2-surge-live-at lslab 0) 0))
               (sg-l  (fx+ q4-l q2-l))
               (tf    (and (pre-wired-transient-staging? stg)
                           (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
               (t2r?  (and (expert-slab-ind-table? tf)
                           (expert-slab-ind-table-t2-ready? (:- tf expert-slab-ind-table))))
               (coal? (pre-wired-expert-slab-driver-surge-coal-ready? d)))
          (if (or (fx<= sg-l 0) (not t2r?) (not coal?) (not (pre-wired-pool-state? pool)))
            #f
            (let* ((tel (host-os-detailed-memory-telemetry))
                   (prs (host-memory-telemetry-kernel-pressure-level tel))
                   (swp (host-memory-telemetry-swapout-pages-per-s tel))
                   (E   (pre-wired-pool-state-n-experts (:- pool pre-wired-pool-state)))
                   (K   (expert-slab-ind-table-top-k (:- tf expert-slab-ind-table)))
                   (h0  (pre-wired-transient-layer-live-hot (:- stg pre-wired-transient-staging) 0))
                   (eff (ewm.srm-effective-residency h0 sg-l E)))
              (ewm.esd-surge-dflash-fastpath-admissible?
                #f t2r? coal? prs swp sg-l eff E K))))))))

;; Transient-morph-invariant structural resident DFlash regime predicate
;; (In-RAM strided OR 100% live E/E Tri-Tier Pyramid gated on persistent `caller-floor-rank < 2`
;; and calm OS so transient `ZeroUlpExact` snaps never wipe calibrated `tau` lanes).
(def (pre-wired-expert-slab-driver-full-pyramid-live?
       drv caller-floor-rank: (caller-rk : :fixnum := -1)) => :boolean
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let* ((d   (:- drv pre-wired-expert-slab-driver))
           (ir? (and (pre-wired-expert-slab-driver-inram-strided? d) #t)))
      (if ir?
        #t
        (let* ((stg   (pre-wired-expert-slab-driver-staging d))
               (pool  (pre-wired-expert-slab-driver-pool d))
               (lslab (and (pre-wired-transient-staging? stg)
                           (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging))))
               (coal? (pre-wired-expert-slab-driver-surge-coal-ready? d))
               (cfrk  (if (fx>= caller-rk 0)
                        caller-rk
                        (pre-wired-expert-slab-driver-caller-floor-rank d))))
          (if (or (not (pre-wired-pool-state? pool))
                  (not (pre-wired-transient-staging? stg))
                  (not (lumi-nocache-slab? lslab))
                  (not coal?)
                  (fx>= cfrk 2))
            #f
            (let* ((E   (pre-wired-pool-state-n-experts (:- pool pre-wired-pool-state)))
                   (min-lv (lumi-nocache-slab-min-total-live
                             lslab
                             (lambda (l) (pre-wired-transient-layer-live-hot (:- stg pre-wired-transient-staging) l))))
                   (fp? (and (fx> E 0) (fx>= min-lv E)))
                   (tel (host-os-detailed-memory-telemetry))
                   (prs (host-memory-telemetry-kernel-pressure-level tel))
                   (swp (host-memory-telemetry-swapout-pages-per-s tel)))
              (ewm.acp-resident-tau-regime-stable? #f fp? coal? cfrk prs swp))))))))

(def (pre-wired-expert-slab-driver-gg-batch-cap drv) => :fixnum
  (let* ((lays (and (pre-wired-expert-slab-driver? drv)
                    (pre-wired-expert-slab-driver-layers (:- drv pre-wired-expert-slab-driver))))
         (lay0 (and (vector? lays) (fx> (vector-length lays) 0) (vector-ref lays 0))))
    (if (not (pre-wired-slab-layer? lay0)) 1024
      (let* ((l0      (:- lay0 pre-wired-slab-layer))
             (row     (fx* (fxmax 1 (pre-wired-slab-layer-top-k l0)) (fx* (fxmax 1 (pre-wired-slab-layer-H l0)) 4)))
             (tel     (host-os-detailed-memory-telemetry))
             (ram-mib (host-memory-telemetry-total-ram-mib tel)))
        (shannon-adaptive-gg-batch-cap
          (pre-wired-expert-slab-driver-inram-strided? drv)
          ram-mib
          row)))))

(def (pre-wired-expert-slab-driver-ind-sbm-count drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (let* ((stg (pre-wired-expert-slab-driver-staging drv))
           (ind (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))))
      (if (expert-slab-ind-table? ind)
        (:- (expert-slab-ind-table-superblock-misses (:- ind expert-slab-ind-table)) :fixnum)
        0))
    0))

(def (pre-wired-expert-slab-driver-surge-healed-count drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (let* ((stg (pre-wired-expert-slab-driver-staging drv))
           (ls  (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging)))))
      (if (lumi-nocache-slab? ls)
        (let ((s (:- ls lumi-nocache-slab)))
          (fx+ (lumi-nocache-slab-t2-to-surge-blits s)
               (fx+ (lumi-nocache-slab-q2-requants s)
                    (fx+ (lumi-nocache-slab-t2-to-t1-blits s)
                         (fx+ (lumi-nocache-slab-q2-t1-spills s)
                              (lumi-nocache-slab-q4-to-t1-blits s))))))
        0))
    0))

(def (pre-wired-expert-slab-driver-split-ind-batch-ready? drv) => :boolean
  (and (pre-wired-expert-slab-driver? drv)
       (not (pre-wired-expert-slab-driver-closed? drv))
       (pre-wired-split-ind-batch-ready? (pre-wired-expert-slab-driver-split-up drv))))

(def (pre-wired-expert-slab-driver-split-ind-batch-1cb-hits drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (pre-wired-split-ind-batch-1cb-hits (pre-wired-expert-slab-driver-split-up drv))
    0))

(def (pre-wired-expert-slab-driver-split-ind-batch-sb-compiles drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (pre-wired-split-ind-batch-sb-compiles (pre-wired-expert-slab-driver-split-up drv))
    0))

(def (pre-wired-expert-slab-driver-split-ind-sb-misses drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (pre-wired-split-ind-sb-misses (pre-wired-expert-slab-driver-split-up drv))
    0))

(def (pre-wired-expert-slab-driver-handoff-ops drv) => :fixnum
  (if (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (let ((stg (pre-wired-expert-slab-driver-staging drv)))
      (if (pre-wired-transient-staging? stg)
        (let ((s (:- stg pre-wired-transient-staging)))
          (fx+ (pre-wired-transient-staging-handoff-fills s)
               (pre-wired-transient-staging-handoff-swaps s)))
        0))
    0))

(def (pre-wired-expert-slab-driver-prewarm-inram-ind-cache! drv enc
                                                            (widths : :list) (pos-list : :list)
                                                            lm?: (lm? : :boolean := #t)
                                                            op-end-opt: (op-end-opt #f)
                                                            certs-opt: (certs-opt #f)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv))
          (not (graph-tape-encoder? enc))
          (pre-wired-expert-slab-driver-closed? drv))
    0
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (stg  (pre-wired-expert-slab-driver-staging drv))
           (foc  (pre-wired-expert-slab-driver-residency-stratum drv))
           (irx  (and (pre-wired-residency-stratum-ctx? foc)
                      (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx))))
           (lays (pre-wired-expert-slab-driver-layers drv))
           (oend (if (and (fixnum? op-end-opt) (fx> op-end-opt 0)) op-end-opt (gpu-prog-op-count prog))))
      (if (or (not (pre-wired-inram-strided-ctx? irx))
              (not (pre-wired-transient-staging? stg))
              (not (vector? lays))
              (fx<= (vector-length lays) 0))
        0
        (pre-wired-inram-strided-prewarm-ind-cache!
          irx prog enc stg lays 0 oend widths pos-list 0
          pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo
          pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
          pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
          pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
          pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind
          lm?: lm? certs-opt: certs-opt)))))

;; Prewarm cached SMP Concurrent-DAG In-RAM AMX `64x64` MoE Prefill templates (`B >= 17`)
;; on `stage-slot 0` and clone across `stage-slot = 0 -> 1` via O(nd) handle rebinding so
;; Turn-1 TTFT and streaming slot flips avoid cold compile stalls.
(def (pre-wired-expert-slab-driver-prewarm-coal-pf-cache!
       drv enc (widths : :list) pos0: (pos0 : :fixnum := 0)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv))
          (not (graph-tape-encoder? enc))
          (pre-wired-expert-slab-driver-closed? drv))
    0
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (stg  (pre-wired-expert-slab-driver-staging drv))
           (tf   (and (pre-wired-transient-staging? stg)
                      (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
           (coal (and (expert-slab-ind-table? tf)
                      (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table))))
           (lays (pre-wired-expert-slab-driver-layers drv))
           (nops (gpu-prog-op-count prog)))
      (if (or (not (expert-slab-coal-ind-state? coal))
              (not (expert-slab-coal-ind-state-ready? (:- coal expert-slab-coal-ind-state)))
              (not (expert-slab-coal-ind-state-pf-amx-ready? (:- coal expert-slab-coal-ind-state)))
              (not (vector? lays)) (fx<= (vector-length lays) 0) (fx<= nops 0))
        0
        (let* ((cs    (:- coal expert-slab-coal-ind-state))
               (tfi   (:- tf expert-slab-ind-table))
               (gbufs (expert-slab-ind-table-e2addr-gu-bufs tfi))
               (dbufs (expert-slab-ind-table-e2addr-dn-bufs tfi))
               (lay0  (vector-ref lays 0))
               (H0    (pre-wired-slab-layer-H lay0))
               (K0    (pre-wired-slab-layer-top-k lay0))
               (bkt   (gpu-program-moe-buckets-buf prog))
               (old-s (:- (gpu-program-stage-slot prog) :fixnum))
               (ncmp  0))
          (if (or (fx< bkt 0) (not (fx= (fxand H0 63) 0)))
            0
            (dynamic-wind
              void
              (lambda ()
                (gpu-prog-set-stage-slot! prog 0)
                (let* ((rb0   (gpu-prog-runtime-bufs prog))
                       (tok0  (:- (vector-ref rb0 0) :fixnum))
                       (plan0 (:- (vector-ref rb0 1) :fixnum))
                       (oopp0 (:- (vector-ref rb0 8) :fixnum))
                       (pln   (gpu-program-plan-buf prog)))
                  (when (fx>= pln 0)
                    (for-each
                      (lambda (bw)
                        (when (and (fixnum? bw) (fx>= bw 17) (fx<= (fx* bw K0) 16384))
                          (let ((need-mt (* bw K0 H0 2)))
                            (gpu-prog-ensure-moe-tmp-bytes! prog need-mt)
                            (when (>= (gpu-program-moe-tmp-bytes prog) need-mt)
                              (expert-slab-coal-ind-compile-pf-template!
                                cs gbufs dbufs enc lays bw 0 nops pos0 #f 0
                                bkt pln (gpu-program-moe-tmp-buf prog)
                                pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op
                                pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm
                                pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
                                pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
                                pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
                                pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k
                                pre-wired-slab-layer-act-kind)
                              (set! ncmp (fx+ ncmp 1))))))
                      widths)
                    (when (fx> ncmp 0)
                      (gpu-prog-set-stage-slot! prog 1)
                      (let* ((rb1   (gpu-prog-runtime-bufs prog))
                             (tok1  (:- (vector-ref rb1 0) :fixnum))
                             (plan1 (:- (vector-ref rb1 1) :fixnum))
                             (oopp1 (:- (vector-ref rb1 8) :fixnum))
                             (ple-p (gpu-prog-ple-slot-pair prog))
                             (ple0  (if (and (pair? ple-p) (fixnum? (car ple-p))) (:- (car ple-p) :fixnum) -1))
                             (ple1  (if (and (pair? ple-p) (fixnum? (cdr ple-p))) (:- (cdr ple-p) :fixnum) -1)))
                        (set! ncmp
                          (fx+ ncmp
                               (expert-slab-coal-ind-clone-pf-cache-slot!
                                 cs tok0 tok1 plan0 plan1 oopp0 oopp1 ple0 ple1))))))
                  ncmp))
              (lambda () (gpu-prog-set-stage-slot! prog old-s)))))))))

(def (pre-wired-expert-slab-driver-quiescent-promote! drv (max-per-layer : :fixnum := 4)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv))
          (pre-wired-expert-slab-driver-closed? drv)
          (pre-wired-expert-slab-driver-inram-strided? drv))
    0
    (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'quiescent-promote #f)))
      (if hk (hk drv max-per-layer) 0))))

(def (pre-wired-expert-slab-driver-maybe-midturn-promote! drv (max-per-layer : :fixnum := 2)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv))
          (pre-wired-expert-slab-driver-closed? drv)
          (pre-wired-expert-slab-driver-inram-strided? drv))
    0
    (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'midturn-promote #f)))
      (if hk (hk drv max-per-layer) 0))))

;; Observe recent GPU router `b-top-ids` across layers and pack the Top-K hottest
;; experts into the `128 B`-aligned `Q4_0_GPU` swizzle arena (strictly In-RAM,
;; zero tape invalidation, pack-fence before pointer publish).
(def (pre-wired-expert-slab-driver-refresh-hot-swizzle!
       drv (n-rows : :fixnum := 64) force?: (force? : :boolean := #f)) => :boolean
  (if (or (not (pre-wired-expert-slab-driver-inram-strided? drv))
          (pre-wired-expert-slab-driver-closed? drv))
    #f
    (let* ((d    (:- drv pre-wired-expert-slab-driver))
           (stg  (pre-wired-expert-slab-driver-staging d))
           (tf   (and (pre-wired-transient-staging? stg)
                      (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
           (coal (and (expert-slab-ind-table? tf)
                      (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table))))
           (ar   (and (expert-slab-coal-ind-state? coal)
                      (expert-slab-hot-swizzle-arena-for-coal coal)))
           (lays (pre-wired-expert-slab-driver-layers d)))
      (if (or (not (expert-slab-hot-swizzle-arena? ar))
              (not (vector? lays)) (fx<= (vector-length lays) 0))
        #f
        (let* ((arena (:- ar expert-slab-hot-swizzle-arena))
               (tfi   (:- tf expert-slab-ind-table))
               (K     (pre-wired-slab-layer-top-k (:- (vector-ref lays 0) pre-wired-slab-layer))))
          (expert-slab-hot-swizzle-arena-observe-top-ids!
            arena lays pre-wired-slab-layer-b-top-ids n-rows K)
          (if (or force?
                  (not (expert-slab-hot-swizzle-arena-populated? arena))
                  (expert-slab-hot-swizzle-arena-quiescent-refresh-admissible? arena 0))
            (expert-slab-hot-swizzle-arena-pack-top-k!
              arena
              (expert-slab-ind-table-e2addr-gu-bufs tfi)
              (expert-slab-ind-table-e2addr-dn-bufs tfi))
            #f))))))

(def (pre-wired-expert-slab-driver-swizzle-stats drv) => :list
  (if (or (not (pre-wired-expert-slab-driver-inram-strided? drv))
          (pre-wired-expert-slab-driver-closed? drv))
    '()
    (let* ((d    (:- drv pre-wired-expert-slab-driver))
           (stg  (pre-wired-expert-slab-driver-staging d))
           (tf   (and (pre-wired-transient-staging? stg)
                      (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
           (coal (and (expert-slab-ind-table? tf)
                      (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table))))
           (ar   (and (expert-slab-coal-ind-state? coal)
                      (expert-slab-hot-swizzle-arena-for-coal coal))))
      (if (expert-slab-hot-swizzle-arena? ar)
        (expert-slab-hot-swizzle-arena-stats ar)
        '()))))
