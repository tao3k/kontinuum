;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/jepa-actor-lookahead-mesh
;;; Module:    Runtime.Edvm (Direct Unidirectional Consumer of `Runtime.Jepa`)
;;;
;;; Multi-Core `N:M` Actor JEPA-Quotient Epistemic Wave Mesh & Proactive `H-JEPA` `Plane-0` Residency (< 400 LOC).
(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ .get .mix .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation) (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-spawn/name host-thread-join! host-thread-yield!)
        :tao3k/kontinuum/std/ops/control-ops :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism si-plasticity-bank-epoch l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table sgpt-page-table-rectification-epoch)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/inference-engine/model-objects :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./oestm-single-flight.ss" "./micro-quantum-pareto-governor.ss" "./canonical-cut-migration.ss"
        "./intent-moe-residency.ss" "./manifold-state.ss" "./conformal-spacetime-governor.ss")

(export EdvmJepaActorLookaheadMeshProto. default-jepa-actor-mesh-telemetry-sink
        jepa-actor-mesh-metrics reset-jepa-actor-mesh-metrics!
        (struct-out jepa-actor-epistemic-task) (struct-out jepa-actor-agent-result)
        (struct-out jepa-actor-mesh-receipt) (struct-out hjepa-moe-lookahead-wave-receipt)
        make-jepa-actor-epistemic-task-spec edvm-run-jepa-actor-quotient-mesh!
        edvm-verify-jepa-actor-mesh-vs-serial-0ulp! edvm-stage-hjepa-moe-lookahead-and-step!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmJepaActorLookaheadMeshProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-jepa-actor-quotient-and-moe-lookahead-mesh
  implementation-name: 'multicore-nm-actor-jepa-quotient-and-hjepa-moe-lookahead
  zero-ulp-exact?: #t default-worker-lanes: 4 default-probe-layers: 1 default-dma-slots: 32
  seq-blocks-per-task: 8 quantum-cap-us: 250 srfi226-switch-us: 6 heavy-copy-switch-us: 1400 interactive-slo-cap-us: 500)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmJepaActorLookaheadMeshProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-worker-lanes) :fixnum) 1)
           (fx>= (:- (.@ m default-probe-layers) :fixnum) 1)
           (fx<= (fx+ (:- (.@ m quantum-cap-us) :fixnum) (:- (.@ m srfi226-switch-us) :fixnum))
                 (:- (.@ m interactive-slo-cap-us) :fixnum))))
    (.defmethod (engine-capabilities (m (prototype EdvmJepaActorLookaheadMeshProto.)))
      (qualifier (policy-append))
      '(multicore-nm-actor-jepa-shallow-probe-quotient-coalescing
        schedule-invariant-0ulp-srfi226-single-flight-trunk
        proactive-hjepa-plane0-sparse-moe-hot-reload
        causal-dred-zero-zombie-moe-unload))))

(force-object EdvmJepaActorLookaheadMeshProto.)
(def default-jepa-actor-mesh-telemetry-sink
  (make-still-telemetry-sink 8 '(jmesh-tasks-completed jmesh-quotient-leaders jmesh-quotient-followers
                                 jmesh-l0-short-circuits jmesh-dred-revoked-fallbacks jmesh-hjepa-moe-reloads
                                 jmesh-stale-l0-faults jmesh-dma-double-frees)))
(def (%jmesh-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-jepa-actor-mesh-telemetry-sink slot delta)) (void))
(def (%jmesh-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-jepa-actor-mesh-telemetry-sink slot))) s))
(def (reset-jepa-actor-mesh-metrics!) => :void
  (telemetry-sink-reset! default-jepa-actor-mesh-telemetry-sink) (void))

(def (jepa-actor-mesh-metrics) => :list
  (list (cons 'tasks-completed (%jmesh-tel-ref 0))       (cons 'quotient-leaders (%jmesh-tel-ref 1))
        (cons 'quotient-followers (%jmesh-tel-ref 2))    (cons 'l0-short-circuits (%jmesh-tel-ref 3))
        (cons 'dred-revoked-fallbacks (%jmesh-tel-ref 4)) (cons 'hjepa-moe-reloads (%jmesh-tel-ref 5))
        (cons 'stale-l0-faults (%jmesh-tel-ref 6))       (cons 'dma-double-frees (%jmesh-tel-ref 7))))

