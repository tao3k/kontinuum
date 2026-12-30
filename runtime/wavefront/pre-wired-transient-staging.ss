;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Eviction Two-Tier Hot-Core × Pre-Wired Shared Transient Staging Ring &
;;; Bounded `L -> L+1` `MADV_WILLNEED` Co-Router Pre-Advisor (`runtime/wavefront/pre-wired-transient-staging.ss`).
;;; Strictly pure Gerbil Scheme: ZERO C/FFI imports, ZERO model-name hardcodes, ZERO raw mutexes.

(import (only-in :tao3k/kontinuum/std/lease/host-os-probe
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease HostUmaCrossProcessGuard. host-uma-effective-cap-mib)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/expert-grouped-decode-convergence :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-os-process-rss-bytes host-memory-telemetry-compressor-mib host-memory-telemetry-swap-used-mib)
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure slab-short-fpv-single-cb-admissible? slab-calm-cbf-extra-reserve-mib slab-overram-safe-hcap-mib slab-direct-nocache-session-credit-mib slab-direct-nocache-overlay-credit-mib slab-mid-decode-free-fill-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-adaptive-envelope-cap wave-gov-b1-promotion-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-adaptive-envelope-budget-mib live-active-wave-free-fill-admissible?)
        (only-in :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
                 empirical-bayes-beta-lcb-bp
                 schmitt-core-admitted?)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-worker-fanout
                 actor-staging-copy-inner-stripes
                 actor-staging-direct-nocache-vm-map-free?
                 +actor-staging-nvme-stripe-bytes+
                 actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count host-process-current-pid)
        (only-in "./actor-staging-overlap.ss"
                 actor-staging-overlap-dispatch!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence overram-consistent-be-cap-budget-mib overram-calm-burst-upper-cap)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.) (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec) (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-moe-burst-normal active-headroom-moe-burst-warn)
        "device-program.ss" "wavefront-residency-algebra.ss" "expert-slab-hot-reload.ss" "lumi-nocache-slab.ss")

(export
  (struct-out pre-wired-transient-staging)
  pre-wired-transient-staging-create! pre-wired-transient-staging-close!
  pre-wired-transient-attach-ind! pre-wired-transient-sync-ind-unbind! pre-wired-transient-sync-ind-bind! pre-wired-transient-sync-ind-bind-u64!
  pre-wired-transient-try-ind! pre-wired-transient-try-ind-b1! pre-wired-transient-short-fpv-admissible? expert-slab-b1-safe-floor-q16
  pre-wired-transient-set-layer-strides! pre-wired-transient-layer-gu-stride pre-wired-transient-layer-dn-stride
  pre-wired-transient-resolve-layer-psos pre-wired-transient-set-base-core-cap!
  pre-wired-transient-set-scope-hooks!
  pre-wired-transient-arm-shift-boost! pre-wired-transient-clear-shift-armed! pre-wired-transient-reset-prefill-hist!
  pre-wired-transient-layer-live-hot pre-wired-transient-begin-wave! pre-wired-transient-plan-layer-wave!
  pre-wired-transient-stage-chunk! pre-wired-transient-mark-stage-submitted! pre-wired-transient-advise-next-layer! pre-wired-transient-collect-next-layer-advises!
  pre-wired-transient-snapshot-affinity pre-wired-transient-prewarm-affinity!
  pre-wired-transient-chunk-by-n pre-wired-transient-sort-freq-desc
  pre-wired-transient-build-8args pre-wired-transient-pack-grouped-tiles! pre-wired-transient-pack-batch-bks!
  pre-wired-transient-resolve-live-envelope pre-wired-transient-staging-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct pre-wired-transient-staging
  (prog
   (n-layers          : :fixnum)
   (n-experts         : :fixnum)
   (stage-cap         : :fixnum)
   (gu-stride         : :integer)
   (dn-stride         : :integer)
   (layer-gu-strides  : :vector)
   (layer-dn-strides  : :vector)
   (staging-mib       : :fixnum)
   (mmap-idx          : :fixnum)
   (stage-gu-buf      : :fixnum)
   (stage-dn-buf      : :fixnum)
   (promote-hyst      : :fixnum)
   (prefetch-k        : :fixnum)
   (last-stage-gpu-ep : :fixnum)
   (layer-live-hot    : :s32vector)  ;; exact count of occupied Tier-1 slots per layer
   (ghost-freq-vec    : :vector)     ;; per-layer `s32vector(E)` cold-miss frequency
   (decode-touch-vec  : :vector)     ;; Law 37 (`EG-1b`): per-layer `s32vector(E)` decode-warm flag (`1` = decode-touched)
   (wave-touch-cnt-vec : :vector)    ;; Law 38 (`HC-1c`): per-layer `s32vector(E)` distinct decode-wave touch count
   (wave-touch-ep-vec  : :vector)    ;; Law 38 (`HC-1c`): per-layer `s32vector(E)` last decode wave-seq seen
   (wave-seq          : :fixnum)     ;; monotonically increasing wave counter
   (wave-promotes     : :fixnum)     ;; replacement promotes used in current wave
   (base-core-cap     : :fixnum)     ;; protected Base-Core prefix `[0 .. base-core-cap - 1]`
   (shift-boost-waves : :fixnum)     ;; remaining post-shift responsive decode waves
   (shift-armed?      : :boolean)    ;; armed on cross-cluster shift for prefill->decode handoff
   (prefill-pending?  : :boolean)    ;; `#t` after prefill observes prompt experts, consumed at decode wave 0
   (prefill-hist-vec  : :vector)     ;; per-layer `s32vector(E)` prefill expert hit counts
   (stage-e2s         : :s32vector)  ;; scratch `E`-entry map `eid -> stage-slot | -1`
   ;; Telemetry
   (stage-copies      : :fixnum)
   (hot-core-fills    : :fixnum)
   (hot-core-promotes : :fixnum)
   (single-cold-evicts : :fixnum)
   (single-mw-waves   : :fixnum)
   (multi-mw-waves    : :fixnum)
   (madvise-prefetches : :fixnum)
   (aging-sweeps      : :fixnum)
   (prefill-shielded  : :fixnum)
   (hc-cap-bypassed   : :fixnum)
   (hc-affinity-advises : :fixnum)
   (handoff-fills     : :fixnum)
   (handoff-swaps     : :fixnum)
   (handoff-advises   : :fixnum)
   (stage-ring-hits   : :fixnum)
   (ring-slot-layer   : :s32vector)  ;; `SMH-1d`: cross-layer Tier-2 ring resident layer ID (`-1` empty)
   (ring-slot-eid     : :s32vector)  ;; `SMH-1d`: cross-layer Tier-2 ring resident expert ID (`-1` empty)
   (ring-slot-gpu-ep  : :s32vector)  ;; `SMH-1d`: per-slot GPU submission epoch for QSBR WAR safety
   (ring-slot-credits : :s32vector)  ;; bounded second-chance hit credits `[0 .. +staging-ring-max-credits+]`
   (ring-le2s         : :vector)     ;; `O(1)` reverse map `layer -> s32vector(E)` (`eid -> ring-slot | -1`)
   (ring-slot-inflight : :u8vector)  ;; `1` while background async `F_NOCACHE` lookahead DMA owns slot
   (pending-la-entries : :vector)    ;; bounded `4`-entry pending `#(slot layer eid tks n-tks)` descriptors
   (ring-clock-hand   : :fixnum)     ;; `SMH-1d`: clock replacement cursor in `[0 .. stage-cap - 1]`
   (ring-used-slots   : :s32vector)  ;; `SMH-1d`: slots touched in the pending staging call
   (ring-used-cnt     : :fixnum)     ;; `SMH-1d`: count of valid entries in `ring-used-slots`
   (advised-seen-u8   : :u8vector)
   (ind-table         : :t)
   (closed?           : :boolean) (evict-cold-mmap? : :boolean)
   (cold-dontneed?    : :boolean) (total-model-bytes : :integer)
   (scope-victim-eval-fn  : :t)      ;; `#f` or `(li sl eid is-prefill?) => fixnum` (`<0` forbidden)
   (scope-slot-mutated-fn : :t)      ;; `#f` or `(li sl old-eid new-eid is-prefill?) => void`
   (lumi-slab             : :t))     ;; `#f` or `lumi-nocache-slab` (fixed F_NOCACHE GPU Tier-1 pool)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-transient-staging)

