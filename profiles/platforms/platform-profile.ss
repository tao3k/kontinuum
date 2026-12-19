;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Whole-System Multi-Platform Capability Profiles, Dual-Topology Memory
;;; Admission, Fast-Cache Delta-Log Guard & Backend-Agnostic `WaveActuator.`
;;; Protocol (`profiles/platforms/platform-profile.ss`).
;;;
;;; Covers ALL 6 backend families without vendor `#ifdef` branches in Scheme:
;;;   - `unified-amx`     (`metal`,  unified zero-copy UMA + SLC)
;;;   - `discrete-tensor` (`cuda`,   discrete HBM + L2 Persistence + async DMA)
;;;   - `discrete-matrix` (`rocm`,   discrete HBM + Infinity Cache + async DMA)
;;;   - `discrete-cube`   (`ascend`, discrete HBM + L2/UB + async DMA + 0-ULP gate)
;;;   - `vulkan-compute`  (`vulkan`, portable compute queue + staging DMA)
;;;   - `cpu-simd`        (`cpu`,    host AVX-512/AMX/NEON/SVE + LLC)
;;;
;;; Formal Grounding:
;;;   - Lean 4: `dev/proofs/lean/PlasCjkMultiPlatformSafety.lean` (Thms 26-36)
;;;   - Quint:  `dev/proofs/quint/plas-cjk-multiplatform/` (inv11-12, inv14-18)

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-cow-hash-put! atomic-cow-hash-get atomic-cow-hash-keys)
        (only-in :clan/poo/object .def .o .@ .+ .call .cc object? force-object)
        (only-in :clan/poo/type define-type Record String Bool)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/platform-probe-capability
                 make-process-majflt-probe-capability
                 register-process-majflt-probe-capability!
                 unregister-process-majflt-probe-capability!
                 sample-process-majflt)
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  ;; 3-in-1 json-proto Contract & 6 Built-In Capability Profiles
  AcceleratorProfileContract
  UnifiedAmxProfile.
  DiscreteTensorProfile.
  DiscreteMatrixProfile.
  DiscreteCubeProfile.
  VulkanComputeProfile.
  CpuSimdProfile.
  ;; Extensible Runtime Registry
  register-accelerator-profile!
  register-accelerator-profile-json!
  registered-accelerator-profiles
  resolve-accelerator-profile
  active-accelerator-profile
  ;; Constants & Structured Reports
  +hard-resident-ngram-cap-mb+
  (struct-out memory-admission-report)
  (struct-out fast-cache-report)
  (struct-out wave-ticket)
  (struct-out kernel-six-tuple)
  ;; Dual-Topology POO Memory Admission & Vendor-Neutral Fast-Cache Guard
  MemoryAdmitter.
  UnifiedMemoryAdmitter.
  DiscreteHbmAdmitter.
  admitter-for-profile
  check-platform-memory-budget
  check-fast-cache-working-set
  make-engram-table-admitted
  EngramPriorTable.
  make-engram-prior
  ;; Fail-Closed 0-ULP, 6-Tuple Kernel & Heterogeneous Mesh Guards
  can-dispatch-zero-ulp?
  kernel-six-tuple-admitted?
  mesh-node-eligible?
  ;; Backend-Isolated Wave Tickets & Abstract `WaveActuator.` POO Protocol
  +ticket-error+
  +ticket-wrong-backend+
  +ticket-stale-epoch+
  +ticket-pending+
  +ticket-completed+
  ticket-matches-actuator?
  current-process-majflt-probe
  register-process-majflt-probe!
  WaveActuator.
  make-custom-wave-actuator)

(def +hard-resident-ngram-cap-mb+ 256)

(def +ticket-error+         -1)
(def +ticket-wrong-backend+ -2)
(def +ticket-stale-epoch+   -3)
(def +ticket-pending+        0)
(def +ticket-completed+      1)

;; -------------------------------------------------------------------------
;; 1. 3-in-1 `json-proto` Whole-System Accelerator Capability Contract
;; -------------------------------------------------------------------------

