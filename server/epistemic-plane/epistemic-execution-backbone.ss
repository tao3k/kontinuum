;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
;;; Feature:   Unified Epistemic Execution Backbone uniting twelve verified
;;;            still-slab engines (nine frontier governance engines including
;;;            margin-certified depth-adaptive early exit, single-node
;;;            constant-memory asymmetric-silicon streaming, epistemic state
;;;            algebra with two-bit conditional superposition, PosBool JTMS
;;;            bounded epsilon-drift repair, associative right-affine GDN
;;;            composition, sub-eight-percent AST Def-Use bridging, and
;;;            epistemic fabric governance with conserved burn-lease escrow,
;;;            rewind-epoch anti-replay firewall, and Sink-Tail paging)
;;;            with live DELC-GraphKV supersession coupling, quadruple-epoch
;;;            silicon/residual fencing, exact-once atomic shutdown, tracked
;;;            CLOS-MOP dispatch, and composable SRFI-226 pipeline stages.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        :std/sync/mutex-guard
        :std/interface
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        "frontier-governance-core.ss"
        "frontier-governance.ss")

(export
  +EEB-BACKED-ENGINES+
  +EEB-DEFAULT-AVOIDED-DRAM-BYTES+
  (struct-out epistemic-execution-backbone)
  epistemic-backbone-create
  epistemic-backbone-close!
  epistemic-backbone-closed?
  epistemic-backbone-for-runtime
  epistemic-backbone-reset!
  epistemic-backbone-epochs
  epistemic-backbone-dred-epoch
  epistemic-backbone-repair-epoch
  epistemic-backbone-fabric-rewind-epoch
  epistemic-backbone-all-engines-safe?
  epistemic-backbone-all-ten-engines-safe?
  epistemic-backbone-on-supersession!
  epistemic-backbone-observe-lattice-turn!
  epistemic-backbone-observe-and-telemetry!
  epistemic-backbone-superpose-and-collapse!
  epistemic-backbone-compose-affine-and-bridge!
  epistemic-backbone-register-fabric-lease!
  epistemic-backbone-admit-peer-graft!
  epistemic-backbone-certify-sink-tail!
  epistemic-backbone-certify-silicon-tile!
  epistemic-backbone-route-and-execute-silicon-tile!
  epistemic-backbone-certify-depth-and-stream!
  epistemic-backbone-fold-and-transport-residual!
  epistemic-backbone-advance-godelian-epoch!
  epistemic-backbone-telemetry
  epistemic-backbone-telemetry-hash
  default-epistemic-backbone-telemetry-sink
  EpistemicBackboneTelemetryCollector.
  EpistemicExecutionBackboneEngine.
  EpistemicLatticeProjectionStage.
  DepthEnergySiliconGovernanceStage.
  EpistemicBackbonePipeline.
  run-epistemic-backbone-pipeline!)

(def +EEB-BACKED-ENGINES+ 12)
(def +EEB-DEFAULT-AVOIDED-DRAM-BYTES+ 20000000)

