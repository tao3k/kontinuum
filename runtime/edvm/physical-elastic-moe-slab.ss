;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic Multi-Precision MoE Weight Slab Store with Two-Phase
;;; Non-Blocking Demotion, Generation-Guarded ABA-Safe Deferred EoRA Refinement,
;;; Zero-Allocation Exact Direct-Ring Cold Streaming, and Tri-Backend Indirect
;;; GPU Dispatch Planning. Pure Gerbil Scheme + POO/MOP, zero C/FFI.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open host-block-device-seek
                 host-block-device-read host-block-device-write host-block-device-close!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-f32-le! u8-ref-f32-le)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32)
        :tao3k/kontinuum/std/telemetry/objects
        "intent-moe-residency.ss"
        "uma-coexistent-moe-governor.ss"
        "elastic-slab-kernels.ss")

(export
  (import: "elastic-slab-kernels.ss")
  PhysicalElasticMoeSlabProto.
  (struct-out elastic-refinement-job)
  (struct-out exact-window-slot)
  (struct-out physical-expert-slab)
  (struct-out physical-elastic-moe-store)
  default-physical-elastic-slab-telemetry-sink
  physical-elastic-slab-metrics reset-physical-elastic-slab-metrics!
  create-physical-elastic-moe-store physical-elastic-moe-store-close!
  physical-elastic-moe-bind-model-weights!
  physical-elastic-moe-slab-ref physical-elastic-moe-slab-live-bytes
  physical-elastic-moe-store-live-bytes physical-elastic-moe-exact-window-live-bytes
  physical-elastic-moe-exact-window-invalidate!
  physical-elastic-moe-transition-slot!
  physical-elastic-moe-prewave-refinement-budget
  physical-elastic-moe-pending-refinements
  physical-elastic-moe-step-refinement!
  physical-elastic-moe-step-prewave-refinements!
  physical-elastic-moe-drain-refinements!
  physical-elastic-moe-plan-gpu-dispatch
  physical-elastic-moe-pack-gpu-dispatch-256b!
  physical-elastic-moe-pack-layer-tape-256b!
  physical-elastic-moe-exec-expert!
  physical-elastic-moe-exec-expert-batch!
  physical-elastic-moe-store-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open POO Extension Contract over `Std.Contracts` Shannon First Law ───────

(.def (PhysicalElasticMoeSlabProto. self
       [OsCoexistentElasticMoeProto. ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'edvm-physical-elastic-moe-slab
  implementation-name:    'physical-elastic-lowbit-eora-direct-ring-moe-slab
  zero-ulp-exact?:        #t
  default-eora-rank:        2
  default-power-iters:      3
  default-ring-cap-bytes:   16777216
  default-exact-window-cap: 4)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype PhysicalElasticMoeSlabProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-eora-rank) :fixnum) 0)
           (fx>= (:- (.@ m default-power-iters) :fixnum) 1)
           (fx> (:- (.@ m default-ring-cap-bytes) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype PhysicalElasticMoeSlabProto.)))
      (qualifier (policy-append))
      '(physical-q2-0-emmu-weight-compression
        deterministic-pythagorean-eora-residual
        zero-alloc-fused-q2-eora-matvec
        vectorized-quad-lut-row-aligned-matvec
        two-phase-nonblocking-eora-refinement
        bounded-exact-window-cold-ring-cache
        atomic-coalesced-tri-backend-layer-tape-256b
        tri-backend-indirect-gpu-dispatch-256b
        host-block-device-bounded-direct-ring))))

(force-object PhysicalElasticMoeSlabProto.)

;; ── Lock-Free 128B `still` Telemetry Sink ────────────────────────────────────

(def +elastic-slab-tel-slots+
  '((q2-packs . 0) (eora-fits . 1) (fused-q2-eora-execs . 2) (fused-q2-warm-execs . 3)
    (exact-fp32-execs . 4) (cold-direct-reads . 5) (seal-rejects . 6) (physical-bytes-freed-kb . 7)))

(def default-physical-elastic-slab-telemetry-sink
  (make-still-telemetry-sink
    8
    '(elastic-slab-q2-packs elastic-slab-eora-fits elastic-slab-fused-q2-eora-execs
      elastic-slab-fused-q2-warm-execs elastic-slab-exact-fp32-execs
      elastic-slab-cold-direct-reads elastic-slab-seal-rejects
      elastic-slab-physical-bytes-freed-kb)))

(def (%elastic-slab-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0) (telemetry-sink-record-slot! default-physical-elastic-slab-telemetry-sink slot delta))
  (void))

(def (%elastic-slab-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-physical-elastic-slab-telemetry-sink slot))) s))

(def (physical-elastic-slab-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%elastic-slab-tel-ref (cdr kv)))) +elastic-slab-tel-slots+))

(def (reset-physical-elastic-slab-metrics!) => :void
  (telemetry-sink-reset! default-physical-elastic-slab-telemetry-sink) (void))

;; ── Physical Elastic MoE Slab Store + Generation-Guarded Refinement Queue ────

