;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/actor-epistemic-mesh
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; True Multi-Core Gerbil Actor & Zero-GC `SRFI-226` `N:M` Epistemic Wave Mesh:
;;;   Schedules `M` concurrent epistemic agent fibers across `N` worker actor
;;;   threads (`HostThreadCap.`, `0` hotpath OS mutexes) with two-phase lock-free
;;;   `OESTM -> Neural` wave snapshot isolation, non-prefix `emuu-canonical-pool`
;;;   sharing, `SRFI-226` Single-Flight coalescing, and atomic linear DMA custody.
;;;   Strictly `< 400 LOC`, ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .get .mix .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join! host-thread-yield!)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb? l0-morphism-tlb-lookup-and-run)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./oestm-single-flight.ss" "./micro-quantum-pareto-governor.ss"
        "./canonical-cut-migration.ss" "./manifold-state.ss")

(export EdvmActorEpistemicMeshProto.
        (struct-out actor-epistemic-task) (struct-out actor-epistemic-agent-result)
        (struct-out actor-epistemic-mesh-receipt)
        default-actor-epistemic-mesh-telemetry-sink actor-epistemic-mesh-metrics
        reset-actor-epistemic-mesh-metrics! make-actor-epistemic-task-spec
        edvm-run-actor-epistemic-mesh! edvm-verify-actor-mesh-vs-serial-0ulp!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Extension Contract Over `Std.Contracts` ──────────────────────

(.def (EdvmActorEpistemicMeshProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-actor-nm-epistemic-wave-mesh
  implementation-name: 'lockfree-actor-srfi226-nm-epistemic-wave-mesh
  zero-ulp-exact?: #t default-worker-lanes: 4 default-dma-slots: 32
  arena-blocks-per-lane: 32 seq-blocks-per-agent: 8
  quantum-cap-us: 250 srfi226-switch-us: 6 heavy-copy-switch-us: 1400 interactive-slo-cap-us: 500)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmActorEpistemicMeshProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-worker-lanes) :fixnum) 1)
           (fx> (:- (.@ m quantum-cap-us) :fixnum) 0)
           (fx<= (fx+ (:- (.@ m quantum-cap-us) :fixnum) (:- (.@ m srfi226-switch-us) :fixnum))
                 (:- (.@ m interactive-slo-cap-us) :fixnum))))
    (.defmethod (engine-capabilities (m (prototype EdvmActorEpistemicMeshProto.)))
      (qualifier (policy-append))
      '(true-multicore-nm-actor-epistemic-scheduling lockfree-nonprefix-canonical-emuu-kv-sharing
        waitfree-oestm-dred-cross-lane-revocation zero-gc-srfi226-single-flight-wave-coalescing))))

(force-object EdvmActorEpistemicMeshProto.)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-actor-epistemic-mesh-telemetry-sink
  (make-still-telemetry-sink
    8 '(mesh-agents-completed mesh-sf-leader-waves mesh-sf-coalesced-followers
        mesh-canonical-interns mesh-oestm-commits mesh-dred-revoked-l0-blocks
        mesh-stale-l0-faults mesh-dma-double-free-faults)))

(def (%mesh-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-actor-epistemic-mesh-telemetry-sink slot delta)) (void))

(def (%mesh-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-actor-epistemic-mesh-telemetry-sink slot))) s))

(def (reset-actor-epistemic-mesh-metrics!) => :void
  (telemetry-sink-reset! default-actor-epistemic-mesh-telemetry-sink) (void))

(def (actor-epistemic-mesh-metrics) => :list
  (list (cons 'agents-completed (%mesh-tel-ref 0))       (cons 'sf-leader-waves (%mesh-tel-ref 1))
        (cons 'sf-coalesced-followers (%mesh-tel-ref 2)) (cons 'canonical-interns (%mesh-tel-ref 3))
        (cons 'oestm-commits (%mesh-tel-ref 4))          (cons 'dred-revoked-l0-blocks (%mesh-tel-ref 5))
        (cons 'stale-l0-faults (%mesh-tel-ref 6))        (cons 'dma-double-free-faults (%mesh-tel-ref 7))))