(defstruct epistemic-execution-backbone
  ((mu                      : :t)
   (closed-b                : :t)        ;; atomic-fxbox: 0=open, 1=closed exact-once
   (frontier                : frontier-governance-coord)
   (mcde                    : mcde-store)
   (lowmem                  : lowmem-energy-store)
   (esa                     : esa-store)
   (efg                     : efg-store)
   ;; Monotonic lattice supersession epoch + certified silicon dred epoch
   (dred-epoch-b            : :t)
   (cert-dred-epoch         : :fixnum)
   ;; Lock-free SRFI-230 atomic telemetry counters
   (zero-gpu-closures       : :t)
   (cold-escalations        : :t)
   (depth-exits-admitted    : :t)
   (lowmem-streams-admitted : :t)
   (silicon-tiles-fused     : :t)
   (residuals-folded        : :t)
   (stale-epoch-blocks      : :t)
   (supersession-shifts     : :t)
   (dram-bytes-saved        : :t))
  final: #t)

(def (epistemic-backbone-create
       (n-cones : :fixnum := 64)
       (total-layers : :fixnum := +MCDE-DEFAULT-LAYERS+)
       (min-rec-layer : :fixnum := +MCDE-DEFAULT-MIN-REC-LAYER+)
       (thermal-cap-mw : :fixnum := +SILICON-TDP-CAP-MW+)
       (frontier-opt #f)) => epistemic-execution-backbone
  (let* ((fg (if (frontier-governance-coord? frontier-opt)
               frontier-opt
               (frontier-governance-create n-cones 512 #b0111 #b1111 #f)))
         (mc (if (and (fx= total-layers +MCDE-DEFAULT-LAYERS+)
                      (fx= min-rec-layer +MCDE-DEFAULT-MIN-REC-LAYER+))
               (frontier-governance-coord-mcde-engine fg)
               (mcde-store-create total-layers min-rec-layer)))
         (lm (lowmem-store-create +KEYLESS-RAM-CAP-KIB+ thermal-cap-mw))
         (es (esa-store-create))
         (ef (efg-store-create)))
    (make-epistemic-execution-backbone
      (make-mutex 'epistemic-execution-backbone)
      (make-atomic-fxbox 0)
      fg mc lm es ef
      (make-atomic-fxbox 1)
      0
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Per-runtime live registry (exception-safe locking, zero global leaks).
(def *epistemic-backbones-mu* (make-mutex 'epistemic-execution-backbones))
(def *epistemic-backbones*    (make-hash-table-eq))

(def (epistemic-backbone-for-runtime rt)
  (with-owned-mutex-wait *epistemic-backbones-mu*
    (let ((existing (hash-get *epistemic-backbones* rt)))
      (if (epistemic-execution-backbone? existing)
        existing
        (let ((bb (epistemic-backbone-create)))
          (hash-put! *epistemic-backbones* rt bb)
          bb)))))

(def (epistemic-backbone-reset! rt) => :void
  (let ((old (with-owned-mutex-wait *epistemic-backbones-mu*
               (let ((cur (hash-get *epistemic-backbones* rt)))
                 (hash-remove! *epistemic-backbones* rt)
                 cur))))
    (when (epistemic-execution-backbone? old)
      (epistemic-backbone-close! old)))
  (void))

;; Exact-once atomic shutdown freezing all twelve engines and silicon fences.
(def (epistemic-backbone-closed? (bb : epistemic-execution-backbone)) => :boolean
  (or (fx= (atomic-fxbox-ref (epistemic-execution-backbone-closed-b bb) (memory-order acquire)) 1)
      (frontier-governance-closed? (epistemic-execution-backbone-frontier bb))
      (lowmem-closed? (epistemic-execution-backbone-lowmem bb))
      (esa-closed? (epistemic-execution-backbone-esa bb))
      (efg-closed? (epistemic-execution-backbone-efg bb))))

(def (epistemic-backbone-close! (bb : epistemic-execution-backbone)) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap!
                       (epistemic-execution-backbone-closed-b bb) 1 (memory-order acquire-release))
                     0)))
    ;; RT-31b: Serialize sub-engine teardown under `bb.mu` so no in-flight locked op observes half-closed engines.
    (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
      (frontier-governance-close! (epistemic-execution-backbone-frontier bb))
      (lowmem-close! (epistemic-execution-backbone-lowmem bb))
      (esa-close! (epistemic-execution-backbone-esa bb))
      (efg-close! (epistemic-execution-backbone-efg bb)))
    first?))

;; Wait-free quadruple-epoch, algebra repair-epoch & fabric rewind-epoch snapshots.
(def (epistemic-backbone-dred-epoch (bb : epistemic-execution-backbone)) => :fixnum
  (atomic-fxbox-ref (epistemic-execution-backbone-dred-epoch-b bb) (memory-order acquire)))

(def (epistemic-backbone-repair-epoch (bb : epistemic-execution-backbone)) => :fixnum
  (esa-repair-epoch (epistemic-execution-backbone-esa bb)))

(def (epistemic-backbone-fabric-rewind-epoch (bb : epistemic-execution-backbone)) => :fixnum
  (efg-rewind-epoch (epistemic-execution-backbone-efg bb)))

(def (epistemic-backbone-epochs (bb : epistemic-execution-backbone))
  (let ((fg (epistemic-execution-backbone-frontier bb)))
    (values (frontier-graph-epoch fg)
            (frontier-rewind-epoch fg)
            (frontier-godelian-epoch fg)
            (epistemic-backbone-dred-epoch bb))))

;; Wait-free twelve-engine still-slab safety conjunction across all verified engines.
(def (epistemic-backbone-all-engines-safe? (bb : epistemic-execution-backbone)) => :boolean
  (and (not (epistemic-backbone-closed? bb))
       (frontier-governance-all-engines-safe? (epistemic-execution-backbone-frontier bb))
       (mcde-safe? (epistemic-execution-backbone-mcde bb))
       (lowmem-safe? (epistemic-execution-backbone-lowmem bb))
       (esa-safe? (epistemic-execution-backbone-esa bb))
       (efg-all-safe? (epistemic-execution-backbone-efg bb))))

(def (epistemic-backbone-all-ten-engines-safe? (bb : epistemic-execution-backbone)) => :boolean
  (epistemic-backbone-all-engines-safe? bb))

;; Lattice supersession coupling: advances dredEpoch + frontier rewindEpoch +
;; algebra repairEpoch + fabric rewindEpoch and closes open silicon fences atomically.
(def (epistemic-backbone-on-supersession! (bb : epistemic-execution-backbone))
  (if (epistemic-backbone-closed? bb)
    (epistemic-backbone-dred-epoch bb)
    (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
      (if (epistemic-backbone-closed? bb)
        (epistemic-backbone-dred-epoch bb)
        (let ((next-d (fx+ (atomic-fxbox-ref (epistemic-execution-backbone-dred-epoch-b bb)
                                             (memory-order acquire))
                           1)))
          (frontier-fence-rewind-epoch! (epistemic-execution-backbone-frontier bb))
          (esa-rewind-epoch! (epistemic-execution-backbone-esa bb))
          (efg-advance-rewind-epoch! (epistemic-execution-backbone-efg bb) 1)
          (atomic-fxbox-set! (epistemic-execution-backbone-dred-epoch-b bb)
                             next-d (memory-order release))
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-supersession-shifts bb)
                                   1 (memory-order relaxed))
          next-d)))))

(def (epistemic-backbone-advance-godelian-epoch! (bb : epistemic-execution-backbone)
                                                 (human-signed? : :boolean)) => :fixnum
  (if (epistemic-backbone-closed? bb)
    (frontier-godelian-epoch (epistemic-execution-backbone-frontier bb))
    (frontier-advance-godelian-epoch! (epistemic-execution-backbone-frontier bb) human-signed?)))

;; Couple a live DELC-GraphKV turn projection into the eleven-engine execution backbone,
;; updating two-bit conditional superposition and certifying sub-eight-percent AST Def-Use bridges.
(def (epistemic-backbone-observe-lattice-turn! (bb : epistemic-execution-backbone)
                                               (proj : delc-turn-projection)
                                               (avoided-bytes : :fixnum := 0))
  (if (epistemic-backbone-closed? bb)
    'reject-closed
    (let* ((es       (epistemic-execution-backbone-esa bb))
           (dred-now (delc-turn-projection-dred-invalidated-now proj))
           (raw-ch   (delc-turn-projection-raw-1d-chars proj))
           (fr-ch    (delc-turn-projection-frontier-chars proj))
           (lane     (fxand (fxmax 0 (delc-turn-projection-ascent-edb-facts proj)) 1023))
           (eff-saved (if (fx> avoided-bytes 0)
                        avoided-bytes
                        (vm-residency-backbone-avoided-dram-bytes raw-ch fr-ch))))
      (when (fx> dred-now 0)
        (epistemic-backbone-on-supersession! bb)
        (esa-superpose-lane! es lane +ESA-STATE-REFUTED+ #f #t 0))
      (when (esa-def-use-bridge-admissible? raw-ch fr-ch)
        (let-values (((ok? _v _at ab) (esa-certify-def-use-bridge! es raw-ch fr-ch)))
          (when ok?
            (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                     (fxmax 0 ab) (memory-order relaxed)))))
      (if (string? (delc-turn-projection-zero-gpu-cnl proj))
        (begin
          (when (fx= dred-now 0) (esa-superpose-lane! es lane +ESA-STATE-PROVED+ #t #f 0))
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-zero-gpu-closures bb) 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb) (fxmax 0 eff-saved) (memory-order relaxed))
          (vm-residency-governor-record-zero-gpu-closure!)
          'zero-gpu-symbolic-closure)
        (if (not (vm-residency-live-gpu-wave-admissible?))
          (begin
            (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb) 1 (memory-order relaxed))
            (vm-residency-governor-record-backbone-block!)
            'reject-residency-breaker-open)
          (begin
            (when (fx= dred-now 0) (esa-superpose-lane! es lane +ESA-STATE-CONDITIONAL+ #t #f 0))
            (atomic-fxbox-fetch-add! (epistemic-execution-backbone-cold-escalations bb) 1 (memory-order relaxed))
            'cold-novelty-escalated))))))

;; Two-bit conditional superposition & PosBool JTMS bounded epsilon-drift transition.
;; RT-31: Serialized under `bb.mu` so automatic drift repair atomically advances
;; frontier rewind, fabric rewind, AND `dred-epoch-b` without racing supersession/close.
(def (epistemic-backbone-superpose-and-collapse!
       (bb : epistemic-execution-backbone)
       (lane : :fixnum) (target-state : :fixnum)
       (support? : :boolean := #t) (defeater? : :boolean := #f)
       (delta-bp : :fixnum := 0))
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (if (or (epistemic-backbone-closed? bb)
            (not (epistemic-backbone-all-engines-safe? bb)))
      (begin
        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                 1 (memory-order relaxed))
        (values #f 'reject-closed -1 #f (epistemic-backbone-repair-epoch bb)))
      (let-values (((ok? verdict st-code repaired? rep-ep)
                    (esa-superpose-lane!
                      (epistemic-execution-backbone-esa bb)
                      lane target-state support? defeater? delta-bp)))
        (when repaired?
          (frontier-fence-rewind-epoch! (epistemic-execution-backbone-frontier bb))
          (efg-advance-rewind-epoch! (epistemic-execution-backbone-efg bb) 1)
          (let ((nd (fx+ (atomic-fxbox-ref (epistemic-execution-backbone-dred-epoch-b bb)
                                           (memory-order acquire))
                         1)))
            (atomic-fxbox-set! (epistemic-execution-backbone-dred-epoch-b bb)
                               nd (memory-order release))))
        (unless ok?
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                   1 (memory-order relaxed)))
        (values ok? verdict st-code repaired? rep-ep)))))

;; Quadruple-epoch + repair-epoch fenced right-affine GDN composition and
;; optional sub-eight-percent AST Def-Use selective bridge certification.
;; RT-31a: Holds `bb.mu` across epoch check + compose + bridge (zero supersession TOCTOU).
(def (epistemic-backbone-compose-affine-and-bridge!
       (bb : epistemic-execution-backbone)
       (slot-a : :fixnum) (slot-b : :fixnum) (dst-slot : :fixnum)
       (total-tokens : :fixnum) (bridge-tokens : :fixnum)
       (req-graph : :fixnum) (req-rewind : :fixnum)
       (req-godelian : :fixnum) (req-dred : :fixnum)
       (req-repair : :fixnum))
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (if (or (epistemic-backbone-closed? bb)
            (not (epistemic-backbone-all-engines-safe? bb)))
      (begin
        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                 1 (memory-order relaxed))
        (values #f 'reject-closed 0 0 0))
      (let-values (((gep rep ggep dep) (epistemic-backbone-epochs bb)))
        (let ((es  (epistemic-execution-backbone-esa bb))
              (rep-ep (epistemic-backbone-repair-epoch bb)))
          (if (and (fx= req-graph gep) (fx= req-rewind rep)
                   (fx= req-godelian ggep) (fx= req-dred dep)
                   (fx= req-repair rep-ep))
            (let-values (((cok? cver mc dc) (esa-compose-affine-slots! es slot-a slot-b dst-slot)))
              (if (not cok?)
                (begin
                  (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                           1 (memory-order relaxed))
                  (values #f cver 0 0 0))
                (if (fx> total-tokens 0)
                  (let-values (((bok? bver avoided-t avoided-b)
                                (esa-certify-def-use-bridge! es total-tokens bridge-tokens)))
                    (if bok?
                      (begin
                        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                                 (fxmax 0 avoided-b) (memory-order relaxed))
                        (values #t 'affine-composed-and-bridge-certified mc dc avoided-t))
                      (begin
                        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                                 1 (memory-order relaxed))
                        (values #f bver mc dc 0))))
                  (values #t cver mc dc 0))))
            (begin
              (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                       1 (memory-order relaxed))
              (values #f 'reject-stale-algebra-epoch 0 0 0))))))))

(def (epistemic-backbone-observe-and-telemetry! rt proj)
  (let ((bb (epistemic-backbone-for-runtime rt)))
    (when (delc-turn-projection? proj)
      (epistemic-backbone-observe-lattice-turn! bb proj))
    (epistemic-backbone-telemetry-hash bb)))

;; Distributed fabric governor bindings (twelfth verified still-slab engine).
;; RT-31b: Serialized under `bb.mu` + fail-closed on `epistemic-backbone-closed?`.
(def (epistemic-backbone-register-fabric-lease!
       (bb : epistemic-execution-backbone) (domain-tag : :fixnum)
       (lease-epoch : :fixnum) (expiry-epoch : :fixnum) (burn-limit : :fixnum)) => :boolean
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (and (not (epistemic-backbone-closed? bb))
         (efg-register-tenant-lease!
           (epistemic-execution-backbone-efg bb) domain-tag lease-epoch expiry-epoch burn-limit))))

(def (epistemic-backbone-admit-peer-graft!
       (bb : epistemic-execution-backbone) frame tenant-key
       (req-domain : :fixnum) (now-epoch : :fixnum)
       (step-cost : :fixnum := 1) (raw-kv-bytes : :fixnum := 65536)) => efg-graft-receipt
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (if (epistemic-backbone-closed? bb)
      (begin
        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                 1 (memory-order relaxed))
        (make-efg-graft-receipt #f 'reject-closed req-domain 0 0
                                (if (u8vector? frame) (u8vector-length frame) 0) 0 0 0))
      (let ((rcpt (efg-admit-graft-capsule!
                    (epistemic-execution-backbone-efg bb)
                    frame tenant-key req-domain now-epoch step-cost raw-kv-bytes)))
        (if (efg-graft-receipt-admitted? rcpt)
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                   (efg-graft-receipt-avoided-wire-bytes rcpt) (memory-order relaxed))
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                   1 (memory-order relaxed)))
        rcpt))))

(def (epistemic-backbone-certify-sink-tail!
       (bb : epistemic-execution-backbone) (total-pages : :fixnum)
       (sink-pages : :fixnum := 4) (tail-pages : :fixnum := 24)
       (bridge-pages : :fixnum := 4) (page-bytes : :fixnum := 4096)) => efg-sink-tail-receipt
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (if (epistemic-backbone-closed? bb)
      (begin
        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                 1 (memory-order relaxed))
        (make-efg-sink-tail-receipt #f 'reject-closed 0 0 0 0 0 0 0 #f 0))
      (let ((rcpt (efg-certify-sink-tail-paging!
                    (epistemic-execution-backbone-efg bb)
                    total-pages sink-pages tail-pages bridge-pages page-bytes)))
        (when (efg-sink-tail-receipt-admitted? rcpt)
          (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                   (efg-sink-tail-receipt-avoided-wire-bytes rcpt) (memory-order relaxed)))
        rcpt))))

;; Certify a fused silicon tile under quadruple-epoch `(graph, rewind, godelian, dred)` fence.
(def (epistemic-backbone-certify-silicon-tile! (bb : epistemic-execution-backbone)
                                               (scales : :t) (biases : :t)
                                               (n-stages : :fixnum)
                                               (cand-scale : :fixnum) (cand-bias : :fixnum)
                                               (buf-cap : :fixnum)
                                               (r-start : :fixnum) (r-len : :fixnum)
                                               (w-start : :fixnum) (w-len : :fixnum)
                                               (exec-us : :fixnum) (slc-mib : :fixnum)
                                               (streams-exceed-slc? : :boolean := #f)
                                               (no-alloc-bypass? : :boolean := #t)
                                               (mutates-past-fence? : :boolean := #f))
  (if (epistemic-backbone-closed? bb)
    (values #f 'reject-closed -1 0 0 0 0)
    (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
      (if (epistemic-backbone-closed? bb)
        (values #f 'reject-closed -1 0 0 0 0)
        (let-values (((ok? verdict slot gep rep ggep)
                      (frontier-certify-silicon-kernel!
                        (epistemic-execution-backbone-frontier bb)
                        scales biases n-stages cand-scale cand-bias
                        buf-cap r-start r-len w-start w-len
                        exec-us slc-mib streams-exceed-slc? no-alloc-bypass?
                        mutates-past-fence?)))
          (if ok?
            (let ((dep (epistemic-backbone-dred-epoch bb)))
              (epistemic-execution-backbone-cert-dred-epoch-set! bb dep)
              (values #t verdict slot gep rep ggep dep))
            (values #f verdict -1 0 0 0 0)))))))

;; Quadruple-epoch fenced energy-optimal asymmetric-silicon island routing & fused tile execution.
(def (epistemic-backbone-route-and-execute-silicon-tile!
       (bb : epistemic-execution-backbone)
       (slot : :fixnum) (k-ops : :fixnum)
       (cube-rb : :fixnum) (vec-wb : :fixnum) (ub-kib : :fixnum)
       (tile-buf : :s64vector)
       (req-graph : :fixnum) (req-rewind : :fixnum)
       (req-godelian : :fixnum) (req-dred : :fixnum))
  (cond
    ((or (epistemic-backbone-closed? bb)
         (not (epistemic-backbone-all-ten-engines-safe? bb)))
     (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb) 1 (memory-order relaxed))
     (values #f 'reject-closed -1 0))
    ((not (vm-residency-live-gpu-wave-admissible?))
     (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb) 1 (memory-order relaxed))
     (vm-residency-governor-record-backbone-block!)
     (values #f 'reject-residency-breaker-open -1 0))
    (else
     (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
      (let* ((fg (epistemic-execution-backbone-frontier bb))
             (lm (epistemic-execution-backbone-lowmem bb))
             (gep (frontier-graph-epoch fg))
             (rep (frontier-rewind-epoch fg))
             (ggep (frontier-godelian-epoch fg))
             (dep (epistemic-backbone-dred-epoch bb)))
        (if (and (not (epistemic-backbone-closed? bb))
                 (frontier-governance-coord-silicon-fence-open? fg)
                 (fx= req-graph gep)
                 (fx= req-rewind rep)
                 (fx= req-godelian ggep)
                 (fx= req-dred dep)
                 (fx= (epistemic-execution-backbone-cert-dred-epoch bb) dep)
                 (fx= (frontier-governance-coord-cert-graph-epoch fg) gep)
                 (fx= (frontier-governance-coord-cert-rewind-epoch fg) rep)
                 (fx= (frontier-governance-coord-cert-godelian-epoch fg) ggep))
          (let-values (((ok? verdict island wrote)
                        (lowmem-route-and-fuse-tile!
                          lm (frontier-governance-coord-esjs-engine fg)
                          slot k-ops cube-rb vec-wb ub-kib tile-buf)))
            (if ok?
              (begin
                (atomic-fxbox-fetch-add! (epistemic-execution-backbone-silicon-tiles-fused bb)
                                         1 (memory-order relaxed))
                (values #t verdict island wrote))
              (begin
                (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                         1 (memory-order relaxed))
                (values #f verdict island 0))))
          (begin
            (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                     1 (memory-order relaxed))
            (values #f 'reject-stale-quadruple-epoch -1 0))))))))

;; Live cold-novelty margin-certified depth-adaptive early exit coupled with
;; zero-swap ping-pong weight streaming and optional self-evolving verifier gating.
(def (epistemic-backbone-certify-depth-and-stream!
       (bb : epistemic-execution-backbone)
       (layer : :fixnum) (z1 : :fixnum) (z2 : :fixnum)
       (check-us : :fixnum) (slice-us : :fixnum)
       (layer-kib : :fixnum) (prefetch-us : :fixnum) (compute-us : :fixnum)
       (sev-state-id : :fixnum := -1))
  (cond
    ((or (epistemic-backbone-closed? bb)
         (not (epistemic-backbone-all-ten-engines-safe? bb)))
     (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb) 1 (memory-order relaxed))
     (values #f 'reject-closed 0 0))
    ((not (vm-residency-live-gpu-wave-admissible?))
     (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb) 1 (memory-order relaxed))
     (vm-residency-governor-record-backbone-block!)
     (values #f 'reject-residency-breaker-open 0 0))
    (else
     (let ((mc (epistemic-execution-backbone-mcde bb))
          (lm (epistemic-execution-backbone-lowmem bb))
          (fg (epistemic-execution-backbone-frontier bb)))
      (if (fx>= sev-state-id 0)
        (let-values (((ok? verdict saved-l saved-b)
                      (mcde-certify-via-sev!
                        mc (frontier-governance-coord-sev-engine fg)
                        sev-state-id layer z1 z2 check-us slice-us)))
          (if ok?
            (begin
              (atomic-fxbox-fetch-add! (epistemic-execution-backbone-depth-exits-admitted bb)
                                       1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                       (fxmax 0 saved-b) (memory-order relaxed))
              (values #t 'sev-certified-depth-exit saved-l saved-b))
            (values #f verdict 0 0)))
        (let-values (((ok? verdict count-or-layer bytes-val)
                      (lowmem-stream-with-mcde-exit!
                        lm mc layer z1 z2 check-us slice-us
                        layer-kib prefetch-us compute-us)))
          (cond
            ((and ok? (eq? verdict 'mcde-halted-zero-swap-stream))
             (atomic-fxbox-fetch-add! (epistemic-execution-backbone-depth-exits-admitted bb)
                                      1 (memory-order relaxed))
             (atomic-fxbox-fetch-add! (epistemic-execution-backbone-dram-bytes-saved bb)
                                      (fxmax 0 bytes-val) (memory-order relaxed))
             (values #t verdict count-or-layer bytes-val))
            (ok?
             (atomic-fxbox-fetch-add! (epistemic-execution-backbone-lowmem-streams-admitted bb)
                                      1 (memory-order relaxed))
             (values #t verdict count-or-layer bytes-val))
            (else
             (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                      1 (memory-order relaxed))
             (values #f verdict 0 0)))))))))

;; Causal-epoch fenced keyless folding + bijective semantic residual transport.
;; RT-31a: Holds `bb.mu` across epoch verification + residual fold (zero supersession TOCTOU).
(def (epistemic-backbone-fold-and-transport-residual!
       (bb : epistemic-execution-backbone)
       (tokens-added : :fixnum) (promote? : :boolean) (pin? : :boolean)
       (anchor-hash : :fixnum) (top1-margin : :fixnum) (quant-err : :fixnum)
       (lut-bits : :fixnum) (raw-in : :t) (res-in : :t)
       (req-graph : :fixnum) (req-rewind : :fixnum) (req-dred : :fixnum))
  (with-owned-mutex-wait (epistemic-execution-backbone-mu bb)
    (if (or (epistemic-backbone-closed? bb)
            (not (epistemic-backbone-all-ten-engines-safe? bb)))
      (begin
        (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                 1 (memory-order relaxed))
        (values #f 'reject-closed 0))
      (let-values (((gep rep _ggep dep) (epistemic-backbone-epochs bb)))
        (if (and (fx= req-graph gep) (fx= req-rewind rep) (fx= req-dred dep))
          (let-values (((ok? verdict anchors)
                        (lowmem-fold-and-pack-residual!
                          (epistemic-execution-backbone-lowmem bb)
                          (frontier-governance-coord-srt-engine (epistemic-execution-backbone-frontier bb))
                          tokens-added promote? pin? anchor-hash
                          top1-margin quant-err lut-bits raw-in res-in)))
            (if ok?
              (atomic-fxbox-fetch-add! (epistemic-execution-backbone-residuals-folded bb)
                                       1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                       1 (memory-order relaxed)))
            (values ok? verdict anchors))
          (begin
            (atomic-fxbox-fetch-add! (epistemic-execution-backbone-stale-epoch-blocks bb)
                                     1 (memory-order relaxed))
            (values #f 'reject-stale-causal-epoch 0)))))))

;; Wait-free telemetry snapshots (alist & JSON-ready hash).
(def (epistemic-backbone-telemetry (bb : epistemic-execution-backbone)) => :list
  (let-values (((gep rep ggep dep) (epistemic-backbone-epochs bb)))
    (let ((mc (epistemic-execution-backbone-mcde bb))
          (lm (epistemic-execution-backbone-lowmem bb))
          (es (epistemic-execution-backbone-esa bb)))
      (list
        (cons 'backed-engines           +EEB-BACKED-ENGINES+)
        (cons 'closed?                  (epistemic-backbone-closed? bb))
        (cons 'all-engines-safe?        (epistemic-backbone-all-engines-safe? bb))
        (cons 'all-ten-engines-safe?    (epistemic-backbone-all-engines-safe? bb))
        (cons 'graph-epoch              gep)
        (cons 'rewind-epoch             rep)
        (cons 'godelian-epoch           ggep)
        (cons 'dred-epoch               dep)
        (cons 'repair-epoch             (esa-repair-epoch es))
        (cons 'zero-gpu-closures        (atomic-fxbox-ref (epistemic-execution-backbone-zero-gpu-closures bb)))
        (cons 'cold-escalations         (atomic-fxbox-ref (epistemic-execution-backbone-cold-escalations bb)))
        (cons 'depth-exits-admitted     (atomic-fxbox-ref (epistemic-execution-backbone-depth-exits-admitted bb)))
        (cons 'lowmem-streams-admitted  (atomic-fxbox-ref (epistemic-execution-backbone-lowmem-streams-admitted bb)))
        (cons 'silicon-tiles-fused      (atomic-fxbox-ref (epistemic-execution-backbone-silicon-tiles-fused bb)))
        (cons 'residuals-folded         (atomic-fxbox-ref (epistemic-execution-backbone-residuals-folded bb)))
        (cons 'stale-epoch-blocks       (atomic-fxbox-ref (epistemic-execution-backbone-stale-epoch-blocks bb)))
        (cons 'supersession-shifts      (atomic-fxbox-ref (epistemic-execution-backbone-supersession-shifts bb)))
        (cons 'dram-bytes-saved         (atomic-fxbox-ref (epistemic-execution-backbone-dram-bytes-saved bb)))
        (cons 'mcde-saved-bytes-total   (mcde-saved-bytes-total-fast mc))
        (cons 'lowmem-active-anchors    (lowmem-active-anchors-fast lm))
        (cons 'lowmem-total-energy-uj   (lowmem-total-energy-uj-fast lm))
        (cons 'esa-drift-acc-bp         (esa-drift-acc-bp es))
        (cons 'esa-repairs-triggered    (esa-repairs-triggered-fast es))
        (cons 'esa-affine-compositions  (esa-affine-compositions-fast es))
        (cons 'esa-bridge-hits          (esa-bridge-hits-fast es))
        (cons 'esa-avoided-tokens       (esa-avoided-tokens-fast es))
        (cons 'esa-active-lanes         (esa-active-lanes-fast es))
        (cons 'esa-refuted-lanes        (esa-refuted-lanes-fast es))
        (cons 'esa-proved-lanes         (esa-proved-lanes-fast es))
        (cons 'fabric-rewind-epoch      (efg-rewind-epoch (epistemic-execution-backbone-efg bb)))
        (cons 'fabric-all-safe?         (efg-all-safe? (epistemic-execution-backbone-efg bb)))
        (cons 'hmac-domain-isolated?    #t)))))

(def (epistemic-backbone-telemetry-hash (bb : epistemic-execution-backbone))
  (let-values (((gep rep ggep dep) (epistemic-backbone-epochs bb)))
    (let ((mc (epistemic-execution-backbone-mcde bb))
          (lm (epistemic-execution-backbone-lowmem bb))
          (es (epistemic-execution-backbone-esa bb)))
      (hash
        ("backed_engines"          +EEB-BACKED-ENGINES+)
        ("closed"                  (epistemic-backbone-closed? bb))
        ("all_engines_safe"        (epistemic-backbone-all-engines-safe? bb))
        ("all_ten_engines_safe"    (epistemic-backbone-all-engines-safe? bb))
        ("graph_epoch"             gep)
        ("rewind_epoch"            rep)
        ("godelian_epoch"          ggep)
        ("dred_epoch"              dep)
        ("repair_epoch"            (esa-repair-epoch es))
        ("zero_gpu_closures"       (atomic-fxbox-ref (epistemic-execution-backbone-zero-gpu-closures bb)))
        ("cold_escalations"        (atomic-fxbox-ref (epistemic-execution-backbone-cold-escalations bb)))
        ("depth_exits_admitted"    (atomic-fxbox-ref (epistemic-execution-backbone-depth-exits-admitted bb)))
        ("lowmem_streams_admitted" (atomic-fxbox-ref (epistemic-execution-backbone-lowmem-streams-admitted bb)))
        ("silicon_tiles_fused"     (atomic-fxbox-ref (epistemic-execution-backbone-silicon-tiles-fused bb)))
        ("residuals_folded"        (atomic-fxbox-ref (epistemic-execution-backbone-residuals-folded bb)))
        ("stale_epoch_blocks"      (atomic-fxbox-ref (epistemic-execution-backbone-stale-epoch-blocks bb)))
        ("supersession_shifts"     (atomic-fxbox-ref (epistemic-execution-backbone-supersession-shifts bb)))
        ("dram_bytes_saved"        (atomic-fxbox-ref (epistemic-execution-backbone-dram-bytes-saved bb)))
        ("mcde_saved_bytes_total"  (mcde-saved-bytes-total-fast mc))
        ("lowmem_active_anchors"   (lowmem-active-anchors-fast lm))
        ("lowmem_total_energy_uj"  (lowmem-total-energy-uj-fast lm))
        ("esa_drift_acc_bp"        (esa-drift-acc-bp es))
        ("esa_repairs_triggered"   (esa-repairs-triggered-fast es))
        ("esa_affine_compositions" (esa-affine-compositions-fast es))
        ("esa_bridge_hits"         (esa-bridge-hits-fast es))
        ("esa_avoided_tokens"      (esa-avoided-tokens-fast es))
        ("esa_active_lanes"        (esa-active-lanes-fast es))
        ("esa_refuted_lanes"       (esa-refuted-lanes-fast es))
        ("esa_proved_lanes"        (esa-proved-lanes-fast es))
        ("fabric_rewind_epoch"     (efg-rewind-epoch (epistemic-execution-backbone-efg bb)))
        ("fabric_all_safe"         (efg-all-safe? (epistemic-execution-backbone-efg bb)))
        ("hmac_domain_isolated"    #t)))))

;; 128B Isolated `Std.Telemetry` Sink & Collector
(def default-epistemic-backbone-telemetry-sink
  (make-still-telemetry-sink
    8
    '(backbone-pipeline-runs
      backbone-lattice-zero-gpu-hits
      backbone-depth-exit-admits
      backbone-lowmem-stream-admits
      backbone-guard-rejects)))

(.def (EpistemicBackboneTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'epistemic-execution-backbone-telemetry
  implementation-name: 'still-slab-twelve-engine-backbone-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-epistemic-backbone-telemetry-sink)

;; Tracked CLOS-MOP Twelve-Engine Backbone Prototype (`AlgorithmEngineBase.`)
(.def (EpistemicExecutionBackboneEngine. self [AlgorithmEngineBase.])
  feature-name:        'epistemic-execution-backbone
  implementation-name: 'twelve-engine-still-slab-lattice-algebra-fabric-and-silicon-backbone
  zero-ffi?:           #t
  zero-ulp-exact?:     #t
  backed-engines:      +EEB-BACKED-ENGINES+)

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicExecutionBackboneEngine.)) ctx)
  (qualifier contract-and)
  (let* ((p  (and (list? ctx) (assq 'backbone ctx)))
         (bb (and p (cdr p))))
    (if (epistemic-execution-backbone? bb)
      (epistemic-backbone-all-engines-safe? bb)
      #t)))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicExecutionBackboneEngine.)))
  (qualifier policy-append)
  '(lock-free-plane-a-seqlock-arena
    epistemic-lattice-supersession-fence
    margin-certified-depth-adaptive-exit
    constant-memory-keyless-folding
    asymmetric-silicon-energy-lowering
    zero-swap-ping-pong-streaming
    quadruple-epoch-silicon-and-residual-fence
    epistemic-state-algebra-superposition-and-right-affine
    keyed-hmac-tenant-spine-isolation
    epistemic-fabric-governor-conserved-burn-and-replay-firewall
    twelve-engine-still-slab-closure))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  (list (cons 'mode 'twelve-engine-epistemic-lattice-algebra-fabric-and-silicon)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)
        (cons 'hmac-domain-isolated? #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-depth-exit-and-lowmem-stream)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'recurrent-barrier-guarded-depth-and-folding)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)))

;; Composable SRFI-226 `Std.Pipelines` Backbone Stages
(def (%backbone-emit-slot! ctx idx val)
  (let ((cap (and (list? ctx) (let ((p (assq 'telemetry-cap ctx))) (and p (cdr p))))))
    (if cap
      (record-telemetry-slot! cap idx val)
      (telemetry-sink-record-slot! default-epistemic-backbone-telemetry-sink idx val))))

(define-pipeline-stage EpistemicLatticeProjectionStage. (ShortCircuitStageMixin.)
  (feature: 'epistemic-lattice-projection-stage)
  (implementation: 'zero-gpu-symbolic-escape-short-circuit-stage)
  (stage-name: 'epistemic-lattice-projection)
  (guard: (ctx)
    (let ((ok? (engine-contract-admissible? EpistemicExecutionBackboneEngine. ctx)))
      (unless ok? (%backbone-emit-slot! ctx 4 1))
      ok?))
  (step: (ctx escape!)
    (let* ((bb   (and (list? ctx) (let ((p (assq 'backbone ctx))) (and p (cdr p)))))
           (proj (and (list? ctx) (let ((p (assq 'lattice-projection ctx))) (and p (cdr p))))))
      (if (and (epistemic-execution-backbone? bb) (delc-turn-projection? proj))
        (let ((verdict (epistemic-backbone-observe-lattice-turn! bb proj)))
          (if (eq? verdict 'zero-gpu-symbolic-closure)
            (begin
              (%backbone-emit-slot! ctx 1 1)
              (escape! (list (cons 'mode 'zero-gpu-symbolic-closure)
                             (cons 'answer (delc-turn-projection-zero-gpu-cnl proj))
                             (cons 'gpu-invoked? #f))))
            (cons (cons 'lattice-verdict verdict) ctx)))
        ctx))))

(define-pipeline-stage DepthEnergySiliconGovernanceStage. (GuardStageMixin.)
  (feature: 'depth-energy-silicon-governance-stage)
  (implementation: 'mcde-and-lowmem-energy-stream-stage)
  (stage-name: 'depth-energy-silicon-governance)
  (guard: (ctx)
    (engine-contract-admissible? EpistemicExecutionBackboneEngine. ctx))
  (step: (ctx _escape!)
    (let* ((bb (and (list? ctx) (let ((p (assq 'backbone ctx))) (and p (cdr p)))))
           (q  (and (list? ctx) (let ((p (assq 'depth-query ctx))) (and p (cdr p))))))
      (if (and (epistemic-execution-backbone? bb) (list? q) (fx>= (length q) 8))
        (let-values (((ok? verdict v1 v2)
                      (epistemic-backbone-certify-depth-and-stream!
                        bb
                        (list-ref q 0) (list-ref q 1) (list-ref q 2)
                        (list-ref q 3) (list-ref q 4) (list-ref q 5)
                        (list-ref q 6) (list-ref q 7))))
          (when ok?
            (%backbone-emit-slot! ctx (if (eq? verdict 'mcde-halted-zero-swap-stream) 2 3) 1))
          (cons (cons 'depth-stream-result (list ok? verdict v1 v2)) ctx))
        ctx))))

(define-composed-pipeline EpistemicBackbonePipeline.
  (feature: 'epistemic-execution-backbone-pipeline)
  (implementation: 'srfi226-lattice-to-depth-energy-silicon-pipeline)
  (stages: EpistemicLatticeProjectionStage.
           DepthEnergySiliconGovernanceStage.))

(def (run-epistemic-backbone-pipeline! (ctx : :list)
                                       (regime : :t := ServingRegimeBase.)
                                       (sink : still-telemetry-sink := default-epistemic-backbone-telemetry-sink))
  (telemetry-sink-record-slot! sink 0 1)
  (run-pipeline-stages
    (list EpistemicLatticeProjectionStage. DepthEnergySiliconGovernanceStage.)
    ctx
    regime: regime
    telemetry-sink: sink))
