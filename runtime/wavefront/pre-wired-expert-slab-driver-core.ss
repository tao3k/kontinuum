;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pre-wired expert slab driver core structs, routing hooks, and batch staging.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .+ .o .call)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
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
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy shannon-adaptive-gg-batch-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence split-ind-row-floor-q16 split-ind-subrange-is-prefill?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-fisher-layer-caps
                 overram-fused-spine-compact-admissible?
                 overram-fused-shortlist-spine-bounded-kl-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate coerce-information-certificate cert-moe-corouting-alpha-q16 cert-residency-mass-floor-q16)
        "gguf-mmap-store.ss" "device-program.ss" "graph-dispatch-encoder.ss" "wavefront-residency-algebra.ss" "lumi-nocache-slab.ss" "pre-wired-transient-staging.ss" "pre-wired-split-moe-ops.ss" "pre-wired-grouped-gemm-dispatch.ss" "pre-wired-inram-strided.ss" "residency-stratum-governor.ss" "layer-residency-pipeline.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table?
                 expert-slab-ind-table-coal-st
                 expert-slab-ind-table-cooldown-left-set!
                 expert-slab-ind-table-roi-score
                 expert-slab-ind-table-roi-score-set!)
        (only-in "expert-slab-split-ind.ss" current-split-ind-plan-resume-stager split-ind-plan-select-non-t1)
        (only-in "expert-slab-coalesced-ind.ss" expert-slab-coal-ind-state expert-slab-coal-ind-state? expert-slab-coal-ind-state-ready?)
        (only-in "per-expert-sliced-driver.ss" +lazy-expert-wid-base+ current-per-expert-sliced-moe-mode current-per-expert-sliced-cap-per-layer gguf-header-requests-per-expert-sliced? gguf-store-supports-per-expert-sliced?))

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