(define-type AcceleratorProfileContract
  (.cc (Record
        name:                    [String  default: "unified-amx"]
        feature-name:            [String  default: "unified-memory-matrix-engine"]
        solver-implementation:   [String  default: "pareto-sram-occupancy-dispatch-solver"]
        backend-id:              [String  default: "metal"]
        device-class:            [String  default: "unified-gpu"]
        memory-topology:         [String  default: "unified"]
        kernel-emitter:          [String  default: "msl"]
        bandwidth-gbps:          [Integer default: 165]
        l2-bandwidth-gbps:       [Integer default: 600]
        mma-tflops-x10:          [Integer default: 58]
        simd-tflops-x10:         [Integer default: 16]
        mma-stage-overhead-us:   [Integer default: 14]
        mem-compute-overlap-pct: [Integer default: 80]
        max-live-mma-tiles:      [Integer default: 8]
        core-sram-bytes:         [Integer default: 32768]
        compute-units:           [Integer default: 19]
        warp-size:               [Integer default: 32]
        min-tgs-per-core:        [Integer default: 3]
        fp16-mma-2x?:            [Bool    default: #t]
        async-blit-us:           [Integer default: 80]
        recur-replay-base-us:    [Integer default: 1800]
        moe-hot-bm:              [Integer default: 32]
        ridge-batch:             [Integer default: 16]
        fast-cache-mib:          [Integer default: 24]
        device-hbm-mib:          [Integer default: 0]
        host-ram-mib:            [Integer default: 32768]
        resident-ngram-cap-mb:   [Integer default: 32]
        dma-h2d-us:              [Integer default: 0]
        dma-d2h-us:              [Integer default: 0]
        sync-ticket-kind:        [String  default: "metal-cb"]
        cold-index-io-mode:      [String  default: "nocache-pread"]
        draft-plane:             [String  default: "hybrid-cpu-engram-device-mtp"]
        expert-sketch-words:     [Integer default: 8]
        zero-ulp-qualified?:     [Bool    default: #t]
        max-inflight-tickets:    [Integer default: 4]
        description:             [String  default: ""])))

(def UnifiedAmxProfile.
  (json-proto AcceleratorProfileContract "./specs/unified-amx.json"))

(def DiscreteTensorProfile.
  (json-proto AcceleratorProfileContract "./specs/discrete-tensor.json"))

(def DiscreteMatrixProfile.
  (json-proto AcceleratorProfileContract "./specs/discrete-matrix.json"))

(def DiscreteCubeProfile.
  (json-proto AcceleratorProfileContract "./specs/discrete-cube.json"))

(def VulkanComputeProfile.
  (json-proto AcceleratorProfileContract "./specs/vulkan-compute.json"))

(def CpuSimdProfile.
  (json-proto AcceleratorProfileContract "./specs/cpu-simd.json"))

(def *accelerator-profile-registry*
  (make-atomic-box
    (list->hash-table
      (list (cons "unified-amx"     UnifiedAmxProfile.)
            (cons "discrete-tensor" DiscreteTensorProfile.)
            (cons "discrete-matrix" DiscreteMatrixProfile.)
            (cons "discrete-cube"   DiscreteCubeProfile.)
            (cons "vulkan-compute"  VulkanComputeProfile.)
            (cons "cpu-simd"        CpuSimdProfile.)))))

(def (register-accelerator-profile! name profile-proto)
  (when (object? profile-proto)
    (force-object profile-proto))
  (atomic-cow-hash-put! *accelerator-profile-registry* name profile-proto)
  profile-proto)

(def (register-accelerator-profile-json! path (dir "."))
  (let* ((p    (json-proto-at AcceleratorProfileContract path dir))
         (name (.@ p name)))
    (register-accelerator-profile! name p)))

(def (registered-accelerator-profiles)
  (atomic-cow-hash-keys *accelerator-profile-registry*))

(def (resolve-accelerator-profile name-or-proto)
  (cond
   ((string? name-or-proto)
    (or (atomic-cow-hash-get *accelerator-profile-registry* name-or-proto #f)
        (error "Unknown accelerator profile" name-or-proto)))
   ((symbol? name-or-proto)
    (resolve-accelerator-profile (symbol->string name-or-proto)))
   (else name-or-proto)))

(def (active-accelerator-profile)
  UnifiedAmxProfile.)

;; -------------------------------------------------------------------------
;; 2. Dual-Topology Memory Admission & Vendor-Neutral Fast-Cache Guard
;; -------------------------------------------------------------------------

(defstruct memory-admission-report
  (admitted?
   topology
   dev-used-mb
   dev-budget-mb
   dev-headroom-mb
   host-used-mb
   host-budget-mb
   host-headroom-mb
   ngram-ok?
   cold-io-ok?
   reason)
  transparent: #t)

(defstruct fast-cache-report
  (fits?
   working-set-mb
   fast-cache-mb
   headroom-mb
   reason)
  transparent: #t)

(def (%cold-io-safe? io-mode)
  (and (string? io-mode)
       (> (string-length io-mode) 0)
       (not (string=? io-mode "sync-mmap"))))

(.def (MemoryAdmitter. self)
  topology-name: "abstract"
  .admit:
  (lambda (_prof _model-mb _dev-rt-mb _dev-dr-mb _host-rt-mb _host-ng-mb _io-override)
    (error "MemoryAdmitter. .admit must be specialized")))

(.def (UnifiedMemoryAdmitter. self [MemoryAdmitter.])
  topology-name: "unified"
  .admit:
  (lambda (prof model-mb dev-rt-mb dev-dr-mb host-rt-mb host-ng-mb io-override)
    (let* ((host-budget (.@ prof host-ram-mib))
           (ng-cap      (.@ prof resident-ngram-cap-mb))
           (io-mode     (or io-override (.@ prof cold-index-io-mode)))
           (total       (+ model-mb dev-rt-mb dev-dr-mb host-rt-mb host-ng-mb))
           (headroom    (- host-budget total))
           (fit?        (<= total host-budget))
           (ng-ok?      (and (>= host-ng-mb 0)
                             (<= host-ng-mb ng-cap)
                             (<= ng-cap +hard-resident-ngram-cap-mb+)))
           (io-ok?      (%cold-io-safe? io-mode))
           (ok?         (and fit? ng-ok? io-ok?))
           (reason      (cond
                         ((not io-ok?) 'forbidden-sync-mmap)
                         ((not ng-ok?) 'resident-ngram-cap-exceeded)
                         ((not fit?)   'unified-memory-exceeded)
                         (else         'admitted))))
      (make-memory-admission-report
        ok? "unified" 0 0 0 total host-budget headroom ng-ok? io-ok? reason))))

(.def (DiscreteHbmAdmitter. self [MemoryAdmitter.])
  topology-name: "discrete"
  .admit:
  (lambda (prof model-mb dev-rt-mb dev-dr-mb host-rt-mb host-ng-mb io-override)
    (let* ((dev-budget  (.@ prof device-hbm-mib))
           (host-budget (.@ prof host-ram-mib))
           (ng-cap      (.@ prof resident-ngram-cap-mb))
           (io-mode     (or io-override (.@ prof cold-index-io-mode)))
           ;; Host-pinned Engram prior NEVER consumes scarce device HBM (Lean Thm 29)!
           (dev-used    (+ model-mb dev-rt-mb dev-dr-mb))
           (host-used   (+ host-rt-mb host-ng-mb))
           (dev-hr      (- dev-budget dev-used))
           (host-hr     (- host-budget host-used))
           (dev-fit?    (<= dev-used dev-budget))
           (host-fit?   (<= host-used host-budget))
           (ng-ok?      (and (>= host-ng-mb 0)
                             (<= host-ng-mb ng-cap)
                             (<= ng-cap +hard-resident-ngram-cap-mb+)))
           (io-ok?      (%cold-io-safe? io-mode))
           (ok?         (and dev-fit? host-fit? ng-ok? io-ok?))
           (reason      (cond
                         ((not io-ok?)   'forbidden-sync-mmap)
                         ((not ng-ok?)   'resident-ngram-cap-exceeded)
                         ((not dev-fit?) 'device-hbm-exceeded)
                         ((not host-fit?) 'host-ram-exceeded)
                         (else           'admitted))))
      (make-memory-admission-report
        ok? "discrete" dev-used dev-budget dev-hr
        host-used host-budget host-hr ng-ok? io-ok? reason))))

(def (admitter-for-profile prof)
  (let ((topo (.@ prof memory-topology)))
    (cond
     ((string=? topo "unified")  UnifiedMemoryAdmitter.)
     ((string=? topo "discrete") DiscreteHbmAdmitter.)
     (else (error "Unsupported memory-topology" topo)))))

(def (check-platform-memory-budget prof model-mb dev-rt-mb dev-dr-mb
                                   host-rt-mb host-ng-mb (io-override #f))
  (let ((adm (admitter-for-profile prof)))
    (.call adm .admit prof model-mb dev-rt-mb dev-dr-mb host-rt-mb host-ng-mb io-override)))

;; Uniform fast-cache locking guard across Apple SLC, NVIDIA L2 Persistence,
;; Huawei Ascend L2/UB, AMD Infinity Cache (MALL), and host CPU LLC (Lean Thms 34-35).
(def (check-fast-cache-working-set prof gdn-base-mb n-branches delta-per-branch-mb)
  (let* ((cap  (.@ prof fast-cache-mib))
         (used (+ gdn-base-mb (* (max 0 n-branches) (max 0 delta-per-branch-mb))))
         (hr   (- cap used))
         (ok?  (<= used cap)))
    (make-fast-cache-report
      ok? used cap hr (if ok? 'fits 'fast-cache-exceeded))))

;; -------------------------------------------------------------------------
;; 3. Fail-Closed 0-ULP, 6-Tuple Kernel & Heterogeneous Mesh Guards
;; -------------------------------------------------------------------------

(defstruct kernel-six-tuple
  (backend-id op-kind weight-dtype act-dtype kv-dtype require-0ulp?)
  transparent: #t)

(def (can-dispatch-zero-ulp? prof require-0ulp?)
  (or (not require-0ulp?) (and (.@ prof zero-ulp-qualified?) #t)))

(def (kernel-six-tuple-admitted? req cand cand-certified? prof)
  (and (string=? (kernel-six-tuple-backend-id req)
                 (kernel-six-tuple-backend-id cand))
       (string=? (kernel-six-tuple-backend-id req)
                 (.@ prof backend-id))
       (equal? (kernel-six-tuple-op-kind req) (kernel-six-tuple-op-kind cand))
       (equal? (kernel-six-tuple-weight-dtype req) (kernel-six-tuple-weight-dtype cand))
       (equal? (kernel-six-tuple-act-dtype req) (kernel-six-tuple-act-dtype cand))
       (equal? (kernel-six-tuple-kv-dtype req) (kernel-six-tuple-kv-dtype cand))
       (or (not (kernel-six-tuple-require-0ulp? req))
           (and cand-certified? (.@ prof zero-ulp-qualified?) #t))))

(def (mesh-node-eligible? prof actuator-policy-bits require-0ulp?)
  (and (= actuator-policy-bits 0)
       (can-dispatch-zero-ulp? prof require-0ulp?)))

;; -------------------------------------------------------------------------
;; 4. Backend-Isolated Wave Tickets & Abstract `WaveActuator.` POO Protocol
;; -------------------------------------------------------------------------

(defstruct wave-ticket
  (backend-id slot-id wave-epoch)
  transparent: #t)

(def (ticket-matches-actuator? tk expected-backend expected-epoch)
  (cond
   ((not (wave-ticket? tk)) +ticket-error+)
   ((< (wave-ticket-slot-id tk) 0) +ticket-error+)
   ((not (string=? (wave-ticket-backend-id tk) expected-backend))
    +ticket-wrong-backend+)
   ((not (= (wave-ticket-wave-epoch tk) expected-epoch))
    +ticket-stale-epoch+)
   (else +ticket-completed+)))

;; Pluggable OS page-fault counter probe (`ru_majflt`) backed by wait-free
;; `:clan/poo/mop` `ProcessMajfltProbeCap.` (globally visible across ALL actor
;; threads; portable `DefaultZeroProcessMajfltProbe.` returns 0).
(def (register-process-majflt-probe! probe-fn)
  (cond
    ((not probe-fn)
     (unregister-process-majflt-probe-capability!))
    ((procedure? probe-fn)
     (register-process-majflt-probe-capability!
       (make-process-majflt-probe-capability 'runtime-os-majflt-probe probe-fn)))
    (else
     (error "register-process-majflt-probe!: expected #f or procedure" probe-fn))))

(def (current-process-majflt-probe . args)
  (if (null? args)
    sample-process-majflt
    (register-process-majflt-probe! (car args))))

;; Base POO protocol implemented by every thin backend adapter:
;; Metal (`metal-wave-actuator.ss`), CUDA, ROCm, Ascend CANN, Vulkan, CPU SIMD,
;; and deterministic test oracles. Enforces `policy-bits: 0`.
(.def (WaveActuator. self)
  backend-id:   "abstract"
  policy-bits:  0
  profile:      CpuSimdProfile.
  .op-count:         (lambda () 0)
  .op-kind:          (lambda (_idx) 0)
  .pos:              (lambda () 0)
  .set-pos!:         (lambda (_np) 0)
  .max-seq:          (lambda () 0)
  .has-recurrent?:   (lambda () #f)
  .has-ple?:         (lambda () #f)
  .begin-wave!:      (lambda (_toks _n _save-rec _plan-u8 _epoch) 0)
  ;; Default async DMA staging is immediate completion (unified zero-copy / CPU).
  ;; Discrete backends override with real stream/event transfers!
  .stage-h2d!:       (lambda (_toks _n _plan-u8 epoch)
                       (make-wave-ticket (.@ self backend-id) 0 epoch))
  .poll-dma:         (lambda (dma-tk expected-epoch)
                       (ticket-matches-actuator? dma-tk (.@ self backend-id) expected-epoch))
  .wait-dma!:        (lambda (dma-tk expected-epoch)
                       (let ((v (ticket-matches-actuator? dma-tk (.@ self backend-id) expected-epoch)))
                         (if (= v +ticket-completed+) 0 v)))
  .submit-op-range!: (lambda (_lo _hi _bn _bp _lm _akb _epoch)
                       (error "WaveActuator. .submit-op-range! not implemented"))
  .poll-ticket:      (lambda (_tk _expected-epoch) +ticket-error+)
  .wait-ticket!:     (lambda (_tk _expected-epoch) +ticket-error+)
  .release-tickets!: (lambda () (void))
  .end-wave!:        (lambda (_bn _lm _adv _out-preds _meta4) 0)
  .compact-kv-plan!: (lambda (_plan-u8) 0)
  .recur-snapshot!:  (lambda () 0)
  .recur-restore!:   (lambda () 0)
  .recur-replay!:    (lambda (_na . _rest) 0)
  .recur-restore-and-replay!: #f
  inline-recur-snap?: #f
  .step!:            (lambda (_tok _temp _seed _meta4) -1))

;; Helper for constructing any backend adapter (CUDA/Ascend/ROCm/Vulkan/CPU/mock)
;; as a genuine `.+` incremental child of `WaveActuator.`.
(def (make-custom-wave-actuator prof overrides-obj)
  (.+ WaveActuator.
      (.+ (.o backend-id:  (.@ prof backend-id)
              policy-bits: 0
              profile:     prof)
          overrides-obj)))

;; Platform memory-budget admitted Engram Prior binding over `Std.Algorithms` `+ngram-engram`.
(def (make-engram-table-admitted profile
                                 (requested-slots : :fixnum)
                                 model-mb dev-rt-mb dev-dr-mb host-rt-mb
                                 (max-order 4)
                                 (max-fanout 3)
                                 (io-override #f))
  (let* ((cap (if (fx<= requested-slots 16) 16 (engram-next-pow2 requested-slots)))
         (mb  (engram-capacity-footprint-mb cap))
         (rep (check-platform-memory-budget
                profile model-mb dev-rt-mb dev-dr-mb host-rt-mb mb io-override)))
    (if (not (memory-admission-report-admitted? rep))
      (values #f rep)
      (values (make-engram-table-raw cap max-order max-fanout rep) rep))))

(.def (EngramPriorTable. self [OpenAddressedEngramPrior.])
  profile: UnifiedAmxProfile.
  table:   #f
  .admitted?:     (lambda () (not (not (.@ self table))))
  .footprint-mb:  (lambda () (let ((t (.@ self table))) (if t (engram-table-footprint-mb t) 0)))
  .entry-count:   (lambda () (let ((t (.@ self table))) (if t (atomic-fxbox-ref (engram-table-count-box t) (memory-order acquire)) 0)))
  .seed-sequence!:
  (lambda (seq (base-score 750))
    (engram-insert-sequence! (.@ self table) seq base-score))
  .query-into!:
  (lambda (ctx ctx-len out-toks out-scores max-out)
    (engram-query-into! (.@ self table) ctx ctx-len out-toks out-scores max-out))
  .query:
  (lambda (ctx (max-out 4))
    (engram-query-list (.@ self table) ctx max-out)))

(def (make-engram-prior profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                        (max-order 4) (max-fanout 3) (io-override #f))
  (let-values (((tbl rep)
                (make-engram-table-admitted
                  profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                  max-order max-fanout io-override)))
    (values
      (and tbl (.+ EngramPriorTable. (.o (profile := profile) table: tbl)))
      rep)))

(for-each force-object
  (list UnifiedAmxProfile.
        DiscreteTensorProfile.
        DiscreteMatrixProfile.
        DiscreteCubeProfile.
        VulkanComputeProfile.
        CpuSimdProfile.
        MemoryAdmitter.
        UnifiedMemoryAdmitter.
        DiscreteHbmAdmitter.
        WaveActuator.))
