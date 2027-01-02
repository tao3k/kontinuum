;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pre-wired expert slab driver wave execution, concurrent-DAG tail stitching, and router harvest.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .+ .o .call)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b! tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 staging-ring-hit-admissible?
                 +staging-ring-max-credits+
                 staging-ring-credit-inc
                 split-ind-prefill-harvest-admissible?)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile host-uma-probe-gguf-weight-profile host-uma-weight-profile-active-working-set-mib)
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure slab-mid-decode-evict-defer-to-quiescent?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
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
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 shannon-adaptive-gg-batch-cap
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence split-ind-row-floor-q16 split-ind-subrange-is-prefill?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-fisher-layer-caps
                 overram-fused-spine-compact-admissible?
                 overram-fused-shortlist-spine-bounded-kl-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate coerce-information-certificate cert-moe-corouting-alpha-q16 cert-residency-mass-floor-q16)
        "gguf-mmap-store.ss" "device-program.ss" "graph-dispatch-encoder.ss" "wavefront-residency-algebra.ss" "lumi-nocache-slab.ss" "pre-wired-transient-staging.ss" "pre-wired-split-moe-ops.ss" "pre-wired-grouped-gemm-dispatch.ss" "pre-wired-inram-strided.ss" "residency-stratum-governor.ss" "layer-residency-pipeline.ss"
        "pre-wired-expert-slab-types.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table?
                 expert-slab-ind-table-coal-st
                 expert-slab-ind-table-cooldown-left-set!
                 expert-slab-ind-table-roi-score
                 expert-slab-ind-table-roi-score-set!)
        (only-in "expert-slab-split-ind.ss" current-split-ind-plan-resume-stager split-ind-plan-select-non-t1)
        (only-in "expert-slab-coalesced-ind.ss" expert-slab-coal-ind-state expert-slab-coal-ind-state? expert-slab-coal-ind-state-ready?)
        (only-in "per-expert-sliced-driver.ss" +lazy-expert-wid-base+ current-per-expert-sliced-moe-mode current-per-expert-sliced-cap-per-layer gguf-header-requests-per-expert-sliced? gguf-store-supports-per-expert-sliced?)
        "wavefront-dispatch-mop.ss")

(export #t
        (import: "pre-wired-expert-slab-types.ss"))

(declare (block) (standard-bindings) (extended-bindings))