(def +ggml-type-q4-0+ 2) (def +ggml-type-q5-0+ 6) (def +ggml-type-q8-0+ 8) (def +ggml-type-q4-k+ 12) (def +slot-absent-u32+ 65535)
(def +pool-drivers-by-prog+ (make-concurrent-table 16 eq? eq?-hash))
(def +pool-slab-hooks+ (make-concurrent-table 4 eq? eq?-hash))
(def (pre-wired-expert-slab-driver-set-observe-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'observe fn) (void))
(def (pre-wired-expert-slab-driver-set-stats-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'stats fn) (void))
(def (pre-wired-expert-slab-driver-set-handoff-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'prefill-handoff fn) (void))
(def (pre-wired-expert-slab-driver-set-quiescent-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'quiescent-promote fn) (void))
(def (pre-wired-expert-slab-driver-set-midturn-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'midturn-promote fn) (void))
(def (pre-wired-expert-slab-driver-set-midturn-blit-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'midturn-blit fn) (void))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf))) (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))
(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))
(def (%align-up (x : :fixnum) (a : :fixnum)) => :fixnum (if (fx<= a 0) x (fx* (fxquotient (fx+ x (fx- a 1)) a) a)))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (gguf-header-requests-pre-wired-pool? (gguf-path : :string)) => :boolean
  (let ((mode (current-per-expert-sliced-moe-mode)))
    (and (not (or (not mode) (eq? mode 'off) (eq? mode 'sliced) (eq? mode 'law31))) (gguf-header-requests-per-expert-sliced? gguf-path))))

(defstruct pre-wired-slab-layer
  ((layer-idx : :fixnum) (router-op : :fixnum) (router-end : :fixnum) (dense-lo : :fixnum) (dense-hi : :fixnum)
   (moe-gu-op : :fixnum) (moe-dn-op : :fixnum) (merge-lo : :fixnum) (b-hm : :fixnum) (b-top-ids : :fixnum)
   (b-top-w : :fixnum) (b-moe-act : :fixnum) (b-ym : :fixnum) (H : :fixnum) (ff-e : :fixnum)
   (n-experts : :fixnum) (top-k : :fixnum) (act-kind : :fixnum)
   (gu-path : :string) (gu-base-off : :integer) (gu-stride : :integer) (gu-type : :fixnum)
   (split-gu? : :boolean) (up-path : :string) (up-base-off : :integer) (up-stride : :integer)
   (dn-path : :string) (dn-base-off : :integer) (dn-stride : :integer) (dn-type : :fixnum)
   (pso-gu8 : :fixnum) (pso-dn8 : :fixnum) (pso-gu8b : :fixnum) (pso-dn8b : :fixnum)
   (pso-gu8g : :fixnum) (pso-dn8g : :fixnum)
   (slot-gu-wids : :s32vector) (slot-up-wids : :s32vector) (slot-dn-wids : :s32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/wavefront#pre-wired-slab-layer)

(defstruct pre-wired-expert-slab-driver
  (prog store tenc (gguf-path : :string) (lazy-rev : :list) (lazy-vec : :vector)
   (dense-wids-rev : :list) (dense-bytes : :integer) (unsupported? : :boolean)
   (layers : :vector) (pool : :t) (pso-redk : :fixnum)
   (bk-slot-buf : :fixnum) (bk-slot-cap-u32 : :fixnum)
   (tmp-ids-u32 : :u32vector) (tmp-bks-u32 : :u32vector)
   (work-tape-u8 : :u8vector) (work-tape-cap : :fixnum)
   (wave-epoch : :fixnum) (b1-waves : :fixnum) (batch-waves : :fixnum) (micro-waves : :fixnum)
   (slice-binds : :fixnum) (slice-unbinds : :fixnum) (closed? : :boolean)
   (cert-kind : :symbol) (cert-alpha-q16 : :fixnum) (res-mass-floor-q16 : :fixnum)
   (tmp-ws-f32 : :f32vector) (tmp-out-f32 : :f32vector)
   (hr-zero-w-skipped : :fixnum) (hr-cold-dropped : :fixnum) (hr-rows-pruned : :fixnum)
   (hr-rows-exact : :fixnum) (hr-renorm-writes : :fixnum)
   (staging : :t) (split-up : :t)
   (be-prefill-pruned : :fixnum) (be-env-cap : :fixnum) (be-safe-budget-mib : :fixnum)
   (eg-grouped-waves : :fixnum) (eg-grouped-tiles : :fixnum) (grouped-gemm : :t) (residency-stratum : :t) (shared-chunk-mode? : :boolean)
   (layer-cache : :t) (prefetch-actor : :t) (live-entropy-mbits : :fixnum) (entropy-updates : :fixnum)
   (bt-mcde-active? : :boolean) (clean-mmap-admissible? : :boolean) (sc-min-slots : :fixnum))
  transparent: #t)

(def (pre-wired-expert-slab-driver-create prog store (gguf-path : :string := "")) => pre-wired-expert-slab-driver
  (make-pre-wired-expert-slab-driver
    prog store #f gguf-path '() (make-vector 0 #f) '() 0 #f (make-vector 0 #f) #f
    -1 -1 0 (make-u32vector 512 0) (make-u32vector 1024 +slot-absent-u32+)
    (make-u8vector (* 128 +dev-disp-bytes+) 0) 128 0 0 0 0 0 0 #f
    'zero-ulp-exact 0 +hr-q16-one+ (make-f32vector 512 0.0) (make-f32vector 8 0.0) 0 0 0 0 0
    #f #f 0 0 0 0 0 #f #f #f #f #f -1 0 #f #f 0))

(def (pre-wired-expert-slab-driver-set-live-entropy-mbits! (drv : pre-wired-expert-slab-driver) (h-mbits : :fixnum)) => :void
  (set! (pre-wired-expert-slab-driver-live-entropy-mbits drv) h-mbits)
  (when (fx>= h-mbits 0)
    (set! (pre-wired-expert-slab-driver-entropy-updates drv)
      (fx+ (pre-wired-expert-slab-driver-entropy-updates drv) 1)))
  (void))

(def (pre-wired-expert-slab-driver-set-bt-mcde-active! (drv : pre-wired-expert-slab-driver) (active? : :boolean)) => :void
  (set! (pre-wired-expert-slab-driver-bt-mcde-active? drv) active?)
  (void))

(def (%reset-ind-cooldown-on-relax! (drv : pre-wired-expert-slab-driver)
                                    (old-fl : :fixnum) (new-fl : :fixnum)) => :void
  (when (fx< new-fl old-fl)
    (let* ((stg (pre-wired-expert-slab-driver-staging drv))
           (ind (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))))
      (when (expert-slab-ind-table? ind)
        (let ((t (:- ind expert-slab-ind-table)))
          (expert-slab-ind-table-cooldown-left-set! t 0)
          (when (fx< (expert-slab-ind-table-roi-score t) 2)
            (expert-slab-ind-table-roi-score-set! t 2))))))
  (void))

(def (pre-wired-expert-slab-driver-set-certificate! (drv : pre-wired-expert-slab-driver) cert) => :fixnum
  (let* ((old (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
         (c   (coerce-information-certificate cert))
         (aq  (cert-moe-corouting-alpha-q16 c))
         (fl  (cert-residency-mass-floor-q16 c)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (.@ c kind))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) aq)
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) fl)
    (%reset-ind-cooldown-on-relax! drv old fl)
    fl))

(def (pre-wired-expert-slab-driver-set-mass-floor-q16! (drv : pre-wired-expert-slab-driver) (floor-q16 : :fixnum)) => :fixnum
  (let ((old (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
        (cl  (hr-clamp-floor-q16 floor-q16)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (if (fx>= cl +hr-q16-one+) 'zero-ulp-exact 'custom-q16))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (if (fx>= cl +hr-q16-one+) 0 16076))
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cl)
    (%reset-ind-cooldown-on-relax! drv old cl)
    cl))

(def (%hr-record-stats! (drv : pre-wired-expert-slab-driver)
                        (zw : :fixnum) (cd : :fixnum) (rp : :fixnum) (re : :fixnum)
                        (pfp : :fixnum := 0)) => :void
  (set! (pre-wired-expert-slab-driver-hr-zero-w-skipped drv) (fx+ (pre-wired-expert-slab-driver-hr-zero-w-skipped drv) zw))
  (set! (pre-wired-expert-slab-driver-hr-cold-dropped drv)   (fx+ (pre-wired-expert-slab-driver-hr-cold-dropped drv) cd))
  (set! (pre-wired-expert-slab-driver-hr-rows-pruned drv)    (fx+ (pre-wired-expert-slab-driver-hr-rows-pruned drv) rp))
  (set! (pre-wired-expert-slab-driver-hr-rows-exact drv)     (fx+ (pre-wired-expert-slab-driver-hr-rows-exact drv) re))
  (when (fx> pfp 0) (set! (pre-wired-expert-slab-driver-be-prefill-pruned drv) (fx+ (pre-wired-expert-slab-driver-be-prefill-pruned drv) pfp))) (void))

(def (pre-wired-expert-slab-driver-mass-floor-q16 (drv : pre-wired-expert-slab-driver)) => :fixnum
  (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))

(def (pre-wired-expert-slab-driver-bind-hook (drv : pre-wired-expert-slab-driver))
  (lambda (prog tensor-name)
    (if (not (eq? prog (pre-wired-expert-slab-driver-prog drv)))
      (parameterize ((current-gpu-prog-bind-weight-hook #f)) (gpu-prog-bind-weight! prog tensor-name))
      (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
      (cond
        ((or (not path) (<= nb 0)) -1)
        ((or (%str-suffix? tensor-name "ffn_gate_up_exps.weight")
             (%str-suffix? tensor-name "ffn_gate_exps.weight")
             (%str-suffix? tensor-name "ffn_up_exps.weight")
             (%str-suffix? tensor-name "ffn_down_exps.weight"))
         (let ((dn? (%str-suffix? tensor-name "ffn_down_exps.weight"))
               (fused-gu? (%str-suffix? tensor-name "ffn_gate_up_exps.weight")))
           (unless (cond (dn? (split-dn-dtype-supported? gt))
                         (fused-gu? (or (fx= gt +ggml-type-q4-0+) (fx= gt +ggml-type-q4-k+)))
                         (else (split-gu-dtype-supported? gt)))
             (set! (pre-wired-expert-slab-driver-unsupported? drv) #t)))
         (let* ((idx (length (pre-wired-expert-slab-driver-lazy-rev drv)))
                (rec (vector tensor-name path off gt nb)))
           (set! (pre-wired-expert-slab-driver-lazy-rev drv)
             (cons rec (pre-wired-expert-slab-driver-lazy-rev drv)))
           (fx+ +lazy-expert-wid-base+ idx)))
        (else
         (let ((wid (gpu-prog-bind-file-slice! prog path off nb)))
           (when (fx>= wid 0)
             (gpu-prog-record-weight-dtype! prog wid gt)
             (set! (pre-wired-expert-slab-driver-dense-wids-rev drv)
               (cons wid (pre-wired-expert-slab-driver-dense-wids-rev drv)))
             (set! (pre-wired-expert-slab-driver-dense-bytes drv)
               (+ (pre-wired-expert-slab-driver-dense-bytes drv) nb)))
           wid)))))))

(def (%ensure-work-tape! (drv : pre-wired-expert-slab-driver) (need-recs : :fixnum)) => :u8vector
  (if (fx<= need-recs (pre-wired-expert-slab-driver-work-tape-cap drv))
    (pre-wired-expert-slab-driver-work-tape-u8 drv)
    (let* ((nc (let lp ((c (fxmax 64 (pre-wired-expert-slab-driver-work-tape-cap drv))))
                 (if (fx>= c need-recs) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (pre-wired-expert-slab-driver-work-tape-u8 drv) nt)
      (set! (pre-wired-expert-slab-driver-work-tape-cap drv) nc)
      nt)))

(def (%ensure-bk-slot-buf! (drv : pre-wired-expert-slab-driver) (need-u32 : :fixnum)) => :void
  (when (fx> need-u32 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (old  (pre-wired-expert-slab-driver-bk-slot-buf drv))
           (nc   (let lp ((c (fxmax 4096 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))))
                   (if (fx>= c need-u32) c (lp (fx* c 2)))))
           (nb   (gpu-prog-alloc-raw-buf! prog (fx* nc 4) 0)))
      (when (fx< nb 0) (error "pre-wired-expert-slab-driver: bk-slot-buf alloc failed" nc))
      (when (fx>= old 0) (gpu-prog-free-buf! prog old))
      (set! (pre-wired-expert-slab-driver-bk-slot-buf drv) nb)
      (set! (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv) nc)
      (when (fx> nc (u32vector-length (pre-wired-expert-slab-driver-tmp-bks-u32 drv)))
        (set! (pre-wired-expert-slab-driver-tmp-bks-u32 drv) (make-u32vector nc +slot-absent-u32+))))))

(def (%lookup-lazy-tensor (drv : pre-wired-expert-slab-driver) (wid : :fixnum))
  (let* ((v   (pre-wired-expert-slab-driver-lazy-vec drv))
         (idx (fx- wid +lazy-expert-wid-base+)))
    (and (fx>= idx 0) (fx< idx (vector-length v)) (vector-ref v idx))))

(def (%materialize-tier1-binds!
       (drv : pre-wired-expert-slab-driver) (lay : pre-wired-slab-layer)
       (bind-plans : :list) (unbind-slots : :list)
       (is-prefill? : :boolean := #f)) => :void
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (li   (pre-wired-slab-layer-layer-idx lay))
         (gp   (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
         (sp?  (pre-wired-slab-layer-split-gu? lay)) (up (pre-wired-slab-layer-up-path lay)) (ub (pre-wired-slab-layer-up-base-off lay)) (us (pre-wired-slab-layer-up-stride lay))
         (dp   (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay))
         (gwv  (pre-wired-slab-layer-slot-gu-wids lay)) (uwv (pre-wired-slab-layer-slot-up-wids lay)) (dwv (pre-wired-slab-layer-slot-dn-wids lay))
         (lslab (pre-wired-transient-staging-lumi-slab stg)))
    (if (lumi-nocache-slab? lslab)
      ;; ESPA/LUMI zero-mmap F_NOCACHE fixed GPU Tier-1 materialization (`LBR-2` + `AQS-2`):
      ;; 0 mmap binds, 0 MADV_WILLNEED, 0 OS page-cache bloat, constant physical footprint!
      (let* ((ls    (:- lslab lumi-nocache-slab))
             (sup-s (pre-wired-expert-slab-driver-split-up drv))
             (q2cap (lumi-nocache-slab-q2-surge-cap ls))
             (q2ok? (and (not is-prefill?) (lumi-nocache-slab-q2-supported? ls) (fx> q2cap 0)))
             (ck-rk (case (pre-wired-expert-slab-driver-cert-kind drv)
                      ((zero-ulp-exact) 2) ((argmax-invariant) 1) (else 0)))
             (ev-old (if (and q2ok? (fx< ck-rk 2) (pair? unbind-slots))
                       (map (lambda (slot) (cons slot (lumi-nocache-slab-t1-slot-eid ls li slot))) unbind-slots)
                       '())))
        (for-each
          (lambda (slot)
            (if sp?
              (pre-wired-split-sync-ind-unbind! sup-s prog li slot)
              (pre-wired-transient-sync-ind-unbind! stg prog li slot))
            (set! (pre-wired-expert-slab-driver-slice-unbinds drv)
              (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) (if sp? 3 2))))
          unbind-slots)
        ;; `AQS-2a`: Zero-NVMe Tier-1 Eviction-to-`Q2` Spillover BEFORE Tier-1 GPU overwrite!
        ;; Rescues warm Tier-1 `Q4` weights already in GPU VRAM into open `Q2` slots (~80 us, 0 B NVMe),
        ;; strictly forbidden on `ZeroUlpExact` (`ck-rk >= 2`), prefill, or host UMA pressure!
        (when (pair? ev-old)
          (let* ((tel (host-os-detailed-memory-telemetry))
                 (prs (host-memory-telemetry-kernel-pressure-level tel))
                 (swp (host-memory-telemetry-swapout-pages-per-s tel))
                 (seid2 (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids ls) :vector) li) :s32vector))
                 (spills 0)
                 (max-sp 6)
                 (bfn (lambda (l0 e0 ga ua da)
                        (if sp?
                          (pre-wired-split-sync-ind-bind-surge-u64! sup-s prog l0 e0 ga ua da)
                          (pre-wired-transient-sync-ind-bind-surge-u64! stg prog l0 e0 ga da))))
                 (ufn (lambda (l0 e0)
                        (when (fx< (pre-wired-pool-lookup-slot (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state) l0 e0) 0)
                          (if sp?
                            (pre-wired-split-sync-ind-unbind-eid! sup-s prog l0 e0)
                            (pre-wired-transient-sync-ind-unbind-eid! stg prog l0 e0))))))
            (for-each
              (lambda (pr)
                (let* ((slot    (:- (car pr) :fixnum))
                       (old-eid (:- (cdr pr) :fixnum))
                       (q2-liv  (lumi-nocache-slab-q2-surge-live-at ls li))
                       (in-q4?  (and (fx>= old-eid 0) (fx>= (lumi-nocache-slab-lookup-surge-slot ls li old-eid) 0)))
                       (in-q2?  (and (fx>= old-eid 0) (fx>= (lumi-nocache-slab-lookup-q2-surge-slot ls li old-eid) 0)))
                       (act     (ewm.aqs-t1-evict-q2-spill-action
                                  (lumi-nocache-slab-closed? ls) is-prefill? q2ok?
                                  ck-rk prs swp (fx>= old-eid 0) in-q4? in-q2?
                                  q2cap q2-liv spills max-sp 1 0 25)))
                  (when (fx= act 1)
                    (let ((fs (let flp ((s 0))
                                (cond ((fx>= s q2cap) -1)
                                      ((fx< (s32vector-ref seid2 s) 0) s)
                                      (else (flp (fx+ s 1)))))))
                      (when (and (fx>= fs 0)
                                 (lumi-nocache-slab-demote-t1-slot-to-q2!
                                   ls li slot old-eid fs "t1-spill" ufn bfn))
                        (set! spills (fx+ spills 1)))))))
              ev-old)))
        (when (pair? unbind-slots)
          (lumi-nocache-slab-record-evicts! ls (length unbind-slots)))
        (when (pair? bind-plans)
          ;; `OEH-3` + `AQS-2b`: Split bind-plans into `0-NVMe` GPU blits (`Q4-Surge -> T1` or `T2 -> T1`)
          ;; vs parallel `F_NOCACHE` NVMe loads!
          (let* ((rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
                 (reid    (pre-wired-transient-staging-ring-slot-eid stg))
                 (rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
                 (rle2s   (pre-wired-transient-staging-ring-le2s stg))
                 (rle2-li (and (fx>= li 0) (fx< li (vector-length rle2s))
                               (:- (vector-ref rle2s li) :s32vector)))
                 (sc      (pre-wired-transient-staging-stage-cap stg))
                 (sgu     (pre-wired-transient-staging-stage-gu-buf stg))
                 (sup-b   (if (and sp? (pre-wired-split-up-staging? sup-s))
                            (pre-wired-split-up-staging-stage-up-buf (:- sup-s pre-wired-split-up-staging)) -1))
                 (sdn     (pre-wired-transient-staging-stage-dn-buf stg))
                 (t2-gs   (pre-wired-transient-staging-gu-stride stg))
                 (t2-us   (if (and sp? (pre-wired-split-up-staging? sup-s))
                            (pre-wired-split-up-staging-up-stride (:- sup-s pre-wired-split-up-staging)) 0))
                 (t2-ds   (pre-wired-transient-staging-dn-stride stg))
                 (nvme-plans '()))
            (for-each
              (lambda (mp)
                (let* ((eid  (:- (car mp) :fixnum))
                       (slot (:- (cdr mp) :fixnum))
                       (q4s  (lumi-nocache-slab-lookup-surge-slot ls li eid))
                       (t2s  (if (and rle2-li (fx>= eid 0) (fx< eid (s32vector-length rle2-li)))
                               (s32vector-ref rle2-li eid) -1))
                       (t2ok? (and (fx>= t2s 0) (fx< t2s sc)
                                   (fx= (u8vector-ref rinf t2s) 0)
                                   (fx= (s32vector-ref rlayer t2s) li)
                                   (fx= (s32vector-ref reid t2s) eid)))
                       (src  (ewm.aqs-t1-promote-source t2ok? (fx>= q4s 0))))
                  (cond
                    ((fx= src 2)
                     (lumi-nocache-slab-blit-q4-surge-to-t1! ls li slot q4s eid))
                    ((fx= src 1)
                     (lumi-nocache-slab-blit-t2-to-t1! ls li slot sgu sup-b sdn t2s t2-gs t2-us t2-ds eid))
                    (else
                     (set! nvme-plans (cons mp nvme-plans))))))
              bind-plans)
            (when (pair? nvme-plans)
              (lumi-nocache-slab-load-plans! ls li gb ub db (reverse nvme-plans)))
            (for-each
              (lambda (mp)
                (let ((eid (car mp)) (slot (cdr mp)))
                  (lumi-nocache-slab-evict-q2-eid! ls li eid #f)
                  (let-values (((ga ua da) (lumi-nocache-slab-slot-gpu-addrs ls li slot)))
                    (if sp?
                      (pre-wired-split-sync-ind-bind-u64! sup-s prog li slot eid ga ua da)
                      (pre-wired-transient-sync-ind-bind-u64! stg prog li slot eid ga da)))
                  (set! (pre-wired-expert-slab-driver-slice-binds drv)
                    (fx+ (pre-wired-expert-slab-driver-slice-binds drv) (if sp? 3 2)))))
              bind-plans))))
      (begin
        (for-each
          (lambda (slot)
            (if sp? (pre-wired-split-sync-ind-unbind! (pre-wired-expert-slab-driver-split-up drv) prog li slot) (pre-wired-transient-sync-ind-unbind! stg prog li slot))
            (let ((ogw (s32vector-ref gwv slot)) (ouw (if sp? (s32vector-ref uwv slot) -1)) (odw (s32vector-ref dwv slot)))
              (when (fx>= ogw 0) (gpu-prog-unbind-weight-slice! prog ogw) (s32vector-set! gwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
              (when (fx>= ouw 0) (gpu-prog-unbind-weight-slice! prog ouw) (s32vector-set! uwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
              (when (fx>= odw 0) (gpu-prog-unbind-weight-slice! prog odw) (s32vector-set! dwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))))
          unbind-slots)
        (let ((bfn (if (pre-wired-expert-slab-driver-shared-chunk-mode? drv) gpu-prog-bind-file-shared-slice! gpu-prog-bind-file-slice!))
              (adv-t1? (not (pre-wired-expert-slab-driver-shared-chunk-mode? drv))))
          (for-each
            (lambda (mp)
              (let* ((eid  (car mp)) (slot (cdr mp))
                     (goff (+ gb (* eid gs)))
                     (uoff (+ ub (* eid us)))
                     (doff (+ db (* eid ds)))
                     (gwid (bfn prog gp goff gs))
                     (uwid (if sp? (bfn prog up uoff us) 0))
                     (dwid (bfn prog dp doff ds)))
                (when (or (fx< gwid 0) (fx< uwid 0) (fx< dwid 0))
                  (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
                  (when (and sp? (fx>= uwid 0)) (gpu-prog-unbind-weight-slice! prog uwid))
                  (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
                  (error "pre-wired-expert-slab-driver: zero-copy bind failed" li eid slot gwid uwid dwid))
                ;; Clustered NVMe readahead for exact newly-bound Tier-1 Hot-Core slices (never speculative):
                ;; replaces ~125 serial 16 KiB Metal GPU/IOMMU page faults with one async clustered DMA read.
                (when adv-t1?
                  (gpu-prog-advise-file-range! prog gp goff gs)
                  (when sp? (gpu-prog-advise-file-range! prog up uoff us))
                  (gpu-prog-advise-file-range! prog dp doff ds))
                (s32vector-set! gwv slot gwid) (when sp? (s32vector-set! uwv slot uwid)) (s32vector-set! dwv slot dwid)
                (if sp? (pre-wired-split-sync-ind-bind! (pre-wired-expert-slab-driver-split-up drv) prog li slot eid gwid uwid dwid) (pre-wired-transient-sync-ind-bind! stg prog li slot eid gwid dwid))
                (set! (pre-wired-expert-slab-driver-slice-binds drv) (fx+ (pre-wired-expert-slab-driver-slice-binds drv) (if sp? 3 2)))))
            bind-plans))))
    (when (and (or (pair? bind-plans) (pair? unbind-slots))
               (fx>= (pre-wired-pool-layer-cap (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state) li)
                     (pre-wired-slab-layer-n-experts lay))
               (wave-layer-residency-cache? (pre-wired-expert-slab-driver-layer-cache drv)))
      (wave-layer-residency-cache-invalidate-layer!
        (:- (pre-wired-expert-slab-driver-layer-cache drv) wave-layer-residency-cache) li)))
  (void))

(def (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay bind-plans unbind-slots) => :void
  (%materialize-tier1-binds! drv lay bind-plans unbind-slots))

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
        (let-values (((tail-u8 tail-nd _sr)
                      (graph-tape-compile-or-patch-range! enc (pre-wired-slab-layer-merge-lo lay) tail-end 1 pos0 lm? akb)))
          (let* ((sp?    (pre-wired-slab-layer-split-gu? lay))
                 (moe-nd (if sp? (fx+ (%ceil-div K 4) 1) 2))
                 (tb     (and (fx= tail-end (fx- (gpu-prog-op-count prog) 1)) (current-fused-lmhead-tail-tape)))
                 (fuse?  (and (vector? tb) (not (vector-ref tb 2))))
                 (ext-nd (if fuse? (:- (vector-ref tb 1) :fixnum) 0))
                 (tot-nd (fx+ moe-nd (fx+ tail-nd ext-nd)))
                 (tape   (%ensure-work-tape! drv tot-nd)))
            (if sp?
              (pre-wired-split-pack-b1-dispatches!
                tape pool stg (:- (pre-wired-expert-slab-driver-split-up drv) pre-wired-split-up-staging)
                li H ff-e act (pre-wired-slab-layer-pso-gu8 lay) (pre-wired-slab-layer-pso-dn8 lay)
                (pre-wired-slab-layer-slot-gu-wids lay) (pre-wired-slab-layer-slot-up-wids lay)
                (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s evec h-hm h-ma h-tw h-ym)
              (begin
                (pack-gpu-dispatch-256b!
                  tape 0 +dev-disp-tg+ (pre-wired-slab-layer-pso-gu8 lay) gx-gu K 1 64 1 1
                  (pre-wired-transient-build-8args pool stg li (pre-wired-slab-layer-slot-gu-wids lay) stage-e2s evec #t (list (list 8 h-hm) (list 9 h-ma)))
                  (list (list 10 H) (list 11 ff-e) (list 12 act)))
                (pack-gpu-dispatch-256b!
                  tape 1 +dev-disp-tg+ (pre-wired-slab-layer-pso-dn8 lay) gx-dn 1 1 256 1 1
                  (pre-wired-transient-build-8args pool stg li (pre-wired-slab-layer-slot-dn-wids lay) stage-e2s evec #f (list (list 8 h-ma) (list 9 h-tw) (list 10 h-ym)))
                  (list (list 11 H) (list 12 ff-e) (list 13 K)))))
            (when (fx> tail-nd 0) (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+) tape (fx* moe-nd +dev-disp-bytes+)))
            (when fuse?
              (subu8vector-move! (vector-ref tb 0) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* (fx+ moe-nd tail-nd) +dev-disp-bytes+))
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
       (wave-lm? : :boolean := #f)) => :fixnum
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
          (let lp ((cs tchunks) (wi 0))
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
                  (let-values (((tail-u8 tail-nd _sr)
                                (if last?
                                  (graph-tape-compile-or-patch-range!
                                    enc (pre-wired-slab-layer-merge-lo lay) tail-end B pos0 lm? akb)
                                  (values #f 0 0))))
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
                                       (mnd    (fx+ (fx* 2 act-ng) (if last? 1 0)))
                                       (tape   (%ensure-work-tape! drv (fx+ mnd tail-nd))))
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
                                  mnd))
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
                      (let ((tape (pre-wired-expert-slab-driver-work-tape-u8 drv)))
                        (when (and last? (fx> tail-nd 0))
                          (subu8vector-move! tail-u8 0 (fx* tail-nd +dev-disp-bytes+)
                                             tape (fx* moe-nd +dev-disp-bytes+)))
                        (pre-wired-pool-mark-wave-submitted! pool li (if last? res-e '()) ep)
                        (when (pair? tc) (pre-wired-transient-mark-stage-submitted! stg ep))
                        (let ((tk (gpu-prog-submit-tape! prog tape (fx+ moe-nd tail-nd)
                                    (if (and last? (fx= tail-end (gpu-prog-op-count prog)) (gpu-program-wave-save-recur-in? prog)) 1 0))))
                          (if last? tk
                            (begin (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                                   (pre-wired-pool-complete-epoch! pool ep) (lp (cdr cs) (fx+ wi 1)))))))))))))))))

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
