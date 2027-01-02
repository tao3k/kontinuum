;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/quiescent-superwave/objects
;;; Module:    Router.quiescent-superwave (`Router x Kernel` Quiescent Superwave Co-Scheduler)
;;;
;;; Unidirectionally couples `Router` endogenous `<think>` / speculative-tree wave width
;;; and Shannon rate-distortion feedback to `Kernel.tile-schedule` 7-gate VSync persistent
;;; layer superwaves and `Kernel.tile-crucible` turn-quiescent zero-tear `S-Tile-Lang`
;;; champion hot-binding (`< 400 LOC`, zero C/FFI, zero raw OS mutexes, zero hardcoded hints).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/tile-schedule/superwave-dispatch-planner
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-registry
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-champion-hotbind
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        "./types.ss")

(export
  (import: "./types.ss")
  RouterQuiescentSuperwaveProto.
  default-router-quiescent-superwave-telemetry-sink
  router-quiescent-superwave-metrics
  reset-router-quiescent-superwave-metrics!
  create-router-quiescent-superwave-coordinator
  router-begin-vsync-persistent-superwave-turn!
  router-end-quiescent-superwave-turn!
  router-propose-pareto-champion-hotbind!
  router-record-superwave-silicon-telemetry!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterQuiescentSuperwaveProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'router-kernel-quiescent-pareto-superwave-evolution
  implementation-name:         'vsync-7gate-persistent-superwave-and-quiescent-champion-hotbind
  zero-ulp-exact?:             #t
  default-vsync-slice-us:      1600
  default-fixed-overhead-us:   60
  default-min-superwave-m:     8
  default-slo-cap-us:          4000
  default-dram-cap-bytes:      67108864
  default-energy-cap-uj:       80000
  default-tau-cert-mnats:      105
  proof-full-mask:             #b11111
  proof-champion-touch:        #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterQuiescentSuperwaveProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-vsync-slice-us) :fixnum) 0)
           (fx>= (:- (.@ m default-min-superwave-m) :fixnum) 2)
           (fx> (:- (.@ m default-tau-cert-mnats) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype RouterQuiescentSuperwaveProto.)))
      (qualifier (policy-append))
      '(vsync-7gate-persistent-layer-superwave-coscheduling
        turn-quiescent-zero-tear-stile-champion-hotbind
        in-process-leanpoo-four-dim-pareto-superwave-admission
        silicon-telemetry-circuit-breaker-digest-quarantine))))

(force-object RouterQuiescentSuperwaveProto.)

(def default-router-quiescent-superwave-telemetry-sink
  (make-still-telemetry-sink
    8 '(vsync-superwaves-admitted failclosed-narrow-fallbacks champion-promotions-staged
        champion-promotions-committed pareto-or-toctou-rejects superwave-cache-flushes
        circuit-breaker-quarantines quiescent-turn-drains)))

(def (%rqs-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-quiescent-superwave-telemetry-sink slot delta))
  (void))

(def (%rqs-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-quiescent-superwave-telemetry-sink slot)))
    s))

(def (reset-router-quiescent-superwave-metrics!) => :void
  (telemetry-sink-reset! default-router-quiescent-superwave-telemetry-sink)
  (void))

