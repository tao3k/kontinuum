;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-backing
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic MoE Contract Prototype, Lock-Free 128B `still` Telemetry,
;;; Typed Slab/Store Records, Scan-Resistant Bounded Exact-Window Cache, and
;;; Word-Wide Sealed `HostBlockDeviceCap.` Direct-Ring Cold Backing (< 400 LOC).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open host-block-device-seek
                 host-block-device-read host-block-device-write host-block-device-close!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join! host-thread-current
                 host-thread-send host-thread-receive host-thread-yield!
                 hermetic-virtual-thread?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32vector-blit-to-u8-le! u8-le-blit-to-f32vector!)
        :tao3k/kontinuum/std/telemetry/objects
        "./intent-moe-residency.ss"
        "./uma-coexistent-moe-governor.ss"
        "./elastic-slab-kernels.ss")

(export
  PhysicalElasticMoeSlabProto.
  (struct-out elastic-refinement-job)
  (struct-out exact-window-slot)
  (struct-out async-lookahead-stage-slot)
  (struct-out async-lookahead-handle)
  (struct-out physical-expert-slab)
  (struct-out physical-elastic-moe-store)
  default-physical-elastic-slab-telemetry-sink
  elastic-slab-record-telemetry!
  physical-elastic-slab-metrics
  reset-physical-elastic-slab-metrics!
  physical-elastic-moe-slab-live-bytes
  physical-elastic-moe-store-live-bytes
  physical-elastic-moe-slab-ref
  physical-elastic-moe-exact-window-live-bytes
  physical-elastic-moe-exact-window-invalidate!
  physical-elastic-clear-slab-prepack!
  physical-elastic-slab-prepack-valid?
  physical-elastic-exact-window-find
  physical-elastic-exact-window-lookup
  physical-elastic-exact-window-select-victim
  physical-elastic-moe-prefetch-exact-window!
  physical-elastic-moe-start-async-lookahead!
  physical-elastic-moe-await-async-lookahead!
  create-physical-elastic-moe-store
  physical-elastic-moe-store-close!
  physical-elastic-write-cold-backing!
  physical-elastic-read-cold-into!
  physical-elastic-read-cold-alloc!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (PhysicalElasticMoeSlabProto. self
       [OsCoexistentElasticMoeProto. ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:             'edvm-physical-elastic-moe-slab
  implementation-name:      'physical-elastic-lowbit-eora-direct-ring-moe-slab
  zero-ulp-exact?:          #t
  default-eora-rank:        2
  default-power-iters:      3
  default-ring-cap-bytes:      16777216
  default-exact-window-cap:    4
  default-async-stage-cap:     2
  max-async-stage-cap:         4
  recommended-min-async-bytes: 1048576)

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
        incremental-sealed-sidecar-prepack-o1-yield
        deterministic-pythagorean-eora-residual
        zero-alloc-fused-q2-eora-matvec
        vectorized-quad-lut-row-aligned-matvec
        two-phase-nonblocking-eora-refinement
        bounded-exact-window-cold-ring-cache
        cross-layer-bounded-exact-window-lookahead
        overlapped-async-cold-ring-lookahead-lane
        pin-protected-parallel-exact-window-smp
        persistent-zero-spawn-async-lookahead-worker
        shannon-transfer-cost-async-gate
        atomic-coalesced-tri-backend-layer-tape-256b
        tri-backend-indirect-gpu-dispatch-256b
        host-block-device-bounded-direct-ring))))

(force-object PhysicalElasticMoeSlabProto.)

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

(def (elastic-slab-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0) (telemetry-sink-record-slot! default-physical-elastic-slab-telemetry-sink slot delta))
  (void))

(def (%elastic-slab-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-physical-elastic-slab-telemetry-sink slot))) s))

(def (physical-elastic-slab-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%elastic-slab-tel-ref (cdr kv)))) +elastic-slab-tel-slots+))

(def (reset-physical-elastic-slab-metrics!) => :void
  (telemetry-sink-reset! default-physical-elastic-slab-telemetry-sink) (void))

