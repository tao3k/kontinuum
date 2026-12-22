;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Belady-Safe UMA Working-Set Envelope, Zero-Eviction Two-Tier Hot-Core ×
;;; Pre-Wired Shared Transient Staging Ring, Batched 8-Slice Metal 3 Driver,
;;; Single-CB `B = 1` Indirect Dispatch & Holographic Co-Routing
;;; (`runtime/wavefront/pre-wired-expert-slab-driver.ss`).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO model-name hardcodes, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .+ .o)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile host-uma-probe-gguf-weight-profile host-uma-weight-profile-active-working-set-mib)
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
        "gguf-mmap-store.ss" "device-program.ss" "graph-dispatch-encoder.ss" "wavefront-residency-algebra.ss" "pre-wired-transient-staging.ss" "pre-wired-split-moe-ops.ss" "pre-wired-grouped-gemm-dispatch.ss" "pre-wired-inram-strided.ss" "residency-stratum-governor.ss" "layer-residency-pipeline.ss"
        (only-in "expert-slab-hot-reload.ss" expert-slab-ind-table expert-slab-ind-table? expert-slab-ind-table-coal-st)
        (only-in "expert-slab-split-ind.ss" current-split-ind-plan-resume-stager split-ind-plan-select-non-t1)
        (only-in "expert-slab-coalesced-ind.ss" expert-slab-coal-ind-state expert-slab-coal-ind-state? expert-slab-coal-ind-state-ready?)
        (only-in "per-expert-sliced-driver.ss" +lazy-expert-wid-base+ current-per-expert-sliced-moe-mode current-per-expert-sliced-cap-per-layer gguf-header-requests-per-expert-sliced? gguf-store-supports-per-expert-sliced?))

(export
  gguf-header-requests-pre-wired-pool? (struct-out pre-wired-slab-layer) (struct-out pre-wired-expert-slab-driver)
  pre-wired-expert-slab-driver-create pre-wired-expert-slab-driver-bind-hook pre-wired-expert-slab-driver-finalize!
  pre-wired-expert-slab-driver-for-prog pre-wired-expert-slab-driver-set-certificate! pre-wired-expert-slab-driver-set-mass-floor-q16!
  pre-wired-expert-slab-driver-set-live-entropy-mbits!
  pre-wired-expert-slab-driver-mass-floor-q16 pre-wired-expert-slab-driver-materialize-tier1-binds!
  pre-wired-expert-slab-driver-set-observe-hook! pre-wired-expert-slab-driver-set-stats-hook!
  pre-wired-expert-slab-driver-set-handoff-hook! pre-wired-expert-slab-driver-set-quiescent-promote-hook! pre-wired-expert-slab-driver-set-midturn-promote-hook!
  pre-wired-expert-slab-driver-quiescent-promote! pre-wired-expert-slab-driver-maybe-midturn-promote! pre-wired-expert-slab-driver-inram-strided? pre-wired-expert-slab-driver-coal-ready? pre-wired-expert-slab-driver-split-ind-batch-ready? pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pre-wired-expert-slab-driver-split-ind-sb-misses pre-wired-expert-slab-driver-handoff-ops pre-wired-expert-slab-driver-gg-batch-cap pre-wired-expert-slab-driver-prewarm-inram-ind-cache! pre-wired-expert-slab-driver-close! pre-wired-expert-slab-driver-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +ggml-type-q4-0+ 2) (def +ggml-type-q5-0+ 6) (def +ggml-type-q8-0+ 8) (def +ggml-type-q4-k+ 12) (def +slot-absent-u32+ 65535)