(defstruct elastic-refinement-job
  ((layer : :fixnum) (eid : :fixnum) (target-gen : :fixnum)
   (req-rank : :fixnum) (iters : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-refinement-job)

;; Strictly bounded ABA-safe scan-resistant exact-window cache entry
;; (lazy-allocated only on strict/grammar cold reads).
(defstruct exact-window-slot
  ((valid? : :boolean) (layer : :fixnum) (eid : :fixnum)
   (generation : :fixnum) (seal-u64 : :integer) (lru-tick : :fixnum)
   (access-count : :fixnum) (gate : :t) (up : :t) (down : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#exact-window-slot)

(defstruct physical-expert-slab
  ((layer : :fixnum) (eid : :fixnum) (tier : :symbol) (generation : :fixnum)
   (hot-gate : :t) (hot-up : :t) (hot-down : :t)
   (q2-gate : :t) (q2-up : :t) (q2-down : :t)
   (cold-offset : :integer) (cold-bytes : :fixnum) (cold-seal-u64 : :integer)
   (seal-valid? : :boolean) (exact-access-count : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#physical-expert-slab)

(defstruct physical-elastic-moe-store
  ((proto : :t) (n-layers : :fixnum) (n-experts : :fixnum) (hdim : :fixnum) (moed : :fixnum)
   (eora-rank : :fixnum) (power-iters : :fixnum) (ring-cap-bytes : :fixnum) (ring-u8 : :u8vector)
   (backing-path : :string) (backing-dev : :t) (backing-size : :integer) (backing-open? : :boolean)
   (slabs : :vector) (scratch-vx : :f32vector)
   (scratch-exact-gate : :f32vector) (scratch-exact-up : :f32vector) (scratch-exact-down : :f32vector)
   (exact-window-cap : :fixnum) (exact-window-slots : :vector) (exact-window-tick : :fixnum)
   (exact-window-hits : :fixnum) (exact-window-misses : :fixnum) (exact-window-invalidations : :fixnum)
   (async-eora-demote? : :boolean) (refinement-queue : :list)
   (refinements-enqueued : :fixnum) (refinements-installed : :fixnum) (refinements-stale-rejected : :fixnum)
   (q2-packs : :fixnum) (eora-fits : :fixnum) (hot-drops : :fixnum) (eora-drops : :fixnum)
   (cold-drops : :fixnum) (cold-direct-reads : :fixnum) (cold-ring-chunks : :fixnum)
   (fused-q2-eora-execs : :fixnum) (fused-q2-warm-execs : :fixnum) (exact-fp32-execs : :fixnum)
   (seal-rejects : :fixnum) (physical-bytes-freed : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#physical-elastic-moe-store)

(def (physical-elastic-moe-slab-live-bytes (sl : physical-expert-slab)) => :fixnum
  (using (s sl :- physical-expert-slab)
    (fx+ (if (f32vector? s.hot-gate) (fx* (f32vector-length s.hot-gate) 4) 0)
         (fx+ (if (f32vector? s.hot-up) (fx* (f32vector-length s.hot-up) 4) 0)
              (fx+ (if (f32vector? s.hot-down) (fx* (f32vector-length s.hot-down) 4) 0)
                   (fx+ (if (q2-eora-matrix? s.q2-gate) (elastic-slab-matrix-live-bytes s.q2-gate) 0)
                        (fx+ (if (q2-eora-matrix? s.q2-up) (elastic-slab-matrix-live-bytes s.q2-up) 0)
                             (if (q2-eora-matrix? s.q2-down) (elastic-slab-matrix-live-bytes s.q2-down) 0))))))))

(def (physical-elastic-moe-store-live-bytes (store : physical-elastic-moe-store)) => :integer
  (using (st store :- physical-elastic-moe-store)
    (let llp ((l 0) (tot 0))
      (if (fx>= l st.n-layers) tot
        (let ((svec (vector-ref st.slabs l)))
          (let elp ((e 0) (acc tot))
            (if (fx>= e st.n-experts) (llp (fx+ l 1) acc)
              (elp (fx+ e 1) (+ acc (physical-elastic-moe-slab-live-bytes (vector-ref svec e)))))))))))

(def (physical-elastic-moe-slab-ref (store : physical-elastic-moe-store) (layer : :fixnum) (eid : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (and (fx>= layer 0) (fx< layer st.n-layers) (fx>= eid 0) (fx< eid st.n-experts)
         (vector-ref (vector-ref st.slabs layer) eid))))

(def (physical-elastic-moe-exact-window-live-bytes (store : physical-elastic-moe-store)) => :integer
  (using (st store :- physical-elastic-moe-store)
    (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
      (let lp ((i 0) (acc 0))
        (if (fx>= i wcap) acc
          (let ((ws (vector-ref wvec i)))
            (if (exact-window-slot? ws)
              (using (w ws :- exact-window-slot)
                (lp (fx+ i 1)
                    (+ acc
                       (if (f32vector? w.gate) (fx* (f32vector-length w.gate) 4) 0)
                       (if (f32vector? w.up)   (fx* (f32vector-length w.up) 4) 0)
                       (if (f32vector? w.down) (fx* (f32vector-length w.down) 4) 0))))
              (lp (fx+ i 1) acc))))))))

(def (physical-elastic-moe-exact-window-invalidate! (store : physical-elastic-moe-store)
                                                    (layer : :fixnum) (eid : :fixnum)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
      (let lp ((i 0) (n 0))
        (if (fx>= i wcap) n
          (let ((ws (vector-ref wvec i)))
            (if (and (exact-window-slot? ws)
                     (exact-window-slot-valid? ws)
                     (or (fx< layer 0)
                         (and (fx= (exact-window-slot-layer ws) layer)
                              (fx= (exact-window-slot-eid ws) eid))))
              (begin
                (set! (exact-window-slot-valid? ws) #f)
                (set! st.exact-window-invalidations (fx+ st.exact-window-invalidations 1))
                (lp (fx+ i 1) (fx+ n 1)))
              (lp (fx+ i 1) n))))))))

(def (%exact-window-lookup (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (or (fx<= st.exact-window-cap 0) (not s.seal-valid?))
        #f
        (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
          (let lp ((i 0))
            (if (fx>= i wcap)
              #f
              (let ((ws (vector-ref wvec i)))
                (if (and (exact-window-slot? ws)
                         (exact-window-slot-valid? ws)
                         (fx= (exact-window-slot-layer ws) s.layer)
                         (fx= (exact-window-slot-eid ws) s.eid)
                         (fx= (exact-window-slot-generation ws) s.generation)
                         (= (exact-window-slot-seal-u64 ws) s.cold-seal-u64))
                  (begin
                    (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                    (set! s.exact-access-count (fx+ s.exact-access-count 1))
                    (set! (exact-window-slot-lru-tick ws) st.exact-window-tick)
                    (set! (exact-window-slot-access-count ws) s.exact-access-count)
                    (set! st.exact-window-hits (fx+ st.exact-window-hits 1))
                    ws)
                  (lp (fx+ i 1)))))))))))

;; Scan-resistant frequency-guarded victim selection: fills empty/invalid slots
;; first, and once full only replaces the coldest `(access-count, lru-tick)` slot
;; when the candidate slab is strictly hotter (prevents Belady cross-layer thrash).
(def (%exact-window-select-victim (store : physical-elastic-moe-store) (cand-freq : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
      (let lp ((i 0) (best-i -1) (best-freq 2147483647) (best-tick 2147483647))
        (if (fx>= i wcap)
          (if (and (fx>= best-i 0) (fx> cand-freq best-freq))
            (vector-ref wvec best-i)
            #f)
          (let ((ws (vector-ref wvec i)))
            (cond
              ((not (exact-window-slot? ws))
               (let* ((n1 (fxmax 1 (fx* st.moed st.hdim)))
                      (n3 (fxmax 1 (fx* st.hdim st.moed)))
                      (nw (make-exact-window-slot #f -1 -1 0 0 0 0
                                                  (make-f32vector n1 0.0)
                                                  (make-f32vector n1 0.0)
                                                  (make-f32vector n3 0.0))))
                 (vector-set! wvec i nw)
                 nw))
              ((not (exact-window-slot-valid? ws)) ws)
              (else
               (let ((wf (exact-window-slot-access-count ws))
                     (wt (exact-window-slot-lru-tick ws)))
                 (if (or (fx< wf best-freq)
                         (and (fx= wf best-freq) (fx< wt best-tick)))
                   (lp (fx+ i 1) i wf wt)
                   (lp (fx+ i 1) best-i best-freq best-tick)))))))))))

(def (create-physical-elastic-moe-store (n-layers : :fixnum) (n-experts : :fixnum)
                                        (hdim : :fixnum) (moed : :fixnum)
                                        eora-rank: (rk-opt #f) power-iters: (it-opt #f)
                                        ring-cap-bytes: (rcap-opt #f) backing-path: (bpath "")
                                        async-eora-demote?: (async-eora? #f)
                                        exact-window-cap: (wcap-opt #f)
                                        proto: (proto PhysicalElasticMoeSlabProto.))
  => physical-elastic-moe-store
  (let* ((nl   (fxmax 1 n-layers)) (ne (fxmax 1 n-experts))
         (rk   (fxmax 0 (or rk-opt (:- (.@ proto default-eora-rank) :fixnum))))
         (its  (fxmax 1 (or it-opt (:- (.@ proto default-power-iters) :fixnum))))
         (rcap (fxmax 1024 (or rcap-opt (:- (.@ proto default-ring-cap-bytes) :fixnum))))
         (wcap (fxmax 0 (or wcap-opt (:- (.@ proto default-exact-window-cap) :fixnum))))
         (ring (make-u8vector rcap 0))
         (dev  (if (and (string? bpath) (fx> (string-length bpath) 0)) (host-block-device-open bpath #t) #f))
         (n1   (fxmax 1 (fx* moed hdim)))
         (n3   (fxmax 1 (fx* hdim moed)))
         (lvec (make-vector nl #f)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((svec (make-vector ne #f)))
          (let elp ((e 0))
            (when (fx< e ne)
              (vector-set! svec e (make-physical-expert-slab l e 'cold-unloaded 0 #f #f #f #f #f #f 0 0 0 #t 0))
              (elp (fx+ e 1))))
          (vector-set! lvec l svec))
        (llp (fx+ l 1))))
    (make-physical-elastic-moe-store
      proto nl ne hdim moed rk its rcap ring bpath dev 0 (and dev #t)
      lvec (make-f32vector (fxmax 1 rk) 0.0)
      (make-f32vector n1 0.0) (make-f32vector n1 0.0) (make-f32vector n3 0.0)
      wcap (make-vector wcap #f) 0 0 0 0
      (and async-eora? #t) '() 0 0 0
      0 0 0 0 0 0 0 0 0 0 0 0)))

(def (physical-elastic-moe-store-close! (store : physical-elastic-moe-store)) => :void
  (using (st store :- physical-elastic-moe-store)
    (set! st.refinement-queue '())
    (physical-elastic-moe-exact-window-invalidate! store -1 -1)
    (let lp ((i 0))
      (when (fx< i st.exact-window-cap)
        (vector-set! st.exact-window-slots i #f)
        (lp (fx+ i 1))))
    (when (and st.backing-open? st.backing-dev)
      (host-block-device-close! st.backing-dev)
      (set! st.backing-open? #f) (set! st.backing-dev #f)))
  (void))

;; ── Zero-Bignum Word-Wide Sealed Bounded Direct-Ring Cold Streaming ──────────

(def (%write-expert-cold-backing! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                                  (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)) => :void
  (using (st store :- physical-elastic-moe-store)
    (when (and st.backing-open? st.backing-dev)
      (let* ((n1 (f32vector-length wg)) (n2 (f32vector-length wu)) (n3 (f32vector-length wd))
             (tot-f (fx+ n1 (fx+ n2 n3))) (tot-b (fx* tot-f 4)) (off0 st.backing-size)
             (ring st.ring-u8) (rcap (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4)))
             (lo0 (fxand (fx* (fxxor (fxand (fx* (fxxor 2166136261 (physical-expert-slab-layer sl)) 16777619) #xFFFFFFFF)
                                     (physical-expert-slab-eid sl)) 16777619) #xFFFFFFFF))
             (hi0 (fxand (fx* (fxxor (fxand (fx* (fxxor 331804471 (physical-expert-slab-eid sl)) 16777619) #xFFFFFFFF)
                                     (physical-expert-slab-layer sl)) 16777619) #xFFFFFFFF)))
        (host-block-device-seek st.backing-dev off0 'set)
        (let flp ((fi 0) (lo lo0) (hi hi0))
          (if (fx>= fi tot-f)
            (begin (set! st.backing-size (+ off0 tot-b))
                   (set! (physical-expert-slab-cold-offset sl) off0)
                   (set! (physical-expert-slab-cold-bytes sl) tot-b)
                   (set! (physical-expert-slab-cold-seal-u64 sl) (bitwise-ior (arithmetic-shift hi 32) lo)))
            (let* ((ch-f (fxmin (fx- tot-f fi) (fxquotient rcap 4))) (ch-b (fx* ch-f 4)))
              (let plp ((k 0))
                (when (##fx< k ch-f)
                  (let* ((idx (##fx+ fi k))
                         (val (cond ((##fx< idx n1) (##f32vector-ref wg idx))
                                    ((##fx< idx (##fx+ n1 n2)) (##f32vector-ref wu (##fx- idx n1)))
                                    (else (##f32vector-ref wd (##fx- idx (##fx+ n1 n2)))))))
                    (u8-put-f32-le! ring (##fxarithmetic-shift-left k 2) val))
                  (plp (##fx+ k 1))))
              (host-block-device-write st.backing-dev ring 0 ch-b)
              (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi ring 0 ch-b)))
                (flp (fx+ fi ch-f) lo1 hi1))))))))
  (void))

;; Stream cold backing into caller-provided `wg/wu/wd` (supports zero-alloc scratch reuse).
(def (%read-expert-cold-into! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                              (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)) => :boolean
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (let* ((tot-b s.cold-bytes) (off0 s.cold-offset)
             (rcap (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4))))
        (if (or (not st.backing-open?) (not st.backing-dev)
                (fx<= tot-b 0) (< off0 0) (> (+ off0 tot-b) st.backing-size))
          (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1) #f)
          (let* ((n1 (fx* st.moed st.hdim)) (n2 n1) (ring st.ring-u8)
                 (lo0 (fxand (fx* (fxxor (fxand (fx* (fxxor 2166136261 s.layer) 16777619) #xFFFFFFFF) s.eid) 16777619) #xFFFFFFFF))
                 (hi0 (fxand (fx* (fxxor (fxand (fx* (fxxor 331804471 s.eid) 16777619) #xFFFFFFFF) s.layer) 16777619) #xFFFFFFFF)))
            (host-block-device-seek st.backing-dev off0 'set)
            (let lp ((done-b 0) (lo lo0) (hi hi0))
              (if (fx>= done-b tot-b)
                (if (= (bitwise-ior (arithmetic-shift hi 32) lo) s.cold-seal-u64)
                  (begin (set! st.cold-direct-reads (fx+ st.cold-direct-reads 1)) (%elastic-slab-tel! 5 1) #t)
                  (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1) #f))
                (let* ((ch-b (fxmin (fx- tot-b done-b) rcap))
                       (got  (host-block-device-read st.backing-dev ring 0 ch-b)))
                  (if (or (not (fixnum? got)) (not (fx= got ch-b)))
                    (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1) #f)
                    (let ((fi0 (fxquotient done-b 4)) (ch-f (fxquotient ch-b 4)))
                      (set! st.cold-ring-chunks (fx+ st.cold-ring-chunks 1))
                      (let ulp ((k 0))
                        (when (##fx< k ch-f)
                          (let ((idx (##fx+ fi0 k)) (v (u8-ref-f32-le ring (##fxarithmetic-shift-left k 2))))
                            (cond ((##fx< idx n1) (##f32vector-set! wg idx v))
                                  ((##fx< idx (##fx+ n1 n2)) (##f32vector-set! wu (##fx- idx n1) v))
                                  (else (##f32vector-set! wd (##fx- idx (##fx+ n1 n2)) v))))
                          (ulp (##fx+ k 1))))
                      (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi ring 0 ch-b)))
                        (lp (fx+ done-b ch-b) lo1 hi1)))))))))))))

(def (%read-expert-cold-alloc! (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (using (st store :- physical-elastic-moe-store)
    (let* ((n1 (fx* st.moed st.hdim)) (n3 (fx* st.hdim st.moed))
           (wg (make-f32vector n1 0.0)) (wu (make-f32vector n1 0.0)) (wd (make-f32vector n3 0.0)))
      (if (%read-expert-cold-into! store sl wg wu wd)
        (values #t wg wu wd)
        (values #f #f #f #f)))))

(def (%copy-f32-slice (src : :f32vector) (off : :fixnum) (len : :fixnum)) => :f32vector
  (let ((dst (make-f32vector len 0.0))) (subf32vector-move! src off (fx+ off len) dst 0) dst))

(def (physical-elastic-moe-bind-model-weights! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                               (layers-vec : :vector) (get-wg-fn : :procedure)
                                               (get-wu-fn : :procedure) (get-wd-fn : :procedure))
  => physical-elastic-moe-store
  (using (st store :- physical-elastic-moe-store)
    (let ((n1 (fx* st.moed st.hdim)) (n3 (fx* st.hdim st.moed)))
      (let llp ((l 0))
        (when (fx< l st.n-layers)
          (let* ((lw (vector-ref layers-vec l)) (wg (get-wg-fn lw)) (wu (get-wu-fn lw)) (wd (get-wd-fn lw)))
            (let elp ((e 0))
              (when (fx< e st.n-experts)
                (let* ((sl (physical-elastic-moe-slab-ref store l e))
                       (bs (intent-moe-slot-ref bank l e))
                       (ti (if bs (intent-moe-slot-tier bs) 'cold-unloaded))
                       (eg (%copy-f32-slice wg (fx* e n1) n1))
                       (eu (%copy-f32-slice wu (fx* e n1) n1))
                       (ed (%copy-f32-slice wd (fx* e n3) n3)))
                  (%write-expert-cold-backing! store sl eg eu ed)
                  (set! (physical-expert-slab-tier sl) ti)
                  (set! (physical-expert-slab-generation sl) (fx+ (physical-expert-slab-generation sl) 1))
                  (set! (physical-expert-slab-exact-access-count sl) 0)
                  (if (or (eq? ti 'base-core) (eq? ti 'hot-resident))
                    (begin (set! (physical-expert-slab-hot-gate sl) eg)
                           (set! (physical-expert-slab-hot-up sl)   eu)
                           (set! (physical-expert-slab-hot-down sl) ed))
                    (begin (set! (physical-expert-slab-hot-gate sl) #f)
                           (set! (physical-expert-slab-hot-up sl)   #f)
                           (set! (physical-expert-slab-hot-down sl) #f))))
                (elp (fx+ e 1)))))
          (llp (fx+ l 1))))
      (physical-elastic-moe-exact-window-invalidate! store -1 -1)
      (set! (intent-moe-bank-physical-slab-store bank) store)
      (set! (intent-moe-bank-slab-transition-fn bank)
            (lambda (layer eid old-tier new-tier)
              (physical-elastic-moe-transition-slot! store layer eid old-tier new-tier)))
      (set! (intent-moe-bank-slab-prewave-refine-fn bank)
            (lambda (regime)
              (physical-elastic-moe-step-prewave-refinements! store regime)))))
  store)

;; ── Two-Phase Non-Blocking Demotion & Autonomous Prewave Refinement ──────────

(def (physical-elastic-moe-prewave-refinement-budget (regime : :symbol)) => :fixnum
  (cond
    ((eq? regime 'nominal)      2)
    ((eq? regime 'coexist-trim) 1)
    (else                       0)))

(def (physical-elastic-moe-pending-refinements (store : physical-elastic-moe-store)) => :fixnum
  (length (physical-elastic-moe-store-refinement-queue store)))

(def (physical-elastic-moe-step-refinement! (store : physical-elastic-moe-store)) => :symbol
  (using (st store :- physical-elastic-moe-store)
    (if (null? st.refinement-queue)
      'empty
      (let* ((job (car st.refinement-queue))
             (sl  (physical-elastic-moe-slab-ref store (elastic-refinement-job-layer job)
                                                       (elastic-refinement-job-eid job))))
        (set! st.refinement-queue (cdr st.refinement-queue))
        (if (or (not sl)
                (not (fx= (physical-expert-slab-generation sl) (elastic-refinement-job-target-gen job)))
                (not (eq? (physical-expert-slab-tier sl) 'q2-eora))
                (not (q2-eora-matrix? (physical-expert-slab-q2-gate sl)))
                (not (q2-eora-matrix? (physical-expert-slab-q2-up sl)))
                (not (q2-eora-matrix? (physical-expert-slab-q2-down sl))))
          (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1))
                 'stale-rejected)
          (using (s sl :- physical-expert-slab)
            (let ((ok? (%read-expert-cold-into! store sl
                                                st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)))
              (if (or (not ok?)
                      (not (fx= s.generation (elastic-refinement-job-target-gen job)))
                      (not (eq? s.tier 'q2-eora)))
                (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1))
                       'stale-rejected)
                (let ((rk  (elastic-refinement-job-req-rank job))
                      (its (elastic-refinement-job-iters job)))
                  (fit-eora-residual! s.q2-gate st.scratch-exact-gate 0 rk iters: its enforce-q4-bound?: #t)
                  (fit-eora-residual! s.q2-up   st.scratch-exact-up   0 rk iters: its enforce-q4-bound?: #t)
                  (fit-eora-residual! s.q2-down st.scratch-exact-down 0 rk iters: its enforce-q4-bound?: #t)
                  (set! st.eora-fits (fx+ st.eora-fits 3))
                  (%elastic-slab-tel! 1 3)
                  (set! st.refinements-installed (fx+ st.refinements-installed 1))
                  'installed)))))))))

(def (physical-elastic-moe-step-prewave-refinements! (store : physical-elastic-moe-store)
                                                     (regime : :symbol)) => :fixnum
  (let ((budget (physical-elastic-moe-prewave-refinement-budget regime)))
    (let lp ((k 0) (ran 0))
      (if (fx>= k budget)
        ran
        (let ((st (physical-elastic-moe-step-refinement! store)))
          (if (eq? st 'empty)
            ran
            (lp (fx+ k 1) (fx+ ran 1))))))))

(def (physical-elastic-moe-drain-refinements! (store : physical-elastic-moe-store)) => :fixnum
  (let lp ((n 0))
    (if (eq? (physical-elastic-moe-step-refinement! store) 'empty) n (lp (fx+ n 1)))))

(def (physical-elastic-moe-transition-slot! (store : physical-elastic-moe-store)
                                            (layer : :fixnum) (eid : :fixnum)
                                            (old-tier : :symbol) (new-tier : :symbol)) => :fixnum
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (or (not sl) (eq? old-tier new-tier))
      0
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let ((before (physical-elastic-moe-slab-live-bytes sl)))
            (set! s.generation (fx+ s.generation 1))
            (set! s.exact-access-count 0)
            (physical-elastic-moe-exact-window-invalidate! store layer eid)
            (cond
              ((eq? new-tier 'q2-eora)
               (when (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
                 (let ((qg (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
                       (qu (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
                       (qd (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed)))
                   (set! st.q2-packs (fx+ st.q2-packs 3))
                   (%elastic-slab-tel! 0 3)
                   (if (and st.async-eora-demote? st.backing-open? (fx> st.eora-rank 0))
                     (begin
                       (set! st.refinement-queue
                             (append st.refinement-queue
                                     (list (make-elastic-refinement-job layer eid s.generation
                                                                        st.eora-rank st.power-iters))))
                       (set! st.refinements-enqueued (fx+ st.refinements-enqueued 1)))
                     (when (fx> st.eora-rank 0)
                       (fit-eora-residual! qg s.hot-gate 0 st.eora-rank iters: st.power-iters)
                       (fit-eora-residual! qu s.hot-up   0 st.eora-rank iters: st.power-iters)
                       (fit-eora-residual! qd s.hot-down 0 st.eora-rank iters: st.power-iters)
                       (set! st.eora-fits (fx+ st.eora-fits 3))
                       (%elastic-slab-tel! 1 3)))
                   (set! s.q2-gate qg) (set! s.q2-up qu) (set! s.q2-down qd)
                   (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
                   (set! st.hot-drops (fx+ st.hot-drops 1))))
               (set! s.tier 'q2-eora))
              ((eq? new-tier 'q2-warm)
               (when (q2-eora-matrix? s.q2-gate) (drop-eora-factors! s.q2-gate))
               (when (q2-eora-matrix? s.q2-up)   (drop-eora-factors! s.q2-up))
               (when (q2-eora-matrix? s.q2-down) (drop-eora-factors! s.q2-down))
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! st.eora-drops (fx+ st.eora-drops 1))
               (set! s.tier 'q2-warm))
              ((eq? new-tier 'cold-unloaded)
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! s.q2-gate  #f) (set! s.q2-up  #f) (set! s.q2-down  #f)
               (set! st.cold-drops (fx+ st.cold-drops 1))
               (set! s.tier 'cold-unloaded))
              ((or (eq? new-tier 'hot-resident) (eq? new-tier 'base-core))
               (when (not (f32vector? s.hot-gate))
                 (let-values (((ok? wg wu wd) (%read-expert-cold-alloc! store sl)))
                   (when ok?
                     (set! s.hot-gate wg) (set! s.hot-up wu) (set! s.hot-down wd)
                     (set! s.q2-gate #f) (set! s.q2-up #f) (set! s.q2-down #f)
                     (set! s.seal-valid? #t))))
               (set! s.tier new-tier)))
            (let* ((after (physical-elastic-moe-slab-live-bytes sl))
                   (freed (fxmax 0 (fx- before after))))
              (when (fx> freed 0)
                (set! st.physical-bytes-freed (+ st.physical-bytes-freed freed))
                (%elastic-slab-tel! 7 (fxmax 1 (fxquotient freed 1024))))
              freed)))))))

;; ── Tri-Backend GPU Indirect Dispatch Bridge & Host Fused Execution ──────────

(def (physical-elastic-moe-plan-gpu-dispatch (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                             (layer : :fixnum) (eid : :fixnum)
                                             (backend : :symbol) (grammar-constrained? : :boolean)
                                             group-size: (group-size 1))
  => elastic-gpu-dispatch-plan
  (let* ((sl     (physical-elastic-moe-slab-ref store layer eid))
         (bslot  (intent-moe-slot-ref bank layer eid))
         (tier   (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded))
         (exact? (intent-moe-bank-exact-lossless? bank)))
    (using (st store :- physical-elastic-moe-store)
      (if (not sl)
        (elastic-slab-plan-gpu-dispatch backend tier st.moed st.hdim 0 exact? grammar-constrained? #f group-size: group-size)
        (using (s sl :- physical-expert-slab)
          (let* ((q2-ok? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                           (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                                (verify-q2-eora-matrix-seal? s.q2-gate) (verify-q2-eora-matrix-seal? s.q2-up)
                                (verify-q2-eora-matrix-seal? s.q2-down)) #t))
                 (rk     (if (q2-eora-matrix? s.q2-gate) (q2-eora-matrix-rank s.q2-gate) 0)))
            (elastic-slab-plan-gpu-dispatch backend tier st.moed st.hdim rk exact? grammar-constrained?
                                            (and s.seal-valid? q2-ok?) group-size: group-size)))))))

(def (physical-elastic-moe-pack-gpu-dispatch-256b!
       (store : physical-elastic-moe-store) (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)
       (backend : :symbol) (grammar-constrained? : :boolean) (tape : :u8vector) (rec-idx : :fixnum)
       (pso-main : :fixnum) (pso-eora : :fixnum) (buf-weights : :fixnum) (buf-x : :fixnum)
       (buf-out : :fixnum) (buf-eora-u : :fixnum) (buf-eora-v : :fixnum) group-size: (group-size 1)) => :fixnum
  (let ((plan (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: group-size)))
    (elastic-slab-pack-gpu-dispatch-256b! plan tape rec-idx pso-main pso-eora buf-weights buf-x buf-out buf-eora-u buf-eora-v layer: layer eid: eid)))

(def (physical-elastic-moe-pack-layer-tape-256b!
       (store : physical-elastic-moe-store) (bank : intent-moe-bank) (layer : :fixnum) (chosen-eids : :list)
       (backend : :symbol) (grammar-constrained? : :boolean) (tape : :u8vector) (base-rec-idx : :fixnum)
       (max-records : :fixnum) (pso-main : :fixnum) (pso-eora : :fixnum) (buf-weights-fn : :procedure)
       (buf-x : :fixnum) (buf-out : :fixnum) (buf-eora-u-fn : :procedure) (buf-eora-v-fn : :procedure)
       group-sizes: (group-sizes #f)) => elastic-layer-moe-tape-receipt
  (let ((plans (cond
                 ((not (list? group-sizes))
                  (map (lambda (eid) (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: 1)) chosen-eids))
                 ((fx= (length group-sizes) (length chosen-eids))
                  (map (lambda (eid gs) (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: gs)) chosen-eids group-sizes))
                 (else '()))))
    (elastic-slab-pack-layer-moe-tape-256b! backend layer chosen-eids plans tape base-rec-idx max-records
                                            pso-main pso-eora buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)))

(def (%exec-exact-f32-expert-batch! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                    (xbs-vec : :vector) (gate-bs : :vector) (up-bs : :vector)
                                    (act-bs : :vector) (outs-vec : :vector) (m : :fixnum)
                                    (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)) => :void
  (let rlp ((r 0))
    (when (##fx< r moed)
      (let ((ro (##fx* r hdim)))
        (let jlp ((j 0))
          (when (##fx< j m)
            (let ((xb (##vector-ref xbs-vec j)))
              (##f32vector-set! (##vector-ref gate-bs j) r (dot-f32 wg ro xb 0 hdim))
              (##f32vector-set! (##vector-ref up-bs   j) r (dot-f32 wu ro xb 0 hdim)))
            (jlp (##fx+ j 1)))))
      (rlp (##fx+ r 1))))
  (let jlp ((j 0))
    (when (##fx< j m)
      (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) moed)
      (jlp (##fx+ j 1))))
  (let rlp ((r 0))
    (when (##fx< r hdim)
      (let ((ro (##fx* r moed)))
        (let jlp ((j 0))
          (when (##fx< j m)
            (##f32vector-set! (##vector-ref outs-vec j) r (dot-f32 wd ro (##vector-ref act-bs j) 0 moed))
            (jlp (##fx+ j 1)))))
      (rlp (##fx+ r 1))))
  (void))

(def (%exec-exact-f32-expert! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                              (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                              (act-b : :f32vector) (tmp-o : :f32vector)
                              (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)) => :void
  (let rlp ((r 0))
    (when (##fx< r moed)
      (let ((ro (##fx* r hdim)))
        (##f32vector-set! gate-b r (dot-f32 wg ro xb 0 hdim))
        (##f32vector-set! up-b   r (dot-f32 wu ro xb 0 hdim)))
      (rlp (##fx+ r 1))))
  (act-fn gate-b up-b act-b moed)
  (let rlp ((r 0))
    (when (##fx< r hdim)
      (##f32vector-set! tmp-o r (dot-f32 wd (##fx* r moed) act-b 0 moed))
      (rlp (##fx+ r 1))))
  (void))

(def (%slab-select-verified-path (bank : intent-moe-bank) (sl : physical-expert-slab)
                                 (layer : :fixnum) (eid : :fixnum) (grammar-constrained? : :boolean)) => :symbol
  (let* ((bslot (intent-moe-slot-ref bank layer eid))
         (tier  (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded)))
    (using (s sl :- physical-expert-slab)
      (let ((q2-ok? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                      (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                           (verify-q2-eora-matrix-seal? s.q2-gate) (verify-q2-eora-matrix-seal? s.q2-up)
                           (verify-q2-eora-matrix-seal? s.q2-down))
                      #t)))
        (elastic-slab-select-exec-path tier (intent-moe-bank-exact-lossless? bank)
                                       grammar-constrained? (and s.seal-valid? q2-ok?))))))

(def (%resolve-exact-f32-weights! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                                  (layer : :fixnum) (eid : :fixnum) (m : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
        (values s.hot-gate s.hot-up s.hot-down)
        (let ((hit (%exact-window-lookup store sl)))
          (if hit
            (begin
              (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
              (using (w hit :- exact-window-slot) (values w.gate w.up w.down)))
            (begin
              (set! st.exact-window-misses (fx+ st.exact-window-misses 1))
              (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
              (set! s.exact-access-count (fx+ s.exact-access-count m))
              (let ((vic (and (fx> st.exact-window-cap 0)
                              (%exact-window-select-victim store s.exact-access-count))))
                (if vic
                  (using (v vic :- exact-window-slot)
                    (set! v.valid? #f)
                    (unless (%read-expert-cold-into! store sl v.gate v.up v.down)
                      (physical-elastic-moe-exact-window-invalidate! store layer eid)
                      (error "physical-elastic-moe-exec-expert!: cold direct-ring seal failure" layer eid))
                    (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                    (set! v.layer s.layer) (set! v.eid s.eid) (set! v.generation s.generation)
                    (set! v.seal-u64 s.cold-seal-u64) (set! v.lru-tick st.exact-window-tick)
                    (set! v.access-count s.exact-access-count) (set! v.valid? #t)
                    (values v.gate v.up v.down))
                  (begin
                    (unless (%read-expert-cold-into! store sl st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)
                      (error "physical-elastic-moe-exec-expert!: cold direct-ring seal failure" layer eid))
                    (values st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)))))))))))

(def (physical-elastic-moe-exec-expert! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                        (layer : :fixnum) (eid : :fixnum)
                                        (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                                        (act-b : :f32vector) (tmp-o : :f32vector)
                                        (act-fn : :procedure) (grammar-constrained? : :boolean)) => :symbol
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (not sl) 'fail-closed
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let ((path (%slab-select-verified-path bank sl layer eid grammar-constrained?)))
            (cond
              ((eq? path 'fail-closed)
               (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
               (error "physical-elastic-moe-exec-expert!: fail-closed seal violation" layer eid))
              ((or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
               (q2-eora-matvec-f32! s.q2-gate xb gate-b st.scratch-vx)
               (q2-eora-matvec-f32! s.q2-up   xb up-b   st.scratch-vx)
               (act-fn gate-b up-b act-b st.moed)
               (q2-eora-matvec-f32! s.q2-down act-b tmp-o st.scratch-vx)
               (if (eq? path 'fused-q2-eora)
                 (begin (set! st.fused-q2-eora-execs (fx+ st.fused-q2-eora-execs 1)) (%elastic-slab-tel! 2 1))
                 (begin (set! st.fused-q2-warm-execs (fx+ st.fused-q2-warm-execs 1)) (%elastic-slab-tel! 3 1)))
               path)
              (else
               (set! st.exact-fp32-execs (fx+ st.exact-fp32-execs 1)) (%elastic-slab-tel! 4 1)
               (let-values (((wg wu wd) (%resolve-exact-f32-weights! store sl layer eid 1)))
                 (%exec-exact-f32-expert! wg wu wd xb gate-b up-b act-b tmp-o st.hdim st.moed act-fn))
               'exact-fp32))))))))

(def (physical-elastic-moe-exec-expert-batch! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                              (layer : :fixnum) (eid : :fixnum)
                                              (xbs-vec : :vector) (gate-bs : :vector) (up-bs : :vector)
                                              (act-bs : :vector) (outs-vec : :vector) (m : :fixnum)
                                              (act-fn : :procedure) (grammar-constrained? : :boolean)) => :symbol
  (cond
    ((fx<= m 0) 'empty)
    ((fx= m 1)
     (physical-elastic-moe-exec-expert! store bank layer eid (vector-ref xbs-vec 0) (vector-ref gate-bs 0)
                                        (vector-ref up-bs 0) (vector-ref act-bs 0) (vector-ref outs-vec 0)
                                        act-fn grammar-constrained?))
    (else
     (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
       (if (not sl) 'fail-closed
         (using (st store :- physical-elastic-moe-store)
           (using (s sl :- physical-expert-slab)
             (let ((path (%slab-select-verified-path bank sl layer eid grammar-constrained?)))
               (cond
                 ((eq? path 'fail-closed)
                  (set! st.seal-rejects (fx+ st.seal-rejects 1)) (%elastic-slab-tel! 6 1)
                  (error "physical-elastic-moe-exec-expert-batch!: fail-closed seal violation" layer eid))
                 ((or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
                  (q2-eora-matvec-batch-f32! s.q2-gate xbs-vec gate-bs m st.scratch-vx)
                  (q2-eora-matvec-batch-f32! s.q2-up   xbs-vec up-bs   m st.scratch-vx)
                  (let jlp ((j 0))
                    (when (##fx< j m)
                      (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) st.moed)
                      (jlp (##fx+ j 1))))
                  (q2-eora-matvec-batch-f32! s.q2-down act-bs outs-vec m st.scratch-vx)
                  (if (eq? path 'fused-q2-eora)
                    (begin (set! st.fused-q2-eora-execs (fx+ st.fused-q2-eora-execs m)) (%elastic-slab-tel! 2 m))
                    (begin (set! st.fused-q2-warm-execs (fx+ st.fused-q2-warm-execs m)) (%elastic-slab-tel! 3 m)))
                  path)
                 (else
                  (set! st.exact-fp32-execs (fx+ st.exact-fp32-execs m)) (%elastic-slab-tel! 4 m)
                  (let-values (((wg wu wd) (%resolve-exact-f32-weights! store sl layer eid m)))
                    (%exec-exact-f32-expert-batch! wg wu wd xbs-vec gate-bs up-bs act-bs outs-vec
                                                   m st.hdim st.moed act-fn))
                  'exact-fp32))))))))))

(def (physical-elastic-moe-store-stats (store : physical-elastic-moe-store)) => :list
  (using (st store :- physical-elastic-moe-store)
    (list (cons 'live-physical-bytes (physical-elastic-moe-store-live-bytes store))
          (cons 'exact-window-live-bytes (physical-elastic-moe-exact-window-live-bytes store))
          (cons 'exact-window-cap st.exact-window-cap) (cons 'exact-window-hits st.exact-window-hits)
          (cons 'exact-window-misses st.exact-window-misses)
          (cons 'exact-window-invalidations st.exact-window-invalidations)
          (cons 'ring-cap-bytes st.ring-cap-bytes) (cons 'backing-size st.backing-size)
          (cons 'q2-packs st.q2-packs) (cons 'eora-fits st.eora-fits)
          (cons 'hot-drops st.hot-drops) (cons 'eora-drops st.eora-drops) (cons 'cold-drops st.cold-drops)
          (cons 'cold-direct-reads st.cold-direct-reads) (cons 'cold-ring-chunks st.cold-ring-chunks)
          (cons 'fused-q2-eora-execs st.fused-q2-eora-execs) (cons 'fused-q2-warm-execs st.fused-q2-warm-execs)
          (cons 'exact-fp32-execs st.exact-fp32-execs) (cons 'seal-rejects st.seal-rejects)
          (cons 'physical-bytes-freed st.physical-bytes-freed)
          (cons 'pending-refinements (length st.refinement-queue))
          (cons 'refinements-enqueued st.refinements-enqueued)
          (cons 'refinements-installed st.refinements-installed)
          (cons 'refinements-stale-rejected st.refinements-stale-rejected))))