(defstruct elastic-refinement-job
  ((layer : :fixnum) (eid : :fixnum) (target-gen : :fixnum) (req-rank : :fixnum) (iters : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#elastic-refinement-job)

(defstruct exact-window-slot
  ((valid? : :boolean) (layer : :fixnum) (eid : :fixnum)
   (generation : :fixnum) (seal-u64 : :integer) (lru-tick : :fixnum)
   (access-count : :fixnum) (pin-count : :fixnum) (gate : :t) (up : :t) (down : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#exact-window-slot)

(defstruct async-lookahead-stage-slot
  ((gate : :f32vector) (up : :f32vector) (down : :f32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#async-lookahead-stage-slot)

(defstruct async-lookahead-handle
  ((thread : :t) (epoch : :fixnum) (bank : intent-moe-bank) (layer : :fixnum)
   (force-exact? : :boolean) (jobs-count : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#async-lookahead-handle)

(defstruct physical-expert-slab
  ((layer : :fixnum) (eid : :fixnum) (tier : :symbol) (generation : :fixnum)
   (hot-gate : :t) (hot-up : :t) (hot-down : :t)
   (q2-gate : :t) (q2-up : :t) (q2-down : :t)
   (prepack-gen : :fixnum) (prepack-q2-gate : :t) (prepack-q2-up : :t) (prepack-q2-down : :t)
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
   (exact-window-hits : :fixnum) (exact-window-misses : :fixnum)
   (exact-window-invalidations : :fixnum) (exact-window-prefetches : :fixnum)
   (async-backing-dev : :t) (async-ring-u8 : :t) (async-stage-cap : :fixnum) (async-stage-slots : :t)
   (async-worker-th : :t) (async-reply-box : :t) (async-worker-epoch : :fixnum) (async-worker-spawns : :fixnum)
   (min-async-bytes : :fixnum) (async-lookahead-cost-skips : :fixnum)
   (async-inflight : :t) (async-lookahead-launches : :fixnum)
   (async-lookahead-commits : :fixnum) (async-lookahead-stale-drops : :fixnum)
   (async-lookahead-seal-drops : :fixnum)
   (prepack-cursor : :fixnum) (prepack-builds : :fixnum)
   (prepack-hits : :fixnum) (prepack-stale-drops : :fixnum)
   (async-eora-demote? : :boolean) (refinement-queue : :list)
   (refinements-enqueued : :fixnum) (refinements-installed : :fixnum) (refinements-stale-rejected : :fixnum)
   (q2-packs : :fixnum) (eora-fits : :fixnum) (hot-drops : :fixnum) (eora-drops : :fixnum)
   (cold-drops : :fixnum) (cold-direct-reads : :fixnum) (cold-ring-chunks : :fixnum)
   (fused-q2-eora-execs : :fixnum) (fused-q2-warm-execs : :fixnum) (exact-fp32-execs : :fixnum)
   (seal-rejects : :fixnum) (physical-bytes-freed : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#physical-elastic-moe-store)

(def (physical-elastic-clear-slab-prepack! (sl : physical-expert-slab)) => :void
  (using (s sl :- physical-expert-slab)
    (set! s.prepack-gen 0)
    (set! s.prepack-q2-gate #f)
    (set! s.prepack-q2-up #f)
    (set! s.prepack-q2-down #f))
  (void))

(def (physical-elastic-slab-prepack-valid? (sl : physical-expert-slab) (expected-gen : :fixnum)) => :boolean
  (using (s sl :- physical-expert-slab)
    (and (fx= s.prepack-gen expected-gen)
         (q2-eora-matrix? s.prepack-q2-gate)
         (q2-eora-matrix? s.prepack-q2-up)
         (q2-eora-matrix? s.prepack-q2-down)
         (verify-q2-eora-matrix-seal? s.prepack-q2-gate)
         (verify-q2-eora-matrix-seal? s.prepack-q2-up)
         (verify-q2-eora-matrix-seal? s.prepack-q2-down))))

(def (physical-elastic-moe-slab-live-bytes (sl : physical-expert-slab)) => :fixnum
  (using (s sl :- physical-expert-slab)
    (fx+ (if (f32vector? s.hot-gate) (fx* (f32vector-length s.hot-gate) 4) 0)
         (fx+ (if (f32vector? s.hot-up) (fx* (f32vector-length s.hot-up) 4) 0)
              (fx+ (if (f32vector? s.hot-down) (fx* (f32vector-length s.hot-down) 4) 0)
                   (fx+ (if (q2-eora-matrix? s.q2-gate) (elastic-slab-matrix-live-bytes s.q2-gate) 0)
                        (fx+ (if (q2-eora-matrix? s.q2-up) (elastic-slab-matrix-live-bytes s.q2-up) 0)
                             (fx+ (if (q2-eora-matrix? s.q2-down) (elastic-slab-matrix-live-bytes s.q2-down) 0)
                                  (fx+ (if (q2-eora-matrix? s.prepack-q2-gate) (elastic-slab-matrix-live-bytes s.prepack-q2-gate) 0)
                                       (fx+ (if (q2-eora-matrix? s.prepack-q2-up) (elastic-slab-matrix-live-bytes s.prepack-q2-up) 0)
                                            (if (q2-eora-matrix? s.prepack-q2-down) (elastic-slab-matrix-live-bytes s.prepack-q2-down) 0)))))))))))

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

(def (physical-elastic-exact-window-find (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (or (fx<= st.exact-window-cap 0) (not s.seal-valid?))
        #f
        (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
          (let lp ((i 0))
            (if (fx>= i wcap) #f
              (let ((ws (vector-ref wvec i)))
                (if (and (exact-window-slot? ws)
                         (exact-window-slot-valid? ws)
                         (fx= (exact-window-slot-layer ws) s.layer)
                         (fx= (exact-window-slot-eid ws) s.eid)
                         (fx= (exact-window-slot-generation ws) s.generation)
                         (= (exact-window-slot-seal-u64 ws) s.cold-seal-u64))
                  ws (lp (fx+ i 1)))))))))))

(def (physical-elastic-exact-window-lookup (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (let ((ws (physical-elastic-exact-window-find store sl)))
    (when ws
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
          (set! s.exact-access-count (fx+ s.exact-access-count 1))
          (set! (exact-window-slot-lru-tick ws) st.exact-window-tick)
          (set! (exact-window-slot-access-count ws) s.exact-access-count)
          (set! st.exact-window-hits (fx+ st.exact-window-hits 1)))))
    ws))

(def (%exact-window-better-victim? (cur-layer : :fixnum) (allow-stale? : :boolean)
                                   (cand : exact-window-slot) (best : exact-window-slot)) => :boolean
  (using (c cand :- exact-window-slot)
    (using (b best :- exact-window-slot)
      (let ((cs (and allow-stale? (fx>= cur-layer 0) (not (fx= c.layer cur-layer))))
            (bs (and allow-stale? (fx>= cur-layer 0) (not (fx= b.layer cur-layer)))))
        (cond
          ((and cs (not bs)) #t)
          ((and (not cs) bs) #f)
          ((and cs bs) (fx< c.lru-tick b.lru-tick))
          (else (or (fx< c.access-count b.access-count)
                    (and (fx= c.access-count b.access-count) (fx< c.lru-tick b.lru-tick)))))))))

(def (physical-elastic-exact-window-select-victim (store : physical-elastic-moe-store) (cand-freq : :fixnum)
                                                  cur-layer: (cur-layer -1)
                                                  allow-stale-layer?: (allow-stale? #f)
                                                  stale-tie-only?: (stale-tie? #f))
  (using (st store :- physical-elastic-moe-store)
    (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
      (let lp ((i 0) (best #f))
        (if (fx>= i wcap)
          (if (exact-window-slot? best)
            (using (b best :- exact-window-slot)
              (let ((stale? (and allow-stale? (fx>= cur-layer 0) (not (fx= b.layer cur-layer)))))
                (if (or (and stale? (or (not stale-tie?) (fx>= cand-freq b.access-count)))
                        (fx> cand-freq b.access-count))
                  best #f)))
            #f)
          (let ((ws (vector-ref wvec i)))
            (cond
              ((not (exact-window-slot? ws))
               (let* ((n1 (fxmax 1 (fx* st.moed st.hdim))) (n3 (fxmax 1 (fx* st.hdim st.moed)))
                      (nw (make-exact-window-slot #f -1 -1 0 0 0 0 0
                                                  (make-f32vector n1 0.0)
                                                  (make-f32vector n1 0.0)
                                                  (make-f32vector n3 0.0))))
                 (vector-set! wvec i nw) nw))
              ((fx> (exact-window-slot-pin-count ws) 0) (lp (fx+ i 1) best))
              ((not (exact-window-slot-valid? ws)) ws)
              (else
               (lp (fx+ i 1)
                   (if (or (not best) (%exact-window-better-victim? cur-layer allow-stale? ws best))
                     ws best))))))))))

(def (create-physical-elastic-moe-store (n-layers : :fixnum) (n-experts : :fixnum)
                                        (hdim : :fixnum) (moed : :fixnum)
                                        eora-rank: (rk-opt #f) power-iters: (it-opt #f)
                                        ring-cap-bytes: (rcap-opt #f) backing-path: (bpath "")
                                        async-eora-demote?: (async-eora? #f)
                                        exact-window-cap: (wcap-opt #f)
                                        async-stage-cap: (acap-opt #f)
                                        min-async-bytes: (min-ab-opt 0)
                                        proto: (proto PhysicalElasticMoeSlabProto.))
  => physical-elastic-moe-store
  (let* ((nl   (fxmax 1 n-layers)) (ne (fxmax 1 n-experts))
         (rk   (fxmax 0 (or rk-opt (:- (.@ proto default-eora-rank) :fixnum))))
         (its  (fxmax 1 (or it-opt (:- (.@ proto default-power-iters) :fixnum))))
         (rcap (fxmax 1024 (or rcap-opt (:- (.@ proto default-ring-cap-bytes) :fixnum))))
         (wcap (fxmax 0 (or wcap-opt (:- (.@ proto default-exact-window-cap) :fixnum))))
         (acap (fxmin (:- (.@ proto max-async-stage-cap) :fixnum)
                      (fxmax 1 (or acap-opt (:- (.@ proto default-async-stage-cap) :fixnum)))))
         (minb (fxmax 0 (if (fixnum? min-ab-opt) min-ab-opt 0)))
         (ring (make-u8vector rcap 0))
         (dev  (if (and (string? bpath) (fx> (string-length bpath) 0)) (host-block-device-open bpath #t) #f))
         (n1   (fxmax 1 (fx* moed hdim))) (n3 (fxmax 1 (fx* hdim moed)))
         (lvec (make-vector nl #f)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((svec (make-vector ne #f)))
          (let elp ((e 0))
            (when (fx< e ne)
              (vector-set! svec e
                (make-physical-expert-slab l e 'cold-unloaded 0 #f #f #f #f #f #f 0 #f #f #f 0 0 0 #t 0))
              (elp (fx+ e 1))))
          (vector-set! lvec l svec))
        (llp (fx+ l 1))))
    (make-physical-elastic-moe-store
      proto nl ne hdim moed rk its rcap ring bpath dev 0 (and dev #t)
      lvec (make-f32vector (fxmax 1 rk) 0.0)
      (make-f32vector n1 0.0) (make-f32vector n1 0.0) (make-f32vector n3 0.0)
      wcap (make-vector wcap #f) 0 0 0 0 0
      #f #f acap #f #f #f 0 0 minb 0 #f 0 0 0 0
      0 0 0 0
      (and async-eora? #t) '() 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (physical-elastic-moe-store-close! (store : physical-elastic-moe-store)) => :void
  (using (st store :- physical-elastic-moe-store)
    (when (async-lookahead-handle? st.async-inflight)
      (try (physical-elastic-moe-await-async-lookahead! store) (catch (_e) (set! st.async-inflight #f))))
    (when st.async-worker-th
      (let ((wth st.async-worker-th))
        (set! st.async-worker-th #f)
        (try
          (host-thread-send wth 'shutdown)
          (host-thread-join! wth)
          (catch (_e) (void)))))
    (when st.async-backing-dev
      (host-block-device-close! st.async-backing-dev)
      (set! st.async-backing-dev #f))
    (set! st.async-ring-u8 #f)
    (set! st.async-stage-slots #f)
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

;; Segmented bulk IEEE-754 FP32 <-> bounded cold staging ring helpers.
;; Exact partition across `(wg [0..n1), wu [n1..n1+n2), wd [n1+n2..tot-f))`
;; preserving byte-identical layout and 64-bit word-wide FNV seal parity.
(def (%pack-tri-f32-chunk-to-ring! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                   (n1 : :fixnum) (n2 : :fixnum) (tot-f : :fixnum)
                                   (fi : :fixnum) (ch-f : :fixnum) (ring : :u8vector)) => :void
  (let ((n12 (fx+ n1 n2)) (cur fi) (off 0))
    (when (and (fx< cur n1) (fx< off ch-f))
      (let ((take (fxmin (fx- n1 cur) (fx- ch-f off))))
        (f32vector-blit-to-u8-le! wg cur ring (fx* off 4) take)
        (set! cur (fx+ cur take))
        (set! off (fx+ off take))))
    (when (and (fx>= cur n1) (fx< cur n12) (fx< off ch-f))
      (let ((take (fxmin (fx- n12 cur) (fx- ch-f off))))
        (f32vector-blit-to-u8-le! wu (fx- cur n1) ring (fx* off 4) take)
        (set! cur (fx+ cur take))
        (set! off (fx+ off take))))
    (when (and (fx>= cur n12) (fx< cur tot-f) (fx< off ch-f))
      (let ((take (fxmin (fx- tot-f cur) (fx- ch-f off))))
        (f32vector-blit-to-u8-le! wd (fx- cur n12) ring (fx* off 4) take))))
  (void))

(def (%unpack-ring-chunk-to-tri-f32! (ring : :u8vector) (fi : :fixnum) (ch-f : :fixnum)
                                     (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                     (n1 : :fixnum) (n2 : :fixnum) (tot-f : :fixnum)) => :void
  (let ((n12 (fx+ n1 n2)) (cur fi) (off 0))
    (when (and (fx< cur n1) (fx< off ch-f))
      (let ((take (fxmin (fx- n1 cur) (fx- ch-f off))))
        (u8-le-blit-to-f32vector! ring (fx* off 4) wg cur take)
        (set! cur (fx+ cur take))
        (set! off (fx+ off take))))
    (when (and (fx>= cur n1) (fx< cur n12) (fx< off ch-f))
      (let ((take (fxmin (fx- n12 cur) (fx- ch-f off))))
        (u8-le-blit-to-f32vector! ring (fx* off 4) wu (fx- cur n1) take)
        (set! cur (fx+ cur take))
        (set! off (fx+ off take))))
    (when (and (fx>= cur n12) (fx< cur tot-f) (fx< off ch-f))
      (let ((take (fxmin (fx- tot-f cur) (fx- ch-f off))))
        (u8-le-blit-to-f32vector! ring (fx* off 4) wd (fx- cur n12) take))))
  (void))

(def (physical-elastic-write-cold-backing! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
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
              (%pack-tri-f32-chunk-to-ring! wg wu wd n1 n2 tot-f fi ch-f ring)
              (host-block-device-write st.backing-dev ring 0 ch-b)
              (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi ring 0 ch-b)))
                (flp (fx+ fi ch-f) lo1 hi1))))))))
  (void))

(def (physical-elastic-read-cold-into! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                                       (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)) => :boolean
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (let* ((tot-b s.cold-bytes) (off0 s.cold-offset)
             (rcap (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4))))
        (if (or (not st.backing-open?) (not st.backing-dev)
                (fx<= tot-b 0) (< off0 0) (> (+ off0 tot-b) st.backing-size))
          (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1))
                 (elastic-slab-record-telemetry! 6 1) #f)
          (let* ((n1 (fx* st.moed st.hdim)) (n2 n1) (tot-f (fxquotient tot-b 4)) (ring st.ring-u8)
                 (lo0 (fxand (fx* (fxxor (fxand (fx* (fxxor 2166136261 s.layer) 16777619) #xFFFFFFFF) s.eid) 16777619) #xFFFFFFFF))
                 (hi0 (fxand (fx* (fxxor (fxand (fx* (fxxor 331804471 s.eid) 16777619) #xFFFFFFFF) s.layer) 16777619) #xFFFFFFFF)))
            (host-block-device-seek st.backing-dev off0 'set)
            (let lp ((done-b 0) (lo lo0) (hi hi0))
              (if (fx>= done-b tot-b)
                (if (= (bitwise-ior (arithmetic-shift hi 32) lo) s.cold-seal-u64)
                  (begin (set! st.cold-direct-reads (fx+ st.cold-direct-reads 1))
                         (elastic-slab-record-telemetry! 5 1) #t)
                  (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1))
                         (elastic-slab-record-telemetry! 6 1) #f))
                (let* ((ch-b (fxmin (fx- tot-b done-b) rcap))
                       (got  (host-block-device-read st.backing-dev ring 0 ch-b)))
                  (if (or (not (fixnum? got)) (not (fx= got ch-b)))
                    (begin (set! s.seal-valid? #f) (set! st.seal-rejects (fx+ st.seal-rejects 1))
                           (elastic-slab-record-telemetry! 6 1) #f)
                    (let ((fi0 (fxquotient done-b 4)) (ch-f (fxquotient ch-b 4)))
                      (set! st.cold-ring-chunks (fx+ st.cold-ring-chunks 1))
                      (%unpack-ring-chunk-to-tri-f32! ring fi0 ch-f wg wu wd n1 n2 tot-f)
                      (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi ring 0 ch-b)))
                        (lp (fx+ done-b ch-b) lo1 hi1)))))))))))))

(def (physical-elastic-read-cold-alloc! (store : physical-elastic-moe-store) (sl : physical-expert-slab))
  (using (st store :- physical-elastic-moe-store)
    (let* ((n1 (fx* st.moed st.hdim)) (n3 (fx* st.hdim st.moed))
           (wg (make-f32vector n1 0.0)) (wu (make-f32vector n1 0.0)) (wd (make-f32vector n3 0.0)))
      (if (physical-elastic-read-cold-into! store sl wg wu wd)
        (values #t wg wu wd)
        (values #f #f #f #f)))))

(def (physical-elastic-moe-prefetch-exact-window! (store : physical-elastic-moe-store)
                                                  (bank : intent-moe-bank)
                                                  (layer : :fixnum)
                                                  (eids : :list)
                                                  max-admit: (max-admit 2)
                                                  force-exact?: (force-exact? #f)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (if (or (fx<= st.exact-window-cap 0) (fx<= max-admit 0)
            (not st.backing-open?) (not st.backing-dev)
            (not (eq? (intent-moe-bank-coexist-regime bank) 'nominal))
            (and (not force-exact?) (not (intent-moe-bank-exact-lossless? bank))))
      0
      (let lp ((es eids) (admitted 0))
        (if (or (null? es) (fx>= admitted max-admit))
          admitted
          (let ((sl (physical-elastic-moe-slab-ref store layer (car es))))
            (if (or (not sl)
                    (f32vector? (physical-expert-slab-hot-gate sl))
                    (not (physical-expert-slab-seal-valid? sl))
                    (physical-elastic-exact-window-find store sl))
              (lp (cdr es) admitted)
              (using (s sl :- physical-expert-slab)
                (let* ((cfreq (fxmax 1 s.exact-access-count))
                       (vic   (physical-elastic-exact-window-select-victim store cfreq)))
                  (if (not vic)
                    (lp (cdr es) admitted)
                    (using (v vic :- exact-window-slot)
                      (set! v.valid? #f)
                      (if (physical-elastic-read-cold-into! store sl v.gate v.up v.down)
                        (begin
                          (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                          (set! v.layer s.layer) (set! v.eid s.eid)
                          (set! v.generation s.generation) (set! v.seal-u64 s.cold-seal-u64)
                          (set! v.lru-tick st.exact-window-tick) (set! v.access-count cfreq)
                          (set! v.valid? #t)
                          (set! st.exact-window-prefetches (fx+ st.exact-window-prefetches 1))
                          (lp (cdr es) (fx+ admitted 1)))
                        (lp (cdr es) admitted)))))))))))))

;; Overlapped Async Cross-Layer (`l -> l+1`) Cold-Ring Lookahead Lane:
;; Uses a dedicated secondary `HostBlockDeviceCap.` handle, disjoint staging ring,
;; and disjoint stage buffers so Layer `l` compute overlaps cold I/O + 64-bit seal
;; verification with zero shared mutable state; main thread atomically commits on join.
(def (%async-read-cold-into-stage! dev (ring : :u8vector) (rcap : :fixnum)
                                   (n1 : :fixnum) (n2 : :fixnum)
                                   (layer : :fixnum) (eid : :fixnum)
                                   (off0 : :integer) (tot-b : :fixnum) (expected-seal : :integer)
                                   (wg : :f32vector) (wu : :f32vector) (wd : :f32vector))
  (let* ((lo0 (fxand (fx* (fxxor (fxand (fx* (fxxor 2166136261 layer) 16777619) #xFFFFFFFF) eid) 16777619) #xFFFFFFFF))
         (hi0 (fxand (fx* (fxxor (fxand (fx* (fxxor 331804471 eid) 16777619) #xFFFFFFFF) layer) 16777619) #xFFFFFFFF)))
    (host-block-device-seek dev off0 'set)
    (let lp ((done-b 0) (lo lo0) (hi hi0) (chunks 0))
      (if (fx>= done-b tot-b)
        (values (= (bitwise-ior (arithmetic-shift hi 32) lo) expected-seal) chunks)
        (let* ((ch-b (fxmin (fx- tot-b done-b) rcap))
               (got  (host-block-device-read dev ring 0 ch-b)))
          (if (or (not (fixnum? got)) (not (fx= got ch-b)))
            (values #f chunks)
            (let ((fi0 (fxquotient done-b 4)) (ch-f (fxquotient ch-b 4)) (tot-f (fxquotient tot-b 4)))
              (%unpack-ring-chunk-to-tri-f32! ring fi0 ch-f wg wu wd n1 n2 tot-f)
              (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi ring 0 ch-b)))
                (lp (fx+ done-b ch-b) lo1 hi1 (fx+ chunks 1))))))))))

(def (%async-lookahead-worker-loop)
  (let lp ()
    (let ((msg (host-thread-receive)))
      (unless (eq? msg 'shutdown)
        (let ((epoch (vector-ref msg 0)) (rbox (vector-ref msg 1))
              (dev (vector-ref msg 2)) (ring (vector-ref msg 3)) (rcap (vector-ref msg 4))
              (n1 (vector-ref msg 5)) (ordered (vector-ref msg 6)) (stages (vector-ref msg 7))
              (err #f) (receipts '()))
          (try
            (set! receipts
                  (let rlp ((js ordered) (si 0) (acc '()))
                    (if (null? js)
                      (reverse acc)
                      (let* ((jb (car js)) (sg (vector-ref stages si)))
                        (using (ssg sg :- async-lookahead-stage-slot)
                          (let-values (((ok? chunks)
                                        (%async-read-cold-into-stage!
                                          dev ring rcap n1 n1
                                          (vector-ref jb 0) (vector-ref jb 1)
                                          (vector-ref jb 3) (vector-ref jb 4)
                                          (vector-ref jb 5)
                                          ssg.gate ssg.up ssg.down)))
                            (rlp (cdr js) (fx+ si 1)
                                 (cons (vector (vector-ref jb 0) (vector-ref jb 1)
                                               (vector-ref jb 2) (vector-ref jb 5)
                                               (vector-ref jb 6) ok? chunks sg)
                                       acc))))))))
            (catch (e) (set! err e)))
          (vector-set! rbox 1 err)
          (vector-set! rbox 2 receipts)
          (atomic-fxbox-set! (vector-ref rbox 0) epoch (memory-order release)))
        (lp)))))

(def (%ensure-async-staging! (store : physical-elastic-moe-store)) => :boolean
  (using (st store :- physical-elastic-moe-store)
    (if (or (not st.backing-open?) (fx= (string-length st.backing-path) 0)
            (hermetic-virtual-thread? (host-thread-current)))
      #f
      (begin
        (unless st.async-backing-dev
          (set! st.async-backing-dev (host-block-device-open st.backing-path #f)))
        (unless (u8vector? st.async-ring-u8)
          (set! st.async-ring-u8 (make-u8vector st.ring-cap-bytes 0)))
        (unless (vector? st.async-stage-slots)
          (let* ((cap st.async-stage-cap)
                 (n1  (fxmax 1 (fx* st.moed st.hdim)))
                 (n3  (fxmax 1 (fx* st.hdim st.moed)))
                 (sv  (make-vector cap #f)))
            (let ilp ((i 0))
              (when (fx< i cap)
                (vector-set! sv i (make-async-lookahead-stage-slot (make-f32vector n1 0.0) (make-f32vector n1 0.0) (make-f32vector n3 0.0)))
                (ilp (fx+ i 1))))
            (set! st.async-stage-slots sv)))
        (unless (vector? st.async-reply-box)
          (set! st.async-reply-box (vector (make-atomic-fxbox 0) #f '())))
        (when (and st.async-backing-dev (not st.async-worker-th))
          (set! st.async-worker-th
                (host-thread-spawn/name 'edvm-async-cold-lookahead-worker %async-lookahead-worker-loop))
          (set! st.async-worker-spawns (fx+ st.async-worker-spawns 1)))
        (and st.async-backing-dev st.async-worker-th (vector? st.async-reply-box))))))

(def (physical-elastic-moe-await-async-lookahead! (store : physical-elastic-moe-store)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (let ((h st.async-inflight))
      (if (not (async-lookahead-handle? h))
        0
        (begin
          (set! st.async-inflight #f)
          (let* ((exp-ep   (async-lookahead-handle-epoch h))
                 (rbox     st.async-reply-box)
                 (flag     (vector-ref rbox 0)))
            (let wlp ()
              (unless (fx= (atomic-fxbox-ref flag (memory-order acquire)) exp-ep)
                (host-thread-yield!)
                (wlp)))
            (let* ((werr     (vector-ref rbox 1))
                   (receipts (vector-ref rbox 2))
                   (bank     (async-lookahead-handle-bank h))
                   (force?   (async-lookahead-handle-force-exact? h)))
              (vector-set! rbox 1 #f)
              (vector-set! rbox 2 '())
              (when werr (raise werr))
              (let lp ((rs (if (list? receipts) receipts '())) (committed 0))
                (if (null? rs)
                  committed
                  (let* ((rc       (car rs))
                         (layer    (vector-ref rc 0)) (eid       (vector-ref rc 1))
                         (snap-gen (vector-ref rc 2)) (snap-seal (vector-ref rc 3))
                         (cfreq    (vector-ref rc 4)) (ok?       (vector-ref rc 5))
                         (chunks   (vector-ref rc 6)) (stage     (vector-ref rc 7))
                         (sl       (physical-elastic-moe-slab-ref store layer eid)))
                    (set! st.cold-ring-chunks (fx+ st.cold-ring-chunks chunks))
                    (if (not ok?)
                      (begin
                        (when (and sl (fx= (physical-expert-slab-generation sl) snap-gen))
                          (set! (physical-expert-slab-seal-valid? sl) #f))
                        (set! st.async-lookahead-seal-drops (fx+ st.async-lookahead-seal-drops 1))
                        (set! st.seal-rejects (fx+ st.seal-rejects 1))
                        (elastic-slab-record-telemetry! 6 1)
                        (lp (cdr rs) committed))
                      (begin
                        (set! st.cold-direct-reads (fx+ st.cold-direct-reads 1))
                        (elastic-slab-record-telemetry! 5 1)
                        (if (or (not sl)
                                (not (eq? (intent-moe-bank-coexist-regime bank) 'nominal))
                                (and (not force?) (not (intent-moe-bank-exact-lossless? bank)))
                                (not (fx= (physical-expert-slab-generation sl) snap-gen))
                                (not (= (physical-expert-slab-cold-seal-u64 sl) snap-seal))
                                (not (physical-expert-slab-seal-valid? sl))
                                (f32vector? (physical-expert-slab-hot-gate sl))
                                (physical-elastic-exact-window-find store sl))
                          (begin
                            (set! st.async-lookahead-stale-drops (fx+ st.async-lookahead-stale-drops 1))
                            (lp (cdr rs) committed))
                          (let ((vic (physical-elastic-exact-window-select-victim
                                       store cfreq cur-layer: layer allow-stale-layer?: #t)))
                            (if (not (exact-window-slot? vic))
                              (lp (cdr rs) committed)
                              (using (v vic :- exact-window-slot)
                                (using (sg stage :- async-lookahead-stage-slot)
                                  (let ((og v.gate) (ou v.up) (od v.down))
                                    (set! v.valid? #f)
                                    (set! v.gate sg.gate) (set! v.up sg.up) (set! v.down sg.down)
                                    (set! sg.gate og) (set! sg.up ou) (set! sg.down od)
                                    (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                                    (set! v.layer layer) (set! v.eid eid)
                                    (set! v.generation snap-gen) (set! v.seal-u64 snap-seal)
                                    (set! v.lru-tick st.exact-window-tick) (set! v.access-count cfreq)
                                    (set! v.valid? #t)
                                    (set! st.exact-window-prefetches (fx+ st.exact-window-prefetches 1))
                                    (set! st.async-lookahead-commits (fx+ st.async-lookahead-commits 1))
                                    (lp (cdr rs) (fx+ committed 1))))))))))))))))))))

(def (%exact-window-can-admit? (store : physical-elastic-moe-store) (cand-freq : :fixnum)
                               (cur-layer : :fixnum := -1) (allow-stale? : :boolean := #f)) => :boolean
  (using (st store :- physical-elastic-moe-store)
    (let ((wvec st.exact-window-slots) (wcap st.exact-window-cap))
      (let lp ((i 0) (best-freq 2147483647))
        (if (fx>= i wcap)
          (fx> cand-freq best-freq)
          (let ((ws (vector-ref wvec i)))
            (cond
              ((not (exact-window-slot? ws)) #t)
              ((fx> (exact-window-slot-pin-count ws) 0) (lp (fx+ i 1) best-freq))
              ((not (exact-window-slot-valid? ws)) #t)
              ((and allow-stale? (fx>= cur-layer 0) (not (fx= (exact-window-slot-layer ws) cur-layer))) #t)
              (else
               (let ((wf (exact-window-slot-access-count ws)))
                 (lp (fx+ i 1) (if (fx< wf best-freq) wf best-freq)))))))))))

(def (physical-elastic-moe-start-async-lookahead! (store : physical-elastic-moe-store)
                                                  (bank : intent-moe-bank)
                                                  (layer : :fixnum)
                                                  (eids : :list)
                                                  max-admit: (max-admit #f)
                                                  force-exact?: (force-exact? #f)
                                                  force-async?: (force-async? #f))
  (using (st store :- physical-elastic-moe-store)
    (when (async-lookahead-handle? st.async-inflight)
      (physical-elastic-moe-await-async-lookahead! store))
    (let ((cap-jobs (fxmin st.async-stage-cap (fxmax 0 (if (fixnum? max-admit) max-admit st.async-stage-cap)))))
      (if (or (fx<= st.exact-window-cap 0) (fx<= cap-jobs 0)
              (not st.backing-open?) (not st.backing-dev)
              (fx= (string-length st.backing-path) 0)
              (not (eq? (intent-moe-bank-coexist-regime bank) 'nominal))
              (and (not force-exact?) (not (intent-moe-bank-exact-lossless? bank))))
        #f
        (let collect ((es eids) (jobs '()) (n 0) (payload-b 0))
          (if (or (null? es) (fx>= n cap-jobs))
            (cond
              ((null? jobs) #f)
              ((and (not force-async?) (fx> st.min-async-bytes 0) (fx< payload-b st.min-async-bytes))
               (set! st.async-lookahead-cost-skips (fx+ st.async-lookahead-cost-skips 1)) #f)
              ((not (%ensure-async-staging! store)) #f)
              (else
               (let* ((ordered (reverse jobs))
                      (epoch   (fx+ st.async-worker-epoch 1))
                      (rcap    (fxmax 4 (fx* (fxquotient st.ring-cap-bytes 4) 4)))
                      (n1      (fx* st.moed st.hdim))
                      (wth     st.async-worker-th)
                      (h       (make-async-lookahead-handle wth epoch bank layer (and force-exact? #t) n)))
                 (set! st.async-worker-epoch epoch)
                 (host-thread-send wth
                   (vector epoch st.async-reply-box st.async-backing-dev st.async-ring-u8
                           rcap n1 ordered st.async-stage-slots))
                 (set! st.async-inflight h)
                 (set! st.async-lookahead-launches (fx+ st.async-lookahead-launches 1))
                 h)))
            (let ((sl (physical-elastic-moe-slab-ref store layer (car es))))
              (if (or (not sl)
                      (f32vector? (physical-expert-slab-hot-gate sl))
                      (not (physical-expert-slab-seal-valid? sl))
                      (fx<= (physical-expert-slab-cold-bytes sl) 0)
                      (< (physical-expert-slab-cold-offset sl) 0)
                      (> (+ (physical-expert-slab-cold-offset sl) (physical-expert-slab-cold-bytes sl))
                         st.backing-size)
                      (physical-elastic-exact-window-find store sl)
                      (not (%exact-window-can-admit? store (fxmax 1 (physical-expert-slab-exact-access-count sl))
                                                     layer #t)))
                (collect (cdr es) jobs n payload-b)
                (using (s sl :- physical-expert-slab)
                  (collect (cdr es)
                           (cons (vector s.layer s.eid s.generation s.cold-offset s.cold-bytes
                                         s.cold-seal-u64 (fxmax 1 s.exact-access-count))
                                 jobs)
                           (fx+ n 1) (fx+ payload-b s.cold-bytes)))))))))))
