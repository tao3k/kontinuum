;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
;;; Plane:     Server.HttpPlane (Direct Unidirectional Consumer of `Runtime.Edvm`,
;;;            `Runtime.Jepa`, `Router.weave-fabric`, and `Server.IdwrMesh`)
;;;
;;; Lock-Free (`atomic-box` CAS + `atomic-fxbox`) Per-Session State Registry &
;;; 128B `still`-Slab Prometheus Collector for Stateful Multi-Turn OpenAI/HTTP
;;; `JEPA-WEAVE` Cluster Routing, Monotonic AGM `DRed` Epoch Persistence,
;;; Persisted `jepa-landmark-pyramid` `0-GPU` Admission, Mounted `weave-epistemic-gateway`,
;;; and Session-Persistent Zero-Alloc `stree-session-arena` Reuse
;;; (< 400 LOC, zero C/FFI, zero OS mutexes, direct unidirectional imports).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/jepa/duplex-session
        :tao3k/kontinuum/runtime/edvm/speculative-tree-session-arena
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/weave-epistemic-gateway
        "./jepa-duplex-serving.ss"
        "./jepa-cluster-session-eviction.ss")

(export
  (import: "./jepa-cluster-session-eviction.ss")
  HttpJepaClusterSessionRegistryProto.
  default-http-jepa-cluster-telemetry-sink
  HttpJepaClusterIngressCollector.
  http-jepa-cluster-record-telemetry!
  http-jepa-cluster-ingress-metrics
  reset-http-jepa-cluster-ingress-metrics!
  http-jepa-cluster-ingress-telemetry-hash
  (struct-out jepa-cluster-session-state)
  (struct-out jepa-cluster-session-registry)
  create-http-jepa-cluster-session-registry
  default-http-jepa-cluster-session-registry
  reset-http-jepa-cluster-session-registry!
  lookup-http-jepa-cluster-session
  resolve-http-jepa-cluster-session!
  mount-http-jepa-cluster-session-resources!
  commit-http-jepa-cluster-session-pyramid!
  commit-http-jepa-cluster-session-epoch!
  evict-http-jepa-cluster-sessions!
  http-jepa-cluster-active-session-count
  http-jepa-cluster-tombstone-snapshot
  destroy-http-jepa-cluster-session-arenas!
  http-jepa-cluster-session-snapshot)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. POO Contract & Lock-Free 128B `still`-Slab Prometheus Collector ───────

(.def (HttpJepaClusterSessionRegistryProto. self
        [JepaClosedLoopEpochContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'http-jepa-cluster-stateful-session-registry
  implementation-name: 'lockfree-cas-jepa-weave-session-and-gateway-registry
  zero-ulp-exact?:     #t
  default-latent-dim:  32
  default-rank:        4)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype HttpJepaClusterSessionRegistryProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-closed-loop-epoch-contract-valid? m)
           (fx> (:- (.@ m default-latent-dim) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype HttpJepaClusterSessionRegistryProto.)))
      (qualifier (policy-append))
      '(lockfree-cas-per-session-causal-epoch-persistence
        persisted-pyramidal-landmark-zero-gpu-admission
        session-mounted-weave-epistemic-gateway-resolution
        session-persistent-zero-alloc-spec-tree-arena-reuse))))

(force-object HttpJepaClusterSessionRegistryProto.)

(def +hjci-tel-slots+
  '((ingress-requests . 0)
    (weave-route-requests . 1)
    (epoch-retract-requests . 2)
    (cluster-tree-requests . 3)
    (zero-gpu-short-circuits . 4)
    (stale-epoch-rejections . 5)
    (gateway-requests . 6)
    (sessions-created . 7)
    (pyramid-commits . 8)
    (epoch-advances . 9)
    (sessions-evicted . 10)
    (arenas-reclaimed-on-evict . 11)
    (tombstone-epochs-restored . 12)))

(def default-http-jepa-cluster-telemetry-sink
  (make-still-telemetry-sink
    13 '(http-jepa-cluster-ingress-reqs
         http-jepa-cluster-weave-route-reqs
         http-jepa-cluster-epoch-retract-reqs
         http-jepa-cluster-tree-reqs
         http-jepa-cluster-zero-gpu-short-circuits
         http-jepa-cluster-stale-epoch-rejections
         http-jepa-cluster-gateway-reqs
         http-jepa-cluster-sessions-created
         http-jepa-cluster-pyramid-commits
         http-jepa-cluster-epoch-advances
         http-jepa-cluster-sessions-evicted
         http-jepa-cluster-arenas-reclaimed-on-evict
         http-jepa-cluster-tombstone-epochs-restored)))

(.def (HttpJepaClusterIngressCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'http-jepa-cluster-ingress-telemetry
  implementation-name: 'still-slab-backed-http-jepa-cluster-ingress-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-http-jepa-cluster-telemetry-sink)
(force-object HttpJepaClusterIngressCollector.)

(def (http-jepa-cluster-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 13) (fx> delta 0))
    (telemetry-sink-record-slot! default-http-jepa-cluster-telemetry-sink slot delta))
  (void))

(def (%hjci-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-http-jepa-cluster-telemetry-sink slot)))
    s))

(def (reset-http-jepa-cluster-ingress-metrics!) => :void
  (telemetry-sink-reset! default-http-jepa-cluster-telemetry-sink)
  (void))

(def (http-jepa-cluster-ingress-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%hjci-tel-ref (cdr kv)))) +hjci-tel-slots+))

(def (http-jepa-cluster-ingress-telemetry-hash) => :t
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! h (symbol->string (car kv)) (%hjci-tel-ref (cdr kv))))
      +hjci-tel-slots+)
    h))

;; ── 2. Lock-Free `atomic-box` CAS Per-Session Cluster State & Registry ───────

(defstruct jepa-cluster-session-state
  ((session-id           : :string)
   (jepa-rt              : jepa-world-runtime)
   (calibrator-box       : :t)
   (fence-box            : :t)
   (pyramid-box          : :t)
   (workers-box          : :t)
   (gateway-box          : :t)
   (arena-box            : :t)
   (dred-epoch-watermark : :t)
   (turns-served         : :t)
   (last-access-ms       : :t))
  transparent: #t final: #t
  id: tao3k/kontinuum/server/http-plane#jepa-cluster-session-state)

(defstruct jepa-cluster-session-registry
  ((sessions-box   : :t)
   (tombstones-box : :t)
   (default-dim    : :fixnum)
   (default-rank   : :fixnum)
   (max-sessions   : :fixnum)
   (idle-ttl-ms    : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/server/http-plane#jepa-cluster-session-registry)

(def (create-http-jepa-cluster-session-registry
       dim:          (dim : :fixnum := 32)
       rank:         (rk : :fixnum := 4)
       max-sessions: (max-s : :fixnum := 256)
       idle-ttl-ms:  (ttl-ms : :fixnum := 1800000))
  => jepa-cluster-session-registry
  (make-jepa-cluster-session-registry
    (make-atomic-box '()) (make-atomic-box '())
    (fxmax 4 dim) (fxmax 1 rk) (fxmax 1 max-s) (fxmax 0 ttl-ms)))

(def default-http-jepa-cluster-session-registry
  (create-http-jepa-cluster-session-registry dim: 32 rank: 4))

(def (%alist-assoc-str (sid : :string) xs)
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((string=? (caar cur) sid) (cdar cur))
      (else (lp (cdr cur))))))

(def (lookup-http-jepa-cluster-session
       (reg : jepa-cluster-session-registry) (sid : :string))
  (using (r reg :- jepa-cluster-session-registry)
    (%alist-assoc-str sid (atomic-box-ref r.sessions-box (memory-order acquire)))))

(def (%session-effective-epoch (st : jepa-cluster-session-state)) => :fixnum
  (using (s st :- jepa-cluster-session-state)
    (let* ((wm  (:- (atomic-fxbox-ref s.dred-epoch-watermark (memory-order acquire)) :fixnum))
           (fnc (atomic-box-ref s.fence-box (memory-order acquire)))
           (fep (if (jepa-causal-epoch-fence? fnc) (:- (jepa-causal-epoch-fence-dred-epoch fnc) :fixnum) 0)))
      (fxmax wm fep))))

(def (%session-retracted-clauses (st : jepa-cluster-session-state)) => :list
  (let ((fnc (atomic-box-ref (jepa-cluster-session-state-fence-box st) (memory-order acquire))))
    (if (jepa-causal-epoch-fence? fnc)
      (:- (jepa-causal-epoch-fence-retracted-clause-ids fnc) :list)
      '())))

(def (%make-fresh-cluster-session-state
       (reg : jepa-cluster-session-registry) (sid : :string) (now-ms : :fixnum))
  => jepa-cluster-session-state
  (using (r reg :- jepa-cluster-session-registry)
    (let* ((dsess (resolve-jepa-duplex-session!
                    default-http-jepa-session-registry sid dim: r.default-dim rank: r.default-rank))
           (jrt   (jepa-duplex-session-jepa-rt dsess))
           (cal   (create-online-jepa-epistemic-calibrator jrt r.default-dim rank: r.default-rank))
           (tomb  (jepa-cluster-tombstone-lookup r.tombstones-box sid))
           (t-ep  (if (jepa-cluster-session-tombstone? tomb)
                    (jepa-cluster-session-tombstone-dred-epoch tomb) 0))
           (t-ret (if (jepa-cluster-session-tombstone? tomb)
                    (jepa-cluster-session-tombstone-retracted-clause-ids tomb) '()))
           (fnc   (make-jepa-causal-epoch-fence t-ep t-ret (length t-ret))))
      (when (jepa-cluster-session-tombstone? tomb)
        (http-jepa-cluster-record-telemetry! 12 1))
      (make-jepa-cluster-session-state
        sid jrt
        (make-atomic-box cal)
        (make-atomic-box fnc)
        (make-atomic-box #f)
        (make-atomic-box '())
        (make-atomic-box #f)
        (make-atomic-box #f)
        (make-atomic-fxbox t-ep)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox now-ms)))))

(def (evict-http-jepa-cluster-sessions!
       (reg : jepa-cluster-session-registry := default-http-jepa-cluster-session-registry)
       now-ms:        (now-opt #f)
       protected-sid: (prot-sid #f))
  (using (r reg :- jepa-cluster-session-registry)
    (let ((now (if (fixnum? now-opt) now-opt (jepa-cluster-now-ms))))
      (jepa-cluster-evict-bounded-cas!
        r.sessions-box r.tombstones-box now r.max-sessions r.idle-ttl-ms prot-sid
        (lambda (st) (atomic-fxbox-ref (jepa-cluster-session-state-last-access-ms st) (memory-order acquire)))
        %session-effective-epoch
        %session-retracted-clauses
        jepa-cluster-session-state-arena-box
        (lambda (ev-cnt rec-cnt)
          (when (fx> ev-cnt 0)  (http-jepa-cluster-record-telemetry! 10 ev-cnt))
          (when (fx> rec-cnt 0) (http-jepa-cluster-record-telemetry! 11 rec-cnt)))))))

(def (resolve-http-jepa-cluster-session!
       (reg : jepa-cluster-session-registry) (sid : :string)
       now-ms: (now-opt #f))
  => jepa-cluster-session-state
  (using (r reg :- jepa-cluster-session-registry)
    (let* ((now (if (fixnum? now-opt) now-opt (jepa-cluster-now-ms)))
           (hit (lookup-http-jepa-cluster-session r sid)))
      (if (jepa-cluster-session-state? hit)
        (begin
          (atomic-fxbox-set! (jepa-cluster-session-state-last-access-ms hit) now (memory-order release))
          hit)
        (let ((fresh (%make-fresh-cluster-session-state r sid now)))
          (let cas-lp ()
            (let* ((cur (atomic-box-ref r.sessions-box (memory-order acquire)))
                   (ext (%alist-assoc-str sid cur)))
              (if (jepa-cluster-session-state? ext)
                (begin
                  (atomic-fxbox-set! (jepa-cluster-session-state-last-access-ms ext) now (memory-order release))
                  ext)
                (if (eq? (atomic-box-compare-and-swap!
                           r.sessions-box cur (cons (cons sid fresh) cur)
                           (memory-order acquire-release))
                         cur)
                  (begin
                    (http-jepa-cluster-record-telemetry! 7 1)
                    (evict-http-jepa-cluster-sessions! r now-ms: now protected-sid: sid)
                    fresh)
                  (cas-lp))))))))))

(def (mount-http-jepa-cluster-session-resources!
       (reg : jepa-cluster-session-registry) (sid : :string)
       calibrator:       (cal-opt #f)
       fence:            (fnc-opt #f)
       landmark-pyramid: (pyr-opt #f)
       cluster-workers:  (workers-opt #f)
       weave-gateway:    (gw-opt #f)
       session-arena:    (arena-opt #f))
  => jepa-cluster-session-state
  (let ((st (resolve-http-jepa-cluster-session! reg sid)))
    (using (s st :- jepa-cluster-session-state)
      (when (online-jepa-epistemic-calibrator? cal-opt)
        (atomic-box-set! s.calibrator-box cal-opt (memory-order release)))
      (when (jepa-causal-epoch-fence? fnc-opt)
        (atomic-box-set! s.fence-box fnc-opt (memory-order release))
        (commit-http-jepa-cluster-session-epoch!
          s (jepa-causal-epoch-fence-dred-epoch fnc-opt)))
      (when (jepa-landmark-pyramid? pyr-opt)
        (atomic-box-set! s.pyramid-box pyr-opt (memory-order release)))
      (when (list? workers-opt)
        (atomic-box-set! s.workers-box workers-opt (memory-order release)))
      (when (weave-epistemic-gateway? gw-opt)
        (atomic-box-set! s.gateway-box gw-opt (memory-order release)))
      (when (stree-session-arena? arena-opt)
        (atomic-box-set! s.arena-box arena-opt (memory-order release))))
    st))

(def (commit-http-jepa-cluster-session-pyramid!
       (st : jepa-cluster-session-state) new-pyr) => :void
  (when (jepa-landmark-pyramid? new-pyr)
    (using (s st :- jepa-cluster-session-state)
      (atomic-box-set! s.pyramid-box new-pyr (memory-order release))
      (http-jepa-cluster-record-telemetry! 8 1)))
  (void))

(def (commit-http-jepa-cluster-session-epoch!
       (st : jepa-cluster-session-state) (new-epoch : :fixnum)) => :fixnum
  (using (s st :- jepa-cluster-session-state)
    (let lp ()
      (let ((cur (atomic-fxbox-ref s.dred-epoch-watermark (memory-order acquire))))
        (if (fx<= new-epoch cur)
          cur
          (if (fx= (atomic-fxbox-compare-and-swap!
                     s.dred-epoch-watermark cur new-epoch
                     (memory-order acquire-release))
                   cur)
            (begin
              (http-jepa-cluster-record-telemetry! 9 1)
              new-epoch)
            (lp)))))))

(def (http-jepa-cluster-active-session-count
       (reg : jepa-cluster-session-registry := default-http-jepa-cluster-session-registry))
  => :fixnum
  (:- (length (atomic-box-ref (jepa-cluster-session-registry-sessions-box reg) (memory-order acquire))) :fixnum))

(def (http-jepa-cluster-tombstone-snapshot
       (reg : jepa-cluster-session-registry) (sid : :string))
  (let ((t (jepa-cluster-tombstone-lookup
             (jepa-cluster-session-registry-tombstones-box reg) sid)))
    (if (not (jepa-cluster-session-tombstone? t))
      #f
      (hash ("session_id" sid)
            ("dred_epoch" (jepa-cluster-session-tombstone-dred-epoch t))
            ("retracted_clause_ids" (jepa-cluster-session-tombstone-retracted-clause-ids t))))))

(def (destroy-http-jepa-cluster-session-arenas! (reg : jepa-cluster-session-registry)) => :void
  (using (r reg :- jepa-cluster-session-registry)
    (for-each
      (lambda (kv)
        (let ((st (:- (cdr kv) jepa-cluster-session-state)))
          (jepa-cluster-claim-and-destroy-arena!
            (jepa-cluster-session-state-arena-box st))))
      (atomic-box-ref r.sessions-box (memory-order acquire))))
  (void))

(def (reset-http-jepa-cluster-session-registry!
       (reg : jepa-cluster-session-registry := default-http-jepa-cluster-session-registry))
  => :void
  (destroy-http-jepa-cluster-session-arenas! reg)
  (atomic-box-set! (jepa-cluster-session-registry-sessions-box reg) '() (memory-order release))
  (atomic-box-set! (jepa-cluster-session-registry-tombstones-box reg) '() (memory-order release))
  (void))

(def (http-jepa-cluster-session-snapshot
       (reg : jepa-cluster-session-registry) (sid : :string))
  (let ((st (lookup-http-jepa-cluster-session reg sid)))
    (if (not (jepa-cluster-session-state? st))
      #f
      (using (s st :- jepa-cluster-session-state)
        (let ((pyr (atomic-box-ref s.pyramid-box (memory-order acquire)))
              (ws  (atomic-box-ref s.workers-box (memory-order acquire)))
              (gw  (atomic-box-ref s.gateway-box (memory-order acquire)))
              (ar  (atomic-box-ref s.arena-box   (memory-order acquire))))
          (hash ("session_id" s.session-id)
                ("dred_epoch_watermark"
                 (atomic-fxbox-ref s.dred-epoch-watermark (memory-order acquire)))
                ("turns_served"
                 (atomic-fxbox-ref s.turns-served (memory-order acquire)))
                ("has_pyramid" (jepa-landmark-pyramid? pyr))
                ("worker_count" (if (list? ws) (length ws) 0))
                ("has_weave_gateway" (weave-epistemic-gateway? gw))
                ("has_stree_arena" (stree-session-arena? ar))))))))