(def (router-quiescent-superwave-metrics) => :list
  (list (cons 'vsync-superwaves-admitted     (%rqs-tel-ref 0))
        (cons 'failclosed-narrow-fallbacks   (%rqs-tel-ref 1))
        (cons 'champion-promotions-staged    (%rqs-tel-ref 2))
        (cons 'champion-promotions-committed (%rqs-tel-ref 3))
        (cons 'pareto-or-toctou-rejects      (%rqs-tel-ref 4))
        (cons 'superwave-cache-flushes       (%rqs-tel-ref 5))
        (cons 'circuit-breaker-quarantines   (%rqs-tel-ref 6))
        (cons 'quiescent-turn-drains         (%rqs-tel-ref 7))))

(def (%cas-push! box item) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref box (memory-order acquire)))
           (nxt (cons item cur)))
      (unless (eq? (atomic-box-compare-and-swap! box cur nxt (memory-order acquire-release)) cur)
        (lp))))
  (void))

(def (%cas-drain! box)
  (let lp ()
    (let ((cur (atomic-box-ref box (memory-order acquire))))
      (if (null? cur)
        '()
        (if (eq? (atomic-box-compare-and-swap! box cur '() (memory-order acquire-release)) cur)
          (reverse cur)
          (lp))))))

(def (%alist-ref al (k : :symbol) default)
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) default)))

(def (create-router-quiescent-superwave-coordinator
       c3-graph
       obl-table
       target-class:        (target-class : :string := "RouterQuiescentSuperwaveProto.")
       initial-wait-us:     (init-wait : :fixnum := 1450)
       initial-dram-bytes:  (init-dram : :fixnum := 8388608)
       initial-energy-uj:   (init-energy : :fixnum := 24000)
       initial-risk-mnats:  (init-risk : :fixnum := 76)
       proto:               (proto RouterQuiescentSuperwaveProto.))
  => router-quiescent-superwave-coordinator
  (let* ((reg  (create-s-tile-champion-registry 'router-quiescent-superwave-registry))
         (disp (create-quiescent-champion-dispatcher reg))
         (env  (make-evolution-envelope
                 (:- (.@ proto default-slo-cap-us) :fixnum)
                 (:- (.@ proto default-dram-cap-bytes) :fixnum)
                 (:- (.@ proto default-energy-cap-uj) :fixnum)
                 (:- (.@ proto default-tau-cert-mnats) :fixnum)))
         (ivec (make-evolution-cost-vector #t init-wait init-dram init-energy init-risk))
         (gov  (pareto-governor-create
                 env 'initial-superwave-champion ivec
                 (:- (.@ proto proof-full-mask) :fixnum))))
    (make-router-quiescent-superwave-coordinator
      reg disp gov c3-graph obl-table target-class (make-atomic-box '()))))

(def (router-begin-vsync-persistent-superwave-turn!
       (coord : router-quiescent-superwave-coordinator)
       target
       (layer-arch : :symbol)
       (quant-dtype : :symbol)
       (m-eff : :fixnum)
       (n-dim : :fixnum)
       (k-dim : :fixnum)
       operator-spec:         (spec-opt #f)
       operator-name:         (op-opt #f)
       champion-backend:      (bk-opt #f)
       n-layers:              (n-layers : :fixnum := 16)
       requested-slice-us:    (slice-us : :fixnum := 1600)
       fixed-overhead-us:     (fixed-oh-us : :fixnum := 60)
       in-flight-cmdbufs:     (inflight-cb : :fixnum := 1)
       shannon-compression-x: (shannon-x : :flonum := 4.5)
       proto:                 (proto RouterQuiescentSuperwaveProto.))
  => router-vsync-superwave-turn-receipt
  (using (c coord :- router-quiescent-superwave-coordinator)
    (pareto-governor-enter-wave! c.pareto-governor)
    (let* ((thandle   (dispatcher-begin-turn! c.champion-dispatcher))
           (tepoch    (dispatcher-turn-epoch thandle))
           (op-sym    (cond ((object? spec-opt) (.@ spec-opt operator-name))
                            ((symbol? op-opt) op-opt)
                            (else #f)))
           (bk-sym    (cond ((object? spec-opt) (.@ spec-opt backend))
                            ((symbol? bk-opt) bk-opt)
                            (else #f)))
           (champ-art (cond
                        ((and op-sym bk-sym)
                         (dispatcher-turn-lookup thandle op-sym bk-sym))
                        ((pair? (.@ thandle dispatch-alist))
                         (cdar (.@ thandle dispatch-alist)))
                        (else #f)))
           (cproto    (if (object? champ-art) (.@ champ-art proto-name) 'baseline-incumbent))
           (min-m     (:- (.@ proto default-min-superwave-m) :fixnum))
           (vdec      (solve-vsync-persistent-layer-wave-plan
                        target layer-arch quant-dtype m-eff n-dim k-dim
                        n-layers: n-layers
                        requested-slice-us: slice-us
                        fixed-overhead-us: fixed-oh-us
                        in-flight-cmdbufs: inflight-cb))
           (lplan     (vsync-persistent-layer-decision-layer-plan vdec))
           (admit?    (and (fx>= m-eff min-m)
                           (vsync-persistent-layer-decision-admitted? vdec)))
           (cgen      (superwave-dispatch-cache-generation))
           (elim-l    (if admit? (vsync-persistent-layer-decision-model-eliminated-launches vdec) 0))
           (elim-hbm  (if admit? (vsync-persistent-layer-decision-model-eliminated-hbm-bytes vdec) 0))
           (hbm-red   (if admit?
                        (flmax 1.0 (certified-layer-wave-dispatch-plan-hbm-reduction-x lplan))
                        1.0))
           (eff-sh    (flmax 1.0 shannon-x))
           (base-b    (max 4096 (* (fxmax 1 n-layers) (fxmax 1 m-eff) (fxmax 1 n-dim) 4)))
           (logical-b (+ base-b (max 0 elim-hbm)))
           (phys-b    (max 64 (inexact->exact (round (fl/ (exact->inexact base-b)
                                                          (fl* eff-sh hbm-red))))))
           (comp-gain (fl/ (exact->inexact logical-b) (exact->inexact phys-b))))
      (if admit? (%rqs-tel! 0 1) (%rqs-tel! 1 1))
      (make-router-vsync-superwave-turn-receipt
        admit?
        (if admit? 'vsync-7gate-persistent-superwave 'failclosed-narrow-vector-wave)
        thandle tepoch cproto cgen vdec elim-l elim-hbm logical-b phys-b comp-gain))))

(def (router-end-quiescent-superwave-turn!
       (coord : router-quiescent-superwave-coordinator)) => :list
  (using (c coord :- router-quiescent-superwave-coordinator)
    (pareto-governor-exit-wave! c.pareto-governor)
    (let* ((dres     (dispatcher-end-turn! c.champion-dispatcher))
           (drained? (and (%alist-ref dres 'quiescent-drained? #f) #t)))
      (when drained?
        (%rqs-tel! 7 1)
        (let ((queued (%cas-drain! c.staged-pareto-box)))
          (for-each
            (lambda (qvec)
              (let ((verd (pareto-governor-propose-evolution!
                            c.pareto-governor
                            (vector-ref qvec 0) (vector-ref qvec 1)
                            (vector-ref qvec 2) (vector-ref qvec 3)
                            c.c3-graph c.target-class c.obl-table
                            (vector-ref qvec 4) (vector-ref qvec 5) 0)))
                (when (pareto-evolution-verdict-admitted? verd)
                  (%rqs-tel! 3 1))))
            queued))
        (flush-superwave-dispatch-cache!)
        (%rqs-tel! 5 1))
      (cons (cons 'superwave-cache-generation (superwave-dispatch-cache-generation))
            dres))))

(def (router-propose-pareto-champion-hotbind!
       (coord : router-quiescent-superwave-coordinator)
       spec
       artifact
       (candidate-cost : evolution-cost-vector)
       (canonical-recipe : :string)
       (claimed-digest : :string)
       touched-mask:          (touched-mask : :fixnum := #b00001)
       discharged-mask:       (discharged-mask : :fixnum := #b00001)
       proof-marshaled-bytes: (marshaled-bytes : :fixnum := 0))
  => router-champion-evolution-receipt
  (using (c coord :- router-quiescent-superwave-coordinator)
    (let* ((gov      c.pareto-governor)
           (cur-st   (pareto-governor-active-state gov))
           (cur-vec  (:- (caddr cur-st) evolution-cost-vector))
           (cap-ok?  (and (active-formal-proof-kernel-capability) #t))
           (verified (if cap-ok? (formal-proof-kernel-attest-digest canonical-recipe) ""))
           (ep0      (%alist-ref (dispatcher-status c.champion-dispatcher) 'live-epoch 0)))
      (cond
        ((or (not cap-ok?)
             (not (fx= marshaled-bytes 0))
             (fx= (string-length verified) 0)
             (not (string=? verified claimed-digest)))
         (%rqs-tel! 4 1)
         (make-router-champion-evolution-receipt
           #f #f #f 'toctou-or-ipc-rejected ep0
           (superwave-dispatch-cache-generation) 0 0 marshaled-bytes))
        ((or (not (evolution-vector-admissible? (open-pareto-governor-envelope gov) candidate-cost))
             (not (pareto-strictly-better? candidate-cost cur-vec)))
         (%rqs-tel! 4 1)
         (make-router-champion-evolution-receipt
           #f #f #f 'pareto-or-envelope-rejected ep0
           (superwave-dispatch-cache-generation) 0 0 0))
        (else
         (let* ((sres      (dispatcher-stage-promotion! c.champion-dispatcher spec artifact))
                (staged?   (and (%alist-ref sres 'staged? #f) #t))
                (comm?     (and (%alist-ref sres 'committed? #f) #t))
                (ctag      (if (object? artifact) (.@ artifact proto-name) 'candidate-champion)))
           (cond
             (staged?
              (%cas-push! c.staged-pareto-box
                          (vector ctag candidate-cost canonical-recipe claimed-digest
                                  touched-mask discharged-mask))
              (%rqs-tel! 2 1)
              (make-router-champion-evolution-receipt
                #t #t #f 'deferred-until-turn-quiescence ep0
                (superwave-dispatch-cache-generation) touched-mask 0 0))
             (comm?
              (let ((verd (pareto-governor-propose-evolution!
                            gov ctag candidate-cost canonical-recipe claimed-digest
                            c.c3-graph c.target-class c.obl-table
                            touched-mask discharged-mask 0)))
                (if (pareto-evolution-verdict-admitted? verd)
                  (let ((new-gen (flush-superwave-dispatch-cache!))
                        (ep1     (%alist-ref sres 'live-epoch ep0)))
                    (%rqs-tel! 3 1)
                    (%rqs-tel! 5 1)
                    (make-router-champion-evolution-receipt
                      #t #f #t 'quiescent-pareto-champion-promoted ep1 new-gen
                      (pareto-evolution-verdict-pending-mask verd)
                      (pareto-evolution-verdict-cert-mask verd)
                      0))
                  (make-router-champion-evolution-receipt
                    #f #f #f (pareto-evolution-verdict-reason verd) ep0
                    (superwave-dispatch-cache-generation)
                    (pareto-evolution-verdict-pending-mask verd)
                    (pareto-evolution-verdict-cert-mask verd)
                    0))))
             (else
              (%rqs-tel! 4 1)
              (make-router-champion-evolution-receipt
                #f #f #f (%alist-ref sres 'reason 'champion-verification-rejected) ep0
                (superwave-dispatch-cache-generation) 0 0 0)))))))))

(def (router-record-superwave-silicon-telemetry!
       (coord : router-quiescent-superwave-coordinator)
       (operator-name : :symbol)
       (backend : :symbol)
       (observed-us : :real)
       parity-ok?:            (parity-ok? : :boolean := #t)
       nan-inf-count:         (nan-inf-count : :fixnum := 0)
       tail-latency-us:       (tail-us-opt : :t := #f)
       max-tail-jitter-ratio: (max-jr-opt : :t := #f)
       max-abs-err:           (max-err-opt : :t := #f)
       max-abs-err-budget:    (rd-budget-opt : :t := #f)) => :list
  (using (c coord :- router-quiescent-superwave-coordinator)
    (let* ((res      (dispatcher-record-turn-telemetry!
                       c.champion-dispatcher operator-name backend observed-us
                       parity-ok?: parity-ok?
                       nan-inf-count: nan-inf-count
                       tail-latency-us: tail-us-opt
                       max-tail-jitter-ratio: max-jr-opt
                       max-abs-err: max-err-opt
                       max-abs-err-budget: rd-budget-opt))
           (tripped? (and (%alist-ref res 'tripped? #f) #t))
           (comm?    (and (%alist-ref res 'committed? #f) #t)))
      (when tripped?
        (%rqs-tel! 6 1)
        (when comm?
          (flush-superwave-dispatch-cache!)
          (%rqs-tel! 5 1)))
      (cons (cons 'superwave-cache-generation (superwave-dispatch-cache-generation))
            res))))