;; ── 3. Typed `N:M` Task, Result, Receipt & Lock-Free Coordination Cells ──────

(defstruct actor-epistemic-task
  ((agent-id : :fixnum) (clause-bytes-list : :list) (token-trajectory : :list)
   (premise-clause-id : :fixnum) (semantic-promise-digest : :fixnum)
   (l0-query-key : :t) (l0-fwht-lanes : :t)
   (oestm-read-clauses : :list) (oestm-defeat-clauses : :list)
   (oestm-rank-indices : :list) (oestm-rank-delta : :fixnum) (hydration-floats : :fixnum))
  transparent: #t final: #t)

(defstruct actor-epistemic-agent-result
  ((agent-id : :fixnum) (worker-lane-id : :fixnum) (winner-token : :fixnum)
   (logits-fnv64 : :integer) (logits-f32 : :f32vector) (coalesced-follower? : :boolean)
   (l0-short-circuited? : :boolean) (dred-revoked-fallback? : :boolean)
   (oestm-committed? : :boolean) (preempt-wait-us : :fixnum) (preempt-copied-bytes : :fixnum))
  transparent: #t final: #t)

(defstruct actor-epistemic-mesh-receipt
  ((worker-lanes : :fixnum) (agent-fibers : :fixnum) (results-vec : :vector)
   (sf-leader-waves : :fixnum) (sf-coalesced-followers : :fixnum)
   (canonical-logical-refs : :fixnum) (canonical-physical-slabs : :fixnum)
   (canonical-shannon-gain : :flonum) (oestm-committed-count : :fixnum)
   (oestm-rejected-count : :fixnum) (dred-revoked-fallbacks : :fixnum)
   (stale-l0-hits : :fixnum) (linear-dma-double-frees : :fixnum)
   (max-interactive-wait-us : :fixnum) (preempt-copied-bytes : :fixnum)
   (meets-interactive-slo? : :boolean))
  transparent: #t final: #t)

(defstruct %sf-promise-cell ((key : epistemic-promise-key) (done-box : :t)) final: #t)

(def (make-actor-epistemic-task-spec
       (agent-id : :fixnum) (clause-bytes-list : :list) (token-trajectory : :list)
       premise-clause-id: (premise-cid 1) semantic-promise-digest: (sem-dig 0)
       l0-query-key: (l0-key #f) l0-fwht-lanes: (l0-lanes #f)
       oestm-read-clauses: (o-reads '()) oestm-defeat-clauses: (o-defs '())
       oestm-rank-indices: (o-ranks '()) oestm-rank-delta: (o-delta 0) hydration-floats: (hyd-n 0))
  => actor-epistemic-task
  (make-actor-epistemic-task
    agent-id clause-bytes-list token-trajectory premise-cid sem-dig
    l0-key l0-lanes o-reads o-defs o-ranks o-delta hyd-n))

(def (%acquire-dma-with-yield! (pool : linear-dma-staging-pool)) => :fixnum
  (let retry ()
    (let ((s (linear-dma-acquire-slot! pool)))
      (if (fx>= s 0) s (begin (host-thread-yield!) (retry))))))

(def (%await-sf-promise-srfi226! (cell : %sf-promise-cell))
  (let ((ptag (make-prompt-token 'actor-mesh-sf-wait)))
    (let wait-lp ()
      (let ((cur (atomic-box-ref (%sf-promise-cell-done-box cell) (memory-order acquire))))
        (if cur cur
          (begin
            (call-with-control-prompt ptag
              (lambda () (shift-one-shot-to-control-prompt ptag (lambda (k _p) (k 'yielded))))
              (lambda (v) v))
            (host-thread-yield!)
            (wait-lp)))))))

(def (%claim-or-join-sf! (dir-box : :t) (pkey : epistemic-promise-key))
  (let cas-lp ()
    (let ((cur (:- (atomic-box-ref dir-box (memory-order acquire)) :list)))
      (let find-lp ((xs cur))
        (if (null? xs)
          (let ((cell (make-%sf-promise-cell pkey (make-atomic-box #f))))
            (if (eq? (atomic-box-compare-and-swap!
                       dir-box cur (cons cell cur) (memory-order acquire-release)) cur)
              (values #t cell) (cas-lp)))
          (let ((c (:- (car xs) %sf-promise-cell)))
            (if (promise-key-coherent? (%sf-promise-cell-key c) pkey)
              (values #f c) (find-lp (cdr xs)))))))))

(def (%eval-neural-trajectory! m-view arena (toks : :list) (seq-blks : :fixnum))
  (let* ((nl  (model-n-layers m-view))
         (vsz (model-vocab-size m-view))
         (seq (emmu-seq-create arena (fxmax 4 seq-blks)))
         (ts  (if (null? toks) '(1) toks)))
    (with-cleanup
      (lambda () (emmu-seq-release-all! seq))
      (lambda ()
        (let lp ((rest ts) (pos 0) (win 0) (lg #f) (fnv 0))
          (if (null? rest)
            (values win (or lg (make-f32vector vsz 0.0)) fnv)
            (let-values (((w l f) (forward-row-step! m-view seq pos (:- (car rest) :fixnum)
                                                     0 (null? (cdr rest)) 0 nl #f)))
              (lp (cdr rest) (fx+ pos 1) w l f))))))))

;; ── 4. Multi-Core `N:M` Worker Lane Execution (Two-Phase Atomic Wave Fence) ──

(def (edvm-run-actor-epistemic-mesh!
       m (tasks-list : :list)
       worker-lanes: (lanes-opt #f) canonical-pool: (pool-opt #f)
       oestm-bank: (obank-opt #f) shared-l0-tlb: (l0-opt #f)
       l0-plasticity-epoch: (l0-pep 0) l0-base-dred-epoch: (l0-dep 0)
       proto: (proto EdvmActorEpistemicMeshProto.))
  => actor-epistemic-mesh-receipt
  (let* ((tasks-v   (list->vector tasks-list))
         (m-cnt     (vector-length tasks-v))
         (n-lanes   (fxmax 1 (fxmin (fxmax 1 m-cnt)
                                    (if (fixnum? lanes-opt) (:- lanes-opt :fixnum)
                                      (:- (.@ proto default-worker-lanes) :fixnum)))))
         (cpool     (if (emuu-canonical-pool? pool-opt) pool-opt (emuu-canonical-pool-create)))
         (obank     (if (oestm-bank? obank-opt) obank-opt (oestm-bank-create 64 32)))
         (base-ep   (oestm-bank-epoch obank))
         (dma-pool  (linear-dma-pool-create (:- (.@ proto default-dma-slots) :fixnum)))
         (sf-dir    (make-atomic-box '()))
         (tx-cur    (make-atomic-fxbox 0)) (oestm-v   (make-vector m-cnt #f))
         (cursor    (make-atomic-fxbox 0)) (res-vec   (make-vector m-cnt #f))
         (ldr-box   (make-atomic-fxbox 0)) (flw-box   (make-atomic-fxbox 0))
         (log-refs  (make-atomic-fxbox 0)) (oc-ok-box (make-atomic-fxbox 0))
         (oc-rj-box (make-atomic-fxbox 0)) (dred-fb   (make-atomic-fxbox 0))
         (stale-l0  (make-atomic-fxbox 0))
         (mq-cfg    (make-micro-quantum-config
                      (:- (.@ proto quantum-cap-us) :fixnum) (:- (.@ proto srfi226-switch-us) :fixnum)
                      (:- (.@ proto heavy-copy-switch-us) :fixnum) (:- (.@ proto interactive-slo-cap-us) :fixnum)))
         (ar-blks   (:- (.@ proto arena-blocks-per-lane) :fixnum))
         (sq-blks   (:- (.@ proto seq-blocks-per-agent) :fixnum))
         (kv-bb     (fxmax 1024 (model-kv-block-bytes m)))
         (tx-wkrs   (make-vector n-lanes #f))
         (workers   (make-vector n-lanes #f)))
    ;; Wave Phase A: Fork-Join `N` Actor lanes preparing `OESTM` premise TXs in parallel,
    ;; followed by canonical wave-order commit arbitration (schedule-invariant determinism, zero mutexes!)
    (let ((tx-slots (make-vector m-cnt #f)))
      (let spawn-tx ((lid 0))
        (when (fx< lid n-lanes)
          (vector-set! tx-wkrs lid
            (host-thread-spawn/name
              (string->symbol (string-append "edvm-oestm-lane-" (number->string lid)))
              (lambda ()
                (let tx-lp ()
                  (let ((ti (atomic-fxbox-fetch-add! tx-cur 1 (memory-order acquire-release))))
                    (when (fx< ti m-cnt)
                      (using (t (:- (vector-ref tasks-v ti) actor-epistemic-task) :- actor-epistemic-task)
                        (unless (and (null? t.oestm-read-clauses)
                                     (null? t.oestm-defeat-clauses)
                                     (null? t.oestm-rank-indices))
                          (vector-set! tx-slots ti
                            (make-oestm-tx base-ep t.oestm-read-clauses t.oestm-defeat-clauses
                                           t.oestm-rank-indices t.oestm-rank-delta))))
                      (tx-lp)))))))
          (spawn-tx (fx+ lid 1))))
      (let join-tx ((lid 0))
        (when (fx< lid n-lanes) (host-thread-join! (vector-ref tx-wkrs lid)) (join-tx (fx+ lid 1))))
      (let arb-lp ((ti 0))
        (when (fx< ti m-cnt)
          (let ((tx (vector-ref tx-slots ti)))
            (when tx
              (if (oestm-commit-verdict-committed? (oestm-commit-tx! obank tx))
                (begin (vector-set! oestm-v ti #t)
                       (atomic-fxbox-fetch-add! oc-ok-box 1 (memory-order relaxed))
                       (%mesh-tel! 4 1))
                (atomic-fxbox-fetch-add! oc-rj-box 1 (memory-order relaxed)))))
          (arb-lp (fx+ ti 1)))))
    ;; Wave Phase B: Fork-Join `N` Actor lanes over snapshot-isolated Canonical Pool + Micro-Quanta + L0/SF/Neural
    (let spawn-lp ((lid 0))
      (when (fx< lid n-lanes)
        (vector-set!
          workers lid
          (host-thread-spawn/name
            (string->symbol (string-append "edvm-actor-lane-" (number->string lid)))
            (lambda ()
              (let ((m-view (.mix (.o state-box: (hash-copy (.get m state-box))) m))
                    (arena  (emmu-arena-create ar-blks kv-bb)))
                (with-cleanup
                  (lambda () (emmu-arena-destroy! arena))
                  (lambda ()
                    (let task-lp ()
                      (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
                        (when (fx< idx m-cnt)
                          (using (t (:- (vector-ref tasks-v idx) actor-epistemic-task) :- actor-epistemic-task)
                            (let clp ((cs t.clause-bytes-list) (cpos 0))
                              (unless (null? cs)
                                (emuu-canonical-pool-intern! cpool 1 l0-pep cpos (:- (car cs) :u8vector))
                                (atomic-fxbox-fetch-add! log-refs 1 (memory-order relaxed))
                                (%mesh-tel! 3 1)
                                (clp (cdr cs) (fx+ cpos 16))))
                            (let-values (((p-wait p-copy)
                                          (if (fx> t.hydration-floats 0)
                                            (let* ((src (make-f32vector t.hydration-floats 1.25))
                                                   (dst (make-f32vector t.hydration-floats 0.0))
                                                   (rc  (run-preemptive-micro-quantum-schedule!
                                                          mq-cfg src dst 900 120 (lambda () 'decode))))
                                              (values (micro-quantum-receipt-max-interactive-wait-us rc)
                                                      (micro-quantum-receipt-preempt-copied-bytes rc)))
                                            (values 0 0))))
                              (let* ((o-ok?     (and (vector-ref oestm-v idx) #t))
                                     (snap      (oestm-bank-snapshot obank))
                                     (defeated? (oestm-vertex-defeated? snap t.premise-clause-id))
                                     (eff-dep   (if defeated? (fx+ l0-dep 1) l0-dep)))
                                (let-values (((l0-hit? l0-val _wakes)
                                              (if (and (l0-morphism-tlb? l0-opt) (symbol? t.l0-query-key)
                                                       (vector? t.l0-fwht-lanes))
                                                (l0-morphism-tlb-lookup-and-run
                                                  l0-opt t.l0-query-key t.l0-fwht-lanes l0-pep eff-dep
                                                  (list 0 0 (if defeated? (arithmetic-shift 1 t.premise-clause-id) 0)))
                                                (values #f #f 0))))
                                  (when (and defeated? l0-hit?)
                                    (atomic-fxbox-fetch-add! stale-l0 1 (memory-order relaxed)) (%mesh-tel! 6 1))
                                  (when (and defeated? (l0-morphism-tlb? l0-opt) (symbol? t.l0-query-key) (not l0-hit?))
                                    (atomic-fxbox-fetch-add! dred-fb 1 (memory-order relaxed)) (%mesh-tel! 5 1))
                                  (cond
                                    ((and l0-hit? (fixnum? l0-val) (not defeated?))
                                     (let ((vsz (model-vocab-size m-view)))
                                       (vector-set! res-vec idx
                                         (make-actor-epistemic-agent-result
                                           t.agent-id lid (fxmodulo (fxmax 0 (:- l0-val :fixnum)) vsz)
                                           0 (make-f32vector vsz 0.0) #f #t #f o-ok? p-wait p-copy))))
                                    ((fx> t.semantic-promise-digest 0)
                                     (let ((pkey (make-epistemic-promise-key
                                                   t.semantic-promise-digest 1 l0-pep eff-dep)))
                                       (let-values (((leader? cell) (%claim-or-join-sf! sf-dir pkey)))
                                         (if leader?
                                           (let ((dslot (%acquire-dma-with-yield! dma-pool)))
                                             (atomic-fxbox-fetch-add! ldr-box 1 (memory-order relaxed))
                                             (%mesh-tel! 1 1)
                                             (with-cleanup
                                               (lambda ()
                                                 (unless (linear-dma-release-slot! dma-pool dslot)
                                                   (%mesh-tel! 7 1)))
                                               (lambda ()
                                                 (let-values (((win lg fnv)
                                                               (%eval-neural-trajectory!
                                                                 m-view arena t.token-trajectory sq-blks)))
                                                   (atomic-box-set! (%sf-promise-cell-done-box cell)
                                                                    (vector win lg fnv) (memory-order release))
                                                   (vector-set! res-vec idx
                                                     (make-actor-epistemic-agent-result
                                                       t.agent-id lid win fnv (f32vector-copy lg)
                                                       #f #f defeated? o-ok? p-wait p-copy))))))
                                           (let ((tup (:- (%await-sf-promise-srfi226! cell) :vector)))
                                             (atomic-fxbox-fetch-add! flw-box 1 (memory-order relaxed))
                                             (%mesh-tel! 2 1)
                                             (vector-set! res-vec idx
                                               (make-actor-epistemic-agent-result
                                                 t.agent-id lid (:- (vector-ref tup 0) :fixnum)
                                                 (:- (vector-ref tup 2) :integer)
                                                 (f32vector-copy (:- (vector-ref tup 1) :f32vector))
                                                 #t #f defeated? o-ok? p-wait p-copy)))))))
                                    (else
                                     (let-values (((win lg fnv)
                                                   (%eval-neural-trajectory!
                                                     m-view arena t.token-trajectory sq-blks)))
                                       (vector-set! res-vec idx
                                         (make-actor-epistemic-agent-result
                                           t.agent-id lid win fnv lg #f #f defeated? o-ok? p-wait p-copy)))))))
                              (%mesh-tel! 0 1)))
                          (task-lp))))))))))
        (spawn-lp (fx+ lid 1))))
    (let join-lp ((lid 0))
      (when (fx< lid n-lanes) (host-thread-join! (vector-ref workers lid)) (join-lp (fx+ lid 1))))
    (let lp ((i 0) (mx-w 0) (cp-b 0))
      (if (fx>= i m-cnt)
        (let* ((lrefs  (atomic-fxbox-ref log-refs (memory-order acquire)))
               (pslabs (fxmax 1 (emuu-canonical-pool-count cpool)))
               (cgain  (if (fx> lrefs 0)
                         (exact->inexact (.call proto shannon-compression-gain lrefs pslabs)) 1.0)))
          (make-actor-epistemic-mesh-receipt
            n-lanes m-cnt res-vec
            (atomic-fxbox-ref ldr-box (memory-order acquire))
            (atomic-fxbox-ref flw-box (memory-order acquire))
            lrefs pslabs cgain
            (atomic-fxbox-ref oc-ok-box (memory-order acquire))
            (atomic-fxbox-ref oc-rj-box (memory-order acquire))
            (atomic-fxbox-ref dred-fb (memory-order acquire))
            (atomic-fxbox-ref stale-l0 (memory-order acquire))
            (linear-dma-pool-double-frees dma-pool)
            mx-w cp-b (fx<= mx-w (:- (.@ proto interactive-slo-cap-us) :fixnum))))
        (using (ar (:- (vector-ref res-vec i) actor-epistemic-agent-result) :- actor-epistemic-agent-result)
          (lp (fx+ i 1) (fxmax mx-w ar.preempt-wait-us) (fx+ cp-b ar.preempt-copied-bytes)))))))

(def (%f32-exact-0ulp? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (edvm-verify-actor-mesh-vs-serial-0ulp!
       m (tasks-list : :list) (worker-lanes : :fixnum := 4))
  (let* ((par-r (edvm-run-actor-epistemic-mesh! m tasks-list worker-lanes: worker-lanes))
         (ser-r (edvm-run-actor-epistemic-mesh! m tasks-list worker-lanes: 1))
         (pv    (actor-epistemic-mesh-receipt-results-vec par-r))
         (sv    (actor-epistemic-mesh-receipt-results-vec ser-r))
         (n     (vector-length pv))
         (eq?   (let lp ((i 0))
                  (if (fx>= i n) #t
                    (let ((pr (:- (vector-ref pv i) actor-epistemic-agent-result))
                          (sr (:- (vector-ref sv i) actor-epistemic-agent-result)))
                      (and (fx= (actor-epistemic-agent-result-winner-token pr)
                                (actor-epistemic-agent-result-winner-token sr))
                           (= (actor-epistemic-agent-result-logits-fnv64 pr)
                              (actor-epistemic-agent-result-logits-fnv64 sr))
                           (%f32-exact-0ulp? (actor-epistemic-agent-result-logits-f32 pr)
                                             (actor-epistemic-agent-result-logits-f32 sr))
                           (lp (fx+ i 1))))))))
    (values eq? par-r ser-r)))