(def (pre-wired-transient-staging-create!
       prog
       (gguf-path : :string)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (gu-stride : :integer)
       (dn-stride : :integer)
       (stage-cap : :fixnum := +be-default-staging-slots+))
  => pre-wired-transient-staging
  (let* ((sc   (fxmax 8 stage-cap))
         (mi   (gpu-prog-bind-mmap-handle! prog gguf-path))
         (gu-b (* sc gu-stride))
         (dn-b (* sc dn-stride))
         (sgu  (if (fx>= mi 0) (gpu-prog-alloc-raw-buf! prog gu-b 0) -1))
         (sdn  (if (and (fx>= mi 0) (fx>= sgu 0)) (gpu-prog-alloc-raw-buf! prog dn-b 0) -1))
         (smib (:- (pre-wired-pool-ceil-mib (+ gu-b dn-b)) :fixnum))
         (gfv  (make-vector n-layers #f))
         (dtv  (make-vector n-layers #f))
         (wtc  (make-vector n-layers #f))
         (wte  (make-vector n-layers #f))
         (phv  (make-vector n-layers #f))
         (rl2s (make-vector n-layers #f)))
    (when (or (fx< mi 0) (fx< sgu 0) (fx< sdn 0))
      (when (fx>= sgu 0) (gpu-prog-free-buf! prog sgu))
      (when (fx>= sdn 0) (gpu-prog-free-buf! prog sdn))
      (error "pre-wired-transient-staging-create!: failed to allocate pre-wired shared staging ring"
             mi sgu sdn gu-b dn-b))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (vector-set! gfv l (make-s32vector n-experts 0))
      (vector-set! dtv l (make-s32vector n-experts 0))
      (vector-set! wtc l (make-s32vector n-experts 0))
      (vector-set! wte l (make-s32vector n-experts -1))
      (vector-set! phv l (make-s32vector n-experts 0))
      (vector-set! rl2s l (make-s32vector n-experts -1)))
    (make-pre-wired-transient-staging
      prog n-layers n-experts sc gu-stride dn-stride
      (make-vector n-layers gu-stride) (make-vector n-layers dn-stride)
      smib mi sgu sdn
      +be-default-promote-hysteresis+ +be-default-corouter-prefetch-k+
      0 (make-s32vector n-layers 0) gfv dtv wtc wte 0 0 0 0 #f #f phv (make-s32vector n-experts -1)
      0 0 0 0 0 0 0 0 0 0 0 0 0 0
      0 (make-s32vector sc -1) (make-s32vector sc -1) (make-s32vector sc 0)
      (make-s32vector sc 0) rl2s (make-u8vector sc 0) (make-vector 4 #f) 0 (make-s32vector sc -1) 0
      (make-u8vector (fx* (fxmax 1 n-layers) (fxmax 1 n-experts)) 0) #f #f #f #f 0 #f #f #f)))

(def (pre-wired-transient-set-layer-strides! (stg : pre-wired-transient-staging) (li : :fixnum) (gu-st : :integer) (dn-st : :integer)) => :void
  (let ((gv (pre-wired-transient-staging-layer-gu-strides stg)) (dv (pre-wired-transient-staging-layer-dn-strides stg)))
    (when (and (fx>= li 0) (fx< li (vector-length gv))) (vector-set! gv li gu-st) (vector-set! dv li dn-st))) (void))
(def (pre-wired-transient-layer-gu-stride (stg : pre-wired-transient-staging) (li : :fixnum)) => :integer
  (let ((gv (pre-wired-transient-staging-layer-gu-strides stg)))
    (if (and (fx>= li 0) (fx< li (vector-length gv))) (vector-ref gv li) (pre-wired-transient-staging-gu-stride stg))))

(def (pre-wired-transient-layer-dn-stride (stg : pre-wired-transient-staging) (li : :fixnum)) => :integer
  (let ((dv (pre-wired-transient-staging-layer-dn-strides stg)))
    (if (and (fx>= li 0) (fx< li (vector-length dv))) (vector-ref dv li) (pre-wired-transient-staging-dn-stride stg))))

(def (pre-wired-transient-resolve-layer-psos prog (gu-type : :fixnum) (dn-type : :fixnum))
  (let ((gu-tag (case gu-type ((2) "q4_0") ((12) "q4_k") (else #f)))
        (dn-tag (case dn-type ((2) "q4_0") ((6) "q5_0") ((8) "q8_0") ((12) "q4_k") ((13) "q5_k") ((14) "q6_k") (else #f))))
    (if (not (and gu-tag dn-tag))
      (values -1 -1 -1 -1 -1 -1)
      (values
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_8slice_" gu-tag) -1 0 0 0 0)
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_" dn-tag) -1 0 0 0 0)
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_8slice_batch_" gu-tag) -1 0 0 0 0)
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_batch_" dn-tag) -1 0 0 0 0)
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_gu_8slice_grouped_" gu-tag) -1 0 0 0 0)
        (gpu-prog-resolve-pso! prog 1 (string-append "mg_moe_down_8slice_grouped_" dn-tag) -1 0 0 0 0)))))

(def (pre-wired-transient-staging-close! (stg : pre-wired-transient-staging)) => :void
  (when (and (pre-wired-transient-staging? stg)
             (not (pre-wired-transient-staging-closed? stg)))
    (set! (pre-wired-transient-staging-closed? stg) #t)
    (let ((prog (pre-wired-transient-staging-prog stg))
          (pla  (pre-wired-transient-staging-pending-la-entries stg))
          (rinf (pre-wired-transient-staging-ring-slot-inflight stg)))
      (when prog
        (do ((j 0 (fx+ j 1))) ((fx>= j (vector-length pla)))
          (let ((ent (vector-ref pla j)))
            (when (vector? ent)
              (gpu-prog-await-async-io-tickets! prog (vector-ref ent 3) (vector-ref ent 4))
              (u8vector-set! rinf (vector-ref ent 0) 0)
              (vector-set! pla j #f))))
        (let ((lslab (pre-wired-transient-staging-lumi-slab stg)))
          (when (lumi-nocache-slab? lslab)
            (lumi-nocache-slab-close! lslab)
            (set! (pre-wired-transient-staging-lumi-slab stg) #f)))
        (let ((ind (pre-wired-transient-staging-ind-table stg)))
          (when ind
            (expert-slab-ind-close! ind prog)
            (set! (pre-wired-transient-staging-ind-table stg) #f)))
        (when (fx>= (pre-wired-transient-staging-stage-gu-buf stg) 0)
          (gpu-prog-free-buf! prog (pre-wired-transient-staging-stage-gu-buf stg))
          (set! (pre-wired-transient-staging-stage-gu-buf stg) -1))
        (when (fx>= (pre-wired-transient-staging-stage-dn-buf stg) 0)
          (gpu-prog-free-buf! prog (pre-wired-transient-staging-stage-dn-buf stg))
          (set! (pre-wired-transient-staging-stage-dn-buf stg) -1)))))
  (void))

(def (pre-wired-transient-set-base-core-cap!
       (stg : pre-wired-transient-staging) (bcap : :fixnum)) => :void
  (set! (pre-wired-transient-staging-base-core-cap stg) (fxmax 0 bcap))
  (void))

(def (pre-wired-transient-reset-prefill-hist! (stg : pre-wired-transient-staging)) => :void
  (let ((nl  (pre-wired-transient-staging-n-layers stg))
        (E   (pre-wired-transient-staging-n-experts stg))
        (phv (pre-wired-transient-staging-prefill-hist-vec stg)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((v (:- (vector-ref phv l) :s32vector)))
        (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! v e 0))))
    (set! (pre-wired-transient-staging-prefill-pending? stg) #f))
  (void))

(def (pre-wired-transient-arm-shift-boost!
       (stg : pre-wired-transient-staging) (boost-waves : :fixnum)) => :void
  (let ((nl  (pre-wired-transient-staging-n-layers stg))
        (E   (pre-wired-transient-staging-n-experts stg))
        (gfv (pre-wired-transient-staging-ghost-freq-vec stg))
        (wtc (pre-wired-transient-staging-wave-touch-cnt-vec stg)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((gv (:- (vector-ref gfv l) :s32vector))
            (wv (:- (vector-ref wtc l) :s32vector)))
        (do ((e 0 (fx+ e 1))) ((fx>= e E))
          (let ((g (s32vector-ref gv e)))
            (when (fx> g 0) (s32vector-set! gv e (fxarithmetic-shift-right g 2))))
          (when (fx> (s32vector-ref wv e) 0) (s32vector-set! wv e 0)))))
    (pre-wired-transient-reset-prefill-hist! stg)
    (set! (pre-wired-transient-staging-shift-boost-waves stg) (fxmax 0 (fxmin 64 boost-waves)))
    (set! (pre-wired-transient-staging-shift-armed? stg) #t))
  (void))

(def (pre-wired-transient-clear-shift-armed! (stg : pre-wired-transient-staging)) => :void
  (set! (pre-wired-transient-staging-shift-armed? stg) #f)
  (void))

(def (pre-wired-transient-set-scope-hooks! (stg : pre-wired-transient-staging)
                                           victim-eval-fn slot-mutated-fn) => :void
  (set! (pre-wired-transient-staging-scope-victim-eval-fn stg) victim-eval-fn)
  (set! (pre-wired-transient-staging-scope-slot-mutated-fn stg) slot-mutated-fn)
  (void))

(def (pre-wired-transient-layer-live-hot (stg : pre-wired-transient-staging) (li : :fixnum)) => :fixnum
  (let ((v (pre-wired-transient-staging-layer-live-hot stg)))
    (if (and (fx>= li 0) (fx< li (s32vector-length v)))
      (s32vector-ref v li)
      0)))

;; Start a new wave epoch for distinct-wave tracking & rate-capped IOMMU promotes (`<= 4`),
;; and periodically refresh dynamic pressure-gated `cold-dontneed?` every 16 waves so any
;; live OS memory pressure or swapout immediately engages `MADV_DONTNEED`.
(def (pre-wired-transient-begin-wave! (stg : pre-wired-transient-staging)) => :void
  (let ((wseq (fx+ (pre-wired-transient-staging-wave-seq stg) 1)))
    (set! (pre-wired-transient-staging-wave-seq stg) wseq)
    (set! (pre-wired-transient-staging-wave-promotes stg) 0)
    (when (and (not (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg)))
               (pre-wired-transient-staging-evict-cold-mmap? stg)
               (> (pre-wired-transient-staging-total-model-bytes stg) 0)
               (fx= (fxand wseq 15) 0))
      (set! (pre-wired-transient-staging-cold-dontneed? stg)
        (ect-moe-cold-mmap-dontneed-required?
          (pre-wired-transient-staging-total-model-bytes stg) 2048))))
  (void))

;; Find the coldest unpinned, GPU-quiesced Tier-1 slot in `slots` (or `-1` if none).
;; Law 37 (`EG-1b`): When `is-prefill?` is `#t`, skips ALL decode-touched Tier-1 slots
;; so prefill NEVER evicts decode-warm Hot-Core experts!
(def (%find-coldest-quiesced-slot
       (li : :fixnum)
       (n-layers : :fixnum)
       (slots : :vector)
       (dtv-l : :s32vector)
       (phv-l : :s32vector)
       (cur-tick : :fixnum)
       (is-prefill? : :boolean)
       (base-cap : :fixnum)
       (cap : :fixnum)
       (wave-ep : :fixnum)
       (comp-ep : :fixnum)
       (reserved : :list)
       vfn)
  (let ((tick-div (fxmax 1 (fx* cap (fxmax 1 n-layers)))))
    (let lp ((s (fxmax 0 (fxmin base-cap cap))) (best -1) (bp 999999) (bf 999999) (bt 0))
      (if (fx>= s cap)
        (values best bf)
        (if (memv s reserved)
          (lp (fx+ s 1) best bp bf bt)
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (e  (pre-wired-pool-slot-expert-id sl)))
            (cond
              ((fx< e 0) (lp (fx+ s 1) best bp bf bt))
              ((and is-prefill? (not (fx= (s32vector-ref dtv-l e) 0)))
               (lp (fx+ s 1) best bp bf bt))
              ((fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
               (lp (fx+ s 1) best bp bf bt))
              ((fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep)
               (lp (fx+ s 1) best bp bf bt))
              (else
               (let* ((f  (pre-wired-pool-slot-freq sl))
                      (t  (pre-wired-pool-slot-last-used-tick sl))
                      (vp (if vfn
                            (:- (vfn li s e is-prefill?) :fixnum)
                            (if is-prefill?
                              0
                              ;; Zero-tensor Empirical-Bayes Beta-LCB + Schmitt Core + S2a Consensus:
                              ;;   0 = Halo (evict first!), 1 = single-source Core, 2 = S2a Consensus Core!
                              (let* ((ph     (s32vector-ref phv-l e))
                                     (dt     (s32vector-ref dtv-l e))
                                     (a0     (fxmin 4 (fxmax 1 ph)))
                                     (misses (fxmin 256 (fxquotient (fxmax 0 (fx- cur-tick t)) tick-div)))
                                     (lcb    (empirical-bayes-beta-lcb-bp a0 1 f misses 256))
                                     (core?  (schmitt-core-admitted? #t lcb 5000 3500))
                                     (cons?  (and core? (fx> ph 0) (fx> dt 0)))
                                     (stratum (cond (cons? 2) (core? 1) (else 0))))
                                (fx+ (fx* stratum 10001) lcb))))))
                 (if (fx< vp 0)
                   (lp (fx+ s 1) best bp bf bt)
                   (if (or (fx< best 0)
                           (fx< vp bp)
                           (and (fx= vp bp)
                                (or (fx< f bf) (and (fx= f bf) (fx< t bt)))))
                     (lp (fx+ s 1) s vp f t)
                     (lp (fx+ s 1) best bp bf bt))))))))))))

;; Law 37 (`EG-1b`): Monotonic rank-preserving aging sweep (`freq >>= 1`, floor `1`).
(def (%age-layer-slots! (stg : pre-wired-transient-staging) (slots : :vector) (cap : :fixnum)) => :void
  (do ((s 0 (fx+ s 1))) ((fx>= s cap))
    (let ((sl (:- (vector-ref slots s) pre-wired-pool-slot)))
      (when (fx>= (pre-wired-pool-slot-expert-id sl) 0)
        (set! (pre-wired-pool-slot-freq sl)
          (eg-age-slot-freq (pre-wired-pool-slot-freq sl))))))
  (set! (pre-wired-transient-staging-aging-sweeps stg)
    (fx+ (pre-wired-transient-staging-aging-sweeps stg) 1))
  (void))

;; Prefer empty dynamic `[start-s .. cap-1]` first; fallback to strictly unoccupied `[0 .. start-s-1]`.
(def (%find-free-slot (slots : :vector) (start-s : :fixnum) (cap : :fixnum) (reserved : :list)) => :fixnum
  (let ((st (fxmax 0 (fxmin start-s cap))))
    (let lp ((s st))
      (cond ((fx< s cap) (if (and (not (memv s reserved)) (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0)) s (lp (fx+ s 1))))
            (else (let lp0 ((s0 0)) (cond ((fx>= s0 st) -1) ((and (not (memv s0 reserved)) (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s0) pre-wired-pool-slot)) 0)) s0) (else (lp0 (fx+ s0 1))))))))))

;; Plan a layer's active experts across Tier-1 Pinned Hot-Core & Tier-2 Shared Transient Staging (`BE-1b`):
;;   - Pass 1: Pin ALL Tier-1 hits (`O(1)` per expert), bump freq & `hot-hits`.
;;   - Pass 2: For each cold miss `e` (ordered descending by wave frequency so highest-value
;;             experts fill free Hot-Core slots first!):
;;       * `'fill-free-hot-core`: bind ONCE into an empty Tier-1 slot (`0` evictions!).
;;       * `'promote-hot-core`:   rarely promote ONLY when `ghost-freq[e] >= coldest-freq + hyst`
;;                                AND `coldest.last-gpu-epoch <= completed-epoch`!
;;       * `'stage-transient-bypass`: keep Tier-1 UNTOUCHED (`0` eviction, `0` `bit-62` IOMMU churn!)
;;                                and return `e` in `transient-eids` for Tier-2 staging!
;; Returns `(values resident-eids transient-eids bind-plans unbind-slots)` where:
;;   - `resident-eids`: experts resident in Tier-1 after Pass 2 (hits + fills + promotes),
;;   - `transient-eids`: cold experts to stream through Tier-2 pre-wired staging ring,
;;   - `bind-plans`: `((eid . slot) ...)` needing one-time zero-copy `bit-62` bind,
;;   - `unbind-slots`: `(slot ...)` displaced by rare hysteresis promotion (needing `bit-61` unbind first).
(def (pre-wired-transient-plan-layer-wave!
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (ordered-eids : :list)
       (wave-ep : :fixnum)
       (freq-alist : :t := #f)
       batch:       (batch : :fixnum := 1)
       is-prefill?: (is-prefill? : :boolean := #f)
       fused-spine?: (fused-spine? : :boolean := #f)
       defer-evict-to-quiescent?: (defer-evict-to-quiescent? : :boolean := #f))
  (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (cap    (vector-length slots))
         (comp   (pre-wired-pool-state-completed-epoch pool))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (gfreq  (:- (vector-ref (pre-wired-transient-staging-ghost-freq-vec stg) li) :s32vector))
         (dtv-l  (:- (vector-ref (pre-wired-transient-staging-decode-touch-vec stg) li) :s32vector))
         (wtc-l  (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
         (wte-l  (:- (vector-ref (pre-wired-transient-staging-wave-touch-ep-vec stg) li) :s32vector))
         (phv-l  (:- (vector-ref (pre-wired-transient-staging-prefill-hist-vec stg) li) :s32vector))
         (wseq   (pre-wired-transient-staging-wave-seq stg))
         (bcap   (fxmax 0 (fxmin (pre-wired-transient-staging-base-core-cap stg) cap)))
         (pf?    (and (not fused-spine?) (or is-prefill? (fx> batch 16))))
         (sbw    (pre-wired-transient-staging-shift-boost-waves stg))
         (boost? (and (not pf?) (fx> sbw 0)))
         (hyst   (cond
                   (boost? +default-shift-promote-hyst+)
                   ((and (not pf?) (fx= batch 1))
                    (fxmax +hc-min-promotion-hyst+
                           (:- (.@ WaveExecutionGovernorSpec. decode-hot-core-min-hyst) :fixnum)))
                   (else
                    (fxmax (pre-wired-transient-staging-promote-hyst stg)
                           (fxmax +hc-min-promotion-hyst+ (fx+ +eg-decode-freq-boost+ 2))))))
         (max-wp (if boost? +default-shift-wave-promotes+ +hc-max-promotes-per-wave+))
         (need-age? #f)
         (res-e  '())
         (miss-e '()))
    (when pf? (set! (pre-wired-transient-staging-prefill-pending? stg) #t))
    (when (and boost? (fx= li 0))
      (set! (pre-wired-transient-staging-shift-boost-waves stg) (fx- sbw 1)))
    ;; Pass 1: Pin ALL Tier-1 hits first (decode boost vs capped prefill freq; record prompt histogram).
    (for-each
      (lambda (e)
        (let ((raw-c (if (pair? freq-alist)
                       (let ((pr (assv e freq-alist))) (if pr (fxmax 1 (cdr pr)) 1))
                       1))
              (s (s32vector-ref e2s e)))
          (when pf?
            (s32vector-set! phv-l e (fxmin 65535 (fx+ (s32vector-ref phv-l e) raw-c))))
          (if (fx>= s 0)
            (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                   (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                   (inc (eg-wave-freq-increment pf? batch raw-c))
                   (nf  (fxmin +eg-slot-freq-cap+ (fx+ (pre-wired-pool-slot-freq sl) inc))))
              (set! (pre-wired-pool-state-tick-counter pool) tk)
              (set! (pre-wired-pool-state-hits pool) (fx+ (pre-wired-pool-state-hits pool) 1))
              (set! (pre-wired-pool-state-hot-hits pool) (fx+ (pre-wired-pool-state-hot-hits pool) 1))
              (set! (pre-wired-pool-slot-freq sl) nf)
              (set! (pre-wired-pool-slot-last-used-tick sl) tk)
              (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
              (unless pf? (s32vector-set! dtv-l e 1))
              (when (fx>= nf +eg-slot-aging-threshold+) (set! need-age? #t))
              (set! res-e (cons e res-e)))
            (begin
              (set! (pre-wired-pool-state-misses pool) (fx+ (pre-wired-pool-state-misses pool) 1))
              (set! miss-e (cons e miss-e))))))
      ordered-eids)
    (when need-age? (%age-layer-slots! stg slots cap))
    ;; Pass 2: Classify cold misses via `BE-1b` + `EG-1b` + Law 38 (`HC-1c`) Zero-Thrash Rate-Capped Gate!
    (let ((bind-plans '())
          (unbind-sl  '())
          (trans-e    '())
          (reserved   '())
          (layer-prom 0) (layer-fills 0)
          (live-n     (s32vector-ref live-v li))
          (vfn        (pre-wired-transient-staging-scope-victim-eval-fn stg))
          (mfn        (pre-wired-transient-staging-scope-slot-mutated-fn stg)))
      (for-each
        (lambda (e)
          (let* ((raw-c (if (pair? freq-alist)
                          (let ((pr (assv e freq-alist))) (if pr (fxmax 1 (cdr pr)) 1))
                          1))
                 (inc   (eg-wave-freq-increment pf? batch raw-c))
                 (gf    (fxmin +eg-slot-freq-cap+ (fx+ (s32vector-ref gfreq e) inc)))
                 (_wtc  (begin
                          (s32vector-set! gfreq e gf)
                          (when (and (not pf?) (not (fx= (s32vector-ref wte-l e) wseq)))
                            (s32vector-set! wte-l e wseq)
                            (s32vector-set! wtc-l e (fxmin 255 (fx+ (s32vector-ref wtc-l e) 1))))))
                 (free-s (if (if pf?
                               (ect-moe-prefill-active-free-fill-ok? #t raw-c live-n cap layer-fills (pre-wired-transient-staging-evict-cold-mmap? stg))
                               (and (slab-mid-decode-free-fill-admissible? defer-evict-to-quiescent? #f live-n cap (s32vector-ref wtc-l e))
                                    (ect-moe-active-wave-free-fill-ok? #f live-n cap layer-fills)))
                           (%find-free-slot slots bcap cap reserved) -1)))
            (if (fx>= free-s 0)
              ;; `'fill-free-hot-core`: zero evictions!
              (let* ((sl (:- (vector-ref slots free-s) pre-wired-pool-slot))
                     (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                (set! (pre-wired-pool-state-tick-counter pool) tk)
                (set! (pre-wired-pool-slot-expert-id sl) e)
                (set! (pre-wired-pool-slot-freq sl) (fxmax 4 gf))
                (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
                (set! (pre-wired-pool-slot-hot? sl) #t)
                (unless pf? (s32vector-set! dtv-l e 1))
                (s32vector-set! e2s e free-s)
                (s32vector-set! gfreq e 0)
                (set! layer-fills (fx+ layer-fills 1)) (set! live-n (fx+ live-n 1))
                (s32vector-set! live-v li live-n)
                (s32vector-set! hcnts li live-n)
                (set! (pre-wired-transient-staging-hot-core-fills stg)
                  (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
                (when mfn (mfn li free-s -1 e pf?))
                (set! reserved (cons free-s reserved))
                (set! bind-plans (cons (cons e free-s) bind-plans))
                (set! res-e (cons e res-e)))
              ;; Tier-1 full: rate-capped + multi-wave persistence gate with Base-Core protection.
              (let-values (((vic vf) (%find-coldest-quiesced-slot
                                       li (pre-wired-transient-staging-n-layers stg)
                                       slots dtv-l phv-l (pre-wired-pool-state-tick-counter pool)
                                       pf? bcap cap wave-ep comp reserved vfn)))
                (let* ((vic-sl  (and (fx>= vic 0) (:- (vector-ref slots vic) pre-wired-pool-slot)))
                       (vic-e   (if vic-sl (pre-wired-pool-slot-expert-id vic-sl) -1))
                       (vic-dt? (and (fx>= vic-e 0) (not (fx= (s32vector-ref dtv-l vic-e) 0))))
                       (dwaves  (s32vector-ref wtc-l e))
                       (hc-act  (cond
                                  ((or defer-evict-to-quiescent? (not vic-sl)) 'stage-transient-bypass)
                                  ((and boost?
                                        (wave-gov-b1-promotion-admissible?
                                          pf? batch (pre-wired-transient-staging-wave-promotes stg) dwaves
                                          (:- (.@ WaveExecutionGovernorSpec. b1-max-promotes-per-wave) :fixnum)
                                          (:- (.@ WaveExecutionGovernorSpec. b1-promote-min-dwaves) :fixnum)))
                                   (if (online-shift-promote-admissible?
                                         pf? vic bcap cap layer-prom 1
                                         (pre-wired-transient-staging-wave-promotes stg) max-wp
                                         dwaves +hc-min-persist-decode-waves+ gf vf hyst
                                         (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp
                                         (pre-wired-pool-slot-pinned-wave-epoch vic-sl) wave-ep)
                                     'promote-replace 'stage-transient-bypass))
                                  ((and (not boost?)
                                        (wave-gov-b1-promotion-admissible?
                                          pf? batch (pre-wired-transient-staging-wave-promotes stg) dwaves
                                          (:- (.@ WaveExecutionGovernorSpec. b1-max-promotes-per-wave) :fixnum)
                                          (:- (.@ WaveExecutionGovernorSpec. b1-promote-min-dwaves) :fixnum))
                                        (eg-decode-priority-can-promote?
                                          pf? batch vic-dt? gf vf hyst
                                          (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp #f))
                                   (hc-decide-cold-expert-action
                                     pf? batch #f layer-prom (pre-wired-transient-staging-wave-promotes stg)
                                     dwaves gf vf hyst (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp))
                                  (else 'stage-transient-bypass))))
                  (when (and pf? (fx< vic 0))
                    (set! (pre-wired-transient-staging-prefill-shielded stg)
                      (fx+ (pre-wired-transient-staging-prefill-shielded stg) 1)))
                  (if (eq? hc-act 'promote-replace)
                    (let* ((sl    (:- vic-sl pre-wired-pool-slot))
                           (old-e (pre-wired-pool-slot-expert-id sl))
                           (ogpu  (pre-wired-pool-slot-last-gpu-epoch sl))
                           (tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                      (set! (pre-wired-pool-state-tick-counter pool) tk)
                      (when (fx> ogpu (pre-wired-pool-state-max-copied-slot-gpu-epoch pool))
                        (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch pool) ogpu))
                      (when (fx>= old-e 0)
                        (s32vector-set! e2s old-e -1)
                        (set! (pre-wired-pool-state-evictions pool)
                          (fx+ (pre-wired-pool-state-evictions pool) 1)))
                      (set! (pre-wired-pool-slot-expert-id sl) e)
                      (set! (pre-wired-pool-slot-freq sl) (fxmax 2 gf))
                      (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                      (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
                      (set! (pre-wired-pool-slot-hot? sl) #t)
                      (unless pf? (s32vector-set! dtv-l e 1))
                      (s32vector-set! e2s e vic)
                      (s32vector-set! gfreq e 0)
                      (s32vector-set! wtc-l e 0)
                      (set! layer-prom (fx+ layer-prom 1))
                      (set! (pre-wired-transient-staging-wave-promotes stg)
                        (fx+ (pre-wired-transient-staging-wave-promotes stg) 1))
                      (set! (pre-wired-transient-staging-hot-core-promotes stg)
                        (fx+ (pre-wired-transient-staging-hot-core-promotes stg) 1))
                      (when mfn (mfn li vic old-e e pf?))
                      (set! reserved (cons vic reserved))
                      (set! unbind-sl (cons vic unbind-sl))
                      (set! bind-plans (cons (cons e vic) bind-plans))
                      (set! res-e (cons e res-e)))
                    (begin
                      (unless pf?
                        (set! (pre-wired-transient-staging-hc-cap-bypassed stg)
                          (fx+ (pre-wired-transient-staging-hc-cap-bypassed stg) 1)))
                      (set! trans-e (cons e trans-e)))))))))
        (reverse miss-e))
      (values (reverse res-e) (reverse trans-e) (reverse bind-plans) (reverse unbind-sl)))))

;; Stage `<= stage-cap` transient cold experts into the pre-wired shared staging slab
;; via SRFI-230 N:M Multicore Actor disjoint-slot fan-out (`ws-steal-pool`) when
;; `chunk-len >= 2` and 0-overhead inline fast path when `chunk-len <= 1`
;; (`BE-1b` + 3-domain QSBR WAR-race-free guard!).
;; Populates and returns `stage-e2s` (`eid -> 0..stage-cap-1 | -1`).
(def (pre-wired-transient-stage-chunk!
       (stg : pre-wired-transient-staging)
       (gu-base-off : :integer)
       (dn-base-off : :integer)
       (chunk-eids : :list)
       (completed-epoch : :fixnum)
       layer-idx: (layer-idx : :fixnum := -1)) => :s32vector
  (let* ((prog (pre-wired-transient-staging-prog stg))
         (mi   (pre-wired-transient-staging-mmap-idx stg))
         (sgu  (pre-wired-transient-staging-stage-gu-buf stg))
         (sdn  (pre-wired-transient-staging-stage-dn-buf stg))
         (gs   (pre-wired-transient-staging-gu-stride stg))
         (ds   (pre-wired-transient-staging-dn-stride stg))
         (fgs  (if (fx>= layer-idx 0) (pre-wired-transient-layer-gu-stride stg layer-idx) gs))
         (fds  (if (fx>= layer-idx 0) (pre-wired-transient-layer-dn-stride stg layer-idx) ds))
         (sc   (pre-wired-transient-staging-stage-cap stg))
         (E    (pre-wired-transient-staging-n-experts stg))
         (e2s  (pre-wired-transient-staging-stage-e2s stg))
         (cnt  (length chunk-eids)))
    (unless (belady-staging-write-safe?
              cnt sc (pre-wired-transient-staging-last-stage-gpu-ep stg) completed-epoch)
      (error "pre-wired-transient-stage-chunk!: BE-1b staging WAR race or overflow"
             cnt sc (pre-wired-transient-staging-last-stage-gpu-ep stg) completed-epoch))
    (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! e2s e -1))
    (when (fx> cnt 0)
      (let* ((ev?     (or (fx> cnt 8) (pre-wired-transient-staging-cold-dontneed? stg)))
             (direct? (actor-staging-direct-nocache-vm-map-free? ev? #t))
             (eids    (make-vector cnt 0))
             (procs   (fxmax 1 (host-os-port-processor-count)))
             (stripes (actor-staging-copy-inner-stripes (max fgs fds)))
             (eff-w   (actor-staging-worker-fanout cnt procs stripes ev?)))
        (let fill ((xs chunk-eids) (s 0))
          (when (pair? xs)
            (let ((e (:- (car xs) :fixnum)))
              (vector-set! eids s e)
              (s32vector-set! e2s e s)
              (fill (cdr xs) (fx+ s 1)))))
        (if direct?
          ;; True N:M non-blocking async Direct `F_NOCACHE` sub-stripe staging:
          ;; issues `N = cnt * (ng + nd)` independent async DMA reads unbounded by SMP
          ;; carrier count `M`, ZERO global `dispatch-mu`, ZERO SMP carrier pinning!
          (let* ((st-sz  +actor-staging-nvme-stripe-bytes+)
                 (ng     (actor-staging-stripe-count fgs st-sz))
                 (nd     (actor-staging-stripe-count fds st-sz))
                 (max-io (fx* cnt (fx+ ng nd)))
                 (tks    (make-s32vector (fxmax 1 max-io) -1))
                 (n-tks  0))
            (do ((s 0 (fx+ s 1))) ((fx>= s cnt))
              (let ((e (:- (vector-ref eids s) :fixnum)))
                (set! n-tks
                  (gpu-prog-copy-mmap-stripes-async!
                    prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs tks n-tks st-sz))
                (set! n-tks
                  (gpu-prog-copy-mmap-stripes-async!
                    prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds tks n-tks st-sz))))
            (when (fx> n-tks 0)
              (let ((arc (gpu-prog-await-async-io-tickets! prog tks n-tks)))
                (when (not (fx= arc 0))
                  (error "pre-wired-transient-stage-chunk!: async direct staging failed"
                         layer-idx n-tks arc)))))
          (let ((stage-slot!
                 (lambda (s)
                   (let* ((e   (:- (vector-ref eids s) :fixnum))
                          (rc1 (gpu-prog-copy-mmap-to-buf! prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs ev?))
                          (rc2 (gpu-prog-copy-mmap-to-buf! prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds ev?)))
                     (when (or (not (fx= rc1 0)) (not (fx= rc2 0)))
                       (error "pre-wired-transient-stage-chunk!: mmap-to-buf staging copy failed" e s rc1 rc2))))))
            (actor-staging-overlap-dispatch!
              #f cnt
              (lambda (_tid _scratch lo hi)
                (let lp ((s lo)) (when (fx< s hi) (stage-slot! s) (lp (fx+ s 1)))))
              ev?
              eff-workers: eff-w)))
        (let ((rl (pre-wired-transient-staging-ring-slot-layer stg))
              (re (pre-wired-transient-staging-ring-slot-eid stg))
              (rc (pre-wired-transient-staging-ring-slot-credits stg))
              (rl2 (pre-wired-transient-staging-ring-le2s stg))
              (ru (pre-wired-transient-staging-ring-used-slots stg)))
          (do ((s 0 (fx+ s 1))) ((fx>= s cnt))
            (let ((ol (s32vector-ref rl s)) (oe (s32vector-ref re s)))
              (when (and (fx>= ol 0) (fx< ol (vector-length rl2)) (fx>= oe 0))
                (let ((ov (:- (vector-ref rl2 ol) :s32vector)))
                  (when (and (fx< oe (s32vector-length ov)) (fx= (s32vector-ref ov oe) s))
                    (s32vector-set! ov oe -1)))))
            (s32vector-set! rl s -1)
            (s32vector-set! re s -1)
            (s32vector-set! rc s 0)
            (s32vector-set! ru s s))
          (set! (pre-wired-transient-staging-ring-used-cnt stg) cnt))
        (set! (pre-wired-transient-staging-stage-copies stg)
          (fx+ (pre-wired-transient-staging-stage-copies stg) cnt))))
    e2s))

(def (pre-wired-transient-mark-stage-submitted!
       (stg : pre-wired-transient-staging)
       (submit-ep : :fixnum)) => :void
  (when (fx> submit-ep (pre-wired-transient-staging-last-stage-gpu-ep stg))
    (set! (pre-wired-transient-staging-last-stage-gpu-ep stg) submit-ep))
  (let ((ucnt (pre-wired-transient-staging-ring-used-cnt stg)))
    (when (fx> ucnt 0)
      (let ((us (pre-wired-transient-staging-ring-used-slots stg))
            (ep (pre-wired-transient-staging-ring-slot-gpu-ep stg)))
        (do ((i 0 (fx+ i 1))) ((fx>= i ucnt))
          (let ((s (s32vector-ref us i)))
            (when (and (fx>= s 0) (fx< s (s32vector-length ep))
                       (fx> submit-ep (s32vector-ref ep s)))
              (s32vector-set! ep s submit-ep)))))
      (set! (pre-wired-transient-staging-ring-used-cnt stg) 0)))
  (void))

;; Non-blocking `BE-1e` `L -> L+1` bounded `MADV_WILLNEED` pre-advisor (`<= prefetch-k`, `0` evictions!).
(def (pre-wired-transient-advise-next-layer!
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (top1-eid : :fixnum)
       (next-gu-path : :string)
       (next-gu-base : :integer)
       (next-dn-path : :string)
       (next-dn-base : :integer)
       (extra-advise-fn #f)) => :fixnum
  (let* ((prog (pre-wired-transient-staging-prog stg))
         (pk   (pre-wired-transient-staging-prefetch-k stg))
         (nli  (fx+ li 1))
         (gs   (pre-wired-transient-layer-gu-stride stg nli))
         (ds   (pre-wired-transient-layer-dn-stride stg nli))
         (preds (if (and (fx>= top1-eid 0) (fx< nli (pre-wired-transient-staging-n-layers stg)))
                  (pre-wired-pool-corouter-predict pool li top1-eid)
                  '())))
    (let ((seen (pre-wired-transient-staging-advised-seen-u8 stg))
          (E    (pre-wired-transient-staging-n-experts stg)))
      (let lp ((xs preds) (issued 0))
        (if (or (null? xs) (fx>= issued pk))
          issued
          (let* ((e   (:- (car xs) :fixnum))
                 (idx (fx+ (fx* nli E) e)))
            (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                    (and (fx>= idx 0) (fx< idx (u8vector-length seen))
                         (not (fx= (u8vector-ref seen idx) 0))))
              (lp (cdr xs) issued)
              (begin
                (when (and (fx>= idx 0) (fx< idx (u8vector-length seen)))
                  (u8vector-set! seen idx 1))
                (gpu-prog-advise-file-range! prog next-gu-path (+ next-gu-base (* e gs)) gs)
                (gpu-prog-advise-file-range! prog next-dn-path (+ next-dn-base (* e ds)) ds)
                (when extra-advise-fn (extra-advise-fn nli e))
                (set! (pre-wired-transient-staging-madvise-prefetches stg)
                  (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
                (lp (cdr xs) (fx+ issued 1))))))))))

;; Pure single-threaded collector returning an immutable list of `(path off len)`
;; tuples for `L -> L+1` `MADV_WILLNEED` so a single-writer green-thread VM-map
;; Actor can execute the kernel advises 100% off the main thread with ZERO shared
;; mutable Scheme state (`pool`/`stg`/`advised-seen-u8`) and ZERO `d->lock` contention!
(def (pre-wired-transient-collect-next-layer-advises!
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (top1-eid : :fixnum)
       (next-gu-path : :string)
       (next-gu-base : :integer)
       (next-dn-path : :string)
       (next-dn-base : :integer)
       (next-up-path : :t := #f)
       (next-up-base : :integer := 0)
       (next-up-stride : :integer := 0)) => :list
  (let* ((pk    (pre-wired-transient-staging-prefetch-k stg))
         (nli   (fx+ li 1))
         (gs    (pre-wired-transient-layer-gu-stride stg nli))
         (ds    (pre-wired-transient-layer-dn-stride stg nli))
         (preds (if (and (fx>= top1-eid 0) (fx< nli (pre-wired-transient-staging-n-layers stg)))
                  (pre-wired-pool-corouter-predict pool li top1-eid)
                  '()))
         (seen  (pre-wired-transient-staging-advised-seen-u8 stg))
         (E     (pre-wired-transient-staging-n-experts stg))
         (has-up? (and (string? next-up-path) (fx> (string-length (:- next-up-path :string)) 0) (> next-up-stride 0))))
    (let lp ((xs preds) (issued 0) (acc '()))
      (if (or (null? xs) (fx>= issued pk))
        (reverse acc)
        (let* ((e   (:- (car xs) :fixnum))
               (idx (fx+ (fx* nli E) e)))
          (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                  (and (fx>= idx 0) (fx< idx (u8vector-length seen))
                       (not (fx= (u8vector-ref seen idx) 0))))
            (lp (cdr xs) issued acc)
            (begin
              (when (and (fx>= idx 0) (fx< idx (u8vector-length seen)))
                (u8vector-set! seen idx 1))
              (set! (pre-wired-transient-staging-madvise-prefetches stg)
                (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
              (let* ((a1 (cons (vector next-gu-path (+ next-gu-base (* e gs)) gs) acc))
                     (a2 (cons (vector next-dn-path (+ next-dn-base (* e ds)) ds) a1))
                     (a3 (if has-up?
                           (cons (vector (:- next-up-path :string) (+ next-up-base (* e next-up-stride)) next-up-stride) a2)
                           a2)))
                (lp (cdr xs) (fx+ issued 1) a3)))))))))

;; Law 38 (`HC-1d`): Capture compact Top-K decode-affinity expert signature per layer (`<= 8` / layer).
(def (pre-wired-transient-snapshot-affinity
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)) => :vector
  (let* ((nl  (pre-wired-transient-staging-n-layers stg))
         (E   (pre-wired-transient-staging-n-experts stg))
         (out (make-vector nl '())))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) out)
      (let* ((gfreq (:- (vector-ref (pre-wired-transient-staging-ghost-freq-vec stg) li) :s32vector))
             (wtc   (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
             (pairs '()))
        (do ((e 0 (fx+ e 1))) ((fx>= e E))
          (let ((w (fx+ (s32vector-ref gfreq e) (fx* 4 (s32vector-ref wtc e)))))
            (when (and (fx> w 0) (fx< (pre-wired-pool-lookup-slot pool li e) 0))
              (set! pairs (cons (cons e w) pairs)))))
        (let ((sorted (pre-wired-transient-sort-freq-desc pairs)))
          (vector-set! out li
            (hc-affinity-trim-topk (map car sorted) +hc-affinity-topk-per-layer+)))))))

;; Law 38 (`HC-1d`): Non-blocking early-layer page-cache pre-warming (`0 B` extra wired RAM, `ΔSwapouts = 0`!).
;; Bounded to early layers (`0..3`, `<= 2` experts/layer) so branch-switch mount stays `< 2 ms`,
;; while GPU-overlapped `L -> L+1` co-router pre-advises cover deeper layers asynchronously.
(def (pre-wired-transient-prewarm-affinity!
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)
       (gu-paths : :vector) (gu-bases : :vector)
       (dn-paths : :vector) (dn-bases : :vector)
       (affinity-vec : :vector)
       (extra-advise-fn #f)) => :fixnum
  (let* ((prog (pre-wired-transient-staging-prog stg))
         (nl   (fxmin 4 (fxmin (pre-wired-transient-staging-n-layers stg) (vector-length affinity-vec))))
         (tot  0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) tot)
      (let ((gp (:- (vector-ref gu-paths li) :string))
            (gb (:- (vector-ref gu-bases li) :integer))
            (dp (:- (vector-ref dn-paths li) :string))
            (db (:- (vector-ref dn-bases li) :integer))
            (gs (pre-wired-transient-layer-gu-stride stg li))
            (ds (pre-wired-transient-layer-dn-stride stg li)))
        (for-each
          (lambda (e)
            (when (fx< (pre-wired-pool-lookup-slot pool li e) 0)
              (gpu-prog-advise-file-range! prog gp (+ gb (* e gs)) gs)
              (gpu-prog-advise-file-range! prog dp (+ db (* e ds)) ds)
              (when extra-advise-fn (extra-advise-fn li e))
              (set! tot (fx+ tot 1))
              (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))))
          (hc-affinity-trim-topk (:- (vector-ref affinity-vec li) :list) 2))))))

(def (pre-wired-transient-chunk-by-n (xs : :list) (chunk-n : :fixnum)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      (reverse acc)
      (let take ((t r) (k 0) (cur '()))
        (if (or (null? t) (fx>= k chunk-n))
          (lp t (cons (reverse cur) acc))
          (take (cdr t) (fx+ k 1) (cons (car t) cur)))))))

(def (pre-wired-transient-sort-freq-desc (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((p (car r)) (ys acc))
            (if (or (null? ys)
                    (fx> (cdr p) (cdr (car ys)))
                    (and (fx= (cdr p) (cdr (car ys))) (fx<= (car p) (car (car ys)))))
              (cons p ys)
              (cons (car ys) (ins p (cdr ys)))))))))

;; Build the 8 expert buffer-arg entries `(0..7)` + `tail-args` for `pack-gpu-dispatch-256b!`,
;; seamlessly mixing Tier-1 `bit-62` weight slices & Tier-2 pre-wired staging offsets!
(def (pre-wired-transient-build-8args
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (li : :fixnum)
       (slot-wids : :s32vector)
       (stage-e2s : :t)
       (evec : :vector)
       (gu? : :boolean)
       (tail-args : :list)) => :list
  (let* ((en   (vector-length evec))
         (sbuf (if gu? (pre-wired-transient-staging-stage-gu-buf stg)
                       (pre-wired-transient-staging-stage-dn-buf stg)))
         (str  (if gu? (pre-wired-transient-staging-gu-stride stg)
                       (pre-wired-transient-staging-dn-stride stg)))
         (hdev (bitwise-ior +dev-buf-device+ sbuf)))
    (let lp ((j 7) (acc tail-args))
      (if (fx< j 0)
        acc
        (let* ((eid (vector-ref evec (if (fx< j en) j 0)))
               (t1s (pre-wired-pool-lookup-slot pool li eid))
               (arg (if (fx>= t1s 0)
                      (let ((lslab (pre-wired-transient-staging-lumi-slab stg)))
                        (if (lumi-nocache-slab? lslab)
                          (lumi-nocache-slab-tier1-arg
                            (:- lslab lumi-nocache-slab) li t1s (if gu? 'gu 'dn) j)
                          (list j (bitwise-ior +dev-buf-weight+ (s32vector-ref slot-wids t1s)))))
                      (let ((t2s (if (s32vector? stage-e2s) (s32vector-ref (:- stage-e2s :s32vector) eid) -1)))
                        (when (fx< t2s 0)
                          (error "pre-wired-transient-build-8args: expert absent from Tier-1 & Tier-2" li eid))
                        (list j hdev (* t2s str))))))
          (lp (fx- j 1) (cons arg acc)))))))

;; Law 37 (`EG-1a`): Pack disjoint expert-grouped tiles for ALL `<= 8`-expert groups in
;; ONE contiguous `u32vector` buffer `[bk_valid(0..pstr-1) | (meta_gi, bks_gi)...]`.
;; Returns `(values total-u32 group-tile-counts total-tiles)`.
(def (pre-wired-transient-pack-grouped-tiles!
       (groups : :list)
       (ids-u32 : :u32vector)
       (tot-p : :fixnum)
       (E : :fixnum)
       (pstr-u32 : :fixnum)
       (gmap : :s32vector)
       (buf-u32 : :u32vector)
       (clear-valid? : :boolean))
  (when clear-valid?
    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
      (u32vector-set! buf-u32 i 0)))
  (let lp ((gs groups) (gi 0) (nt-rev '()) (tot-t 0))
    (if (null? gs)
      (values (fx* (fx+ 1 (fx* 2 gi)) pstr-u32) (reverse nt-rev) tot-t)
      (let* ((m-base (fx* (fx+ 1 (fx* 2 gi)) pstr-u32))
             (b-base (fx+ m-base pstr-u32)))
        (let-values (((nt _em _mt)
                      (eg-build-group-tile-plan!
                        (car gs) ids-u32 tot-p E gmap
                        buf-u32 m-base buf-u32 b-base buf-u32)))
          (lp (cdr gs) (fx+ gi 1) (cons nt nt-rev) (fx+ tot-t nt)))))))

;; Unpacked `8slice_batch` packer (used when grouped PSOs are unavailable).
(def (pre-wired-transient-pack-batch-bks!
       (groups : :list) (ids-u32 : :u32vector) (tot-p : :fixnum) (E : :fixnum)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (bks : :u32vector)) => :void
  (let glp ((gs groups) (gi 0))
    (when (pair? gs)
      (let ((g-eids (car gs)) (base (fx* gi pstr-u32)))
        (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! gmap e 65535))
        (let slp ((es g-eids) (k 0))
          (when (pair? es) (s32vector-set! gmap (car es) k) (slp (cdr es) (fx+ k 1))))
        (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
          (let ((eid (u32vector-ref ids-u32 i)))
            (u32vector-set! bks (fx+ base i)
              (if (and (fx>= eid 0) (fx< eid E)) (s32vector-ref gmap eid) 65535))))
        (glp (cdr gs) (fx+ gi 1)))))
  (void))

;; Resolve live Belady-Safe UMA envelope `(values eff-cap eff-budget)` from
;; `host-os-detailed-memory-telemetry`, adding back the already-allocated session base
;; `(dkvmib + smib)` once so `fp-safe-envelope-cap` does not double-subtract it while
;; strictly honoring the 60% anti-swap headroom ceiling.
(def (pre-wired-transient-resolve-live-envelope
       (nl : :fixnum) (E : :fixnum) (K : :fixnum) (sbyte : :integer)
       (dkvmib : :fixnum) (smib : :fixnum) (um2a-fl : :fixnum) cap-ovr
       overlay-mib: (overlay-mib : :fixnum := 0))
  (let* ((tel    (host-os-detailed-memory-telemetry))
         (tram   (host-memory-telemetry-total-ram-mib tel))
         (press  (host-memory-telemetry-kernel-pressure-level tel))
         (swp    (host-memory-telemetry-swapout-pages-per-s tel))
         (cev?   (ect-moe-over-ram-cold-evict? nl E sbyte dkvmib))
         (dnc?   (actor-staging-direct-nocache-vm-map-free? cev? #t))
         (srss   (:- (quotient (max 0 (host-os-process-rss-bytes (host-process-current-pid))) 1048576) :fixnum))
         (sfoot  (fxmax srss (fx+ (fx+ dkvmib smib) (slab-direct-nocache-overlay-credit-mib overlay-mib (host-memory-telemetry-compressor-mib tel) (host-memory-telemetry-swap-used-mib tel) tram press swp dnc?))))
         (eavail (fxmin tram (fx+ (host-memory-telemetry-effective-avail-mib tel) (slab-direct-nocache-session-credit-mib (fx+ dkvmib smib) sfoot press swp dnc?))))
         (margin (let ((pct (fxquotient (fx* (fxmax 0 tram) 5) 100)))
                   (if (fx>= tram 12288) (fxmin 2048 (fxmax 512 pct)) pct)))
         (hcap   (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel))
         (ehcap  (slab-overram-safe-hcap-mib hcap cev?))
         (xres   (slab-calm-cbf-extra-reserve-mib (ect-moe-large-model-reserve-mib nl E sbyte tram dkvmib) press swp cev? dnc?))
         (sbud   (live-adaptive-envelope-budget-mib
                   tram eavail margin ehcap um2a-fl press swp
                   (:- (.@ ChatWaveConvergenceSpec. envelope-clean-share-pct) :fixnum)
                   (:- (.@ ChatWaveConvergenceSpec. envelope-warn-share-pct) :fixnum)
                   (fx+ (:- (.@ ChatWaveConvergenceSpec. envelope-os-safety-floor-mib) :fixnum) xres)
                   (:- (.@ ChatWaveConvergenceSpec. breaker-headroom-mib) :fixnum)))
         (be-bud (overram-consistent-be-cap-budget-mib sbud um2a-fl ehcap))
         (be-cap (let* ((bn (fxmax 4 (fxmin 32 (active-headroom-moe-burst-normal))))
                        (bw (fxmax 2 (fxmin bn (active-headroom-moe-burst-warn))))
                        (bm (cond ((or (fx>= press 2) (fx> swp 0)) 1) ((fx= press 1) bw) (else bn)))
                        (b0 (fx+ (fxmax 0 dkvmib) (fxmax 0 smib))))
                   (if (or (fx<= nl 0) (fx<= K 0) (<= sbyte 0) (fx>= K E) (fx<= be-bud b0)) 0
                     (let* ((npct (:- (.@ (current-epistemic-collapse-think-oopp-spec) near-ram-max-cap-pct) :fixnum))
                            (bcap (overram-calm-burst-upper-cap E K bm npct press swp))
                            (cl   (min bcap (quotient (* (fx- be-bud b0) 1048576) (* nl sbyte)))))
                       (if (< cl K) 0 (:- cl :fixnum))))))
         (irsc?  (and (not (fixnum? cap-ovr)) (ect-moe-inram-shared-chunk-ok? nl E sbyte (fx+ dkvmib smib) press swp)))
         (raw-c  (cond
                   ((fixnum? cap-ovr) (:- cap-ovr :fixnum))
                   (irsc? E)
                   ((fx> be-cap 0) be-cap)
                   (else (pre-wired-pool-adaptive-cap nl E K sbyte (fx+ dkvmib smib) (fxmax sbud um2a-fl)))))
         (eff-c  (if (or (fixnum? cap-ovr) irsc?) raw-c (ect-moe-over-ram-cap-clamp raw-c E K nl sbyte tram dkvmib)))
         (eff-b  (fxmax sbud (fxmax um2a-fl (belady-total-envelope-mib
                                              nl (if (or (fixnum? cap-ovr) irsc?) eff-c (fxmin eff-c (fxmax K be-cap)))
                                              sbyte dkvmib smib)))))
    (values eff-c eff-b)))

(def (pre-wired-transient-staging-stats (stg : pre-wired-transient-staging)) => :list
  (if (not (pre-wired-transient-staging? stg)) '()
    `((staging-slots       . ,(pre-wired-transient-staging-stage-cap stg))
      (staging-mib         . ,(pre-wired-transient-staging-staging-mib stg))
      (cold-dontneed?      . ,(pre-wired-transient-staging-cold-dontneed? stg))
      (stage-copies        . ,(pre-wired-transient-staging-stage-copies stg))
      (stage-ring-hits     . ,(pre-wired-transient-staging-stage-ring-hits stg))
      (hot-core-fills      . ,(pre-wired-transient-staging-hot-core-fills stg))
      (hot-core-promotions . ,(pre-wired-transient-staging-hot-core-promotes stg))
      (single-cold-evicts  . ,(pre-wired-transient-staging-single-cold-evicts stg))
      (two-tier-single-mw  . ,(pre-wired-transient-staging-single-mw-waves stg))
      (two-tier-multi-mw   . ,(pre-wired-transient-staging-multi-mw-waves stg))
      (madvise-prefetches  . ,(pre-wired-transient-staging-madvise-prefetches stg))
      (eg-aging-sweeps     . ,(pre-wired-transient-staging-aging-sweeps stg))
      (eg-prefill-shielded . ,(pre-wired-transient-staging-prefill-shielded stg))
      (hc-cap-bypassed     . ,(pre-wired-transient-staging-hc-cap-bypassed stg))
      (hc-affinity-advises . ,(pre-wired-transient-staging-hc-affinity-advises stg))
      (handoff-fills       . ,(pre-wired-transient-staging-handoff-fills stg))
      (handoff-swaps       . ,(pre-wired-transient-staging-handoff-swaps stg))
      (handoff-advises     . ,(pre-wired-transient-staging-handoff-advises stg))
      ,@(lumi-nocache-slab-stats (pre-wired-transient-staging-lumi-slab stg))
      ,@(expert-slab-ind-stats (pre-wired-transient-staging-ind-table stg)))))
(def (pre-wired-transient-attach-ind! (stg : pre-wired-transient-staging) prog nl E K H cap lays rop mlo (gtf #f) (dtf #f)) => :void
  (let ((ind (expert-slab-ind-create! prog nl E K H cap lays rop mlo gtf dtf))) (when ind (set! (pre-wired-transient-staging-ind-table stg) ind))) (void))
(def (pre-wired-transient-sync-ind-unbind! (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum)) => :void
  (let ((ind (pre-wired-transient-staging-ind-table stg))) (when ind (expert-slab-ind-sync-unbind! ind prog li slot))) (void))
(def (pre-wired-transient-sync-ind-bind! (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (gwid : :fixnum) (dwid : :fixnum)) => :void
  (let ((ind (pre-wired-transient-staging-ind-table stg))) (when ind (expert-slab-ind-sync-bind! ind prog li slot eid gwid dwid))) (void))
(def (pre-wired-transient-sync-ind-bind-u64! (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum) (ga : :integer) (da : :integer)) => :void
  (let ((ind (pre-wired-transient-staging-ind-table stg))) (when ind (expert-slab-ind-sync-bind-u64! ind prog li slot eid ga da))) (void))
(def (pre-wired-transient-try-ind! (stg : pre-wired-transient-staging) prog enc pool all-lays lvec B os oe p0 lm? akb aq rfq sub! . fns)
  (let ((ind (pre-wired-transient-staging-ind-table stg))) (and (expert-slab-ind-table? ind) (ect-moe-b1-single-cb-live-hot-ok? B (pre-wired-transient-layer-live-hot stg 0) (pre-wired-pool-state-cap-per-layer pool) (pre-wired-pool-state-n-experts pool) rfq) (apply expert-slab-ind-try-submit! ind prog enc pool #f all-lays lvec B os oe p0 lm? akb aq rfq sub! fns))))
(def (pre-wired-transient-try-ind-b1! stg prog enc pool all-lays lvec . rest) (apply pre-wired-transient-try-ind! stg prog enc pool all-lays lvec 1 rest))
(def (pre-wired-transient-short-fpv-admissible? (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state) (B : :fixnum) (fpl : :fixnum) (run-lmhead : :fixnum) (floor-q16 : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-short-fpv-single-cb-admissible? B fpl run-lmhead floor-q16 (:- (.@ sp short-fpv-bkl-floor-q16) :fixnum) (pre-wired-transient-layer-live-hot stg 0) (pre-wired-pool-state-cap-per-layer pool) (pre-wired-pool-state-n-experts pool) (:- (.@ sp short-fpv-min-batch) :fixnum) (:- (.@ sp short-fpv-max-batch) :fixnum) (:- (.@ sp short-fpv-min-cap-pct) :fixnum) (:- (.@ sp short-fpv-min-live-hot-pct) :fixnum))))