(def +pool-drivers-by-prog+ (make-concurrent-table 16 eq? eq?-hash))
(def +pool-slab-hooks+ (make-concurrent-table 4 eq? eq?-hash))
(def (pre-wired-expert-slab-driver-set-observe-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'observe fn) (void))
(def (pre-wired-expert-slab-driver-set-stats-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'stats fn) (void))
(def (pre-wired-expert-slab-driver-set-handoff-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'prefill-handoff fn) (void))
(def (pre-wired-expert-slab-driver-set-quiescent-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'quiescent-promote fn) (void))
(def (pre-wired-expert-slab-driver-set-midturn-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'midturn-promote fn) (void))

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
   (layer-cache : :t) (prefetch-actor : :t) (live-entropy-mbits : :fixnum) (entropy-updates : :fixnum))
  transparent: #t)

(def (pre-wired-expert-slab-driver-create prog store (gguf-path : :string := "")) => pre-wired-expert-slab-driver
  (make-pre-wired-expert-slab-driver
    prog store #f gguf-path '() (make-vector 0 #f) '() 0 #f (make-vector 0 #f) #f
    -1 -1 0 (make-u32vector 512 0) (make-u32vector 1024 +slot-absent-u32+)
    (make-u8vector (* 128 +dev-disp-bytes+) 0) 128 0 0 0 0 0 0 #f
    'zero-ulp-exact 0 +hr-q16-one+ (make-f32vector 512 0.0) (make-f32vector 8 0.0) 0 0 0 0 0
    #f #f 0 0 0 0 0 #f #f #f #f #f -1 0))

(def (pre-wired-expert-slab-driver-set-live-entropy-mbits! (drv : pre-wired-expert-slab-driver) (h-mbits : :fixnum)) => :void
  (set! (pre-wired-expert-slab-driver-live-entropy-mbits drv) h-mbits)
  (when (fx>= h-mbits 0)
    (set! (pre-wired-expert-slab-driver-entropy-updates drv)
      (fx+ (pre-wired-expert-slab-driver-entropy-updates drv) 1)))
  (void))

(def (pre-wired-expert-slab-driver-set-certificate! (drv : pre-wired-expert-slab-driver) cert) => :fixnum
  (let* ((c  (coerce-information-certificate cert))
         (aq (cert-moe-corouting-alpha-q16 c))
         (fl (cert-residency-mass-floor-q16 c)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (.@ c kind))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) aq)
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) fl)
    fl))

(def (pre-wired-expert-slab-driver-set-mass-floor-q16! (drv : pre-wired-expert-slab-driver) (floor-q16 : :fixnum)) => :fixnum
  (let ((cl (hr-clamp-floor-q16 floor-q16)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (if (fx>= cl +hr-q16-one+) 'zero-ulp-exact 'custom-q16))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (if (fx>= cl +hr-q16-one+) 0 16076))
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cl)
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
       (bind-plans : :list) (unbind-slots : :list)) => :void
  (let ((prog (pre-wired-expert-slab-driver-prog drv))
        (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
        (li   (pre-wired-slab-layer-layer-idx lay))
        (gp   (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
        (sp?  (pre-wired-slab-layer-split-gu? lay)) (up (pre-wired-slab-layer-up-path lay)) (ub (pre-wired-slab-layer-up-base-off lay)) (us (pre-wired-slab-layer-up-stride lay))
        (dp   (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay))
        (gwv  (pre-wired-slab-layer-slot-gu-wids lay)) (uwv (pre-wired-slab-layer-slot-up-wids lay)) (dwv (pre-wired-slab-layer-slot-dn-wids lay)))
    (for-each
      (lambda (slot)
        (if sp? (pre-wired-split-sync-ind-unbind! (pre-wired-expert-slab-driver-split-up drv) prog li slot) (pre-wired-transient-sync-ind-unbind! stg prog li slot))
        (let ((ogw (s32vector-ref gwv slot)) (ouw (if sp? (s32vector-ref uwv slot) -1)) (odw (s32vector-ref dwv slot)))
          (when (fx>= ogw 0) (gpu-prog-unbind-weight-slice! prog ogw) (s32vector-set! gwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
          (when (fx>= ouw 0) (gpu-prog-unbind-weight-slice! prog ouw) (s32vector-set! uwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
          (when (fx>= odw 0) (gpu-prog-unbind-weight-slice! prog odw) (s32vector-set! dwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))))
      unbind-slots)
    (let ((bfn (if (pre-wired-expert-slab-driver-shared-chunk-mode? drv) gpu-prog-bind-file-shared-slice! gpu-prog-bind-file-slice!)))
      (for-each
        (lambda (mp)
          (let* ((eid  (car mp)) (slot (cdr mp))
                 (gwid (bfn prog gp (+ gb (* eid gs)) gs))
                 (uwid (if sp? (bfn prog up (+ ub (* eid us)) us) 0))
                 (dwid (bfn prog dp (+ db (* eid ds)) ds)))
            (when (or (fx< gwid 0) (fx< uwid 0) (fx< dwid 0))
              (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
              (when (and sp? (fx>= uwid 0)) (gpu-prog-unbind-weight-slice! prog uwid))
              (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
              (error "pre-wired-expert-slab-driver: zero-copy bind failed" li eid slot gwid uwid dwid))
            (s32vector-set! gwv slot gwid) (when sp? (s32vector-set! uwv slot uwid)) (s32vector-set! dwv slot dwid)
            (if sp? (pre-wired-split-sync-ind-bind! (pre-wired-expert-slab-driver-split-up drv) prog li slot eid gwid uwid dwid) (pre-wired-transient-sync-ind-bind! stg prog li slot eid gwid dwid))
            (set! (pre-wired-expert-slab-driver-slice-binds drv) (fx+ (pre-wired-expert-slab-driver-slice-binds drv) (if sp? 3 2)))))
        bind-plans))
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
                    stg pool li eids-list wave-ep #f batch: 1 is-prefill?: #f)))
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

;; Emit `B > 1` speculative verification & prefill with Two-Tier Belady Envelope (`nw = 1` fast-path!).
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
           (fl-eff (expert-slab-b1-safe-floor-q16 (pre-wired-expert-slab-driver-cert-kind drv) (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cap E)))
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
                         (pre-wired-overram-prefill-compact!
                           (:- foc pre-wired-residency-stratum-ctx) B K E ids-u32 ws-f32
                           (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector)
                           liveh sc fl-eff sp-row (pre-wired-transient-staging-evict-cold-mmap? stg)
                           sl-bk?)))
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
                                               (fx> (graph-tape-encoder-shortlist-len enc) 0))))
                              (pre-wired-overram-prefill-compact!
                                (:- foc pre-wired-residency-stratum-ctx) B K E ids-u32 ws-f32
                                (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector)
                                liveh sc fl-eff (if pf? (fx- B 1) 0)
                                (pre-wired-transient-staging-evict-cold-mmap? stg)
                                sl-pf?)))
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
                      stg pool li ord-eids plan-ep freq-al batch: B is-prefill?: pf? fused-spine?: fused?)))
        (%materialize-tier1-binds! drv lay bind-plans unbind-sl)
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

;; Single-CB In-Place `Plan(m)` Miss-Resume Stager (`InPlacePlanMissResumeLaw.lean`):
;; Reads layer `li` router outputs, selects the minimal non-Tier-1 expert set required
;; for `mg_moe_split_ind_plan` to pass with `miss_flag = 0`, fills free Tier-1 slots,
;; stages the remainder into Tier-2 ring (`S4` unbind-before-overwrite + `e2addr` bind),
;; and returns `#t` so the superblock resumes directly at `Plan(li)` in ONE CB!
(def (%stage-layer-for-plan-resume!
       (drv : pre-wired-expert-slab-driver) (lay : pre-wired-slab-layer)
       (B : :fixnum) (root-b : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin-r : :fixnum)) => :boolean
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
        (gpu-prog-read-u32! prog (pre-wired-slab-layer-b-top-ids lay) 0 ids need)
        (gpu-prog-read-f32! prog (pre-wired-slab-layer-b-top-w lay) 0 ws need)
        (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'observe #f)))
          (when hk (hk drv li B K E ids ws)))
        (let* ((e2s (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
               (non-t1 (split-ind-plan-select-non-t1
                         B K E root-b fl-root fl-spec kmin-r ids ws e2s
                         (pre-wired-transient-staging-ring-slot-layer stg)
                         (pre-wired-transient-staging-ring-slot-eid stg)
                         li))
               (n-need (length non-t1)))
          (if (or (fx<= n-need 0) (fx> n-need sc))
            #f
            (let* ((ep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
                   (fal (map (lambda (e) (cons e 1)) non-t1)))
              (set! (pre-wired-expert-slab-driver-wave-epoch drv) ep)
              (let-values (((res-e trans-e bind-plans unbind-sl)
                            (pre-wired-transient-plan-layer-wave!
                              stg pool li non-t1 ep fal batch: B is-prefill?: #f fused-spine?: #f)))
                (%materialize-tier1-binds! drv lay bind-plans unbind-sl)
                (when (pair? trans-e)
                  (pre-wired-split-stage-chunk-with-preadvise!
                    stg sup #t
                    (pre-wired-slab-layer-gu-path lay) (pre-wired-slab-layer-gu-base-off lay)
                    (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay)
                    (pre-wired-slab-layer-dn-path lay) (pre-wired-slab-layer-dn-base-off lay)
                    li trans-e (pre-wired-pool-state-completed-epoch pool) pool)
                  (pre-wired-transient-mark-stage-submitted! stg ep))
                (pre-wired-pool-mark-wave-submitted! pool li res-e ep)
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
          (let* ((_bw (pre-wired-transient-begin-wave! stg)) (_ho (when (fx<= B 16) (let ((hk (concurrent-table-ref +pool-slab-hooks+ 'prefill-handoff #f))) (when hk (hk drv)))))
                 (lays (pre-wired-expert-slab-driver-layers drv)) (lvec (list->vector in-lays)) (fpl (fxmax 0 (current-fused-prefill-spine-row)))
                 (wave-lm? (not (fx= run-lmhead 0)))
                 (sub! (lambda (lo hi rlm (skip-pre-router? #f)) (let ((sub (%pool-in-lays drv lo hi))) (if (null? sub) (graph-tape-submit-range-raw! enc lo hi B pos0 rlm akb) (%pool-submit-exact-range! drv enc (list->vector sub) lo hi B pos0 rlm akb wave-lm? skip-pre-router?)))))
                 (ind-tk (or (and (or (fx= B 1) (fx= fpl 0) (pre-wired-transient-short-fpv-admissible? stg pool B fpl run-lmhead (pre-wired-expert-slab-driver-res-mass-floor-q16 drv)))
                                  (pre-wired-transient-try-ind! stg prog enc pool lays lvec B op-start op-end pos0 (not (fx= run-lmhead 0)) akb (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) sub!
                                    pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind pre-wired-slab-layer-gu-path pre-wired-slab-layer-gu-base-off pre-wired-slab-layer-gu-stride pre-wired-slab-layer-dn-path pre-wired-slab-layer-dn-base-off pre-wired-slab-layer-dn-stride))
                             (and (fx>= B 1) (fx<= B 64)
                                  (parameterize ((current-layer-prefetch-actor (pre-wired-expert-slab-driver-prefetch-actor drv))
                                                 (current-split-ind-plan-resume-stager
                                                   (lambda (li b rb flr fls km)
                                                     (%stage-layer-for-plan-resume!
                                                       drv (:- (vector-ref lays li) pre-wired-slab-layer)
                                                       b rb flr fls km))))
                                    (pre-wired-split-try-ind! (pre-wired-expert-slab-driver-split-up drv) prog enc lvec B op-start op-end pos0 (not (fx= run-lmhead 0)) akb (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) (pre-wired-transient-layer-live-hot stg 0) (pre-wired-expert-slab-driver-live-entropy-mbits drv) sub!
                                      pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym pre-wired-slab-layer-H pre-wired-slab-layer-ff-e pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind))))))
            (if (and (fixnum? ind-tk) (fx>= ind-tk 0)) (begin (if (fx= B 1) (set! (pre-wired-expert-slab-driver-b1-waves drv) (fx+ (pre-wired-expert-slab-driver-b1-waves drv) 1)) (set! (pre-wired-expert-slab-driver-batch-waves drv) (fx+ (pre-wired-expert-slab-driver-batch-waves drv) 1))) ind-tk) (%pool-submit-exact-range! drv enc lvec op-start op-end B pos0 run-lmhead akb))))))))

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
                             (advise?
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
                        ;; Hardware-C `d->lock` is now unlocked BEFORE `madvise` (`CE-PL-6`),
                        ;; and ranges are collected strictly single-threaded into an immutable
                        ;; list (`0` Scheme data race!), so the single-writer green-thread VM-map
                        ;; Actor executes `L -> L+1` `MADV_WILLNEED` in true zero-conflict overlap
                        ;; with Metal GPU Layer `L`!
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
                                  (run-ranges!))))))))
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
               (dkvmib  (fx+ dmib 450))
               (gpath   (let ((gp (pre-wired-expert-slab-driver-gguf-path drv))) (if (fx> (string-length gp) 0) gp (pre-wired-slab-layer-gu-path lay0))))
               (wprof   (host-uma-probe-gguf-weight-profile gpath 640 read-only-mmap?: #t per-expert-sliced-gpu?: #t))
               (um2a-fl (fxmax (fx+ dkvmib (fx+ 1 (:- (pre-wired-pool-ceil-mib (* nl K sbyte)) :fixnum))) (host-uma-weight-profile-active-working-set-mib wprof)))
               (sc-min  (pre-wired-ndb1-min-stage-cap stg-sb))
               (sm-min  (:- (pre-wired-pool-ceil-mib (* sc-min stg-sb)) :fixnum))
               (sc-req  (let-values (((ec eb) (pre-wired-transient-resolve-live-envelope nl E K sbyte dkvmib sm-min um2a-fl (current-per-expert-sliced-cap-per-layer))))
                          (pre-wired-select-adaptive-stage-cap dkvmib eb nl ec stg-sb min-sc: sc-min)))
               (stg     (pre-wired-transient-staging-create! prog gpath nl E gu-st dn-st sc-req))
               (stg-up  (pre-wired-split-up-staging-create! prog nl sc-req up-st))
               (smib    (fx+ (pre-wired-transient-staging-staging-mib stg) (if stg-up (pre-wired-split-up-staging-staging-mib stg-up) 0))))
          (let-values (((eff-cap eff-bud)
                        (pre-wired-transient-resolve-live-envelope nl E K sbyte dkvmib smib um2a-fl (current-per-expert-sliced-cap-per-layer))))
            (let* ((st-drv (pre-wired-expert-slab-driver-store drv))
                   (cmp-m  (if st-drv (:- (quotient (+ (gguf-mmap-store-compute-bytes st-drv) 1048575) 1048576) :fixnum) 0))
                   (ovl-m  (if st-drv (:- (quotient (+ (gguf-mmap-store-overlay-bytes st-drv) 1048575) 1048576) :fixnum) 0))
                   (rt-m   (:- (quotient (+ (* nl E sbyte) 1048575) 1048576) :fixnum))
                   (ws-m   (wavefront-thermodynamic-stratum-inram-working-set-mib cmp-m rt-m dmib ovl-m (fx+ 450 smib)))
                   (ftel   (host-os-detailed-memory-telemetry))
                   (over0? (wavefront-thermodynamic-stratum-over-ram-regime?
                             ws-m
                             (host-memory-telemetry-total-ram-mib ftel)
                             (host-memory-telemetry-gpu-working-set-cap-mib ftel)
                             (host-memory-telemetry-effective-avail-mib ftel)
                             (fx+ dkvmib smib)
                             (host-memory-telemetry-kernel-pressure-level ftel)
                             (host-memory-telemetry-swapout-pages-per-s ftel)))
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
                  (and over-ev? (ect-moe-cold-mmap-dontneed-required? tot-mb 2048))))
              (set! (pre-wired-expert-slab-driver-staging drv) stg) (set! (pre-wired-expert-slab-driver-split-up drv) stg-up)
              (set! (pre-wired-expert-slab-driver-be-env-cap drv) cap) (set! (pre-wired-expert-slab-driver-be-safe-budget-mib drv) eff-bud) (set! (pre-wired-expert-slab-driver-pso-redk drv) p-redk)
              (if (pre-wired-slab-layer-split-gu? lay0)
                (begin
                  (pre-wired-split-attach-ind! stg-up prog nl E K cap ord pre-wired-slab-layer-router-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type)
                  (pre-wired-split-attach-t2-ring! stg-up prog stg))
                (pre-wired-transient-attach-ind! stg prog nl E K (pre-wired-slab-layer-H lay0) cap ord pre-wired-slab-layer-router-op pre-wired-slab-layer-merge-lo pre-wired-slab-layer-gu-type pre-wired-slab-layer-dn-type))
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
                                                            (widths : :list) (pos-list : :list)) => :fixnum
  (if (or (not (pre-wired-expert-slab-driver? drv))
          (not (graph-tape-encoder? enc))
          (pre-wired-expert-slab-driver-closed? drv))
    0
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (stg  (pre-wired-expert-slab-driver-staging drv))
           (foc  (pre-wired-expert-slab-driver-residency-stratum drv))
           (irx  (and (pre-wired-residency-stratum-ctx? foc)
                      (pre-wired-residency-stratum-ctx-inram-strided (:- foc pre-wired-residency-stratum-ctx))))
           (lays (pre-wired-expert-slab-driver-layers drv)))
      (if (or (not (pre-wired-inram-strided-ctx? irx))
              (not (pre-wired-transient-staging? stg))
              (not (vector? lays))
              (fx<= (vector-length lays) 0))
        0
        (pre-wired-inram-strided-prewarm-ind-cache!
          irx prog enc stg lays 0 (gpu-prog-op-count prog) widths pos-list 0
          pre-wired-slab-layer-layer-idx pre-wired-slab-layer-moe-gu-op pre-wired-slab-layer-merge-lo
          pre-wired-slab-layer-b-hm pre-wired-slab-layer-b-top-ids pre-wired-slab-layer-b-top-w
          pre-wired-slab-layer-b-moe-act pre-wired-slab-layer-b-ym
          pre-wired-slab-layer-H pre-wired-slab-layer-ff-e
          pre-wired-slab-layer-n-experts pre-wired-slab-layer-top-k pre-wired-slab-layer-act-kind)))))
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
        (when (pre-wired-split-up-staging? (pre-wired-expert-slab-driver-split-up drv)) (pre-wired-split-up-staging-close! (pre-wired-expert-slab-driver-split-up drv)))
        (when (pre-wired-transient-staging? stg) (pre-wired-transient-staging-close! (:- stg pre-wired-transient-staging)))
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
              (cons 'be-safe-budget-mib (pre-wired-expert-slab-driver-be-safe-budget-mib drv)) (cons 'eg-grouped-waves (pre-wired-expert-slab-driver-eg-grouped-waves drv)) (cons 'eg-grouped-tiles (pre-wired-expert-slab-driver-eg-grouped-tiles drv)) (cons 'live-entropy-mbits (pre-wired-expert-slab-driver-live-entropy-mbits drv)) (cons 'entropy-updates (pre-wired-expert-slab-driver-entropy-updates drv)) (cons 'closed? (pre-wired-expert-slab-driver-closed? drv)))))))
