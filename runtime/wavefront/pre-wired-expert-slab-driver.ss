;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .+ .o)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law split-ind-prefill-harvest-admissible?)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 HostUmaCrossProcessGuard.
                 host-uma-effective-cap-mib
                 host-uma-probe-gguf-weight-profile
                 host-uma-select-elastic-residency
                 host-uma-weight-profile-active-working-set-mib)
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure slab-mid-decode-evict-defer-to-quiescent?)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode :tao3k/kontinuum/std/lease/dependent-tier-fpv-and-zero-spill-moe :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv :tao3k/kontinuum/std/lease/tight-causality-cold-convergence :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-is-prefill-wave? wave-gov-tape-cache-target wave-gov-residency-invariant-row-prune)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-prefill-residency-union-compact!)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-prefill-cold-union-cap)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy current-fused-lmhead-tail-tape bounded-kl-b1-effective-floor-q16 bounded-kl-effective-k-min)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-kernel-pressure-level host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy shannon-adaptive-gg-batch-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence split-ind-row-floor-q16 split-ind-subrange-is-prefill?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-inram-clean-mmap-admissible?
                 wavefront-inram-staging-cap-clamp
                 wavefront-inram-anti-regression-ok?
                 wavefront-fisher-layer-caps
                 overram-fused-spine-compact-admissible?
                 overram-fused-shortlist-spine-bounded-kl-admissible?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate coerce-information-certificate cert-moe-corouting-alpha-q16 cert-residency-mass-floor-q16)
        "gguf-mmap-store.ss" "device-program.ss" "graph-dispatch-encoder.ss" "wavefront-residency-algebra.ss" "lumi-nocache-slab.ss" "pre-wired-transient-staging.ss" "pre-wired-split-moe-ops.ss" "pre-wired-grouped-gemm-dispatch.ss" "pre-wired-inram-strided.ss" "residency-stratum-governor.ss" "layer-residency-pipeline.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table?
                 expert-slab-ind-table-coal-st expert-slab-ind-table-t2-ready?
                 expert-slab-ind-table-top-k
                 expert-slab-ind-table-superblock-misses
                 current-fused-ind-live-h-mbits
                 current-fused-ind-miss-promote-hook)
        (only-in "expert-slab-split-ind.ss"
                 expert-slab-split-ind-table expert-slab-split-ind-table?
                 expert-slab-split-ind-table-t2-slot-layer expert-slab-split-ind-table-t2-slot-eid
                 current-split-ind-plan-resume-stager current-bt-mcde-active? split-ind-plan-select-non-t1)
        (only-in "expert-slab-coalesced-ind.ss" expert-slab-coal-ind-state expert-slab-coal-ind-state? expert-slab-coal-ind-state-ready?)
        (only-in "per-expert-sliced-driver.ss" +lazy-expert-wid-base+ current-per-expert-sliced-moe-mode current-per-expert-sliced-cap-per-layer gguf-header-requests-per-expert-sliced? gguf-store-supports-per-expert-sliced?)
        "./pre-wired-expert-slab-driver-core.ss")