(defstruct jepa-actor-epistemic-task
  ((agent-id : :fixnum) (clause-bytes-list : :list) (prefix-tokens : :list) (candidate-token : :fixnum)
   (premise-clause-id : :fixnum) (plasticity-cone : :t) (causal-support-mask : :integer) (l0-capsule-key : :t)
   (oestm-read-clauses : :list) (oestm-defeat-clauses : :list) (oestm-rank-indices : :list)
   (oestm-rank-delta : :fixnum) (hydration-floats : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#jepa-actor-epistemic-task)
(defstruct jepa-actor-agent-result
  ((agent-id : :fixnum) (worker-lane-id : :fixnum) (quotient-class-id : :fixnum) (winner-token : :fixnum)
   (logits-fnv64 : :integer) (logits-f32 : :f32vector) (coalesced-follower? : :boolean)
   (l0-short-circuited? : :boolean) (dred-revoked-fallback? : :boolean) (oestm-committed? : :boolean)
   (preempt-wait-us : :fixnum) (preempt-copied-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#jepa-actor-agent-result)
(defstruct jepa-actor-mesh-receipt
  ((worker-lanes : :fixnum) (agent-tasks : :fixnum) (probe-layers : :fixnum) (total-layers : :fixnum)
   (results-vec : :vector) (l0-short-circuits : :fixnum) (quotient-leader-waves : :fixnum)
   (quotient-coalesced-followers : :fixnum) (actual-layer-evals : :fixnum) (naive-layer-evals : :fixnum)
   (layer-shannon-gain : :flonum) (canonical-shannon-gain : :flonum) (oestm-committed-count : :fixnum)
   (dred-revoked-fallbacks : :fixnum) (stale-l0-hits : :fixnum) (linear-dma-double-frees : :fixnum)
   (max-interactive-wait-us : :fixnum) (preempt-copied-bytes : :fixnum) (meets-interactive-slo? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#jepa-actor-mesh-receipt)
(defstruct hjepa-moe-lookahead-wave-receipt
  ((hierarchical-receipt : jepa-hierarchical-plan-receipt) (conformal-receipt : conformal-spacetime-wave-receipt)
   (prestaged-clauses : :list) (prestaged-reloads : :fixnum) (wave-cold-fallbacks : :fixnum)
   (ledger-conserved? : :boolean) (base-core-intact? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#hjepa-moe-lookahead-wave-receipt)
(defstruct %jmesh-sf-cell ((qid : :fixnum) (done-box : :t)) final: #t)
(def (make-jepa-actor-epistemic-task-spec
       (agent-id : :fixnum) (clause-bytes-list : :list) (prefix-tokens : :list) (candidate-token : :fixnum)
       premise-clause-id: (premise-cid 1) plasticity-cone: (pcone #f) causal-support-mask: (cmask #b01)
       l0-capsule-key: (l0-key #f) oestm-read-clauses: (o-reads '()) oestm-defeat-clauses: (o-defs '())
       oestm-rank-indices: (o-ranks '()) oestm-rank-delta: (o-delta 0) hydration-floats: (hyd-n 0))
  => jepa-actor-epistemic-task
  (make-jepa-actor-epistemic-task agent-id clause-bytes-list prefix-tokens candidate-token premise-cid
                                  pcone cmask l0-key o-reads o-defs o-ranks o-delta hyd-n))
(def (%acquire-dma-slot! (pool : linear-dma-staging-pool)) => :fixnum
  (let retry () (let ((s (linear-dma-acquire-slot! pool))) (if (fx>= s 0) s (begin (host-thread-yield!) (retry))))))
(def (%await-jmesh-sf-srfi226! (cell : %jmesh-sf-cell))
  (let ((ptag (make-prompt-token 'jmesh-sf-wait)))
    (let wait-lp ()
      (or (atomic-box-ref (%jmesh-sf-cell-done-box cell) (memory-order acquire))
          (begin (call-with-control-prompt ptag
                   (lambda () (shift-one-shot-to-control-prompt ptag (lambda (k _p) (k 'yielded))))
                   (lambda (v) v))
                 (host-thread-yield!) (wait-lp))))))

(def (edvm-run-jepa-actor-quotient-mesh!
       (jepa-rt : jepa-world-runtime) m (tasks-list : :list)
       worker-lanes: (lanes-opt #f) probe-layers: (pl-opt #f)
       canonical-pool: (pool-opt #f) oestm-bank: (obank-opt #f)
       proto: (proto EdvmJepaActorLookaheadMeshProto.))
  => jepa-actor-mesh-receipt
  (let* ((tasks-v (list->vector tasks-list)) (m-cnt (vector-length tasks-v))
         (nl (fxmax 2 (model-n-layers m))) (hdim (fxmax 1 (model-hidden-dim m)))
         (vsz (fxmax 1 (model-vocab-size m)))
         (pl (fxmin (fx- nl 1) (fxmax 1 (if (fixnum? pl-opt) (:- pl-opt :fixnum)
                                          (:- (.@ proto default-probe-layers) :fixnum)))))
         (n-lanes (fxmax 1 (fxmin (fxmax 1 m-cnt)
                                  (if (fixnum? lanes-opt) (:- lanes-opt :fixnum)
                                    (:- (.@ proto default-worker-lanes) :fixnum)))))
         (cpool (if (emuu-canonical-pool? pool-opt) pool-opt (emuu-canonical-pool-create)))
         (obank (if (oestm-bank? obank-opt) obank-opt (oestm-bank-create 64 32)))
         (base-ep (oestm-bank-epoch obank))
         (p-ep (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank jepa-rt)))
         (d-ep (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table jepa-rt)))
         (jproto (jepa-world-runtime-proto jepa-rt))
         (dma-pool (linear-dma-pool-create (:- (.@ proto default-dma-slots) :fixnum)))
         (sq-blks (fxmax 4 (:- (.@ proto seq-blocks-per-task) :fixnum)))
         (kv-bb (fxmax 1024 (model-kv-block-bytes m)))
         (mq-cfg (make-micro-quantum-config
                   (:- (.@ proto quantum-cap-us) :fixnum) (:- (.@ proto srfi226-switch-us) :fixnum)
                   (:- (.@ proto heavy-copy-switch-us) :fixnum) (:- (.@ proto interactive-slo-cap-us) :fixnum)))
         (base-sbox (.get m state-box))
         (lane-views (let ((v (make-vector (fx* n-lanes 2) #f)))
                       (let lv ((k 0))
                         (when (fx< k (fx* n-lanes 2))
                           (let ((mv (.mix (.o state-box: (hash-copy base-sbox)) m)))
                             (.get mv state-box) (vector-set! v k mv))
                           (lv (fx+ k 1))))
                       v))
         (arenas-v (make-vector m-cnt #f)) (seqs-v (make-vector m-cnt #f)) (pos-v (make-vector m-cnt 0))
         (hbufs-v (make-vector m-cnt #f)) (zlat-v (make-vector m-cnt #f)) (tx-slots (make-vector m-cnt #f))
         (oestm-ok-v (make-vector m-cnt #f)) (pwait-v (make-vector m-cnt 0)) (pcopy-v (make-vector m-cnt 0))
         (l0-res-v (make-vector m-cnt #f)) (dred-fb-v (make-vector m-cnt #f))
         (qclass-v (make-vector m-cnt 0)) (qleader-v (make-vector m-cnt #f)) (res-vec (make-vector m-cnt #f))
         (cur-w1 (make-atomic-fxbox 0)) (cur-w2 (make-atomic-fxbox 0)) (log-refs (make-atomic-fxbox 0))
         (oc-ok-cnt 0) (l0-cnt 0) (ldr-cnt 0) (flw-cnt 0) (dred-cnt 0) (stale-cnt 0))
    (let init-ar ((i 0))
      (when (fx< i m-cnt)
        (let* ((ar (emmu-arena-create (fx+ sq-blks 4) kv-bb)) (sq (emmu-seq-create ar sq-blks)))
          (vector-set! arenas-v i ar) (vector-set! seqs-v i sq))
        (init-ar (fx+ i 1))))
    (with-cleanup
      (lambda ()
        (let cln ((i 0))
          (when (fx< i m-cnt)
            (let ((sq (vector-ref seqs-v i)) (ar (vector-ref arenas-v i)))
              (when sq (emmu-seq-release-all! sq)) (when ar (emmu-arena-destroy! ar)))
            (cln (fx+ i 1)))))
      (lambda ()
        (let ((w1 (make-vector n-lanes #f)))
          (let sp1 ((lid 0))
            (when (fx< lid n-lanes)
              (vector-set! w1 lid
                (host-thread-spawn/name
                  (string->symbol (string-append "edvm-jepa-probe-lane-" (number->string lid)))
                  (lambda ()
                    (let ((m-view (vector-ref lane-views lid)))
                      (let lp1 ()
                        (let ((idx (atomic-fxbox-fetch-add! cur-w1 1 (memory-order acquire-release))))
                          (when (fx< idx m-cnt)
                            (using (t (:- (vector-ref tasks-v idx) jepa-actor-epistemic-task) :- jepa-actor-epistemic-task)
                              (unless (and (null? t.oestm-read-clauses) (null? t.oestm-defeat-clauses) (null? t.oestm-rank-indices))
                                (vector-set! tx-slots idx
                                  (make-oestm-tx base-ep t.oestm-read-clauses t.oestm-defeat-clauses
                                                 t.oestm-rank-indices t.oestm-rank-delta)))
                              (let clp ((cs t.clause-bytes-list) (cpos 0))
                                (unless (null? cs)
                                  (emuu-canonical-pool-intern! cpool 1 p-ep cpos (:- (car cs) :u8vector))
                                  (atomic-fxbox-fetch-add! log-refs 1 (memory-order relaxed))
                                  (clp (cdr cs) (fx+ cpos 16))))
                              (when (fx> t.hydration-floats 0)
                                (let* ((src (make-f32vector t.hydration-floats 1.25))
                                       (dst (make-f32vector t.hydration-floats 0.0))
                                       (rc (run-preemptive-micro-quantum-schedule! mq-cfg src dst 900 120 (lambda () 'decode))))
                                  (vector-set! pwait-v idx (micro-quantum-receipt-max-interactive-wait-us rc))
                                  (vector-set! pcopy-v idx (micro-quantum-receipt-preempt-copied-bytes rc))))
                              (let ((sq (:- (vector-ref seqs-v idx) emmu-seq)))
                                (let pfx-lp ((xs t.prefix-tokens) (p 0))
                                  (if (null? xs)
                                    (let ((hbuf (make-f32vector hdim 0.0)))
                                      (vector-set! pos-v idx p)
                                      (forward-row-step! m-view sq p t.candidate-token 0 #f 0 pl #f hbuf)
                                      (vector-set! hbufs-v idx hbuf)
                                      (vector-set! zlat-v idx
                                        (jepa-world-project-latent jepa-rt hbuf plasticity-cone: t.plasticity-cone)))
                                    (begin (forward-row-step! m-view sq p (:- (car xs) :fixnum) 0 #f 0 nl #f)
                                           (pfx-lp (cdr xs) (fx+ p 1)))))))
                            (lp1))))))))
              (sp1 (fx+ lid 1))))
          (let jn1 ((lid 0)) (when (fx< lid n-lanes) (host-thread-join! (vector-ref w1 lid)) (jn1 (fx+ lid 1)))))
        (let arb ((i 0))
          (when (fx< i m-cnt)
            (let ((tx (vector-ref tx-slots i)))
              (when (and tx (oestm-commit-verdict-committed? (oestm-commit-tx! obank tx)))
                (vector-set! oestm-ok-v i #t) (set! oc-ok-cnt (fx+ oc-ok-cnt 1))))
            (arb (fx+ i 1))))
        (let ((snap (oestm-bank-snapshot obank)) (classes '()) (next-qid 1))
          (let cls-lp ((i 0))
            (when (fx< i m-cnt)
              (using (t (:- (vector-ref tasks-v i) jepa-actor-epistemic-task) :- jepa-actor-epistemic-task)
                (let* ((defeated? (oestm-vertex-defeated? snap t.premise-clause-id))
                       (eff-dep (if defeated? (fx+ d-ep 1) d-ep))
                       (zi (:- (vector-ref zlat-v i) :f32vector)))
                  (let-values (((l0-hit? l0-val _wakes)
                                (if (symbol? t.l0-capsule-key)
                                  (l0-morphism-tlb-lookup-and-run
                                    (jepa-world-runtime-morphism-tlb jepa-rt) t.l0-capsule-key
                                    (jepa-world-compute-universal-fwht-lanes zi) p-ep eff-dep #f)
                                  (values #f #f 0))))
                    (when (and defeated? l0-hit?) (set! stale-cnt (fx+ stale-cnt 1)) (%jmesh-tel! 6 1))
                    (when (and defeated? (symbol? t.l0-capsule-key) (not l0-hit?))
                      (vector-set! dred-fb-v i #t) (set! dred-cnt (fx+ dred-cnt 1)) (%jmesh-tel! 4 1))
                    (if (and l0-hit? (fixnum? l0-val) (not defeated?))
                      (begin (vector-set! l0-res-v i (fxmodulo (fxmax 0 (:- l0-val :fixnum)) vsz))
                             (set! l0-cnt (fx+ l0-cnt 1)) (%jmesh-tel! 3 1))
                      (let find-c ((cs classes))
                        (if (null? cs)
                          (let* ((qid next-qid) (cell (make-%jmesh-sf-cell qid (make-atomic-box #f))))
                            (set! next-qid (fx+ next-qid 1)) (set! ldr-cnt (fx+ ldr-cnt 1)) (%jmesh-tel! 1 1)
                            (vector-set! qclass-v i qid) (vector-set! qleader-v i cell)
                            (set! classes (append classes (list (list qid i zi t.causal-support-mask eff-dep cell)))))
                          (let* ((c (car cs)) (cqid (:- (car c) :fixnum)) (cz (:- (caddr c) :f32vector))
                                 (edist (jepa-world-energy-distance-milli jepa-rt zi cz)))
                            (if (.call jproto coalesce-continuations?
                                       edist t.causal-support-mask (list-ref c 3) p-ep p-ep eff-dep (:- (list-ref c 4) :fixnum))
                              (begin (set! flw-cnt (fx+ flw-cnt 1)) (%jmesh-tel! 2 1)
                                     (jepa-record-telemetry! 0 1) (vector-set! qclass-v i cqid))
                              (find-c (cdr cs))))))))))
              (cls-lp (fx+ i 1))))
          (let ((cell-by-qid (make-vector (fx+ next-qid 1) #f)))
            (for-each (lambda (c) (vector-set! cell-by-qid (:- (car c) :fixnum) (list-ref c 5))) classes)
            (let ((w2 (make-vector n-lanes #f)))
              (let sp2 ((lid 0))
                (when (fx< lid n-lanes)
                  (vector-set! w2 lid
                    (host-thread-spawn/name
                      (string->symbol (string-append "edvm-jepa-trunk-lane-" (number->string lid)))
                      (lambda ()
                        (let ((m-view (vector-ref lane-views (fx+ n-lanes lid))))
                          (let lp2 ()
                            (let ((idx (atomic-fxbox-fetch-add! cur-w2 1 (memory-order acquire-release))))
                              (when (fx< idx m-cnt)
                                (using (t (:- (vector-ref tasks-v idx) jepa-actor-epistemic-task) :- jepa-actor-epistemic-task)
                                  (let ((l0-tok (vector-ref l0-res-v idx)) (o-ok? (and (vector-ref oestm-ok-v idx) #t))
                                        (dfb? (and (vector-ref dred-fb-v idx) #t))
                                        (pw (:- (vector-ref pwait-v idx) :fixnum)) (pc (:- (vector-ref pcopy-v idx) :fixnum)))
                                    (cond
                                      ((fixnum? l0-tok)
                                       (vector-set! res-vec idx
                                         (make-jepa-actor-agent-result t.agent-id lid 0 (:- l0-tok :fixnum) 0
                                                                       (make-f32vector vsz 0.0) #f #t dfb? o-ok? pw pc)))
                                      ((vector-ref qleader-v idx)
                                       => (lambda (cell)
                                            (let ((qid (:- (vector-ref qclass-v idx) :fixnum))
                                                  (dslot (%acquire-dma-slot! dma-pool)))
                                              (with-cleanup
                                                (lambda ()
                                                  (let ((dbox (%jmesh-sf-cell-done-box (:- cell %jmesh-sf-cell))))
                                                    (unless (atomic-box-ref dbox (memory-order acquire))
                                                      (atomic-box-set! dbox (vector 0 (make-f32vector vsz 0.0) 0) (memory-order release))))
                                                  (unless (linear-dma-release-slot! dma-pool dslot) (%jmesh-tel! 7 1)))
                                                (lambda ()
                                                  (let* ((sq (:- (vector-ref seqs-v idx) emmu-seq))
                                                         (p (:- (vector-ref pos-v idx) :fixnum))
                                                         (hcopy (f32vector-copy (:- (vector-ref hbufs-v idx) :f32vector))))
                                                    (let-values (((win lg fnv)
                                                                  (forward-row-step! m-view sq p t.candidate-token 0 #t pl nl #f hcopy)))
                                                      (let ((lg-out (or lg (make-f32vector vsz 0.0))))
                                                        (atomic-box-set! (%jmesh-sf-cell-done-box (:- cell %jmesh-sf-cell))
                                                                         (vector win lg-out fnv) (memory-order release))
                                                        (vector-set! res-vec idx
                                                          (make-jepa-actor-agent-result t.agent-id lid qid win fnv
                                                                                        (f32vector-copy lg-out) #f #f dfb? o-ok? pw pc))))))))))
                                      (else
                                       (let* ((qid (:- (vector-ref qclass-v idx) :fixnum))
                                              (tup (:- (%await-jmesh-sf-srfi226! (:- (vector-ref cell-by-qid qid) %jmesh-sf-cell)) :vector)))
                                         (vector-set! res-vec idx
                                           (make-jepa-actor-agent-result t.agent-id lid qid
                                                                         (:- (vector-ref tup 0) :fixnum) (:- (vector-ref tup 2) :integer)
                                                                         (f32vector-copy (:- (vector-ref tup 1) :f32vector))
                                                                         #t #f dfb? o-ok? pw pc)))))
                                    (%jmesh-tel! 0 1)))
                                (lp2))))))))
                  (sp2 (fx+ lid 1))))
              (let jn2 ((lid 0)) (when (fx< lid n-lanes) (host-thread-join! (vector-ref w2 lid)) (jn2 (fx+ lid 1)))))))
        (let sum-lp ((i 0) (mx-w 0) (cp-b 0))
          (if (fx>= i m-cnt)
            (let* ((act-l (fx+ (fx* (fx- m-cnt l0-cnt) pl) (fx* ldr-cnt (fx- nl pl))))
                   (naive-l (fx* m-cnt nl))
                   (lgain (exact->inexact (.call proto shannon-compression-gain (fxmax 1 naive-l) (fxmax 1 act-l))))
                   (lrefs (atomic-fxbox-ref log-refs (memory-order acquire)))
                   (pslabs (fxmax 1 (emuu-canonical-pool-count cpool)))
                   (cgain (if (fx> lrefs 0) (exact->inexact (.call proto shannon-compression-gain lrefs pslabs)) 1.0)))
              (jepa-record-telemetry! 10 (fxmax 0 (fx- naive-l act-l)))
              (make-jepa-actor-mesh-receipt
                n-lanes m-cnt pl nl res-vec l0-cnt ldr-cnt flw-cnt act-l naive-l lgain cgain
                oc-ok-cnt dred-cnt stale-cnt (linear-dma-pool-double-frees dma-pool) mx-w cp-b
                (fx<= mx-w (:- (.@ proto interactive-slo-cap-us) :fixnum))))
            (using (ar (:- (vector-ref res-vec i) jepa-actor-agent-result) :- jepa-actor-agent-result)
              (sum-lp (fx+ i 1) (fxmax mx-w ar.preempt-wait-us) (fx+ cp-b ar.preempt-copied-bytes)))))))))

(def (%f32-0ulp-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t) ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1))) (else #f))))))

(def (edvm-verify-jepa-actor-mesh-vs-serial-0ulp!
       (jepa-rt : jepa-world-runtime) m (tasks-list : :list)
       worker-lanes: (worker-lanes : :fixnum := 4) probe-layers: (probe-layers : :fixnum := 1))
  (let* ((par-r (edvm-run-jepa-actor-quotient-mesh! jepa-rt m tasks-list worker-lanes: worker-lanes probe-layers: probe-layers))
         (ser-r (edvm-run-jepa-actor-quotient-mesh! jepa-rt m tasks-list worker-lanes: 1 probe-layers: probe-layers))
         (pv (jepa-actor-mesh-receipt-results-vec par-r)) (sv (jepa-actor-mesh-receipt-results-vec ser-r))
         (n (vector-length pv))
         (eq? (let lp ((i 0))
                (if (fx>= i n) #t
                  (let ((pr (:- (vector-ref pv i) jepa-actor-agent-result))
                        (sr (:- (vector-ref sv i) jepa-actor-agent-result)))
                    (and (fx= (jepa-actor-agent-result-quotient-class-id pr) (jepa-actor-agent-result-quotient-class-id sr))
                         (fx= (jepa-actor-agent-result-winner-token pr) (jepa-actor-agent-result-winner-token sr))
                         (= (jepa-actor-agent-result-logits-fnv64 pr) (jepa-actor-agent-result-logits-fnv64 sr))
                         (%f32-0ulp-eq? (jepa-actor-agent-result-logits-f32 pr) (jepa-actor-agent-result-logits-f32 sr))
                         (lp (fx+ i 1))))))))
    (values eq? par-r ser-r)))

(def (edvm-stage-hjepa-moe-lookahead-and-step!
       (jepa-rt : jepa-world-runtime) (conformal-gov : conformal-spacetime-governor)
       (seq-manifold : edvm-seq-manifold) m (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum)
       (initial-fvec : :f32vector) (goal-fvec : :f32vector)
       (macro-candidates : :list) micro-candidates-or-fn (clause-experts-alist : :list)
       mask-or-u64: (mask 0) want-logits?: (want-logits #f) exact-lossless?: (exact? #f)
       moe-exit-layer: (exit-opt #f) host-telemetry: (tel-opt #f))
  => hjepa-moe-lookahead-wave-receipt
  (edvm-manifold-bind-jepa-runtime! seq-manifold jepa-rt)
  (unless (procedure? (jepa-world-runtime-dred-retract-hook jepa-rt))
    (jepa-world-attach-dred-hook!
      jepa-rt (lambda (cid)
                (when (and (fx> cid 0) (not (edvm-manifold-clause-retracted? seq-manifold cid)))
                  (edvm-manifold-dred-retract-clause! seq-manifold cid)))))
  (let* ((peng (jepa-world-runtime-provenance-engine jepa-rt))
         (bank (conformal-spacetime-governor-moe-bank conformal-gov))
         (hrcpt (jepa-plan-hierarchical-actions! jepa-rt initial-fvec goal-fvec macro-candidates micro-candidates-or-fn))
         (staged-rev '()) (reloads 0))
    (when (intent-moe-bank? bank)
      (for-each
        (lambda (cid)
          (let ((blocked? (or (edvm-manifold-clause-retracted? seq-manifold cid)
                              (and (jepa-ascent-provenance-engine? peng) (fx> cid 0)
                                   (or (jepa-ascent-clause-unendorsed-tainted? peng cid)
                                       (jepa-ascent-clause-dred-retracted? peng cid)))))
                (kv (assv cid clause-experts-alist)))
            (when (and (not blocked?) kv)
              (set! staged-rev (cons cid staged-rev))
              (let ((r (intent-moe-enter-reasoning-phase! bank cid 'hjepa-lookahead (cdr kv))))
                (set! reloads (fx+ reloads r)) (when (fx> r 0) (%jmesh-tel! 5 r))))))
        (jepa-hierarchical-plan-receipt-predicted-clause-ids hrcpt)))
    (let* ((fb0 (if (intent-moe-bank? bank) (intent-moe-bank-host-simd-fallbacks bank) 0))
           (cr (conformal-spacetime-step-wave! conformal-gov m seq pos tok
                 mask-or-u64: mask want-logits?: want-logits exact-lossless?: exact?
                 moe-exit-layer: exit-opt host-telemetry: tel-opt))
           (fb1 (if (intent-moe-bank? bank) (intent-moe-bank-host-simd-fallbacks bank) 0)))
      (make-hjepa-moe-lookahead-wave-receipt
        hrcpt cr (reverse staged-rev) reloads (fxmax 0 (fx- fb1 fb0))
        (conformal-spacetime-wave-receipt-ledger-conserved? cr)
        (conformal-spacetime-wave-receipt-base-core-intact? cr)))))
