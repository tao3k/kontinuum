;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Finalize, Close & Telemetry Stats for `pre-wired-expert-slab-driver`
;;; (`runtime/wavefront/pre-wired-expert-slab-driver-finalize.ss`).

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .+ .o)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 HostUmaCrossProcessGuard.
                 host-uma-effective-cap-mib
                 host-uma-probe-gguf-weight-profile
                 host-uma-select-elastic-residency
                 host-uma-weight-profile-active-working-set-mib)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-tape-cache-target)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-kernel-pressure-level host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-inram-clean-mmap-admissible?
                 wavefront-inram-staging-cap-clamp
                 wavefront-inram-anti-regression-ok?
                 wavefront-fisher-layer-caps)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-grouped-gemm-dispatch.ss"
        "pre-wired-inram-strided.ss"
        "residency-stratum-governor.ss"
        "layer-residency-pipeline.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table? expert-slab-ind-table-coal-st)
        (only-in "expert-slab-coalesced-ind.ss" expert-slab-coal-ind-state?)
        (only-in "expert-slab-hot-swizzle-arena.ss" expert-slab-hot-swizzle-arena-attach!)
        (only-in "per-expert-sliced-driver.ss" current-per-expert-sliced-cap-per-layer)
        "pre-wired-expert-slab-driver-core.ss")

(export
  %pre-wired-expert-slab-driver-finalize-impl!
  pre-wired-expert-slab-driver-inram-strided?
  pre-wired-expert-slab-driver-close!
  pre-wired-expert-slab-driver-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def (pre-wired-expert-slab-driver-inram-strided? drv) => :boolean
  (and (pre-wired-expert-slab-driver? drv)
       (let ((foc (pre-wired-expert-slab-driver-residency-stratum drv)))
         (and (pre-wired-residency-stratum-ctx? foc)
              (pre-wired-inram-strided-ctx?
                (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx)))))))

;; Finalize Two-Tier Belady Envelope & Single-CB Indirect MoE Driver.
(def (%pre-wired-expert-slab-driver-finalize-impl!
       (drv : pre-wired-expert-slab-driver) (tenc : graph-tape-encoder)
       (submit-range-fn : :procedure)) => :boolean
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
                   (when (not (pre-wired-slab-layer-split-gu? lay0))
                     (let* ((tf   (pre-wired-transient-staging-ind-table stg))
                            (coal (and (expert-slab-ind-table? tf)
                                       (expert-slab-ind-table-coal-st (:- tf expert-slab-ind-table)))))
                       (when (expert-slab-coal-ind-state? coal)
                         (expert-slab-hot-swizzle-arena-attach!
                           coal prog nl E
                           (pre-wired-slab-layer-H lay0)
                           (pre-wired-slab-layer-ff-e lay0)
                           (pre-wired-slab-layer-gu-type lay0)
                           (pre-wired-slab-layer-dn-type lay0)
                           #t))))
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
              (%ensure-bk-slot-buf! drv 16400)
              (graph-tape-set-range-submit-hook! tenc (lambda (e os oe b p0 lm akb) (submit-range-fn drv e os oe b p0 lm akb)))
              (concurrent-table-set! +pool-drivers-by-prog+ prog drv) #t)))))))

(def (pre-wired-expert-slab-driver-close! drv) => :void
  (when (and (pre-wired-expert-slab-driver? drv) (not (pre-wired-expert-slab-driver-closed? drv)))
    (set! (pre-wired-expert-slab-driver-closed? drv) #t)
    (concurrent-table-delete! +slab-caller-floor-rank+ drv)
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
