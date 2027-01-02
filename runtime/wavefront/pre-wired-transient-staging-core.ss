;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core state, lifecycle, indirect dispatch hooks, tile packing, and live
;;; Belady UMA envelope helpers for the two-tier transient staging ring.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model hardcodes, ZERO mutexes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/lease/host-os-probe
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 HostUmaCrossProcessGuard. host-uma-effective-cap-mib)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/expert-grouped-decode-convergence
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-process-rss-bytes host-memory-telemetry-compressor-mib
                 host-memory-telemetry-swap-used-mib)
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-short-fpv-single-cb-admissible? slab-calm-cbf-extra-reserve-mib
                 slab-overram-safe-hcap-mib slab-direct-nocache-session-credit-mib
                 slab-direct-nocache-overlay-credit-mib)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-adaptive-envelope-budget-mib)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-direct-nocache-vm-map-free?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 overram-consistent-be-cap-budget-mib overram-calm-burst-upper-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-surge-dflash-policy
                 esd-fused-surge-single-cb-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence
                 ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-moe-burst-normal active-headroom-moe-burst-warn)
        "device-program.ss"
        "wavefront-residency-algebra.ss"
        "expert-slab-hot-reload.ss"
        "lumi-nocache-slab.ss")

(export
  (struct-out pre-wired-transient-staging)
  pre-wired-transient-staging-create!
  pre-wired-transient-staging-close!
  pre-wired-transient-set-layer-strides!
  pre-wired-transient-layer-gu-stride
  pre-wired-transient-layer-dn-stride
  pre-wired-transient-resolve-layer-psos
  pre-wired-transient-set-base-core-cap!
  pre-wired-transient-reset-prefill-hist!
  pre-wired-transient-arm-shift-boost!
  pre-wired-transient-clear-shift-armed!
  pre-wired-transient-set-scope-hooks!
  pre-wired-transient-set-ontology-preds!
  pre-wired-transient-layer-live-hot
  pre-wired-transient-claim-free-base-slot!
  pre-wired-transient-begin-wave!
  pre-wired-transient-chunk-by-n
  pre-wired-transient-sort-freq-desc
  pre-wired-transient-build-8args
  pre-wired-transient-pack-grouped-tiles!
  pre-wired-transient-pack-batch-bks!
  pre-wired-transient-resolve-live-envelope
  pre-wired-transient-staging-stats
  pre-wired-transient-attach-ind!
  pre-wired-transient-attach-t2-ring!
  pre-wired-transient-sync-ind-unbind!
  pre-wired-transient-sync-ind-bind!
  pre-wired-transient-sync-ind-bind-u64!
  pre-wired-transient-sync-ind-bind-surge-u64!
  pre-wired-transient-sync-ind-unbind-eid!
  pre-wired-transient-set-surge-cap-extra!
  pre-wired-transient-set-q2-surge-cap-extra!
  pre-wired-transient-set-min-live-per-layer!
  pre-wired-transient-try-ind!
  pre-wired-transient-try-ind-b1!
  pre-wired-transient-short-fpv-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct pre-wired-transient-staging
  (prog
   (n-layers             : :fixnum)
   (n-experts            : :fixnum)
   (stage-cap            : :fixnum)
   (gu-stride            : :integer)
   (dn-stride            : :integer)
   (layer-gu-strides     : :vector)
   (layer-dn-strides     : :vector)
   (staging-mib          : :fixnum)
   (mmap-idx             : :fixnum)
   (stage-gu-buf         : :fixnum)
   (stage-dn-buf         : :fixnum)
   (promote-hyst         : :fixnum)
   (prefetch-k           : :fixnum)
   (last-stage-gpu-ep    : :fixnum)
   (layer-live-hot       : :s32vector)
   (ghost-freq-vec       : :vector)
   (decode-touch-vec     : :vector)
   (wave-touch-cnt-vec   : :vector)
   (wave-touch-ep-vec    : :vector)
   (wave-seq             : :fixnum)
   (wave-promotes        : :fixnum)
   (base-core-cap        : :fixnum)
   (shift-boost-waves    : :fixnum)
   (shift-armed?         : :boolean)
   (prefill-pending?     : :boolean)
   (prefill-hist-vec     : :vector)
   (stage-e2s            : :s32vector)
   (stage-copies         : :fixnum)
   (hot-core-fills       : :fixnum)
   (hot-core-promotes    : :fixnum)
   (single-cold-evicts   : :fixnum)
   (single-mw-waves      : :fixnum)
   (multi-mw-waves       : :fixnum)
   (madvise-prefetches   : :fixnum)
   (aging-sweeps         : :fixnum)
   (prefill-shielded     : :fixnum)
   (hc-cap-bypassed      : :fixnum)
   (hc-affinity-advises  : :fixnum)
   (handoff-fills        : :fixnum)
   (handoff-swaps        : :fixnum)
   (handoff-advises      : :fixnum)
   (stage-ring-hits      : :fixnum)
   (ring-slot-layer      : :s32vector)
   (ring-slot-eid        : :s32vector)
   (ring-slot-gpu-ep     : :s32vector)
   (ring-slot-credits    : :s32vector)
   (ring-le2s            : :vector)
   (ring-slot-inflight   : :u8vector)
   (pending-la-entries   : :vector)
   (ring-clock-hand      : :fixnum)
   (ring-used-slots      : :s32vector)
   (ring-used-cnt        : :fixnum)
   (advised-seen-u8      : :u8vector)
   (ind-table            : :t)
   (closed?              : :boolean)
   (evict-cold-mmap?     : :boolean)
   (cold-dontneed?       : :boolean)
   (total-model-bytes    : :integer)
   (scope-victim-eval-fn  : :t)
   (scope-slot-mutated-fn : :t)
   (lumi-slab            : :t)
   (ontology-pred-vec    : :vector)
   (async-la-launched    : :fixnum)
   (async-la-reaped      : :fixnum))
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
  (def sc   (fxmax 8 stage-cap))
  (def mi   (gpu-prog-bind-mmap-handle! prog gguf-path))
  (def gu-b (* sc gu-stride))
  (def dn-b (* sc dn-stride))
  (def sgu  (if (fx>= mi 0) (gpu-prog-alloc-raw-buf! prog gu-b 0) -1))
  (def sdn  (if (and (fx>= mi 0) (fx>= sgu 0)) (gpu-prog-alloc-raw-buf! prog dn-b 0) -1))
  (def smib (:- (pre-wired-pool-ceil-mib (+ gu-b dn-b)) :fixnum))
  (def gfv  (make-vector n-layers #f))
  (def dtv  (make-vector n-layers #f))
  (def wtc  (make-vector n-layers #f))
  (def wte  (make-vector n-layers #f))
  (def phv  (make-vector n-layers #f))
  (def rl2s (make-vector n-layers #f))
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
    (make-u8vector (fx* (fxmax 1 n-layers) (fxmax 1 n-experts)) 0) #f #f #f #f 0 #f #f #f
    (make-vector (fxmax 1 n-layers) '()) 0 0))

(def (pre-wired-transient-set-layer-strides!
       (stg : pre-wired-transient-staging) (li : :fixnum)
       (gu-st : :integer) (dn-st : :integer)) => :void
  (def gv (pre-wired-transient-staging-layer-gu-strides stg))
  (def dv (pre-wired-transient-staging-layer-dn-strides stg))
  (when (and (fx>= li 0) (fx< li (vector-length gv)))
    (vector-set! gv li gu-st)
    (vector-set! dv li dn-st))
  (void))

(def (pre-wired-transient-layer-gu-stride
       (stg : pre-wired-transient-staging) (li : :fixnum)) => :integer
  (def gv (pre-wired-transient-staging-layer-gu-strides stg))
  (if (and (fx>= li 0) (fx< li (vector-length gv)))
    (vector-ref gv li)
    (pre-wired-transient-staging-gu-stride stg)))

(def (pre-wired-transient-layer-dn-stride
       (stg : pre-wired-transient-staging) (li : :fixnum)) => :integer
  (def dv (pre-wired-transient-staging-layer-dn-strides stg))
  (if (and (fx>= li 0) (fx< li (vector-length dv)))
    (vector-ref dv li)
    (pre-wired-transient-staging-dn-stride stg)))

(def (pre-wired-transient-resolve-layer-psos prog (gu-type : :fixnum) (dn-type : :fixnum))
  (def gu-tag (case gu-type ((2) "q4_0") ((12) "q4_k") (else #f)))
  (def dn-tag (case dn-type
                ((2) "q4_0") ((6) "q5_0") ((8) "q8_0")
                ((12) "q4_k") ((13) "q5_k") ((14) "q6_k")
                (else #f)))
  (def (res name) (gpu-prog-resolve-pso! prog 1 name -1 0 0 0 0))
  (if (not (and gu-tag dn-tag))
    (values -1 -1 -1 -1 -1 -1)
    (values (res (string-append "mg_moe_gu_8slice_" gu-tag))
            (res (string-append "mg_moe_down_8slice_" dn-tag))
            (res (string-append "mg_moe_gu_8slice_batch_" gu-tag))
            (res (string-append "mg_moe_down_8slice_batch_" dn-tag))
            (res (string-append "mg_moe_gu_8slice_grouped_" gu-tag))
            (res (string-append "mg_moe_down_8slice_grouped_" dn-tag)))))

(def (pre-wired-transient-staging-close! (stg : pre-wired-transient-staging)) => :void
  (when (and (pre-wired-transient-staging? stg)
             (not (pre-wired-transient-staging-closed? stg)))
    (set! (pre-wired-transient-staging-closed? stg) #t)
    (let ()
      (def prog (pre-wired-transient-staging-prog stg))
      (def pla  (pre-wired-transient-staging-pending-la-entries stg))
      (def rinf (pre-wired-transient-staging-ring-slot-inflight stg))
      (when prog
        (do ((j 0 (fx+ j 1))) ((fx>= j (vector-length pla)))
          (let (ent (vector-ref pla j))
            (when (vector? ent)
              (gpu-prog-await-async-io-tickets! prog (vector-ref ent 3) (vector-ref ent 4))
              (u8vector-set! rinf (vector-ref ent 0) 0)
              (vector-set! pla j #f))))
        (let (lslab (pre-wired-transient-staging-lumi-slab stg))
          (when (lumi-nocache-slab? lslab)
            (lumi-nocache-slab-close! lslab)
            (set! (pre-wired-transient-staging-lumi-slab stg) #f)))
        (let (ind (pre-wired-transient-staging-ind-table stg))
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
  (def nl  (pre-wired-transient-staging-n-layers stg))
  (def E   (pre-wired-transient-staging-n-experts stg))
  (def phv (pre-wired-transient-staging-prefill-hist-vec stg))
  (do ((l 0 (fx+ l 1))) ((fx>= l nl))
    (let (v (:- (vector-ref phv l) :s32vector))
      (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! v e 0))))
  (set! (pre-wired-transient-staging-prefill-pending? stg) #f)
  (void))

(def (pre-wired-transient-arm-shift-boost!
       (stg : pre-wired-transient-staging) (boost-waves : :fixnum)) => :void
  (def nl  (pre-wired-transient-staging-n-layers stg))
  (def E   (pre-wired-transient-staging-n-experts stg))
  (def gfv (pre-wired-transient-staging-ghost-freq-vec stg))
  (def wtc (pre-wired-transient-staging-wave-touch-cnt-vec stg))
  (do ((l 0 (fx+ l 1))) ((fx>= l nl))
    (let ((gv (:- (vector-ref gfv l) :s32vector))
          (wv (:- (vector-ref wtc l) :s32vector)))
      (do ((e 0 (fx+ e 1))) ((fx>= e E))
        (let (g (s32vector-ref gv e))
          (when (fx> g 0) (s32vector-set! gv e (fxarithmetic-shift-right g 2))))
        (when (fx> (s32vector-ref wv e) 0) (s32vector-set! wv e 0)))))
  (pre-wired-transient-reset-prefill-hist! stg)
  (set! (pre-wired-transient-staging-shift-boost-waves stg) (fxmax 0 (fxmin 64 boost-waves)))
  (set! (pre-wired-transient-staging-shift-armed? stg) #t)
  (void))

(def (pre-wired-transient-clear-shift-armed! (stg : pre-wired-transient-staging)) => :void
  (set! (pre-wired-transient-staging-shift-armed? stg) #f)
  (void))

(def (pre-wired-transient-set-scope-hooks!
       (stg : pre-wired-transient-staging) victim-eval-fn slot-mutated-fn) => :void
  (set! (pre-wired-transient-staging-scope-victim-eval-fn stg) victim-eval-fn)
  (set! (pre-wired-transient-staging-scope-slot-mutated-fn stg) slot-mutated-fn)
  (void))

(def (pre-wired-transient-set-ontology-preds!
       (stg : pre-wired-transient-staging) (preds-vec : :vector)) => :void
  (set! (pre-wired-transient-staging-ontology-pred-vec stg) preds-vec)
  (void))

(def (pre-wired-transient-layer-live-hot
       (stg : pre-wired-transient-staging) (li : :fixnum)) => :fixnum
  (def v (pre-wired-transient-staging-layer-live-hot stg))
  (if (and (fx>= li 0) (fx< li (s32vector-length v)))
    (s32vector-ref v li)
    0))

;; Claim an empty pre-allocated Base Tier-1 Q4 slot in layer `li` for `eid`,
;; updating `pool`, `e2s`, `live-v`, and `hcnts` (`0 B` extra GPU RAM).
(def (pre-wired-transient-claim-free-base-slot!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (li : :fixnum) (eid : :fixnum)) => :fixnum
  (def slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
  (def e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
  (def hcnts (pre-wired-pool-state-hot-counts pool))
  (def cap   (vector-length slots))
  (def livev (pre-wired-transient-staging-layer-live-hot stg))
  (def fs    (let lp ((s 0))
               (cond ((fx>= s cap) -1)
                     ((fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0) s)
                     (else (lp (fx1+ s))))))
  (if (or (fx< fs 0) (fx>= (s32vector-ref e2s eid) 0))
    -1
    (let ()
      (def sl (:- (vector-ref slots fs) pre-wired-pool-slot))
      (def tk (fx1+ (pre-wired-pool-state-tick-counter pool)))
      (def ln (fx1+ (s32vector-ref livev li)))
      (set! (pre-wired-pool-state-tick-counter pool) tk)
      (set! (pre-wired-pool-slot-expert-id sl) eid)
      (set! (pre-wired-pool-slot-freq sl) 4)
      (set! (pre-wired-pool-slot-last-used-tick sl) tk)
      (set! (pre-wired-pool-slot-hot? sl) #t)
      (s32vector-set! e2s eid fs)
      (s32vector-set! livev li ln)
      (s32vector-set! hcnts li ln)
      (set! (pre-wired-transient-staging-hot-core-fills stg)
        (fx1+ (pre-wired-transient-staging-hot-core-fills stg)))
      fs)))

;; Start a new wave epoch and refresh dynamic pressure-gated `cold-dontneed?` every 16 waves.
(def (pre-wired-transient-begin-wave! (stg : pre-wired-transient-staging)) => :void
  (def wseq (fx+ (pre-wired-transient-staging-wave-seq stg) 1))
  (set! (pre-wired-transient-staging-wave-seq stg) wseq)
  (set! (pre-wired-transient-staging-wave-promotes stg) 0)
  (when (and (not (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg)))
             (pre-wired-transient-staging-evict-cold-mmap? stg)
             (> (pre-wired-transient-staging-total-model-bytes stg) 0)
             (fx= (fxand wseq 15) 0))
    (set! (pre-wired-transient-staging-cold-dontneed? stg)
      (ect-moe-cold-mmap-dontneed-required?
        (pre-wired-transient-staging-total-model-bytes stg) 2048)))
  (void))

(def (pre-wired-transient-chunk-by-n (xs : :list) (chunk-n : :fixnum)) => :list
  (let lp ((r xs) (acc []))
    (if (null? r)
      (reverse acc)
      (let take ((t r) (k 0) (cur []))
        (if (or (null? t) (fx>= k chunk-n))
          (lp t (cons (reverse cur) acc))
          (take (cdr t) (fx+ k 1) (cons (car t) cur)))))))

(def (pre-wired-transient-sort-freq-desc (xs : :list)) => :list
  (def (ins p ys)
    (if (or (null? ys)
            (fx> (cdr p) (cdr (car ys)))
            (and (fx= (cdr p) (cdr (car ys))) (fx<= (car p) (car (car ys)))))
      (cons p ys)
      (cons (car ys) (ins p (cdr ys)))))
  (let lp ((r xs) (acc []))
    (if (null? r) acc (lp (cdr r) (ins (car r) acc)))))

;; Build 8 expert buffer-arg entries `(0..7)` + `tail-args`, mixing Tier-1 & Tier-2 slots.
(def (pre-wired-transient-build-8args
       (pool : pre-wired-pool-state)
       (stg : pre-wired-transient-staging)
       (li : :fixnum)
       (slot-wids : :s32vector)
       (stage-e2s : :t)
       (evec : :vector)
       (gu? : :boolean)
       (tail-args : :list)) => :list
  (def en    (vector-length evec))
  (def sbuf  (if gu? (pre-wired-transient-staging-stage-gu-buf stg)
                     (pre-wired-transient-staging-stage-dn-buf stg)))
  (def str   (if gu? (pre-wired-transient-staging-gu-stride stg)
                     (pre-wired-transient-staging-dn-stride stg)))
  (def hdev  (bitwise-ior +dev-buf-device+ sbuf))
  (def lslab (pre-wired-transient-staging-lumi-slab stg))
  (def (arg-for j)
    (def eid (vector-ref evec (if (fx< j en) j 0)))
    (def t1s (pre-wired-pool-lookup-slot pool li eid))
    (if (fx>= t1s 0)
      (if (lumi-nocache-slab? lslab)
        (lumi-nocache-slab-tier1-arg (:- lslab lumi-nocache-slab) li t1s (if gu? 'gu 'dn) j)
        [j (bitwise-ior +dev-buf-weight+ (s32vector-ref slot-wids t1s))])
      (let (sgs (lumi-nocache-slab-lookup-surge-slot lslab li eid))
        (if (fx>= sgs 0)
          (lumi-nocache-slab-surge-arg (:- lslab lumi-nocache-slab) li sgs (if gu? 'gu 'dn) j)
          (let (t2s (if (s32vector? stage-e2s) (s32vector-ref (:- stage-e2s :s32vector) eid) -1))
            (when (fx< t2s 0)
              (error "pre-wired-transient-build-8args: expert absent from Tier-1, Surge & Tier-2" li eid))
            [j hdev (* t2s str)])))))
  (let lp ((j 7) (acc tail-args))
    (if (fx< j 0) acc (lp (fx- j 1) (cons (arg-for j) acc)))))

;; Pack disjoint expert-grouped tiles into ONE contiguous `u32vector` buffer.
(def (pre-wired-transient-pack-grouped-tiles!
       (groups : :list) (ids-u32 : :u32vector) (tot-p : :fixnum) (E : :fixnum)
       (pstr-u32 : :fixnum) (gmap : :s32vector) (buf-u32 : :u32vector)
       (clear-valid? : :boolean))
  (when clear-valid?
    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p)) (u32vector-set! buf-u32 i 0)))
  (let lp ((gs groups) (gi 0) (nt-rev []) (tot-t 0))
    (if (null? gs)
      (values (fx* (fx+ 1 (fx* 2 gi)) pstr-u32) (reverse nt-rev) tot-t)
      (let* ((m-base (fx* (fx+ 1 (fx* 2 gi)) pstr-u32))
             (b-base (fx+ m-base pstr-u32)))
        (let-values (((nt _em _mt)
                      (eg-build-group-tile-plan!
                        (car gs) ids-u32 tot-p E gmap
                        buf-u32 m-base buf-u32 b-base buf-u32)))
          (lp (cdr gs) (fx+ gi 1) (cons nt nt-rev) (fx+ tot-t nt)))))))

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
          (let (eid (u32vector-ref ids-u32 i))
            (u32vector-set! bks (fx+ base i)
              (if (and (fx>= eid 0) (fx< eid E)) (s32vector-ref gmap eid) 65535))))
        (glp (cdr gs) (fx+ gi 1)))))
  (void))

;; Resolve live Belady-safe UMA envelope `(values eff-cap eff-budget)` from OS telemetry.
(def (pre-wired-transient-resolve-live-envelope
       (nl : :fixnum) (E : :fixnum) (K : :fixnum) (sbyte : :integer)
       (dkvmib : :fixnum) (smib : :fixnum) (um2a-fl : :fixnum) cap-ovr
       overlay-mib: (overlay-mib : :fixnum := 0))
  (def tel    (host-os-detailed-memory-telemetry))
  (def tram   (host-memory-telemetry-total-ram-mib tel))
  (def press  (host-memory-telemetry-kernel-pressure-level tel))
  (def swp    (host-memory-telemetry-swapout-pages-per-s tel))
  (def cev?   (ect-moe-over-ram-cold-evict? nl E sbyte dkvmib))
  (def dnc?   (actor-staging-direct-nocache-vm-map-free? cev? #t))
  (def srss   (:- (quotient (max 0 (host-os-process-rss-bytes (host-process-current-pid))) 1048576) :fixnum))
  (def ocred  (slab-direct-nocache-overlay-credit-mib
                overlay-mib (host-memory-telemetry-compressor-mib tel)
                (host-memory-telemetry-swap-used-mib tel) tram press swp dnc?))
  (def sfoot  (fxmax srss (fx+ (fx+ dkvmib smib) ocred)))
  (def eavail (fxmin tram (fx+ (host-memory-telemetry-effective-avail-mib tel)
                               (slab-direct-nocache-session-credit-mib (fx+ dkvmib smib) sfoot press swp dnc?))))
  (def margin (let (pct (fxquotient (fx* (fxmax 0 tram) 5) 100))
                (if (fx>= tram 12288) (fxmin 2048 (fxmax 512 pct)) pct)))
  (def hcap   (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel))
  (def ehcap  (slab-overram-safe-hcap-mib hcap cev?))
  (def xres   (slab-calm-cbf-extra-reserve-mib (ect-moe-large-model-reserve-mib nl E sbyte tram dkvmib) press swp cev? dnc?))
  (def sbud   (live-adaptive-envelope-budget-mib
                tram eavail margin ehcap um2a-fl press swp
                (:- (.@ ChatWaveConvergenceSpec. envelope-clean-share-pct) :fixnum)
                (:- (.@ ChatWaveConvergenceSpec. envelope-warn-share-pct) :fixnum)
                (fx+ (:- (.@ ChatWaveConvergenceSpec. envelope-os-safety-floor-mib) :fixnum) xres)
                (:- (.@ ChatWaveConvergenceSpec. breaker-headroom-mib) :fixnum)))
  (def be-bud (overram-consistent-be-cap-budget-mib sbud um2a-fl ehcap))
  (def be-cap
    (let ()
      (def bn (fxmax 4 (fxmin 32 (active-headroom-moe-burst-normal))))
      (def bw (fxmax 2 (fxmin bn (active-headroom-moe-burst-warn))))
      (def bm (cond ((or (fx>= press 2) (fx> swp 0)) 1) ((fx= press 1) bw) (else bn)))
      (def b0 (fx+ (fxmax 0 dkvmib) (fxmax 0 smib)))
      (if (or (fx<= nl 0) (fx<= K 0) (<= sbyte 0) (fx>= K E) (fx<= be-bud b0))
        0
        (let ()
          (def npct (:- (.@ (current-epistemic-collapse-think-oopp-spec) near-ram-max-cap-pct) :fixnum))
          (def bcap (overram-calm-burst-upper-cap E K bm npct press swp))
          (def cl   (min bcap (quotient (* (fx- be-bud b0) 1048576) (* nl sbyte))))
          (if (< cl K) 0 (:- cl :fixnum))))))
  (def irsc? (and (not (fixnum? cap-ovr))
                  (ect-moe-inram-shared-chunk-ok? nl E sbyte (fx+ dkvmib smib) press swp)))
  (def raw-c (cond ((fixnum? cap-ovr) (:- cap-ovr :fixnum))
                   (irsc? E)
                   ((fx> be-cap 0) be-cap)
                   (else (pre-wired-pool-adaptive-cap nl E K sbyte (fx+ dkvmib smib) (fxmax sbud um2a-fl)))))
  (def eff-c (if (or (fixnum? cap-ovr) irsc?)
               raw-c
               (ect-moe-over-ram-cap-clamp raw-c E K nl sbyte tram dkvmib)))
  (def eff-b (fxmax sbud (fxmax um2a-fl (belady-total-envelope-mib
                                          nl (if (or (fixnum? cap-ovr) irsc?) eff-c (fxmin eff-c (fxmax K be-cap)))
                                          sbyte dkvmib smib))))
  (values eff-c eff-b))

(def (pre-wired-transient-staging-stats (stg : pre-wired-transient-staging)) => :list
  (if (not (pre-wired-transient-staging? stg))
    []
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
      (async-la-launched   . ,(pre-wired-transient-staging-async-la-launched stg))
      (async-la-reaped     . ,(pre-wired-transient-staging-async-la-reaped stg))
      ,@(lumi-nocache-slab-stats (pre-wired-transient-staging-lumi-slab stg))
      ,@(expert-slab-ind-stats (pre-wired-transient-staging-ind-table stg)))))

(def (pre-wired-transient-attach-ind!
       (stg : pre-wired-transient-staging) prog nl E K H cap lays rop mlo (gtf #f) (dtf #f)) => :void
  (let (ind (expert-slab-ind-create! prog nl E K H cap lays rop mlo gtf dtf))
    (when ind (set! (pre-wired-transient-staging-ind-table stg) ind)))
  (void))

(def (pre-wired-transient-attach-t2-ring! (stg : pre-wired-transient-staging) prog) => :boolean
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (and (expert-slab-ind-table? ind)
         (expert-slab-ind-attach-t2-ring!
           ind prog
           (pre-wired-transient-staging-stage-cap stg)
           (pre-wired-transient-staging-stage-gu-buf stg)
           (pre-wired-transient-staging-stage-dn-buf stg)
           (pre-wired-transient-staging-gu-stride stg)
           (pre-wired-transient-staging-dn-stride stg)))))

(def (pre-wired-transient-sync-ind-unbind!
       (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-sync-unbind! ind prog li slot)))
  (void))

(def (pre-wired-transient-sync-ind-bind!
       (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum)
       (eid : :fixnum) (gwid : :fixnum) (dwid : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-sync-bind! ind prog li slot eid gwid dwid)))
  (void))

(def (pre-wired-transient-sync-ind-bind-u64!
       (stg : pre-wired-transient-staging) prog (li : :fixnum) (slot : :fixnum)
       (eid : :fixnum) (ga : :integer) (da : :integer)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-sync-bind-u64! ind prog li slot eid ga da)))
  (void))

(def (pre-wired-transient-sync-ind-bind-surge-u64!
       (stg : pre-wired-transient-staging) prog (li : :fixnum) (eid : :fixnum)
       (ga : :integer) (da : :integer)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-sync-bind-surge-u64! ind prog li eid ga da)))
  (void))

(def (pre-wired-transient-sync-ind-unbind-eid!
       (stg : pre-wired-transient-staging) prog (li : :fixnum) (eid : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-sync-unbind-eid! ind prog li eid)))
  (void))

(def (pre-wired-transient-set-surge-cap-extra!
       (stg : pre-wired-transient-staging) (extra : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-set-surge-cap-extra! ind extra)))
  (void))

(def (pre-wired-transient-set-q2-surge-cap-extra!
       (stg : pre-wired-transient-staging) (extra : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-set-q2-surge-cap-extra! ind extra)))
  (void))

(def (pre-wired-transient-set-min-live-per-layer!
       (stg : pre-wired-transient-staging) (min-live : :fixnum)) => :void
  (let (ind (pre-wired-transient-staging-ind-table stg))
    (when ind (expert-slab-ind-set-min-live-per-layer! ind min-live)))
  (void))

(def (pre-wired-transient-try-ind!
       (stg : pre-wired-transient-staging) prog enc pool all-lays lvec B os oe p0 lm? akb aq rfq sub! . fns)
  (def ind (pre-wired-transient-staging-ind-table stg))
  (if (not (expert-slab-ind-table? ind))
    #f
    (let* ((itbl   (:- ind expert-slab-ind-table))
           (lslab  (pre-wired-transient-staging-lumi-slab stg))
           (q4-cap (if (lumi-nocache-slab? lslab) (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0))
           (q4-liv (lumi-nocache-slab-surge-live-at lslab 0))
           ;; Strict `EQD-2a`: `Q2_0_OPT` slots count `0` under `ZeroUlpExact` (`rfq >= 65536`)!
           (q2-cap (if (and (fx< rfq 65536) (lumi-nocache-slab? lslab))
                     (lumi-nocache-slab-q2-surge-cap (:- lslab lumi-nocache-slab))
                     0))
           (q2-liv (if (fx< rfq 65536) (lumi-nocache-slab-q2-surge-live-at lslab 0) 0))
           (sg-cap (fx+ q4-cap q2-cap))
           (sg-liv (fx+ q4-liv q2-liv))
           (E      (pre-wired-pool-state-n-experts pool))
           (K      (expert-slab-ind-table-top-k itbl))
           (eff-c  (fxmin E (fx+ (pre-wired-pool-state-cap-per-layer pool) sg-cap)))
           (eff-l  (fxmin eff-c (fx+ (pre-wired-transient-layer-live-hot stg 0) sg-liv)))
           (min-lv (if (and (fx< rfq 65536) (lumi-nocache-slab? lslab))
                     (lumi-nocache-slab-min-total-live
                       lslab (lambda (l) (pre-wired-transient-layer-live-hot stg l)))
                     eff-l))
           (_mlv   (expert-slab-ind-set-min-live-per-layer! itbl min-lv))
           ;; Pass `0` cooldown to outer admission pre-check so `expert-slab-ind-try-submit!`
           ;; always executes its `((fx> cd 0) ...)` decrement instead of deadlocking `cd` on `B=1`!
           (sg-ok? (esd-fused-surge-single-cb-admissible?
                     (expert-slab-ind-table-closed? itbl)
                     (and (gpu-prog-has-recurrent? prog) #t)
                     (expert-slab-ind-table-t2-ready? itbl)
                     B 16 0
                     sg-liv eff-l E K)))
      (and (or sg-ok?
               (ect-moe-b1-single-cb-live-hot-ok? B eff-l eff-c E rfq))
           (apply expert-slab-ind-try-submit! ind prog enc pool #f all-lays lvec B os oe p0 lm? akb aq rfq sub! fns)))))

(def (pre-wired-transient-try-ind-b1! stg prog enc pool all-lays lvec . rest)
  (apply pre-wired-transient-try-ind! stg prog enc pool all-lays lvec 1 rest))

(def (pre-wired-transient-short-fpv-admissible?
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (B : :fixnum) (fpl : :fixnum) (run-lmhead : :fixnum) (floor-q16 : :fixnum)) => :boolean
  (def sp (current-epistemic-collapse-think-oopp-spec))
  (slab-short-fpv-single-cb-admissible?
    B fpl run-lmhead floor-q16
    (:- (.@ sp short-fpv-bkl-floor-q16) :fixnum)
    (pre-wired-transient-layer-live-hot stg 0)
    (pre-wired-pool-state-cap-per-layer pool)
    (pre-wired-pool-state-n-experts pool)
    (:- (.@ sp short-fpv-min-batch) :fixnum)
    (:- (.@ sp short-fpv-max-batch) :fixnum)
    (:- (.@ sp short-fpv-min-cap-pct) :fixnum)
    (:- (.@ sp short-fpv-min-live-hot-pct) :fixnum)))