;; Upgrade an in-place split-GU `B = 1` MoE prefix (`n-gu` disjoint `GU` dispatches
;; followed by `1` `DN` dispatch) into `MTLDispatchTypeConcurrent` when `n-gu >= 2`:
;; executes all `GU` slices in parallel (`GU_0 || ... || GU_{n-gu-1}`), inserts 1
;; explicit `+gpu-disp-barrier+` before `DN`, and returns new `moe-nd` (`n-gu + 2`).
(def (%promote-split-b1-moe-concurrent! (tape : :u8vector) (n-gu : :fixnum)) => :fixnum
  (subu8vector-move! tape (fx* n-gu +dev-disp-bytes+) (fx* (fx+ n-gu 1) +dev-disp-bytes+)
                     tape (fx* (fx+ n-gu 1) +dev-disp-bytes+))
  (do ((i 0 (fx+ i 1))) ((fx>= i n-gu))
    (tape-record-set-concurrent! tape i #t))
  (pack-gpu-barrier-256b! tape n-gu)
  (tape-record-set-concurrent! tape (fx+ n-gu 1) #t)
  (fx+ n-gu 2))

;; Pack multi-group Two-Tier `use-grp?` MoE (`act-ng >= 2` disjoint 8-expert groups)
;; into `MTLDispatchTypeConcurrent`: all `act-ng` `GU` dispatches execute in parallel
;; -> `1` barrier -> all `act-ng` `DN` dispatches execute in parallel -> (`1` barrier
;; -> `p-redk` if `last?`), eliminating `2 * (act-ng - 1)` barriers per layer AND
;; unifying with concurrent `tail-u8` inside ONE Metal compute encoder.
(def (pre-wired-two-tier-pack-concurrent-grouped-moe!
       (tape : :u8vector) (pool : pre-wired-pool-state) (stg : pre-wired-transient-staging)
       (li : :fixnum) (slot-gu-wids : :s32vector) (slot-dn-wids : :s32vector) stage-e2s
       (groups : :list) (nt-list : :list) (act-ng : :fixnum)
       (p-gu8g : :fixnum) (p-dn8g : :fixnum) (p-redk : :fixnum)
       (gx-gu : :fixnum) (gx-dn : :fixnum) (gx-rd : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum) (K : :fixnum) (act : :fixnum)
       (pstr-u32 : :fixnum) (h-hm : :fixnum) (h-ma : :fixnum) (h-ymp : :fixnum)
       (h-tw : :fixnum) (h-ym : :fixnum) (h-bks : :fixnum) (last? : :boolean)) => :fixnum
  (def ri 0)
  (let glp ((gs groups) (ns nt-list) (gi 0))
    (when (pair? gs)
      (let ((nt (:- (car ns) :fixnum)))
        (when (fx> nt 0)
          (let* ((g-vec (list->vector (car gs)))
                 (moff  (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                 (boff  (fx+ moff (fx* pstr-u32 4))))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-gu8g gx-gu nt 1 64 1 1
              (pre-wired-transient-build-8args
                pool stg li slot-gu-wids stage-e2s g-vec #t
                (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks moff) (list 11 h-bks boff)))
              (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 act)))
            (tape-record-set-concurrent! tape ri #t)
            (set! ri (fx+ ri 1))))
        (glp (cdr gs) (cdr ns) (fx+ gi 1)))))
  (pack-gpu-barrier-256b! tape ri)
  (set! ri (fx+ ri 1))
  (let dlp ((gs groups) (ns nt-list) (gi 0))
    (when (pair? gs)
      (let ((nt (:- (car ns) :fixnum)))
        (when (fx> nt 0)
          (let* ((g-vec (list->vector (car gs)))
                 (moff  (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                 (boff  (fx+ moff (fx* pstr-u32 4))))
            (pack-gpu-dispatch-256b!
              tape ri +dev-disp-tg+ p-dn8g gx-dn nt 1 64 1 1
              (pre-wired-transient-build-8args
                pool stg li slot-dn-wids stage-e2s g-vec #f
                (list (list 8 h-ma) (list 9 h-ymp) (list 10 h-bks moff) (list 11 h-bks boff)))
              (list (list 12 H) (list 13 ff-e)))
            (tape-record-set-concurrent! tape ri #t)
            (set! ri (fx+ ri 1))))
        (dlp (cdr gs) (cdr ns) (fx+ gi 1)))))
  (when last?
    (pack-gpu-barrier-256b! tape ri)
    (set! ri (fx+ ri 1))
    (pack-gpu-dispatch-256b!
      tape ri +dev-disp-tg+ p-redk gx-rd B 1 256 1 1
      (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
      (list (list 4 H) (list 5 K)))
    (tape-record-set-concurrent! tape ri #t)
    (set! ri (fx+ ri 1)))
  ri)

;; Emit `B = 1` fused `CB C_L` with Two-Tier Hot-Core + Shared Pre-Wired Staging (`nw = 1`!).
(def (%submit-layer-b1-two-tier!
       (drv : pre-wired-expert-slab-driver) (enc : graph-tape-encoder)
       (lay : pre-wired-slab-layer) (eids-list : :list)
       (tail-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean)
       (akb : :fixnum) (wave-ep : :fixnum)) => :fixnum
  (let* ((prog  (pre-wired-expert-slab-driver-prog drv))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (li    (pre-wired-slab-layer-layer-idx lay))
         (K     (length eids-list))
         (evec  (list->vector eids-list))
         (H     (pre-wired-slab-layer-H lay))
         (ff-e  (pre-wired-slab-layer-ff-e lay))
         (act   (pre-wired-slab-layer-act-kind lay))
         (h-hm  (%h-dev (pre-wired-slab-layer-b-hm lay)))
         (h-ma  (%h-dev (pre-wired-slab-layer-b-moe-act lay)))
         (h-tw  (%h-dev (pre-wired-slab-layer-b-top-w lay)))
         (h-ym  (%h-dev (pre-wired-slab-layer-b-ym lay)))
         (gx-gu (%ceil-div ff-e 4))
         (gx-dn (%ceil-div H 4)))
    (let-values (((res-e trans-e bind-plans unbind-sl)
                  (pre-wired-transient-plan-layer-wave!
                    stg pool li eids-list wave-ep #f batch: 1 is-prefill?: #f
                    defer-evict-to-quiescent?: (ewm.sso-lumi-mid-decode-defer-evict?
                                                 (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg))
                                                 (pre-wired-split-t2-direct-ready? (pre-wired-expert-slab-driver-split-up drv))
                                                 #f))))
      (%materialize-tier1-binds! drv lay bind-plans unbind-sl)
      (let ((stage-e2s (and (pair? trans-e)
                            (pre-wired-split-stage-chunk-with-preadvise!
                              stg (pre-wired-expert-slab-driver-split-up drv) (pre-wired-slab-layer-split-gu? lay)
                              (pre-wired-slab-layer-gu-path lay) (pre-wired-slab-layer-gu-base-off lay)
                              (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay)
                              (pre-wired-slab-layer-dn-path lay) (pre-wired-slab-layer-dn-base-off lay)
                              li trans-e (pre-wired-pool-state-completed-epoch pool) pool))))
        (let-values (((tail-u8 tail-nd _sr tail-c?)
                      (graph-tape-compile-or-patch-concurrent-range! enc (pre-wired-slab-layer-merge-lo lay) tail-end 1 pos0 lm? akb)))
          (let* ((sp?    (pre-wired-slab-layer-split-gu? lay))
                 (n-gu   (if sp? (%ceil-div K 4) 1))
                 (sp-c?  (and sp? (fx>= n-gu 2) (wavefront-inram-concurrent-dag-enabled?)))
                 (moe-nd (if sp? (fx+ n-gu (if sp-c? 2 1)) 2))
                 (mt-bar (if (and sp-c? (fx> tail-nd 0) tail-c?) 1 0))
                 (tb     (and (fx= tail-end (fx- (gpu-prog-op-count prog) 1)) (current-fused-lmhead-tail-tape)))
                 (fuse?  (and (vector? tb) (not (vector-ref tb 2))))
                 (ext-nd (if fuse? (:- (vector-ref tb 1) :fixnum) 0))
                 (tb-c?   (and fuse? (fx> ext-nd 0) (dag-tape-concurrent? (vector-ref tb 0) ext-nd)))
                 (bar-nd  (if (and (fx> tail-nd 0) tail-c? tb-c?) 1 0))
                 (tot-nd  (fx+ moe-nd (fx+ mt-bar (fx+ tail-nd (fx+ bar-nd ext-nd)))))
                 (tape    (%ensure-work-tape! drv tot-nd)))
            (if sp?
              (begin
                (pre-wired-split-pack-b1-dispatches!
                  tape pool stg (:- (pre-wired-expert-slab-driver-split-up drv) pre-wired-split-up-staging)
                  li H ff-e act (pre-wired-slab-layer-pso-gu8 lay) (pre-wired-slab-layer-pso-dn8 lay)
                  (pre-wired-slab-layer-slot-gu-wids lay) (pre-wired-slab-layer-slot-up-wids lay)
                  (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s evec h-hm h-ma h-tw h-ym)
                (when sp-c? (%promote-split-b1-moe-concurrent! tape n-gu)))
              (begin
                (pack-gpu-dispatch-256b!
                  tape 0 +dev-disp-tg+ (pre-wired-slab-layer-pso-gu8 lay) gx-gu K 1 64 1 1
                  (pre-wired-transient-build-8args pool stg li (pre-wired-slab-layer-slot-gu-wids lay) stage-e2s evec #t (list (list 8 h-hm) (list 9 h-ma)))
                  (list (list 10 H) (list 11 ff-e) (list 12 act)))
                (pack-gpu-dispatch-256b!
                  tape 1 +dev-disp-tg+ (pre-wired-slab-layer-pso-dn8 lay) gx-dn 1 1 256 1 1
                  (pre-wired-transient-build-8args pool stg li (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s evec #f (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym)))
                  (list (list 11 H) (list 12 ff-e) (list 13 K)))))
            (when (fx> mt-bar 0) (pack-gpu-barrier-256b! tape moe-nd))
            (when (fx> tail-nd 0) (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+) tape (fx* (fx+ moe-nd mt-bar) +dev-disp-bytes+)))
            (when fuse?
              (when (fx> bar-nd 0)
                (pack-gpu-barrier-256b! tape (fx+ moe-nd (fx+ mt-bar tail-nd))))
              (subu8vector-move! (vector-ref tb 0) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* (fx+ moe-nd (fx+ mt-bar (fx+ tail-nd bar-nd))) +dev-disp-bytes+))
              (vector-set! tb 2 #t))
            (pre-wired-pool-mark-wave-submitted! pool li res-e wave-ep)
            (when (pair? trans-e) (pre-wired-transient-mark-stage-submitted! stg wave-ep))
            (set! (pre-wired-transient-staging-single-mw-waves stg) (fx+ (pre-wired-transient-staging-single-mw-waves stg) 1))
            (gpu-prog-submit-tape! prog tape tot-nd 0)))))))

;; Emit `B > 1` speculative verification & prefill with Two-Tier Belady Envelope (`nw = 1` direct path!).
(def (%submit-layer-batch-two-tier!
       (drv : pre-wired-expert-slab-driver) (enc : graph-tape-encoder)
       (lay : pre-wired-slab-layer) (B : :fixnum)
       (ids-u32 : :u32vector) (ws-f32 : :f32vector)
       (tail-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (wave-lm? : :boolean := #f)
       (tk-B : :fixnum := -1))
  (let* ((prog  (pre-wired-expert-slab-driver-prog drv))
         (pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (li    (pre-wired-slab-layer-layer-idx lay))
         (E     (pre-wired-slab-layer-n-experts lay))
         (K     (pre-wired-slab-layer-top-k lay))
         (H     (pre-wired-slab-layer-H lay))
         (ff-e  (pre-wired-slab-layer-ff-e lay))
         (act   (pre-wired-slab-layer-act-kind lay))
         (cap   (pre-wired-pool-layer-cap pool li))
         (sc    (pre-wired-transient-staging-stage-cap stg))
         (liveh (pre-wired-transient-layer-live-hot stg li))
         (h-hm  (%h-dev (pre-wired-slab-layer-b-hm lay)))
         (h-ma  (%h-dev (pre-wired-slab-layer-b-moe-act lay)))
         (h-tw  (%h-dev (pre-wired-slab-layer-b-top-w lay)))
         (h-ym  (%h-dev (pre-wired-slab-layer-b-ym lay)))
         (p-gu8g (pre-wired-slab-layer-pso-gu8g lay))
         (p-dn8g (pre-wired-slab-layer-pso-dn8g lay))
         (p-redk (pre-wired-expert-slab-driver-pso-redk drv))
         (tot-p  (fx* B K))
         (ymp-id (gpu-program-moe-tmp-buf prog))
         (use-grp? (and (fx>= p-gu8g 0) (fx>= p-dn8g 0) (fx>= p-redk 0)
                        (fx>= ymp-id 0) (>= (gpu-program-moe-tmp-bytes prog) (* tot-p H 4))))
         (h-ymp  (if use-grp? (%h-dev ymp-id) 0))
         (gx-gu  (if use-grp? (%ceil-div ff-e 2) (%ceil-div ff-e 4)))
         (gx-dn  (%ceil-div H 4))
         (gx-rd  (%ceil-div H 256))
         (sp-row (current-fused-prefill-spine-row)) (fused? (and (fx>= sp-row 0) (fx< sp-row B)))
         (pf?    (split-ind-subrange-is-prefill? fused? wave-lm? lm? B (:- (.@ WaveExecutionGovernorSpec. prefill-corouted-max-batch) :fixnum)))
         (cnts   (make-s32vector E 0))
         (pstr-u32 (%align-up (fxmax 64 (fx+ tot-p 16)) 64)))
    (let* ((foc    (pre-wired-expert-slab-driver-residency-stratum drv))
           (lslab  (pre-wired-transient-staging-lumi-slab stg))
           (sg-ext (if (lumi-nocache-slab? lslab) (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0))
           (eff-c  (fxmin E (fx+ cap sg-ext)))
           (fl-eff (expert-slab-b1-safe-floor-q16 (pre-wired-expert-slab-driver-cert-kind drv) (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) eff-c E sg-ext K)))
      (let-values (((zw cd rp re ren? pfp)
                    (cond
                      ;; Over-RAM fused forced-prefix + spine-at-tail (`sp-row == B - 1`, `B >= 2`)
                      ;; routes directly into `nw = 1` Shannon demand-only compaction (`100%` exact spine `sp-row`),
                      ;; eliminating multi-micro-wave cold-copy cliffs on `STRUCT-JSON` shortlist hops & short prompts.
                      ((and (pre-wired-residency-stratum-ctx? foc)
                            (overram-fused-spine-compact-admissible?
                              (pre-wired-residency-stratum-ctx-over-ram? (:- foc pre-wired-residency-stratum-ctx))
                              fused? B sp-row fl-eff sc (pre-wired-transient-staging-evict-cold-mmap? stg)))
                       (let ((sl-bk? (overram-fused-shortlist-spine-bounded-kl-admissible?
                                       (pre-wired-residency-stratum-ctx-over-ram? (:- foc pre-wired-residency-stratum-ctx))
                                       fused? B sp-row fl-eff sc
                                       (pre-wired-transient-staging-evict-cold-mmap? stg)
                                       (graph-tape-encoder-shortlist-buf-id enc)
                                       (graph-tape-encoder-shortlist-len enc))))
                         (let ((t2-l (let ((rl2 (pre-wired-transient-staging-ring-le2s stg)))
                                       (and (fx>= li 0) (fx< li (vector-length rl2)) (vector-ref rl2 li)))))
                           (pre-wired-overram-prefill-compact!
                             (:- foc pre-wired-residency-stratum-ctx) B K E ids-u32 ws-f32
                             (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector)
                             liveh sc fl-eff sp-row (pre-wired-transient-staging-evict-cold-mmap? stg)
                             sl-bk? t2-l))))
                      ((ect-moe-fpv-compact-eligible? fused? (pre-wired-expert-slab-driver-cert-alpha-q16 drv) B cap E sc sp-row)
                       (ect-moe-fpv-prefix-compact! pool li B K E ids-u32 ws-f32 sc sp-row))
                      (fused?
                       (nd9-dispatch-tight-moe-batch-prune! pool li B K E ids-u32 ws-f32 (pre-wired-expert-slab-driver-cert-alpha-q16 drv)
                         liveh cap sc fused? pf? sp-row (current-nd3-spine-mask) (graph-tape-encoder-moe-verify-count enc)))
                      (else
                       (let ((k-min (if pf? (bounded-kl-effective-k-min K fl-eff) (ect-moe-shannon-k-min K fl-eff))))
                         (cond
                           ((and (pre-wired-residency-stratum-ctx? foc) (pre-wired-residency-stratum-ctx-over-ram? (:- foc pre-wired-residency-stratum-ctx)) pf? (fx>= B 4))
                            (let ((sl-pf? (and (fx>= (graph-tape-encoder-shortlist-buf-id enc) 0)
                                               (fx> (graph-tape-encoder-shortlist-len enc) 0)))
                                  (t2-l   (let ((rl2 (pre-wired-transient-staging-ring-le2s stg)))
                                            (and (fx>= li 0) (fx< li (vector-length rl2)) (vector-ref rl2 li)))))
                              (pre-wired-overram-prefill-compact!
                                (:- foc pre-wired-residency-stratum-ctx) B K E ids-u32 ws-f32
                                (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector)
                                liveh sc fl-eff (if pf? (fx- B 1) 0)
                                (pre-wired-transient-staging-evict-cold-mmap? stg)
                                sl-pf? t2-l)))
                           ((ect-moe-prefill-union-compact-ok? pf? B fl-eff cap liveh E)
                            (live-prefill-residency-union-compact! B K E ids-u32 ws-f32 (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector) sc (active-headroom-prefill-cold-union-cap) fl-eff k-min (if pf? (fx- B 1) 0)))
                           (else
                            (let ((z0 0) (c0 0) (p0 0) (e0 0) (r0 #f)
                                  (raw-fl (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
                                  (ck     (pre-wired-expert-slab-driver-cert-kind drv))
                                  (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                                  (orig-ids (and (not pf?) (fx> B 1) (let ((v (make-u32vector tot-p 0)))
                                                                       (do ((i 0 (fx+ i 1))) ((fx>= i tot-p) v)
                                                                         (u32vector-set! v i (u32vector-ref ids-u32 i))))))
                                  (orig-ws  (and (not pf?) (fx> B 1) (let ((v (make-f32vector tot-p 0.0)))
                                                                       (do ((i 0 (fx+ i 1))) ((fx>= i tot-p) v)
                                                                         (f32vector-set! v i (f32vector-ref ws-f32 i)))))))
                              (do ((b 0 (fx+ b 1))) ((fx>= b B))
                                (let* ((base (fx* b K))
                                       (eids (let lp ((k 0) (a '())) (if (fx>= k K) (reverse a) (lp (fx+ k 1) (cons (u32vector-ref ids-u32 (fx+ base k)) a)))))
                                       (wlst (let lp ((k 0) (a '())) (if (fx>= k K) (reverse a) (lp (fx+ k 1) (cons (f32vector-ref ws-f32 (fx+ base k)) a))))))
                                  (let-values (((ke kw z1 c1 r1)
                                                (cond
                                                  (pf?
                                                   (wave-gov-residency-invariant-row-prune eids wlst fl-eff k-min))
                                                  ;; Speculative decode rows `b >= 1` under `BoundedKl` (`raw-fl < 52429`)
                                                  ;; match GPU `Split-Ind` (`res_k >= 1` -> `0` cold DMA), followed by
                                                  ;; `ect-moe-decode-wave-freeride-recover!` to free-ride Row 0's cold union `C_0`!
                                                  ((and (fx> b 0) (eq? ck 'bounded-kl) (fx< raw-fl 52429))
                                                   (ect-moe-spec-row-resident-prune eids wlst e2s))
                                                  (else
                                                   ;; Row 0 (`b == 0`) or exact/argmax cert: 0-ULP identical to `B = 1`!
                                                   (ect-moe-b1-prune-row
                                                     ck (split-ind-row-floor-q16 B b fl-eff raw-fl) cap E K eids wlst e2s)))))
                                    (set! z0 (fx+ z0 z1)) (set! c0 (fx+ c0 c1)) (if (fx> c1 0) (set! p0 (fx+ p0 1)) (set! e0 (fx+ e0 1)))
                                    (when r1 (set! r0 #t)
                                      (let wlp ((k 0) (es ke) (ws kw)) (when (fx< k K) (u32vector-set! ids-u32 (fx+ base k) (if (pair? es) (car es) E)) (f32vector-set! ws-f32 (fx+ base k) (if (pair? es) (car ws) 0.0)) (wlp (fx+ k 1) (if (pair? es) (cdr es) '()) (if (pair? es) (cdr ws) '()))))))))
                              ;; Zero-Byte Over-RAM Decode Wave-Union Free-Ride Mass Recovery
                              ;; (`AboveShannonFrechetHorizonMtpCoherenceAndFreerideLaw.lean` Theorems 10-12):
                              ;; recovers every originally routed expert already in `Tier1 U C_l` at `0` extra cold DMA!
                              (if (and orig-ids orig-ws (fx> c0 0))
                                (let-values (((rcd rrp rre rren?)
                                              (ect-moe-decode-wave-freeride-recover!
                                                B K E orig-ids orig-ws ids-u32 ws-f32 e2s)))
                                  (values z0 rcd rrp rre rren? rcd))
                                (values z0 c0 p0 e0 r0 c0))))))))))
        (%hr-record-stats! drv zw cd rp re pfp)
        (when ren?
          (gpu-prog-write-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws-f32 tot-p)
          (set! (pre-wired-expert-slab-driver-hr-renorm-writes drv) (fx+ (pre-wired-expert-slab-driver-hr-renorm-writes drv) 1)))))
    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
      (let ((eid (u32vector-ref ids-u32 i)))
        (when (and (fx>= eid 0) (fx< eid E))
          (s32vector-set! cnts eid (fx+ (s32vector-ref cnts eid) 1)))))
    (let* ((freq-raw (let lp ((e 0) (acc '()))
                       (if (fx>= e E) acc
                         (let ((c (s32vector-ref cnts e)))
                           (lp (fx+ e 1) (if (fx> c 0) (cons (cons e c) acc) acc))))))
           (freq-al  (if (null? freq-raw) '((0 . 1)) (pre-wired-transient-sort-freq-desc freq-raw)))
           (ord-eids (map car freq-al))
           (plan-ep  (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1)))
      (let-values (((res-e trans-e bind-plans unbind-sl)
                    (pre-wired-transient-plan-layer-wave!
                      stg pool li ord-eids plan-ep freq-al batch: B is-prefill?: pf? fused-spine?: fused?
                      defer-evict-to-quiescent?: (ewm.sso-lumi-mid-decode-defer-evict?
                                                   (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg))
                                                   (pre-wired-split-t2-direct-ready? (pre-wired-expert-slab-driver-split-up drv))
                                                   pf?))))
        (%materialize-tier1-binds! drv lay bind-plans unbind-sl pf?)
        (let* ((tchunks (if (null? trans-e) (list '()) (pre-wired-transient-chunk-by-n trans-e sc)))
               (nw      (length tchunks))
               (gmap    (make-s32vector E +slot-absent-u32+)))
          (when use-grp?
            (set! (pre-wired-expert-slab-driver-eg-grouped-waves drv)
              (fx+ (pre-wired-expert-slab-driver-eg-grouped-waves drv) 1)))
          (if (fx= nw 1)
            (set! (pre-wired-transient-staging-single-mw-waves stg) (fx+ (pre-wired-transient-staging-single-mw-waves stg) 1))
            (set! (pre-wired-transient-staging-multi-mw-waves stg) (fx+ (pre-wired-transient-staging-multi-mw-waves stg) 1)))
          (let lp ((cs tchunks) (wi 0) (pend-B tk-B))
            (let* ((tc     (car cs)) (last? (fx= (fx+ wi 1) nw))
                   (w-eids (if last? (append res-e tc) tc))
                   (ep     (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1)))
              (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
              (set! (pre-wired-expert-slab-driver-micro-waves drv) (fx+ (pre-wired-expert-slab-driver-micro-waves drv) 1))
              (let* ((sp?       (pre-wired-slab-layer-split-gu? lay))
                     (stage-e2s (and (pair? tc)
                                     (pre-wired-split-stage-chunk-with-preadvise!
                                       stg (pre-wired-expert-slab-driver-split-up drv) sp?
                                       (pre-wired-slab-layer-gu-path lay) (pre-wired-slab-layer-gu-base-off lay)
                                       (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay)
                                       (pre-wired-slab-layer-dn-path lay) (pre-wired-slab-layer-dn-base-off lay)
                                       li tc (pre-wired-pool-state-completed-epoch pool) pool)))
                     (groups (pre-wired-transient-chunk-by-n w-eids 8))
                     (ng     (length groups))
                     (ng4    (if sp? (%ceil-div (length w-eids) 4) 0)))
                (%ensure-bk-slot-buf! drv (fx* (fx+ 1 (fxmax (fx* 2 (fxmax 1 (if sp? (fx+ ng4 ng) ng))) (fx+ ng4 ng))) pstr-u32))
                (let* ((bk-id (pre-wired-expert-slab-driver-bk-slot-buf drv))
                       (h-bks (%h-dev bk-id))
                       (bks   (pre-wired-expert-slab-driver-tmp-bks-u32 drv)))
                  (let-values (((tail-u8 tail-nd _sr tail-c?)
                                (if last?
                                  (graph-tape-compile-or-patch-concurrent-range!
                                    enc (pre-wired-slab-layer-merge-lo lay) tail-end B pos0 lm? akb)
                                  (values #f 0 0 #f))))
                    (let ((moe-conc? #f))
                    (let ((moe-nd
                            (or (and use-grp?
                                     (pre-wired-grouped-gemm-pack-wave!
                                       (pre-wired-expert-slab-driver-grouped-gemm drv) prog
                                       (lambda (need) (%ensure-work-tape! drv need)) tail-nd
                                       pool stg (pre-wired-expert-slab-driver-split-up drv) sp?
                                       li B E K H ff-e act p-redk stage-e2s w-eids
                                       (%h-dev (pre-wired-slab-layer-b-top-ids lay)) h-tw h-hm h-ma h-ym h-ymp h-bks wi last?))
                                (if sp?
                              (if use-grp?
                                (let-values (((mnd tot-t)
                                              (pre-wired-split-pack-grouped-dispatches!
                                                prog (lambda (need) (%ensure-work-tape! drv need)) tail-nd
                                                pool stg (:- (pre-wired-expert-slab-driver-split-up drv) pre-wired-split-up-staging)
                                                li B E K H ff-e act (pre-wired-slab-layer-dn-type lay)
                                                p-gu8g p-dn8g p-redk
                                                (pre-wired-slab-layer-slot-gu-wids lay) (pre-wired-slab-layer-slot-up-wids lay)
                                                (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s w-eids ids-u32
                                                pstr-u32 gmap bks bk-id h-bks h-hm h-ma h-tw h-ym h-ymp wi last?)))
                                  (set! (pre-wired-expert-slab-driver-eg-grouped-tiles drv)
                                    (fx+ (pre-wired-expert-slab-driver-eg-grouped-tiles drv) tot-t))
                                  (when (and (fx> mnd 0)
                                             (dag-tape-concurrent? (%ensure-work-tape! drv mnd) mnd))
                                    (set! moe-conc? #t))
                                  mnd)
                                (let ((tape (%ensure-work-tape! drv (fx+ (fx+ ng4 ng) tail-nd))))
                                  (pre-wired-split-pack-batch-dispatches!
                                    prog tape pool stg (:- (pre-wired-expert-slab-driver-split-up drv) pre-wired-split-up-staging)
                                    li B E K H ff-e act (pre-wired-slab-layer-pso-gu8b lay) (pre-wired-slab-layer-pso-dn8b lay)
                                    (pre-wired-slab-layer-slot-gu-wids lay) (pre-wired-slab-layer-slot-up-wids lay)
                                    (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s w-eids ids-u32
                                    pstr-u32 gmap bks bk-id h-bks h-hm h-ma h-tw h-ym wi)))
                              (if use-grp?
                              (let-values (((tot-u32 nt-list tot-t)
                                            (pre-wired-transient-pack-grouped-tiles!
                                              groups ids-u32 tot-p E pstr-u32 gmap bks (fx= wi 0))))
                                (set! (pre-wired-expert-slab-driver-eg-grouped-tiles drv)
                                  (fx+ (pre-wired-expert-slab-driver-eg-grouped-tiles drv) tot-t))
                                (gpu-prog-write-u32! prog bk-id 0 bks tot-u32)
                                (let* ((act-ng (let c ((ns nt-list) (a 0))
                                                 (if (null? ns) a (c (cdr ns) (if (fx> (car ns) 0) (fx+ a 1) a)))))
                                       (use-c? (and (wavefront-inram-concurrent-dag-enabled?) (fx>= act-ng 2))))
                                  (if use-c?
                                    (let* ((mnd-cap (fx+ (fx* 2 act-ng) (if last? 3 1)))
                                           (tape    (%ensure-work-tape! drv (fx+ mnd-cap (fx+ tail-nd 2)))))
                                      (set! moe-conc? #t)
                                      (pre-wired-two-tier-pack-concurrent-grouped-moe!
                                        tape pool stg li
                                        (pre-wired-slab-layer-slot-gu-wids lay)
                                        (pre-wired-slab-layer-slot-dn-wids lay)
                                        stage-e2s groups nt-list act-ng
                                        p-gu8g p-dn8g p-redk gx-gu gx-dn gx-rd
                                        B H ff-e K act pstr-u32 h-hm h-ma h-ymp h-tw h-ym h-bks last?))
                                    (let* ((mnd  (fx+ (fx* 2 act-ng) (if last? 1 0)))
                                           (tape (%ensure-work-tape! drv (fx+ mnd tail-nd))))
                                      (let elp ((gs groups) (ns nt-list) (gi 0) (ri 0))
                                        (when (pair? gs)
                                          (let ((nt (:- (car ns) :fixnum)))
                                            (if (fx<= nt 0)
                                              (elp (cdr gs) (cdr ns) (fx+ gi 1) ri)
                                              (let* ((g-vec (list->vector (car gs)))
                                                     (moff  (fx* (fx+ 1 (fx* 2 gi)) pstr-u32 4))
                                                     (boff  (fx+ moff (fx* pstr-u32 4))))
                                                (pack-gpu-dispatch-256b!
                                                  tape ri +dev-disp-tg+ p-gu8g gx-gu nt 1 64 1 1
                                                  (pre-wired-transient-build-8args
                                                    pool stg li (pre-wired-slab-layer-slot-gu-wids lay) stage-e2s g-vec #t
                                                    (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks moff) (list 11 h-bks boff)))
                                                  (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 act)))
                                                (pack-gpu-dispatch-256b!
                                                  tape (fx+ ri 1) +dev-disp-tg+ p-dn8g gx-dn nt 1 64 1 1
                                                  (pre-wired-transient-build-8args
                                                    pool stg li (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s g-vec #f
                                                    (list (list 8 h-ma) (list 9 h-ymp) (list 10 h-bks moff) (list 11 h-bks boff)))
                                                  (list (list 12 H) (list 13 ff-e)))
                                                (elp (cdr gs) (cdr ns) (fx+ gi 1) (fx+ ri 2)))))))
                                      (when last?
                                        (pack-gpu-dispatch-256b!
                                          tape (fx* 2 act-ng) +dev-disp-tg+ p-redk gx-rd B 1 256 1 1
                                          (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                                          (list (list 4 H) (list 5 K))))
                                      mnd))))
                              (let ((mnd (fx* 2 ng))
                                    (tape (%ensure-work-tape! drv (fx+ (fx* 2 ng) tail-nd))))
                                (pre-wired-transient-pack-batch-bks! groups ids-u32 tot-p E pstr-u32 gmap bks)
                                (when (fx> ng 0) (gpu-prog-write-u32! prog bk-id 0 bks (fx* ng pstr-u32)))
                                (let elp ((gs groups) (gi 0))
                                  (when (pair? gs)
                                    (let* ((g-vec (list->vector (car gs))) (boff (fx* gi pstr-u32 4))
                                           (aflag (if (and (fx= wi 0) (fx= gi 0)) 0 1)) (ri (fx* gi 2)))
                                      (pack-gpu-dispatch-256b!
                                        tape ri +dev-disp-tg+ (pre-wired-slab-layer-pso-gu8b lay)
                                        gx-gu tot-p 1 64 1 1
                                        (pre-wired-transient-build-8args
                                          pool stg li (pre-wired-slab-layer-slot-gu-wids lay) stage-e2s g-vec #t
                                          (list (list 8 h-hm) (list 9 h-ma) (list 10 h-bks boff)))
                                        (list (list 11 H) (list 12 ff-e) (list 13 K) (list 14 act)))
                                      (pack-gpu-dispatch-256b!
                                        tape (fx+ ri 1) +dev-disp-tg+ (pre-wired-slab-layer-pso-dn8b lay)
                                        gx-dn B 1 256 1 1
                                        (pre-wired-transient-build-8args
                                          pool stg li (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s g-vec #f
                                          (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym) (list 11 h-bks boff)))
                                        (list (list 12 H) (list 13 ff-e) (list 14 K) (list 15 aflag)))
                                      (elp (cdr gs) (fx+ gi 1)))))
                                mnd))))))
                      (let* ((mt-bar (if (and last? (fx> tail-nd 0) moe-conc? tail-c?) 1 0))
                             (tot-nd (fx+ moe-nd (fx+ mt-bar tail-nd)))
                             (tape   (%ensure-work-tape! drv tot-nd)))
                        (when (fx> mt-bar 0) (pack-gpu-barrier-256b! tape moe-nd))
                        (when (and last? (fx> tail-nd 0))
                          (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                                             tape (fx* (fx+ moe-nd mt-bar) +dev-disp-bytes+)))
                        (pre-wired-pool-mark-wave-submitted! pool li (if last? res-e '()) ep)
                        (when (pair? tc) (pre-wired-transient-mark-stage-submitted! stg ep))
                        (let ((tk (gpu-prog-submit-tape! prog tape tot-nd
                                    (if (and last? (fx= tail-end (gpu-prog-op-count prog)) (gpu-program-wave-save-recur-in? prog)) 1 0))))
                          (if last?
                            (values tk pend-B)
                            (begin
                              (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                              (when (fx>= pend-B 0) (gpu-prog-wait-ticket! prog pend-B))
                              (when (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0)
                                (gpu-prog-release-tickets! prog))
                              (pre-wired-pool-complete-epoch! pool ep)
                              (lp (cdr cs) (fx+ wi 1) -1)))))))))))))))))

;; Helper: check if `(li, eid)` is currently staged in the Tier-2 ring.
(def (%split-ind-in-t2-ring? (stg : pre-wired-transient-staging) (li : :fixnum) (eid : :fixnum)) => :boolean
  (let* ((rl (pre-wired-transient-staging-ring-slot-layer stg))
         (re (pre-wired-transient-staging-ring-slot-eid stg))
         (sc (fxmin (s32vector-length rl) (s32vector-length re))))
    (let lp ((s 0))
      (cond
        ((fx>= s sc) #f)
        ((and (fx= (s32vector-ref rl s) li) (fx= (s32vector-ref re s) eid)) #t)
        (else (lp (fx+ s 1)))))))

;; Helper: push bounded `(path off len)` ranges for `(target-li, e)` onto `acc` if admissible.
(def (%split-ind-maybe-collect-expert-ranges!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (lay : pre-wired-slab-layer) (target-li : :fixnum) (e : :fixnum)
       (issued : :fixnum) (pk : :fixnum) (acc : :list))
  (let* ((E    (pre-wired-transient-staging-n-experts stg))
         (seen (pre-wired-transient-staging-advised-seen-u8 stg))
         (idx  (fx+ (fx* target-li E) e))
         (in-t1? (fx>= (pre-wired-pool-lookup-slot pool target-li e) 0))
         (in-t2? (and (not in-t1?) (%split-ind-in-t2-ring? stg target-li e)))
         (seen?  (and (fx>= idx 0) (fx< idx (u8vector-length seen)) (not (fx= (u8vector-ref seen idx) 0)))))
    (if (and (fx>= e 0) (fx< e E)
             (.call RateDistortionContractMixin. corouter-lookahead-advise-admissible?
                    (pre-wired-transient-staging-cold-dontneed? stg) in-t1? in-t2? seen? issued pk))
      (let* ((gs (pre-wired-slab-layer-gu-stride lay))
             (ds (pre-wired-slab-layer-dn-stride lay))
             (sp? (pre-wired-slab-layer-split-gu? lay))
             (us (pre-wired-slab-layer-up-stride lay))
             (a1 (cons (vector (pre-wired-slab-layer-gu-path lay) (+ (pre-wired-slab-layer-gu-base-off lay) (* e gs)) gs) acc))
             (a2 (cons (vector (pre-wired-slab-layer-dn-path lay) (+ (pre-wired-slab-layer-dn-base-off lay) (* e ds)) ds) a1))
             (a3 (if (and sp? (> us 0) (fx> (string-length (pre-wired-slab-layer-up-path lay)) 0))
                   (cons (vector (pre-wired-slab-layer-up-path lay) (+ (pre-wired-slab-layer-up-base-off lay) (* e us)) us) a2)
                   a2)))
        (when (and (fx>= idx 0) (fx< idx (u8vector-length seen)))
          (u8vector-set! seen idx 1))
        (set! (pre-wired-transient-staging-madvise-prefetches stg)
          (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
        (values (fx+ issued 1) a3))
      (values issued acc))))

;; Bounded multi-hop (`L -> L+1, L+2`) GPU-overlapped corouter `MADV_WILLNEED` publisher
;; (`CoupledRateDistortionPhaseTransitionLaw.lean` Section 4d):
;; runs strictly before GPU resume CB submission on the single-writer `layer-prefetch-actor`
;; (`0 B` extra wired RAM, `0` `vm_map_lock` contention, `ΔSwapouts = 0`).
(def (%split-ind-publish-miss-lookahead!
       (drv : pre-wired-expert-slab-driver) (li : :fixnum) (top1-eid : :fixnum)) => :void
  (let* ((stg-raw (pre-wired-expert-slab-driver-staging drv))
         (pool-raw (pre-wired-expert-slab-driver-pool drv))
         (pactor  (pre-wired-expert-slab-driver-prefetch-actor drv))
         (lays    (pre-wired-expert-slab-driver-layers drv))
         (nl      (vector-length lays)))
    (when (and (pre-wired-transient-staging? stg-raw)
               (pre-wired-pool-state? pool-raw)
               (fx>= top1-eid 0)
               (fx< (fx+ li 1) nl))
      (let* ((stg  (:- stg-raw pre-wired-transient-staging))
             (pool (:- pool-raw pre-wired-pool-state))
             (prog (pre-wired-expert-slab-driver-prog drv))
             (pk   (pre-wired-transient-staging-prefetch-k stg)))
        (when (and (fx> pk 0) (not (pre-wired-transient-staging-cold-dontneed? stg)))
          (let hop ((cur-li li) (cur-top1 top1-eid) (rem-hops 2) (issued 0) (acc '()))
            (let ((nli (fx+ cur-li 1)))
              (if (or (fx<= rem-hops 0) (fx>= nli nl) (fx< cur-top1 0) (fx>= issued pk))
                (when (pair? acc)
                  (let* ((ranges (reverse acc))
                         (run!   (lambda ()
                                   (for-each
                                     (lambda (r)
                                       (gpu-prog-advise-file-range! prog (vector-ref r 0) (vector-ref r 1) (vector-ref r 2)))
                                     ranges))))
                    (if (layer-prefetch-actor? pactor)
                      (layer-prefetch-actor-publish! (:- pactor layer-prefetch-actor) run!)
                      (run!))))
                (let* ((nlay  (:- (vector-ref lays nli) pre-wired-slab-layer))
                       (preds (pre-wired-pool-corouter-predict pool cur-li cur-top1))
                       (nxt1  (if (pair? preds) (:- (car preds) :fixnum) -1)))
                  (let lp ((xs preds) (iss issued) (a acc))
                    (if (or (null? xs) (fx>= iss pk))
                      (hop nli nxt1 (fx- rem-hops 1) iss a)
                      (let-values (((niss na) (%split-ind-maybe-collect-expert-ranges! stg pool nlay nli (:- (car xs) :fixnum) iss pk a)))
                        (lp (cdr xs) niss na))))))))))))
  (void))

;; Closed-loop post-wave (`B in 1..8`) UMA Tier-1 hit refresh & corouter harvest (`< 20 us`, `0` GPU syncs!):
(def (%split-ind-harvest-b1-wave!
       (drv : pre-wired-expert-slab-driver) (lvec : :vector) (B : :fixnum := 1)) => :void
  (let ((stg-raw (pre-wired-expert-slab-driver-staging drv))
        (pool-raw (pre-wired-expert-slab-driver-pool drv)))
    (when (and (pre-wired-transient-staging? stg-raw)
               (pre-wired-pool-state? pool-raw))
      (let* ((stg  (:- stg-raw pre-wired-transient-staging))
             (pool (:- pool-raw pre-wired-pool-state))
             (prog (pre-wired-expert-slab-driver-prog drv))
             (m    (vector-length lvec))
             (effB (fxmax 1 (fxmin 8 B)))
             (dtvv (pre-wired-transient-staging-decode-touch-vec stg))
             (rlay (pre-wired-transient-staging-ring-slot-layer stg))
             (reid (pre-wired-transient-staging-ring-slot-eid stg))
             (rcrd (pre-wired-transient-staging-ring-slot-credits stg))
             (rl2s (pre-wired-transient-staging-ring-le2s stg))
             (sc   (pre-wired-transient-staging-stage-cap stg))
             (t2-hits 0)
             (tk   (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
        (set! (pre-wired-pool-state-tick-counter pool) tk)
        (let lp ((idx 0) (prev-top1 -1) (prev-top2 -1) (prev-top3 -1) (lay0-top1 -1))
          (if (fx>= idx m)
            (begin
              (pre-wired-split-reap-pending-lookahead!
                stg (pre-wired-expert-slab-driver-split-up drv) prog pool -1)
              (when (fx> t2-hits 0)
                (set! (pre-wired-transient-staging-stage-ring-hits stg)
                  (fx+ (pre-wired-transient-staging-stage-ring-hits stg) t2-hits)))
              (when (fx>= lay0-top1 0)
                (%split-ind-publish-miss-lookahead! drv 0 lay0-top1)))
            (let* ((lay   (:- (vector-ref lvec idx) pre-wired-slab-layer))
                   (li    (pre-wired-slab-layer-layer-idx lay))
                   (K     (pre-wired-slab-layer-top-k lay))
                   (E     (pre-wired-slab-layer-n-experts lay))
                   (need  (fx* effB K))
                   (ids   (if (fx<= need (u32vector-length (pre-wired-expert-slab-driver-tmp-ids-u32 drv)))
                            (pre-wired-expert-slab-driver-tmp-ids-u32 drv)
                            (let ((nv (make-u32vector need 0)))
                              (set! (pre-wired-expert-slab-driver-tmp-ids-u32 drv) nv) nv)))
                   (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                   (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                   (dtv-l (:- (vector-ref dtvv li) :s32vector))
                   (rl2-l (and (fx>= li 0) (fx< li (vector-length rl2s))
                               (:- (vector-ref rl2s li) :s32vector))))
              (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
              (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'observe #f)))
                (when hk
                  (let ((ws (if (fx<= need (f32vector-length (pre-wired-expert-slab-driver-tmp-ws-f32 drv)))
                              (pre-wired-expert-slab-driver-tmp-ws-f32 drv)
                              (let ((nw (make-f32vector need 0.0)))
                                (set! (pre-wired-expert-slab-driver-tmp-ws-f32 drv) nw) nw))))
                    (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
                    (hk drv li effB K E ids ws))))
              (let ((eids '()) (top1 -1) (top2 -1) (top3 -1))
                (do ((i (fx- need 1) (fx- i 1))) ((fx< i 0))
                  (let ((e (u32vector-ref ids i)))
                    (when (and (fx>= e 0) (fx< e E))
                      (when (fx< i K)
                        (set! eids (cons e eids))
                        (when (fx= i 0) (set! top1 e))
                        (when (fx= i 1) (set! top2 e))
                        (when (fx= i 2) (set! top3 e)))
                      (let ((s (s32vector-ref e2s e)))
                        (if (fx>= s 0)
                          (let ((sl (:- (vector-ref slots s) pre-wired-pool-slot)))
                            (s32vector-set! dtv-l e 1)
                            (set! (pre-wired-pool-slot-freq sl)
                              (fxmin 64 (fx+ (pre-wired-pool-slot-freq sl) 1)))
                            (set! (pre-wired-pool-slot-last-used-tick sl) tk))
                          ;; O(1) GPU-direct Tier-2 hit credit: protect hot Tier-2 slots via
                          ;; second-chance credits WITHOUT inflating Tier-1 ghost-freq (avoids
                          ;; Tier-1<->Tier-2 promotion thrash since slot is already GPU-direct 1-CB!).
                          (when (and rl2-l (fx< e (s32vector-length rl2-l)))
                            (let ((t2s (s32vector-ref rl2-l e)))
                              (when (and (fx>= t2s 0) (fx< t2s sc)
                                         (staging-ring-hit-admissible? (s32vector-ref rlay t2s) (s32vector-ref reid t2s) li e))
                                (s32vector-set! rcrd t2s (staging-ring-credit-inc (s32vector-ref rcrd t2s) +staging-ring-max-credits+))
                                (set! t2-hits (fx+ t2-hits 1))))))))))
                (when (and (fx> li 0) (pair? eids))
                  (when (fx>= prev-top1 0)
                    (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-top1 eids))
                  (when (and (fx>= prev-top2 0) (not (fx= prev-top2 prev-top1)))
                    (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-top2 eids))
                  (when (and (fx>= prev-top3 0) (not (fx= prev-top3 prev-top1)) (not (fx= prev-top3 prev-top2)))
                    (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-top3 eids)))
                (lp (fx+ idx 1) top1 top2 top3 (if (fx= li 0) top1 lay0-top1)))))))))
  (void))

;; Split-Ind Short-Prompt Prefill Router Harvest (`OAL-2`, `9 <= B <= 64`, `0` GPU syncs):
;; Populates `phv-l`, warms the `(li-1) -> li` corouter on the final prompt token, and arms
;; `prefill-pending? = #t` so `expert-handoff-prefill-to-decode!` fills empty pre-wired
;; Tier-1 slots right before Decode Wave 0 (`0` evictions, `0 B` extra wired RAM).
(def (%split-ind-harvest-prefill-wave!
       (drv : pre-wired-expert-slab-driver) (lvec : :vector) (B : :fixnum)) => :void
  (let ((stg-raw (pre-wired-expert-slab-driver-staging drv))
        (pool-raw (pre-wired-expert-slab-driver-pool drv)))
    (when (and (pre-wired-transient-staging? stg-raw)
               (pre-wired-pool-state? pool-raw)
               (fx>= B 9) (fx<= B 64))
      (let* ((stg  (:- stg-raw pre-wired-transient-staging))
             (pool (:- pool-raw pre-wired-pool-state))
             (prog (pre-wired-expert-slab-driver-prog drv))
             (phvv (pre-wired-transient-staging-prefill-hist-vec stg))
             (m    (vector-length lvec)))
        (let ((live-v (pre-wired-transient-staging-layer-live-hot stg))
              (any-free? #f))
          (let lp ((idx 0) (prev-t1 -1) (prev-t2 -1))
            (if (fx>= idx m)
              (when any-free?
                (set! (pre-wired-transient-staging-prefill-pending? stg) #t))
              (let* ((lay   (:- (vector-ref lvec idx) pre-wired-slab-layer))
                     (li    (pre-wired-slab-layer-layer-idx lay))
                     (K     (pre-wired-slab-layer-top-k lay))
                     (E     (pre-wired-slab-layer-n-experts lay))
                     (lcap  (pre-wired-pool-layer-cap pool li))
                     (need  (fx* B K))
                     (ids   (if (fx<= need (u32vector-length (pre-wired-expert-slab-driver-tmp-ids-u32 drv)))
                              (pre-wired-expert-slab-driver-tmp-ids-u32 drv)
                              (let ((nv (make-u32vector need 0)))
                                (set! (pre-wired-expert-slab-driver-tmp-ids-u32 drv) nv) nv)))
                     (phv-l (:- (vector-ref phvv li) :s32vector))
                     (lastb (fx* (fx- B 1) K))
                     (t1    -1)
                     (t2    -1)
                     (ce    '()))
                (when (fx< (s32vector-ref live-v li) lcap)
                  (set! any-free? #t))
                (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
                (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'observe #f)))
                  (when hk
                    (let ((ws (if (fx<= need (f32vector-length (pre-wired-expert-slab-driver-tmp-ws-f32 drv)))
                                (pre-wired-expert-slab-driver-tmp-ws-f32 drv)
                                (let ((nw (make-f32vector need 0.0)))
                                  (set! (pre-wired-expert-slab-driver-tmp-ws-f32 drv) nw) nw))))
                      (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
                      (hk drv li B K E ids ws))))
                (do ((i 0 (fx+ i 1))) ((fx>= i need))
                  (let ((e (u32vector-ref ids i)))
                    (when (and (fx>= e 0) (fx< e E))
                      (s32vector-set! phv-l e (fxmin 65535 (fx+ (s32vector-ref phv-l e) 1)))
                      (when (fx>= i lastb)
                        (when (fx= i lastb) (set! t1 e))
                        (when (fx= i (fx+ lastb 1)) (set! t2 e))
                        (set! ce (cons e ce))))))
                (when (and (fx> li 0) (pair? ce))
                  (when (fx>= prev-t1 0)
                    (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-t1 ce))
                  (when (and (fx>= prev-t2 0) (not (fx= prev-t2 prev-t1)))
                    (pre-wired-pool-corouter-observe! pool (fx- li 1) prev-t2 ce)))
                (lp (fx+ idx 1) t1 t2))))))))
  (void))