(export
  gguf-header-requests-pre-wired-pool? (struct-out pre-wired-slab-layer) (struct-out pre-wired-expert-slab-driver)
  pre-wired-expert-slab-driver-create pre-wired-expert-slab-driver-bind-hook pre-wired-expert-slab-driver-finalize!
  pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate! pre-wired-expert-slab-driver-set-mass-floor-q16!
  pre-wired-expert-slab-driver-set-live-entropy-mbits!
  pre-wired-expert-slab-driver-set-bt-mcde-active!
  pre-wired-expert-slab-driver-mass-floor-q16 pre-wired-expert-slab-driver-materialize-tier1-binds!
  pre-wired-expert-slab-driver-set-observe-hook! pre-wired-expert-slab-driver-set-stats-hook!
  pre-wired-expert-slab-driver-set-handoff-hook! pre-wired-expert-slab-driver-set-quiescent-promote-hook! pre-wired-expert-slab-driver-set-midturn-promote-hook! pre-wired-expert-slab-driver-set-midturn-blit-hook!
  pre-wired-expert-slab-driver-quiescent-promote! pre-wired-expert-slab-driver-maybe-midturn-promote! pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready? pre-wired-expert-slab-driver-surge-coal-ready? pre-wired-expert-slab-driver-surge-dflash-fastpath? pre-wired-expert-slab-driver-ind-sbm-count pre-wired-expert-slab-driver-surge-healed-count pre-wired-expert-slab-driver-split-ind-batch-ready? pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pre-wired-expert-slab-driver-split-ind-sb-misses pre-wired-expert-slab-driver-handoff-ops pre-wired-expert-slab-driver-gg-batch-cap pre-wired-expert-slab-driver-prewarm-inram-ind-cache! pre-wired-expert-slab-driver-close! pre-wired-expert-slab-driver-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; Single-CB In-Place `Plan(m)` Miss-Resume Stager (`InPlacePlanMissResumeLaw.lean`):
;; Reads layer `li` router outputs, selects the minimal non-Tier-1 expert set required
;; for `mg_moe_split_ind_plan` to pass with `miss_flag = 0`, fills free Tier-1 slots,
;; stages the remainder into Tier-2 ring (`S4` unbind-before-overwrite + `e2addr` bind),
;; and returns `#t` so the superblock resumes directly at `Plan(li)` in ONE CB!
(def (%stage-layer-for-plan-resume!
       (drv : pre-wired-expert-slab-driver) (lay : pre-wired-slab-layer)
       (B : :fixnum) (root-b : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin-r : :fixnum)
       (prefix-50pct? : :boolean := #f)) => :boolean
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (sup  (pre-wired-expert-slab-driver-split-up drv))
         (sc   (pre-wired-transient-staging-stage-cap stg))
         (li   (pre-wired-slab-layer-layer-idx lay))
         (K    (pre-wired-slab-layer-top-k lay))
         (E    (pre-wired-slab-layer-n-experts lay))
         (need (fx* B K)))
    (if (not (and (pre-wired-slab-layer-split-gu? lay) (pre-wired-split-up-staging? sup) (fx> sc 0) (fx> need 0)))
      #f
      (let* ((ids (if (fx<= need (u32vector-length (pre-wired-expert-slab-driver-tmp-ids-u32 drv)))
                    (pre-wired-expert-slab-driver-tmp-ids-u32 drv)
                    (let ((nv (make-u32vector need 0)))
                      (set! (pre-wired-expert-slab-driver-tmp-ids-u32 drv) nv) nv)))
             (ws  (if (fx<= need (f32vector-length (pre-wired-expert-slab-driver-tmp-ws-f32 drv)))
                    (pre-wired-expert-slab-driver-tmp-ws-f32 drv)
                    (let ((nw (make-f32vector need 0.0)))
                      (set! (pre-wired-expert-slab-driver-tmp-ws-f32 drv) nw) nw))))
        (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
        (pre-wired-split-reap-pending-lookahead! stg sup prog pool li)
        (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
        (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
        (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'observe #f)))
          (when hk (hk drv li B K E ids ws)))
        (let* ((e2s (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
               (lslab (pre-wired-transient-staging-lumi-slab stg))
               (sg-fn (and (lumi-nocache-slab? lslab)
                           (if (fx< fl-root 65536)
                             (lambda (l e) (lumi-nocache-slab-lookup-any-surge-slot lslab l e))
                             (lambda (l e) (lumi-nocache-slab-lookup-surge-slot lslab l e)))))
               (ind-s (pre-wired-split-up-staging-ind-table (:- sup pre-wired-split-up-staging)))
               (t2-rl (if (expert-slab-split-ind-table? ind-s)
                        (expert-slab-split-ind-table-t2-slot-layer (:- ind-s expert-slab-split-ind-table))
                        (pre-wired-transient-staging-ring-slot-layer stg)))
               (t2-re (if (expert-slab-split-ind-table? ind-s)
                        (expert-slab-split-ind-table-t2-slot-eid (:- ind-s expert-slab-split-ind-table))
                        (pre-wired-transient-staging-ring-slot-eid stg)))
               (non-t1 (split-ind-plan-select-non-t1
                         B K E root-b fl-root fl-spec kmin-r ids ws e2s
                         t2-rl t2-re li prefix-50pct? sg-fn))
               (n-need (length non-t1)))
          (if (or (fx<= n-need 0) (fx> n-need sc))
            #f
            (let* ((ep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
                   ;; Pin ALL currently active Tier-1 experts of layer `li` BEFORE Pass 2
                   ;; so mid-decode continuous hot-reload can NEVER evict an expert actively
                   ;; routed by this very layer during `Plan(li)` suffix-resume!
                   (pin-eids
                     (let ((seen (make-u8vector (fxmax 1 E) 0)))
                       (for-each (lambda (e) (when (and (fx>= e 0) (fx< e E)) (u8vector-set! seen e 1))) non-t1)
                       (let lp ((i 0) (acc non-t1))
                         (if (fx>= i need)
                           acc
                           (let ((e (u32vector-ref ids i)))
                             (if (and (fx>= e 0) (fx< e E)
                                      (fx= (u8vector-ref seen e) 0)
                                      (fx>= (s32vector-ref e2s e) 0))
                               (begin (u8vector-set! seen e 1) (lp (fx+ i 1) (cons e acc)))
                               (lp (fx+ i 1) acc)))))))
                   (fal (map (lambda (e) (cons e 1)) pin-eids)))
              (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
              (let-values (((res-e trans-e bind-plans unbind-sl)
                            (pre-wired-transient-plan-layer-wave!
                              stg pool li pin-eids ep fal batch: B is-prefill?: #f fused-spine?: #f
                              defer-evict-to-quiescent?: (ewm.sso-lumi-mid-decode-defer-evict?
                                                           (lumi-nocache-slab? lslab)
                                                           (pre-wired-split-t2-direct-ready? sup)
                                                           #f))))
                (%materialize-tier1-binds! drv lay bind-plans unbind-sl)
                (let* ((lays   (pre-wired-expert-slab-driver-layers drv))
                       (nl     (vector-length lays))
                       (rb     (fxmax 0 (fxmin (fx- B 1) root-b)))
                       (rbase  (fx* rb K))
                       (top1-0 (if (fx<= B 8)
                                 (let ((e0 (u32vector-ref ids rbase)))
                                   (if (and (fx>= e0 0) (fx< e0 E)) e0 -1))
                                 -1))
                       (top2-0 (if (and (fx<= B 8) (fx> K 1))
                                 (let ((e1 (u32vector-ref ids (fx+ rbase 1))))
                                   (if (and (fx>= e1 0) (fx< e1 E) (not (fx= e1 top1-0))) e1 -1))
                                 -1))
                       (top3-0 (if (and (fx<= B 8) (fx> K 2))
                                 (let ((e2 (u32vector-ref ids (fx+ rbase 2))))
                                   (if (and (fx>= e2 0) (fx< e2 E) (not (fx= e2 top1-0)) (not (fx= e2 top2-0))) e2 -1))
                                 -1))
                       ;; Build evidence-gated 2-hop Co-Router (`li -> li+1, li+2`) lookahead descriptor
                       ;; strictly BEFORE calling `pre-wired-split-stage-chunk-with-preadvise!`
                       ;; so confident `li+1` and `li+2` cold experts ride the exact same parallel NVMe batch.
                       (la-spec
                         (and (pair? trans-e)
                              (fx<= B 8)
                              (fx>= top1-0 0)
                              (fx< (fx+ li 1) nl)
                              (pre-wired-transient-staging-cold-dontneed? stg)
                              (let* ((nli    (fx+ li 1))
                                     (nlay   (:- (vector-ref lays nli) pre-wired-slab-layer))
                                     (add-preds
                                       (lambda (src-li anchor cap-rem acc)
                                         (if (or (fx<= cap-rem 0) (fx< anchor 0))
                                           acc
                                           (let lp ((xs (pre-wired-pool-corouter-predict-confident pool src-li anchor 2 cap-rem))
                                                    (a acc))
                                             (cond
                                               ((or (null? xs) (fx>= (length a) 3)) a)
                                               ((assv (caar xs) a) (lp (cdr xs) a))
                                               (else (lp (cdr xs) (append a (list (car xs))))))))))
                                     (p1     (add-preds li top1-0 3 '()))
                                     (p2     (add-preds li top2-0 (fx- 3 (length p1)) p1))
                                     (p3     (add-preds li top3-0 (fx- 3 (length p2)) p2))
                                     (mk-it  (lambda (tli tlay pr)
                                               (vector tli (:- (car pr) :fixnum) (:- (cdr pr) :fixnum)
                                                       (pre-wired-slab-layer-gu-base-off tlay)
                                                       (pre-wired-slab-layer-up-base-off tlay)
                                                       (pre-wired-slab-layer-dn-base-off tlay))))
                                     (h1-its (if (pre-wired-slab-layer-split-gu? nlay)
                                               (map (lambda (pr) (mk-it nli nlay pr)) p3)
                                               '()))
                                     (rem2   (fx- 3 (length h1-its)))
                                     (h2-its
                                       (if (and (fx> rem2 0) (fx< (fx+ li 2) nl))
                                         (let* ((nli2  (fx+ li 2))
                                                (nlay2 (:- (vector-ref lays nli2) pre-wired-slab-layer))
                                                (crv   (pre-wired-pool-state-corouter-vec pool))
                                                (al1   (if (fx< li (vector-length crv))
                                                         (vector-ref (:- (vector-ref crv li) :vector) top1-0)
                                                         '()))
                                                (mid-pr (let mlp ((xs al1) (be -1) (bf 1))
                                                          (if (null? xs) (cons be bf)
                                                            (let ((e (:- (caar xs) :fixnum)) (f (:- (cdar xs) :fixnum)))
                                                              (if (fx> f bf) (mlp (cdr xs) e f) (mlp (cdr xs) be bf)))))))
                                           (if (and (pre-wired-slab-layer-split-gu? nlay2)
                                                    (fx>= (car mid-pr) 0) (fx>= (cdr mid-pr) 2))
                                             (map (lambda (pr) (mk-it nli2 nlay2 pr))
                                                  (pre-wired-pool-corouter-predict-confident pool nli (car mid-pr) 2 rem2))
                                             '()))
                                         '()))
                                     (items  (append h1-its h2-its)))
                                (and (pair? items)
                                     (vector 'multi-hop nl items))))))
                  (when (pair? trans-e)
                    ;; Pin every routed expert of layer `li` already bound in GPU Tier-2 (`t2-rl`/`t2-re`)
                    ;; by passing it alongside `trans-e` (`0` NVMe hit in Pass 1 -> `pinned[s] = 1`),
                    ;; so Pass 2 CLOCK replacement can NEVER evict layer `li`'s own active Tier-2 slot!
                    (let* ((t2-pin
                             (if (and (s32vector? t2-rl) (s32vector? t2-re))
                               (let ((seen (make-u8vector (fxmax 1 E) 0))
                                     (sc2  (fxmin (s32vector-length (:- t2-rl :s32vector))
                                                  (s32vector-length (:- t2-re :s32vector))))
                                     (rl2  (:- t2-rl :s32vector))
                                     (re2  (:- t2-re :s32vector))
                                     (in-r (make-u8vector (fxmax 1 E) 0)))
                                 (do ((s 0 (fx+ s 1))) ((fx>= s sc2))
                                   (when (fx= (s32vector-ref rl2 s) li)
                                     (let ((e (s32vector-ref re2 s)))
                                       (when (and (fx>= e 0) (fx< e E)) (u8vector-set! in-r e 1)))))
                                 (for-each (lambda (e) (when (and (fx>= e 0) (fx< e E)) (u8vector-set! seen e 1))) trans-e)
                                 (let lp ((i 0) (acc trans-e) (cnt (length trans-e)))
                                   (if (or (fx>= i need) (fx>= cnt sc))
                                     acc
                                     (let ((e (u32vector-ref ids i)))
                                       (if (and (fx>= e 0) (fx< e E)
                                                (fx= (u8vector-ref seen e) 0)
                                                (not (fx= (u8vector-ref in-r e) 0))
                                                (fx< (s32vector-ref e2s e) 0)
                                                (or (not sg-fn) (fx< (:- (sg-fn li e) :fixnum) 0)))
                                         (begin (u8vector-set! seen e 1) (lp (fx+ i 1) (cons e acc) (fx+ cnt 1)))
                                         (lp (fx+ i 1) acc cnt))))))
                               trans-e)))
                      (pre-wired-split-stage-chunk-with-preadvise!
                        stg sup #t
                        (pre-wired-slab-layer-gu-path lay) (pre-wired-slab-layer-gu-base-off lay)
                        (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay)
                        (pre-wired-slab-layer-dn-path lay) (pre-wired-slab-layer-dn-base-off lay)
                        li t2-pin (pre-wired-pool-state-completed-epoch pool) pool la-spec)
                      ;; Mid-turn `0-NVMe` Tier-2 -> Surge GPU blit (`SWU-3`): promote newly staged
                      ;; hot experts into open/cold Surge slots strictly before marking GPU use!
                      (when (and (fx<= B 8) (lumi-nocache-slab? lslab))
                        (let ((bhk (concurrent-table-ref +pool-slab-hooks+ 'midturn-blit #f)))
                          (when bhk (bhk drv li B))))
                      (pre-wired-transient-mark-stage-submitted! stg ep)))
                  (pre-wired-pool-mark-wave-submitted! pool li res-e ep)
                  ;; Train immediate `(li-1) -> li` transitions (`top1` + `top2`) for `root-b` across
                  ;; decode batch widths and publish `MADV_WILLNEED` on Near-RAM strictly BEFORE GPU resume.
                  (when (fx<= B 8)
                    (when (fx> li 0)
                      (let* ((play (:- (vector-ref lays (fx- li 1)) pre-wired-slab-layer))
                             (nr   (if (fx> K 1) 2 1))
                             (p1   (make-u32vector nr 0)))
                        (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids play) rbase p1 nr)
                        (let ((pe0 (u32vector-ref p1 0))
                              (pe1 (if (fx> nr 1) (u32vector-ref p1 1) -1))
                              (ce  (let elp ((k 0) (a '())) (if (fx>= k K) (reverse a) (elp (fx+ k 1) (cons (u32vector-ref ids (fx+ rbase k)) a))))))
                          (when (pair? ce)
                            (when (and (fx>= pe0 0) (fx< pe0 E))
                              (pre-wired-pool-corouter-observe! pool (fx- li 1) pe0 ce))
                            (when (and (fx>= pe1 0) (fx< pe1 E) (not (fx= pe1 pe0)))
                              (pre-wired-pool-corouter-observe! pool (fx- li 1) pe1 ce))))))
                    (when (fx>= top1-0 0)
                      (%split-ind-publish-miss-lookahead! drv li top1-0))))
                #t))))))))

;; Master overlapped executor (`A_L -> B_L (GPU Dense FFN) || wait(A_L) -> C_L || MADV_WILLNEED(L+1)`).
(def (%pool-in-lays (drv : pre-wired-expert-slab-driver) (op-start : :fixnum) (op-end : :fixnum)) => :list
  (let* ((lays (pre-wired-expert-slab-driver-layers drv)) (nl (vector-length lays)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i nl) (reverse acc)
        (let ((ly (:- (vector-ref lays i) pre-wired-slab-layer)))
          (lp (fx+ i 1) (if (and (fx>= (pre-wired-slab-layer-router-op ly) op-start) (fx< (pre-wired-slab-layer-moe-dn-op ly) op-end)) (cons ly acc) acc)))))))

(def (%pool-submit-range! (drv : pre-wired-expert-slab-driver) (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum)) => :fixnum
  (let ((in-lays (%pool-in-lays drv op-start op-end)))
    (if (null? in-lays) (graph-tape-submit-range-raw! enc op-start op-end B pos0 run-lmhead akb)
      (let* ((prog (pre-wired-expert-slab-driver-prog drv)) (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state)) (stg (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
             (foc  (pre-wired-expert-slab-driver-residency-stratum drv)) (irx (and (pre-wired-residency-stratum-ctx? foc) (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx))))
             (ir-tk (and (pre-wired-inram-strided-ctx? irx)
                         (pre-wired-inram-strided-submit-1cb! irx prog enc stg (pre-wired-expert-slab-driver-grouped-gemm drv) (list->vector in-lays) op-start op-end B pos0 (not (fx= run-lmhead 0)) akb (pre-wired-expert-slab-driver-pso-redk drv) (lambda (n) (%ensure-bk-slot-buf! drv n)) (lambda () (pre-wired-expert-slab-driver-bk-slot-buf drv))
                           pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) (pre-wired-expert-slab-driver-live-entropy-mbits drv)))))
        (if (and (fixnum? ir-tk) (fx>= ir-tk 0))
          (begin (if (fx= B 1) (set! (pre-wired-expert-slab-driver-b1-waves drv) (fx+ (pre-wired-expert-slab-driver-b1-waves drv) 1)) (set! (pre-wired-expert-slab-driver-batch-waves drv) (fx+ (pre-wired-expert-slab-driver-batch-waves drv) 1))) ir-tk)
          (let* ((_bw (pre-wired-transient-begin-wave! stg))
                 (_la (let ((sup0 (pre-wired-expert-slab-driver-split-up drv)))
                        (if (pre-wired-split-up-staging? sup0)
                          (pre-wired-split-reap-pending-lookahead! stg sup0 prog pool -1)
                          (pre-wired-transient-reap-async-lookahead! stg pool -1))))
                 (_ho (when (fx<= B 16) (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'prefill-handoff #f))) (when hk (hk drv (graph-tape-encoder-shortlist-len enc))))))
                 (lays (pre-wired-expert-slab-driver-layers drv)) (lvec (list->vector in-lays)) (fpl (fxmax 0 (current-fused-prefill-spine-row)))
                 (wave-lm? (not (fx= run-lmhead 0)))
                 (sub! (lambda (lo hi rlm (skip-pre-router? #f)) (let ((sub (%pool-in-lays drv lo hi))) (if (null? sub) (graph-tape-submit-range-raw! enc lo hi B pos0 rlm akb) (%pool-submit-exact-range! drv enc (list->vector sub) lo hi B pos0 rlm akb wave-lm? skip-pre-router?)))))
                 (ind-tk (or (and (or (fx= B 1) (fx= fpl 0) (pre-wired-transient-short-fpv-admissible? stg pool B fpl run-lmhead (pre-wired-expert-slab-driver-res-mass-floor-q16 drv)))
                                  (parameterize ((current-fused-ind-live-h-mbits (pre-wired-expert-slab-driver-live-entropy-mbits drv))
                                                 (current-fused-ind-miss-promote-hook
                                                   (let ((bhk (concurrent-table-ref +pool-slab-hooks+ 'midturn-blit #f)))
                                                     (and bhk (lambda (li b) (bhk drv li b))))))
                                    (pre-wired-transient-try-ind! stg prog enc pool lays lvec B op-start op-end pos0 (not (fx= run-lmhead 0)) akb (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) sub!
                                      pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind pre-wired-slab-layer-gu-path pre-wired-slab-layer-gu-base-off pre-wired-slab-layer-gu-stride pre-wired-slab-layer-dn-path pre-wired-slab-layer-dn-base-off pre-wired-slab-layer-dn-stride)))
                             (and (fx>= B 1) (fx<= B 64)
                                  (parameterize ((current-layer-prefetch-actor (pre-wired-expert-slab-driver-prefetch-actor drv))
                                                 (current-bt-mcde-active? (pre-wired-expert-slab-driver-bt-mcde-active? drv))
                                                 (current-split-ind-plan-resume-stager
                                                   (lambda (li b rb flr fls km (p50? #f))
                                                     (%stage-layer-for-plan-resume!
                                                       drv (:- (vector-ref lays li) pre-wired-slab-layer)
                                                       b rb flr fls km p50?))))
                                    (pre-wired-split-try-ind! (pre-wired-expert-slab-driver-split-up drv) prog enc lvec B op-start op-end pos0 (not (fx= run-lmhead 0)) akb (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) (fx+ (pre-wired-transient-layer-live-hot stg 0) (lumi-nocache-slab-surge-live-at (pre-wired-transient-staging-lumi-slab stg) 0)) (pre-wired-expert-slab-driver-live-entropy-mbits drv) sub!
                                      pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind))))))
            (if (and (fixnum? ind-tk) (fx>= ind-tk 0))
              (begin
                (if (fx= B 1)
                  (set! (pre-wired-expert-slab-driver-b1-waves drv) (fx+ (pre-wired-expert-slab-driver-b1-waves drv) 1))
                  (set! (pre-wired-expert-slab-driver-batch-waves drv) (fx+ (pre-wired-expert-slab-driver-batch-waves drv) 1)))
                (cond
                  ((and (fx<= B 8)
                        (fx= op-end (gpu-prog-op-count prog))
                        (pre-wired-split-up-staging? (pre-wired-expert-slab-driver-split-up drv)))
                   (%split-ind-harvest-b1-wave! drv lvec B))
                  ((split-ind-prefill-harvest-admissible?
                     B op-end (gpu-prog-op-count prog)
                     (pre-wired-split-up-staging? (pre-wired-expert-slab-driver-split-up drv)))
                   (%split-ind-harvest-prefill-wave! drv lvec B)))
                ind-tk)
              (%pool-submit-exact-range! drv enc lvec op-start op-end B pos0 run-lmhead akb))))))))

(def (%pool-submit-exact-range!
       (drv : pre-wired-expert-slab-driver) (enc : graph-tape-encoder) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum)
       (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum)
       (wave-lm?-opt : :boolean := #f)
       (skip-pre-router? : :boolean := #f)) => :fixnum
  (parameterize ((current-layer-prefetch-actor (pre-wired-expert-slab-driver-prefetch-actor drv)))
  (let* ((prog (pre-wired-expert-slab-driver-prog drv)) (pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lm?  (not (fx= run-lmhead 0))) (wlm? (or lm? wave-lm?-opt)) (m (vector-length lvec)) (lay0 (:- (vector-ref lvec 0) pre-wired-slab-layer))
         (direct0? (and skip-pre-router? (fx= m 1)))
         (tk-A (if direct0? 0 (graph-tape-submit-range-raw! enc op-start (pre-wired-slab-layer-router-end lay0) B pos0 0 akb))))
    (if (fx= B 1)
      (set! (pre-wired-expert-slab-driver-b1-waves drv) (fx+ (pre-wired-expert-slab-driver-b1-waves drv) 1))
      (set! (pre-wired-expert-slab-driver-batch-waves drv) (fx+ (pre-wired-expert-slab-driver-batch-waves drv) 1)))
        (let lp ((idx 0) (cur-A tk-A) (prev-B -1) (prev-top1 -1))
          (if (or (fx< cur-A 0) (fx>= idx m))
            (begin
              (when (and (fx>= prev-B 0) (fx>= cur-A 0)) (gpu-prog-wait-ticket! prog prev-B))
              cur-A)
            (let* ((lay   (:- (vector-ref lvec idx) pre-wired-slab-layer))
                   (d-lo  (pre-wired-slab-layer-dense-lo lay))
                   (d-hi  (pre-wired-slab-layer-dense-hi lay))
                   (last? (fx= (fx+ idx 1) m))
                   (next-lay (and (not last?) (:- (vector-ref lvec (fx+ idx 1)) pre-wired-slab-layer)))
                   (tail-end (if last? op-end (pre-wired-slab-layer-router-end next-lay)))
                   (dir-i? (and direct0? (fx= idx 0)))
                   (tk-B  (if (and (not dir-i?) (fx< d-lo d-hi))
                            (graph-tape-submit-range-raw! enc d-lo d-hi B pos0 0 akb) -1))
                   (wrc   (if dir-i? 0 (gpu-prog-wait-ticket! prog cur-A))))
              (when (fx>= prev-B 0) (gpu-prog-wait-ticket! prog prev-B))
              (if (not (fx= wrc 0))
                (begin (when (fx>= tk-B 0) (gpu-prog-wait-ticket! prog tk-B)) -1)
                (let* ((K    (pre-wired-slab-layer-top-k lay))
                       (E    (pre-wired-slab-layer-n-experts lay))
                       (li   (pre-wired-slab-layer-layer-idx lay))
                       (need (fx* B K))
                       (ids  (if (fx<= need (u32vector-length (pre-wired-expert-slab-driver-tmp-ids-u32 drv)))
                               (pre-wired-expert-slab-driver-tmp-ids-u32 drv)
                               (let ((nv (make-u32vector need 0)))
                                 (set! (pre-wired-expert-slab-driver-tmp-ids-u32 drv) nv) nv)))
                       (ws   (if (fx<= need (f32vector-length (pre-wired-expert-slab-driver-tmp-ws-f32 drv)))
                               (pre-wired-expert-slab-driver-tmp-ws-f32 drv)
                               (let ((nw (make-f32vector need 0.0)))
                                 (set! (pre-wired-expert-slab-driver-tmp-ws-f32 drv) nw) nw))))
                  (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
                  (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
                  (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
                  (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'observe #f))) (when hk (hk drv li B K E ids ws)))
                  (let* ((top1-0 (let ((e0 (u32vector-ref ids 0))) (if (and (fx>= e0 0) (fx< e0 E)) e0 -1)))
                         (tk-C
                           (if (fx= B 1)
                             (let* ((ep   (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
                                    (liveh (pre-wired-transient-layer-live-hot stg li))
                                    (cap  (pre-wired-pool-layer-cap pool li))
                                    (eids (let elp ((k 0) (a '())) (if (fx>= k K) (reverse a) (elp (fx+ k 1) (cons (u32vector-ref ids k) a)))))
                                    (wlst (let wlp ((k 0) (a '())) (if (fx>= k K) (reverse a) (wlp (fx+ k 1) (cons (f32vector-ref ws k) a))))))
                               (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
                               (when (and (fx> li 0) (fx>= prev-top1 0))
                                 (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-top1 eids))
                               (let-values (((ke kw zw cd ren?) (ect-moe-b1-prune-row (pre-wired-expert-slab-driver-cert-kind drv) (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cap E K eids wlst (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))))
                                 (%hr-record-stats! drv zw cd (if (fx> cd 0) 1 0) (if (fx> cd 0) 0 1))
                                 (let* ((deg? (null? ke)) (fe (if deg? (list (car eids)) ke)) (fw (if deg? '(0.0) kw)) (fn (length fe)))
                                   (when (or ren? deg?)
                                     (let ((ov (pre-wired-expert-slab-driver-tmp-out-f32 drv)))
                                       (let cp ((r fw) (k 0)) (when (pair? r) (f32vector-set! ov k (car r)) (cp (cdr r) (fx+ k 1))))
                                       (gpu-prog-write-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ov fn)
                                       (set! (pre-wired-expert-slab-driver-hr-renorm-writes drv) (fx+ (pre-wired-expert-slab-driver-hr-renorm-writes drv) 1))))
                                   (%submit-layer-b1-two-tier! drv enc lay fe tail-end pos0 (and last? lm?) akb ep))))
                             (begin
                               (when (and (fx> li 0) (fx>= prev-top1 0))
                                 (let ((obs (let olp ((k 0) (a '()))
                                              (if (fx>= k K) a
                                                (let ((e (u32vector-ref ids k)))
                                                  (olp (fx+ k 1) (if (and (fx>= e 0) (fx< e E)) (cons e a) a)))))))
                                   (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-top1 obs)))
                               (%submit-layer-batch-two-tier!
                                 drv enc lay B ids ws tail-end pos0 (and last? lm?) akb wlm?)))))
                    (when (and next-lay (fx>= top1-0 0))
                      (let* ((nli     (pre-wired-slab-layer-layer-idx next-lay))
                             (sp-nxt? (pre-wired-slab-layer-split-gu? next-lay))
                             (sup     (pre-wired-expert-slab-driver-split-up drv))
                             (lcache  (pre-wired-expert-slab-driver-layer-cache drv))
                             (pactor  (pre-wired-expert-slab-driver-prefetch-actor drv))
                             (lslab   (pre-wired-transient-staging-lumi-slab stg)))
                        (if (lumi-nocache-slab? lslab)
                          ;; `OEH-4` Overlapped `L -> L+1` decoupled async `F_NOCACHE` pre-staging into Tier-2 ring:
                          ;; strictly decode waves (`B <= 8`) with high-confidence Ontology / Co-Router (`freq >= 2`)
                          ;; predictions so prefill NVMe bandwidth and warm Tier-2 ring slots are NEVER thrashed!
                          (when (fx<= B 8)
                            (let* ((opv   (pre-wired-transient-staging-ontology-pred-vec stg))
                                   (opred (if (and (fx>= nli 0) (fx< nli (vector-length opv))) (vector-ref opv nli) '()))
                                   (cpred (map car (pre-wired-pool-corouter-predict-confident pool li top1-0 2 2)))
                                   (cands (let lp ((xs (append opred cpred)) (acc '()))
                                            (if (null? xs) (reverse acc)
                                              (let ((e (car xs)))
                                                (lp (cdr xs) (if (memv e acc) acc (cons e acc))))))))
                              (when (pair? cands)
                                (pre-wired-transient-launch-async-lookahead!
                                  stg pool li nli cands (pre-wired-pool-state-completed-epoch pool)
                                  (pre-wired-slab-layer-gu-base-off next-lay)
                                  (pre-wired-slab-layer-dn-base-off next-lay)
                                  (if (and sp-nxt? (pre-wired-split-up-staging? sup))
                                    (pre-wired-split-up-staging-stage-up-buf (:- sup pre-wired-split-up-staging)) -1)
                                  (if sp-nxt? (pre-wired-slab-layer-up-base-off next-lay) 0)
                                  (if (and sp-nxt? (pre-wired-split-up-staging? sup))
                                    (pre-wired-split-up-staging-up-stride (:- sup pre-wired-split-up-staging)) 0)
                                  (if sp-nxt? (pre-wired-slab-layer-up-stride next-lay) 0)
                                  2
                                  (and (pre-wired-split-up-staging? sup)
                                       (let ((sg-fn (lambda (l e) (lumi-nocache-slab-lookup-surge-slot lslab l e)))
                                             (q2-rf (lambda (l e)
                                                      (let ((q2s (lumi-nocache-slab-lookup-q2-surge-slot lslab l e)))
                                                        (if (fx>= q2s 0)
                                                          (let-values (((ga ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs lslab l q2s)))
                                                            (pre-wired-split-sync-ind-bind-surge-u64! sup prog l e ga ua da)
                                                            #t)
                                                          #f)))))
                                         (lambda (s) (pre-wired-split-sync-ind-t2-unbind-slot! sup prog pool s sg-fn q2-rf))))))))
                          (let ((advise?
                                  (if (wave-layer-residency-cache? lcache)
                                    (let ((nproto
                                            (wave-layer-residency-cache-ref!
                                              (:- lcache wave-layer-residency-cache) nli
                                              (lambda ()
                                                (make-wave-layer-residency
                                                  nli
                                                  (pre-wired-slab-layer-n-experts next-lay)
                                                  (pre-wired-pool-layer-cap pool nli)
                                                  (pre-wired-transient-layer-live-hot stg nli)
                                                  (pre-wired-transient-staging-stage-cap stg)
                                                  (fxmax 1 (host-os-port-processor-count))
                                                  (pre-wired-slab-layer-gu-stride next-lay)
                                                  (if sp-nxt? (pre-wired-slab-layer-up-stride next-lay) 0)
                                                  (pre-wired-slab-layer-dn-stride next-lay)
                                                  (pre-wired-transient-staging-evict-cold-mmap? stg)
                                                  (pre-wired-transient-staging-prefetch-k stg))))))
                                      (.@ nproto prefetch-admissible?))
                                    #t)))
                            (when advise?
                              (let ((ranges
                                      (pre-wired-transient-collect-next-layer-advises!
                                        stg pool li top1-0
                                        (pre-wired-slab-layer-gu-path next-lay) (pre-wired-slab-layer-gu-base-off next-lay)
                                        (pre-wired-slab-layer-dn-path next-lay) (pre-wired-slab-layer-dn-base-off next-lay)
                                        (and sp-nxt? (pre-wired-slab-layer-up-path next-lay))
                                        (if sp-nxt? (pre-wired-slab-layer-up-base-off next-lay) 0)
                                        (if sp-nxt? (pre-wired-slab-layer-up-stride next-lay) 0))))
                                (when (pair? ranges)
                                  (let ((run-ranges!
                                          (lambda ()
                                            (for-each
                                              (lambda (r)
                                                (gpu-prog-advise-file-range! prog (vector-ref r 0) (vector-ref r 1) (vector-ref r 2)))
                                              ranges))))
                                    (if (layer-prefetch-actor? pactor)
                                      (layer-prefetch-actor-publish! (:- pactor layer-prefetch-actor) run-ranges!)
                                      (run-ranges!))))))))))
                    (lp (fx+ idx 1) tk-C tk-B top1-0))))))))))

;; Finalize Two-Tier Belady Envelope & Single-CB Indirect MoE Driver.
(def (pre-wired-expert-slab-driver-finalize!
       (drv : pre-wired-expert-slab-driver) (tenc : graph-tape-encoder)) => :boolean
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0))
         (lvec (list->vector (reverse (pre-wired-expert-slab-driver-lazy-rev drv)))))
    (set! (pre-wired-expert-slab-driver-tenc drv) tenc)
    (set! (pre-wired-expert-slab-driver-lazy-vec drv) lvec)
    (when (pre-wired-expert-slab-driver-unsupported? drv)
      (error "pre-wired-expert-slab-driver-finalize!: unsupported MoE expert tensor quant"))
    (let ((found '()) (li 0))
      (let lp ((i 0))
        (when (fx< i nops)
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-router-topk+)
            (let* ((b-ids (u32vector-ref meta 2)) (b-w (u32vector-ref meta 3))
                   (H (u32vector-ref meta 25)) (E (u32vector-ref meta 26)) (K (u32vector-ref meta 27))
                   (gu-op (let f ((j (fx+ i 1)))
                            (if (fx>= j nops) -1
                              (begin (gpu-prog-read-op prog j meta)
                                     (cond ((fx= (u32vector-ref meta 0) +mg-op-moe-gu+) j)
                                           ((fx= (u32vector-ref meta 0) +mg-op-router-topk+) -1)
                                           (else (f (fx+ j 1))))))))
                   (dn-op (if (fx>= gu-op 0)
                            (let f ((j (fx+ gu-op 1)))
                              (if (fx>= j nops) -1
                                (begin (gpu-prog-read-op prog j meta)
                                       (cond ((fx= (u32vector-ref meta 0) +mg-op-moe-down-acc+) j)
                                             ((fx= (u32vector-ref meta 0) +mg-op-router-topk+) -1)
                                             (else (f (fx+ j 1)))))))
                            -1)))
              (when (and (fx>= gu-op 0) (fx>= dn-op 0))
                (gpu-prog-read-op prog gu-op meta)
                (let* ((b-hm (u32vector-ref meta 1)) (b-ma (u32vector-ref meta 3))
                       (gu-w0 (u32vector-ref meta 9)) (gu-w1 (u32vector-ref meta 10)) (ff-e (u32vector-ref meta 26))
                       (act (u32vector-ref meta 28)) (gu-lt (%lookup-lazy-tensor drv gu-w0)) (up-lt (%lookup-lazy-tensor drv gu-w1)))
                  (gpu-prog-read-op prog dn-op meta)
                  (let* ((b-ym (u32vector-ref meta 4)) (dn-w0 (u32vector-ref meta 9)) (dn-lt (%lookup-lazy-tensor drv dn-w0)))
                    (unless (and gu-lt dn-lt)
                      (error "pre-wired-expert-slab-driver-finalize!: monolithic MoE tensor bound" li gu-w0 dn-w0))
                    (when (fx> K 8) (error "pre-wired-expert-slab-driver-finalize!: top-k > 8 unsupported" K))
                    (let* ((sp?   (and up-lt #t))
                           (gu-st (quotient (vector-ref gu-lt 4) E))
                           (up-st (if sp? (quotient (vector-ref up-lt 4) E) 0))
                           (dn-st (quotient (vector-ref dn-lt 4) E))
                           (r-end (if (and (fx< (fx+ i 1) gu-op)
                                           (begin (gpu-prog-read-op prog (fx+ i 1) meta)
                                                  (and (fx= (u32vector-ref meta 0) +mg-op-rmsnorm+)
                                                       (fx= (u32vector-ref meta 2) b-hm))))
                                    (fx+ i 2) (fx+ i 1))))
                      (set! found
                        (cons (make-pre-wired-slab-layer
                                li i r-end r-end gu-op gu-op dn-op (fx+ dn-op 1)
                                b-hm b-ids b-w b-ma b-ym H ff-e E K act
                                (vector-ref gu-lt 1) (vector-ref gu-lt 2) gu-st (vector-ref gu-lt 3)
                                sp? (if sp? (vector-ref up-lt 1) "") (if sp? (vector-ref up-lt 2) 0) up-st
                                (vector-ref dn-lt 1) (vector-ref dn-lt 2) dn-st (vector-ref dn-lt 3)
                                -1 -1 -1 -1 -1 -1
                                (make-s32vector 0 -1) (make-s32vector 0 -1) (make-s32vector 0 -1))
                              found))
                      (set! li (fx+ li 1))))))
              (lp (if (fx>= dn-op 0) (fx+ dn-op 1) (fx+ i 1))))
            (lp (fx+ i 1)))))
      (let* ((ord (list->vector (reverse found))) (nl (vector-length ord)))
        (when (fx<= nl 0) (error "pre-wired-expert-slab-driver-finalize!: zero Sparse-MoE layers discovered"))
        (let* ((lay0    (:- (vector-ref ord 0) pre-wired-slab-layer))
               (E       (pre-wired-slab-layer-n-experts lay0))
               (K       (pre-wired-slab-layer-top-k lay0))
               (gu-st   (let lp ((l 0) (m 0)) (if (fx>= l nl) m (lp (fx+ l 1) (max m (pre-wired-slab-layer-gu-stride (:- (vector-ref ord l) pre-wired-slab-layer)))))))
               (up-st   (let lp ((l 0) (m 0)) (if (fx>= l nl) m (lp (fx+ l 1) (max m (pre-wired-slab-layer-up-stride (:- (vector-ref ord l) pre-wired-slab-layer)))))))
               (dn-st   (let lp ((l 0) (m 0)) (if (fx>= l nl) m (lp (fx+ l 1) (max m (pre-wired-slab-layer-dn-stride (:- (vector-ref ord l) pre-wired-slab-layer)))))))
               (stg-sb  (+ gu-st up-st dn-st))
               (sbyte   (quotient (+ (let lp ((l 0) (s 0)) (if (fx>= l nl) s (let ((ly (:- (vector-ref ord l) pre-wired-slab-layer))) (lp (fx+ l 1) (+ s (pre-wired-slab-layer-gu-stride ly) (pre-wired-slab-layer-up-stride ly) (pre-wired-slab-layer-dn-stride ly)))))) (fx- nl 1)) nl))
               (dmib    (quotient (+ (pre-wired-expert-slab-driver-dense-bytes drv) 1048575) 1048576))
               (dev-mb  (let* ((nb (gpu-program-n-bufs prog)) (bv (gpu-program-buf-bytes prog)))
                          (let lp ((i 0) (s 0))
                            (if (fx>= i nb)
                              (fxmax 256 (:- (quotient (+ s 1048575) 1048576) :fixnum))
                              (lp (fx+ i 1) (+ s (vector-ref bv i)))))))
               (dkvmib  (fx+ dmib (fxmin 450 dev-mb)))
               (gpath   (let ((gp (pre-wired-expert-slab-driver-gguf-path drv))) (if (fx> (string-length gp) 0) gp (pre-wired-slab-layer-gu-path lay0))))
               (wprof   (host-uma-probe-gguf-weight-profile gpath 640 read-only-mmap?: #t per-expert-sliced-gpu?: #t))
               (phys-fl (fx+ dkvmib (fx+ 1 (:- (pre-wired-pool-ceil-mib (* nl K sbyte)) :fixnum))))
               (tel0    (host-os-detailed-memory-telemetry))
               (tram0   (host-memory-telemetry-total-ram-mib tel0))
               (eav0    (host-memory-telemetry-effective-avail-mib tel0))
               (prs0    (host-memory-telemetry-kernel-pressure-level tel0))
               (swp0    (host-memory-telemetry-swapout-pages-per-s tel0))
               (lumi-bud (ewm.resolve-active-lumi-rss-budget-mib tram0))
               (skib0    (:- (quotient (+ sbyte 1023) 1024) :fixnum))
               (lplan    (ewm.lumi-bounded-rss-plan
                           tram0 eav0 lumi-bud dmib dev-mb nl E K skib0 prs0 swp0))
               (lumi-on? (ewm.lumi-residency-plan-use-nocache-t1? lplan))
               (um2a-fl (let* ((cap0  (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel0))
                               (mgn0  (let ((pct (fxquotient (fx* (fxmax 0 tram0) 5) 100)))
                                        (if (fx>= tram0 12288) (fxmin 2048 (fxmax 512 pct)) pct))))
                          (let-values (((reg0 _b0 el-ws0)
                                        (host-uma-select-elastic-residency
                                          wprof cap0 eav0 mgn0 prs0 swp0)))
                            (if (eq? reg0 'inram-full)
                              (fxmax phys-fl (host-uma-weight-profile-active-working-set-mib wprof))
                              (fxmax phys-fl (fxmin (host-uma-weight-profile-active-working-set-mib wprof) el-ws0))))))
               (sc-min  (pre-wired-ndb1-min-stage-cap stg-sb))
               (sm-min  (:- (pre-wired-pool-ceil-mib (* sc-min stg-sb)) :fixnum))
               (st-drv  (pre-wired-expert-slab-driver-store drv))
               (ovl-m   (if st-drv (:- (quotient (+ (gguf-mmap-store-overlay-bytes st-drv) 1048575) 1048576) :fixnum) 0))
               (cmp-m0  (if st-drv (:- (quotient (+ (gguf-mmap-store-compute-bytes st-drv) 1048575) 1048576) :fixnum) 0))
               (clean-ir0? (and (not lumi-on?)
                                (wavefront-inram-clean-mmap-admissible?
                                  cmp-m0 ovl-m 450 dkvmib sm-min
                                  tram0 (host-memory-telemetry-gpu-working-set-cap-mib tel0)
                                  eav0 prs0 swp0)))
               (sc-req  (if lumi-on?
                          (fxmax (fxmin E (fxmax 1 K))
                                 (fxmax (ewm.lumi-residency-plan-tier2-slots lplan)
                                        (ewm.oeh-t2-slots dmib dev-mb E K skib0 (ewm.lumi-residency-plan-eff-budget-mib lplan))))
                          (let-values (((ec eb) (pre-wired-transient-resolve-live-envelope nl E K sbyte dkvmib sm-min um2a-fl (current-per-expert-sliced-cap-per-layer) overlay-mib: ovl-m)))
                            (wavefront-inram-staging-cap-clamp
                              clean-ir0?
                              (pre-wired-select-overram-l2-stage-cap dkvmib eb nl ec E K sbyte stg-sb min-sc: sc-min)
                              sc-min))))
               (stg     (pre-wired-transient-staging-create! prog gpath nl E gu-st dn-st sc-req))
               (stg-up  (pre-wired-split-up-staging-create! prog nl sc-req up-st))
               (smib    (fx+ (pre-wired-transient-staging-staging-mib stg) (if stg-up (pre-wired-split-up-staging-staging-mib stg-up) 0))))
          (let-values (((eff-cap eff-bud)
                        (if lumi-on?
                          (let* ((lcap0  (fxmax 1 (fxmin E (ewm.lumi-residency-plan-tier1-cap lplan))))
                                 (ovr    (current-per-expert-sliced-cap-per-layer))
                                 (ecap   (if (and (fixnum? ovr) (fx> (:- ovr :fixnum) 0))
                                           (fxmin (:- ovr :fixnum) lcap0)
                                           lcap0))
                                 (t1-mib (:- (pre-wired-pool-ceil-mib (* nl ecap sbyte)) :fixnum))
                                 (ebud   (fxmax (fx+ dkvmib (fx+ smib (fx+ t1-mib 64)))
                                                (ewm.lumi-residency-plan-eff-budget-mib lplan))))
                            (values ecap ebud))
                          (pre-wired-transient-resolve-live-envelope nl E K sbyte dkvmib smib um2a-fl (current-per-expert-sliced-cap-per-layer) overlay-mib: ovl-m))))
            (let* ((cmp-m  cmp-m0)
                   (rt-m   (:- (quotient (+ (* nl E sbyte) 1048575) 1048576) :fixnum))
                   (ws-m   (wavefront-thermodynamic-stratum-inram-working-set-mib cmp-m rt-m dmib ovl-m (fx+ 450 smib)))
                   (ftel   (host-os-detailed-memory-telemetry))
                   (clean-ir? (and (not lumi-on?)
                                   (wavefront-inram-clean-mmap-admissible?
                                     cmp-m ovl-m 450 dkvmib smib
                                     (host-memory-telemetry-total-ram-mib ftel)
                                     (host-memory-telemetry-gpu-working-set-cap-mib ftel)
                                     (host-memory-telemetry-effective-avail-mib ftel)
                                     (host-memory-telemetry-kernel-pressure-level ftel)
                                     (host-memory-telemetry-swapout-pages-per-s ftel))))
                   (over0? (or lumi-on?
                               (and (not clean-ir?)
                                    (wavefront-thermodynamic-stratum-over-ram-regime?
                                      ws-m
                                      (host-memory-telemetry-total-ram-mib ftel)
                                      (host-memory-telemetry-gpu-working-set-cap-mib ftel)
                                      (host-memory-telemetry-effective-avail-mib ftel)
                                      (fx+ dkvmib smib)
                                      (host-memory-telemetry-kernel-pressure-level ftel)
                                      (host-memory-telemetry-swapout-pages-per-s ftel)))))
                   ;; Lagrangian Fisher 5:4 cross-layer waterfilling for Over-RAM regimes (`CBF h(x_t) >= 0`).
                   (flcaps (and over0? (fx< eff-cap E) (fx>= nl 8)
                                (wavefront-fisher-layer-caps nl E K (fx* nl eff-cap) 4)))
                   (pool   (create-pre-wired-pool-state nl E K slice-bytes: sbyte dense-and-kv-mib: (fx+ dkvmib smib)
                             um2a-wired-budget-mib: eff-bud cap-per-layer: eff-cap layer-caps-vec: flcaps
                             policy: (.+ FusedHotCorePreWiredPoolPolicy. (.o max-burst-factor: (fxmax 8 (fxquotient (fx+ eff-cap (fx- K 1)) K))))))
                   (cap    (pre-wired-pool-state-cap-per-layer pool))
                   (p-redk (gpu-prog-resolve-pso! prog 1 "mg_moe_reduce_k_f32" -1 0 0 0 0)))
              (when (fx<= cap 0) (pre-wired-split-up-staging-close! stg-up) (pre-wired-transient-staging-close! stg) (error "pre-wired-expert-slab-driver-finalize!: cap init failed" cap))
              (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                (let ((lay (:- (vector-ref ord l) pre-wired-slab-layer))
                      (lcap (pre-wired-pool-layer-cap pool l)))
                  (pre-wired-transient-set-layer-strides! stg l (pre-wired-slab-layer-gu-stride lay) (pre-wired-slab-layer-dn-stride lay))
                  (when stg-up (pre-wired-split-up-staging-set-layer-stride! stg-up l (pre-wired-slab-layer-up-stride lay)))
                  (let-values (((pg pd pgb pdb pgg pdg)
                                (pre-wired-split-resolve-layer-psos prog (pre-wired-slab-layer-split-gu? lay) (pre-wired-slab-layer-gu-type lay) (pre-wired-slab-layer-dn-type lay))))
                    (when (or (fx< pg 0) (fx< pd 0) (fx< pgb 0) (fx< pdb 0))
                      (pre-wired-split-up-staging-close! stg-up) (pre-wired-transient-staging-close! stg)
                      (error "pre-wired-expert-slab-driver-finalize!: layer PSO init failed" l (pre-wired-slab-layer-split-gu? lay) (pre-wired-slab-layer-gu-type lay) (pre-wired-slab-layer-dn-type lay) pg pd pgb pdb))
                    (set! (pre-wired-slab-layer-pso-gu8 lay) pg) (set! (pre-wired-slab-layer-pso-dn8 lay) pd)
                    (set! (pre-wired-slab-layer-pso-gu8b lay) pgb) (set! (pre-wired-slab-layer-pso-dn8b lay) pdb)
                    (set! (pre-wired-slab-layer-pso-gu8g lay) pgg) (set! (pre-wired-slab-layer-pso-dn8g lay) pdg))
                  (set! (pre-wired-slab-layer-slot-gu-wids lay) (make-s32vector lcap -1))
                  (when (pre-wired-slab-layer-split-gu? lay) (set! (pre-wired-slab-layer-slot-up-wids lay) (make-s32vector lcap -1)))
                  (set! (pre-wired-slab-layer-slot-dn-wids lay) (make-s32vector lcap -1))))
              (pre-wired-pool-activate-pools! pool)
              (let ((cert (pre-wired-pool-certify pool)))
                (unless (pre-wired-pool-certificate-certified? cert)
                  (pre-wired-split-up-staging-close! stg-up) (pre-wired-transient-staging-close! stg)
                  (error "pre-wired-expert-slab-driver-finalize!: Law 32/36 certification failed"
                         (pre-wired-pool-certificate-reason cert) (pre-wired-pool-certificate-wired-total-mib cert)
                         (pre-wired-pool-certificate-um2a-wired-budget-mib cert))))
              (set! (pre-wired-expert-slab-driver-layers drv) ord) (set! (pre-wired-expert-slab-driver-pool drv) pool)
              (set! (pre-wired-expert-slab-driver-layer-cache drv) (wave-layer-residency-cache-create nl))
              (set! (pre-wired-expert-slab-driver-prefetch-actor drv) (layer-prefetch-actor-create))
              ;; True backing-file total bytes (`CoupledRateDistortionPhaseTransitionLaw.lean` `CRD-ATK-6`):
              ;; uses full `gguf-mmap-store-total-bytes` (compute + Cold PLE lookup + companion MTP overlay)
              ;; so deep Over-RAM models never falsely disable `MADV_DONTNEED` (`ΔSwapouts = 0`).
              (let* ((slab-mb  (+ (* nl E sbyte) (* (fxmax 0 dkvmib) 1048576)))
                     (store-mb (if st-drv (gguf-mmap-store-total-bytes st-drv) 0))
                     (tot-mb   (max slab-mb store-mb))
                     (over-ev? (or over0? (ect-moe-over-ram-cold-evict? nl E sbyte dkvmib))))
                (set! (pre-wired-transient-staging-evict-cold-mmap? stg) over-ev?)
                (set! (pre-wired-transient-staging-total-model-bytes stg) tot-mb)
                (set! (pre-wired-transient-staging-cold-dontneed? stg)
                  (or lumi-on? (and over-ev? (ect-moe-cold-mmap-dontneed-required? tot-mb 2048)))))
              (when lumi-on?
                (let ((lslab (lumi-nocache-slab-create!
                               prog
                               (pre-wired-transient-staging-mmap-idx stg)
                               nl
                               (pre-wired-slab-layer-split-gu? lay0)
                               (ewm.lumi-residency-plan-eff-budget-mib lplan)
                               smib
                               (lambda (l) (pre-wired-pool-layer-cap pool l))
                               (lambda (l) (pre-wired-slab-layer-gu-stride (:- (vector-ref ord l) pre-wired-slab-layer)))
                               (lambda (l) (pre-wired-slab-layer-up-stride (:- (vector-ref ord l) pre-wired-slab-layer)))
                               (lambda (l) (pre-wired-slab-layer-dn-stride (:- (vector-ref ord l) pre-wired-slab-layer))))))
                  (when (lumi-nocache-slab? lslab)
                    (lumi-nocache-slab-configure-q2-meta!
                      (:- lslab lumi-nocache-slab)
                      (lambda (l) (pre-wired-slab-layer-H (:- (vector-ref ord l) pre-wired-slab-layer)))
                      (lambda (l) (pre-wired-slab-layer-ff-e (:- (vector-ref ord l) pre-wired-slab-layer)))
                      (lambda (l) (pre-wired-slab-layer-gu-type (:- (vector-ref ord l) pre-wired-slab-layer)))
                      (lambda (l) (pre-wired-slab-layer-dn-type (:- (vector-ref ord l) pre-wired-slab-layer))))
                    (set! (pre-wired-transient-staging-lumi-slab stg) lslab)
                    ;; Install `OEH-3` + `LBR-3` victim priority: prefill-only squatters (`dt == 0`)
                    ;; strictly receive priority `0` (evict FIRST!) while decode-warm / Base-Core
                    ;; slots retain Shannon + Reasoning-Phase priority!
                    (pre-wired-transient-set-scope-hooks!
                      stg
                      (lambda (li slot eid is-pf?)
                        (let* ((bcap  (pre-wired-transient-staging-base-core-cap stg))
                               (dtv-l (:- (vector-ref (pre-wired-transient-staging-decode-touch-vec stg) li) :s32vector))
                               (dt    (if (and (fx>= eid 0) (fx< eid (s32vector-length dtv-l)))
                                        (s32vector-ref dtv-l eid) 0)))
                          (if (and (not is-pf?) (fx>= slot bcap) (fx= dt 0))
                            0
                            (let* ((wtc-l (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
                                   (whits (if (and (fx>= eid 0) (fx< eid (s32vector-length wtc-l)))
                                            (s32vector-ref wtc-l eid) 0))
                                   (h-mb  (let ((h (pre-wired-expert-slab-driver-live-entropy-mbits drv)))
                                            (if (fx>= h 0) h 1200)))
                                   (pm?   (and (ewm.current-lumi-reasoning-phase) (fx> whits 0) #t)))
                              (ewm.lumi-shannon-expert-utility
                                (fx< slot bcap) pm? (if is-pf? 16384 32768) whits h-mb)))))
                      #f))))
              (set! (pre-wired-expert-slab-driver-staging drv) stg) (set! (pre-wired-expert-slab-driver-split-up drv) stg-up)
              (set! (pre-wired-expert-slab-driver-clean-mmap-admissible? drv) (and clean-ir? #t))
              (set! (pre-wired-expert-slab-driver-sc-min-slots drv) sc-min)
              (set! (pre-wired-expert-slab-driver-be-env-cap drv) cap) (set! (pre-wired-expert-slab-driver-be-safe-budget-mib drv) eff-bud) (set! (pre-wired-expert-slab-driver-pso-redk drv) p-redk)
              (if (pre-wired-slab-layer-split-gu? lay0)
                (begin
                  (pre-wired-split-attach-ind! stg-up prog nl E K cap ord pre-wired-slab-layer-router-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type)
                  (pre-wired-split-attach-t2-ring! stg-up prog stg))
                (begin
                  (pre-wired-transient-attach-ind! stg prog nl E K (pre-wired-slab-layer-H lay0) cap ord pre-wired-slab-layer-router-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type)
                  (pre-wired-transient-attach-t2-ring! stg prog)))
              (set! (pre-wired-expert-slab-driver-grouped-gemm drv) (pre-wired-grouped-gemm-create! prog nl ord pre-wired-slab-layer-split-gu? pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type))
              (set! (pre-wired-expert-slab-driver-residency-stratum drv) (pre-wired-finalize-residency-stratum! prog (pre-wired-expert-slab-driver-store drv) stg stg-up (pre-wired-expert-slab-driver-grouped-gemm drv) nl E sbyte dkvmib ord pre-wired-slab-layer-split-gu? pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type pre-wired-slab-layer-gu-path pre-wired-slab-layer-gu-base-off pre-wired-slab-layer-gu-stride pre-wired-slab-layer-dn-path pre-wired-slab-layer-dn-base-off pre-wired-slab-layer-dn-stride pre-wired-slab-layer-up-path pre-wired-slab-layer-up-base-off pre-wired-slab-layer-up-stride))
              (let* ((foc (pre-wired-expert-slab-driver-residency-stratum drv)) (irx (and (pre-wired-residency-stratum-ctx? foc) (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx)))))
                (cond
                  ((pre-wired-inram-strided-ctx? irx)
                   (set! (pre-wired-expert-slab-driver-shared-chunk-mode? drv) #t)
                   (graph-tape-set-oopp-moe-hook! tenc (lambda (e l op-i b) (pre-wired-inram-strided-emit-oopp-op! irx prog e stg (pre-wired-expert-slab-driver-grouped-gemm drv) ord l op-i b p-redk (lambda (n) (%ensure-bk-slot-buf! drv n)) (lambda () (pre-wired-expert-slab-driver-bk-slot-buf drv)) pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-moe-dn-op pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind))))
                  ((and (fx= cap E) (ect-moe-inram-shared-chunk-ok? nl E sbyte (fx+ dkvmib smib)))
                   (set! (pre-wired-expert-slab-driver-shared-chunk-mode? drv) #t)
                   (let ((lv (pre-wired-transient-staging-layer-live-hot stg)) (hc (pre-wired-pool-state-hot-counts pool)))
                     (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                       (let* ((lay (:- (vector-ref ord l) pre-wired-slab-layer)) (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                              (e2s (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector)) (plans '()))
                         (do ((e 0 (fx+ e 1))) ((fx>= e E))
                           (let ((sl (:- (vector-ref slots e) pre-wired-pool-slot)))
                             (set! (pre-wired-pool-slot-expert-id sl) e) (set! (pre-wired-pool-slot-freq sl) 4)
                             (set! (pre-wired-pool-slot-hot? sl) #t) (s32vector-set! e2s e e) (set! plans (cons (cons e e) plans))))
                         (s32vector-set! lv l E) (s32vector-set! hc l E) (%materialize-tier1-binds! drv lay (reverse plans) '())))))))
              (graph-tape-set-policy! tenc (.+ (graph-tape-encoder-policy tenc) (.o tape-cache-max-entries: (wave-gov-tape-cache-target nl (:- (.@ WaveExecutionGovernorSpec. tape-cache-min-entries) :fixnum) (:- (.@ WaveExecutionGovernorSpec. tape-cache-entries-per-layer) :fixnum)))))
              (%ensure-bk-slot-buf! drv 16400) (graph-tape-set-range-submit-hook! tenc (lambda (e os oe b p0 lm akb) (%pool-submit-range! drv e os oe b p0 lm akb)))
              (concurrent-table-set! +pool-drivers-by-prog+ prog drv) #t)))))))
(def (pre-wired-expert-slab-driver-for-prog prog) (concurrent-table-ref +pool-drivers-by-prog+ prog #f))
(def (pre-wired-expert-slab-driver-inram-strided? drv) => :boolean (and (pre-wired-expert-slab-driver? drv) (let ((foc (pre-wired-expert-slab-driver-residency-stratum drv))) (and (pre-wired-residency-stratum-ctx? foc) (pre-wired-inram-strided-ctx? (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx)))))))
(def (pre-wired-expert-slab-driver-coal-ready? drv) => :boolean
  (and (pre-wired-expert-slab-driver-inram-strided? drv)
       (let* ((d   (:- drv pre-wired-expert-slab-driver))
              (foc (:- (pre-wired-expert-slab-driver-residency-stratum d) pre-wired-residency-stratum-ctx))
              (ic  (:- (pre-wired-residency-stratum-ctx-inram-strided foc) pre-wired-inram-strided-ctx))
              (stg (pre-wired-expert-slab-driver-staging d)))
         (and (not (pre-wired-inram-strided-ctx-split-gu? ic))
              (pre-wired-transient-staging? stg)
              (let* ((tf (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))
                     (cs (and (expert-slab-ind-table? tf) (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table)))))
                (and (expert-slab-coal-ind-state? cs)
                     (expert-slab-coal-ind-state-ready? (:- cs expert-slab-coal-ind-state))
                     #t))))))

(def (pre-wired-expert-slab-driver-surge-coal-ready? drv) => :boolean
  (and (pre-wired-expert-slab-driver? drv)
       (let* ((d   (:- drv pre-wired-expert-slab-driver))
              (stg (pre-wired-expert-slab-driver-staging d)))
         (and (pre-wired-transient-staging? stg)
              (let* ((tf (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))
                     (cs (and (expert-slab-ind-table? tf) (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table)))))
                (and (expert-slab-coal-ind-state? cs)
                     (expert-slab-coal-ind-state-ready? (:- cs expert-slab-coal-ind-state))
                     #t))))))

(def (pre-wired-expert-slab-driver-surge-dflash-fastpath? drv) => :boolean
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
               (q4-l  (lumi-nocache-slab-surge-live-at lslab 0))
               (q2-l  (lumi-nocache-slab-q2-surge-live-at lslab 0))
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
(def (pre-wired-expert-slab-driver-gg-batch-cap drv) => :fixnum
  (let* ((lays (and (pre-wired-expert-slab-driver? drv) (pre-wired-expert-slab-driver-layers (:- drv pre-wired-expert-slab-driver))))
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
(def (pre-wired-expert-slab-driver-quiescent-promote! drv (max-per-layer : :fixnum := 4)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv)) (pre-wired-expert-slab-driver-closed? drv) (pre-wired-expert-slab-driver-inram-strided? drv)) 0
    (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'quiescent-promote #f))) (if hk (hk drv max-per-layer) 0))))
(def (pre-wired-expert-slab-driver-maybe-midturn-promote! drv (max-per-layer : :fixnum := 2)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv)) (pre-wired-expert-slab-driver-closed? drv) (pre-wired-expert-slab-driver-inram-strided? drv)) 0
    (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'midturn-promote #f))) (if hk (hk drv max-per-layer) 0))))
(def (pre-wired-expert-slab-driver-close! drv) => :void
  (when (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (set! (pre-wired-expert-slab-driver-closed? drv) #t)
    (when (layer-prefetch-actor? (pre-wired-expert-slab-driver-prefetch-actor drv))
      (layer-prefetch-actor-close! (:- (pre-wired-expert-slab-driver-prefetch-actor drv) layer-prefetch-actor))
      (set! (pre-wired-expert-slab-driver-prefetch-actor drv) #f))
    (let ((prog (pre-wired-expert-slab-driver-prog drv)) (tenc (pre-wired-expert-slab-driver-tenc drv)) (pool (pre-wired-expert-slab-driver-pool drv)) (stg (pre-wired-expert-slab-driver-staging drv)) (lays (pre-wired-expert-slab-driver-layers drv)))
      (when tenc (graph-tape-clear-range-submit-hook! tenc) (graph-tape-clear-oopp-moe-hook! tenc))
      (when prog
        (concurrent-table-delete! +pool-drivers-by-prog+ prog) (gpu-prog-release-tickets! prog) (pre-wired-residency-stratum-close! (pre-wired-expert-slab-driver-residency-stratum drv) prog) (pre-wired-grouped-gemm-close! (pre-wired-expert-slab-driver-grouped-gemm drv) prog)
        (when (pre-wired-transient-staging? stg) (pre-wired-transient-staging-close! (:- stg pre-wired-transient-staging)))
        (when (pre-wired-split-up-staging? (pre-wired-expert-slab-driver-split-up drv)) (pre-wired-split-up-staging-close! (pre-wired-expert-slab-driver-split-up drv)))
        (when (pre-wired-pool-state? pool) (pre-wired-pool-drain-all! (:- pool pre-wired-pool-state)))
        (do ((l 0 (fx+ l 1))) ((fx>= l (vector-length lays)))
          (let* ((lay (:- (vector-ref lays l) pre-wired-slab-layer)) (gwv (pre-wired-slab-layer-slot-gu-wids lay)) (uwv (pre-wired-slab-layer-slot-up-wids lay)) (dwv (pre-wired-slab-layer-slot-dn-wids lay)))
            (do ((s 0 (fx+ s 1))) ((fx>= s (s32vector-length gwv)))
              (when (fx>= (s32vector-ref gwv s) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref gwv s)) (s32vector-set! gwv s -1))
              (when (and (fx< s (s32vector-length uwv)) (fx>= (s32vector-ref uwv s) 0)) (gpu-prog-unbind-weight-slice! prog (s32vector-ref uwv s)) (s32vector-set! uwv s -1))
              (when (fx>= (s32vector-ref dwv s) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref dwv s)) (s32vector-set! dwv s -1)))))
        (for-each (lambda (wid) (gpu-prog-unbind-weight-slice! prog wid)) (pre-wired-expert-slab-driver-dense-wids-rev drv))
        (when (fx>= (pre-wired-expert-slab-driver-bk-slot-buf drv) 0) (gpu-prog-free-buf! prog (pre-wired-expert-slab-driver-bk-slot-buf drv)) (set! (pre-wired-expert-slab-driver-bk-slot-buf drv) -1)))))
  (void))
(def (pre-wired-expert-slab-driver-stats drv) => :list
  (if (not (pre-wired-expert-slab-driver? drv)) '()
    (let ((pool (pre-wired-expert-slab-driver-pool drv)) (stg (pre-wired-expert-slab-driver-staging drv)))
      (append
        (if (pre-wired-pool-state? pool) (pre-wired-pool-stats (:- pool pre-wired-pool-state)) '())
        (if (wave-layer-residency-cache? (pre-wired-expert-slab-driver-layer-cache drv)) (wave-layer-residency-cache-stats (:- (pre-wired-expert-slab-driver-layer-cache drv) wave-layer-residency-cache)) '())
        (if (layer-prefetch-actor? (pre-wired-expert-slab-driver-prefetch-actor drv)) (layer-prefetch-actor-stats (:- (pre-wired-expert-slab-driver-prefetch-actor drv) layer-prefetch-actor)) '())
        (if (pre-wired-transient-staging? stg) (pre-wired-transient-staging-stats (:- stg pre-wired-transient-staging)) '()) (pre-wired-split-ind-stats (pre-wired-expert-slab-driver-split-up drv)) (pre-wired-grouped-gemm-stats (pre-wired-expert-slab-driver-grouped-gemm drv)) (pre-wired-residency-stratum-stats (pre-wired-expert-slab-driver-residency-stratum drv))
        (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'stats #f))) (if hk (hk drv) '()))
        (list (cons 'backing-mode 'two-tier-belady-envelope) (cons 'anonymous-pool-bytes (if (pre-wired-transient-staging? stg) (* (pre-wired-transient-staging-staging-mib (:- stg pre-wired-transient-staging)) 1048576) 0))
              (cons 'dense-bytes (pre-wired-expert-slab-driver-dense-bytes drv)) (cons 'b1-waves (pre-wired-expert-slab-driver-b1-waves drv)) (cons 'batch-waves (pre-wired-expert-slab-driver-batch-waves drv))
              (cons 'micro-waves (pre-wired-expert-slab-driver-micro-waves drv)) (cons 'slice-binds (pre-wired-expert-slab-driver-slice-binds drv)) (cons 'slice-unbinds (pre-wired-expert-slab-driver-slice-unbinds drv))
              (cons 'cert-kind (pre-wired-expert-slab-driver-cert-kind drv)) (cons 'res-mass-floor-q16 (pre-wired-expert-slab-driver-res-mass-floor-q16 drv)) (cons 'hr-zero-w-skipped (pre-wired-expert-slab-driver-hr-zero-w-skipped drv))
              (cons 'hr-cold-dropped (pre-wired-expert-slab-driver-hr-cold-dropped drv)) (cons 'hr-rows-pruned (pre-wired-expert-slab-driver-hr-rows-pruned drv)) (cons 'hr-rows-exact (pre-wired-expert-slab-driver-hr-rows-exact drv))
              (cons 'hr-renorm-writes (pre-wired-expert-slab-driver-hr-renorm-writes drv)) (cons 'be-prefill-pruned (pre-wired-expert-slab-driver-be-prefill-pruned drv)) (cons 'be-env-cap (pre-wired-expert-slab-driver-be-env-cap drv))
              (cons 'be-safe-budget-mib (pre-wired-expert-slab-driver-be-safe-budget-mib drv)) (cons 'eg-grouped-waves (pre-wired-expert-slab-driver-eg-grouped-waves drv)) (cons 'eg-grouped-tiles (pre-wired-expert-slab-driver-eg-grouped-tiles drv)) (cons 'live-entropy-mbits (pre-wired-expert-slab-driver-live-entropy-mbits drv)) (cons 'entropy-updates (pre-wired-expert-slab-driver-entropy-updates drv))
              (cons 'inram-anti-regression-ok?
                    (wavefront-inram-anti-regression-ok?
                      (pre-wired-expert-slab-driver-clean-mmap-admissible? drv)
                      (pre-wired-expert-slab-driver-inram-strided? drv)
                      (if (pre-wired-pool-state? pool) (pre-wired-pool-state-cap-per-layer (:- pool pre-wired-pool-state)) 0)
                      (if (pre-wired-pool-state? pool) (pre-wired-pool-state-n-experts (:- pool pre-wired-pool-state)) 0)
                      (if (pre-wired-transient-staging? stg) (pre-wired-transient-staging-stage-cap (:- stg pre-wired-transient-staging)) 0)
                      (pre-wired-expert-slab-driver-sc-min-slots drv)
                      (if (pre-wired-transient-staging? stg) (pre-wired-transient-staging-stage-copies (:- stg pre-wired-transient-staging)) 0)
                      (pre-wired-expert-slab-driver-slice-binds drv)
                      (pre-wired-expert-slab-driver-micro-waves drv)))
              (cons 'closed? (pre-wired-expert-slab-driver-closed? drv)))))))
