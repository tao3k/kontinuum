;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Verification Suite for `Std.Lease`, 11/11 Zero-`Any` Sealed
;;; `Record` `Std.*` Scope Contracts, Live `Runtime.ResidencyGuard` CLOS-MOP
;;; Migration, and `Server` `scheduler-credit.ss` Still-Slab Telemetry.

(import :std/test
        :std/iter
        (only-in :clan/poo/object .def .o .cc .mix .@)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defmethod)
        (only-in :tao3k/kontinuum/std/types/types StdTypesScopeType)
        (only-in :tao3k/kontinuum/std/types/interface Types)
        (only-in :tao3k/kontinuum/std/contracts/types StdContractsScopeType)
        (only-in :tao3k/kontinuum/std/contracts/protocols contract-and policy-append)
        (only-in :tao3k/kontinuum/std/contracts/interface Contracts)
        (only-in :tao3k/kontinuum/std/protocols/types StdProtocolsScopeType)
        (only-in :tao3k/kontinuum/std/protocols/interface Protocols)
        (only-in :tao3k/kontinuum/std/codec/types StdCodecScopeType)
        (only-in :tao3k/kontinuum/std/codec/interface Codec)
        (only-in :tao3k/kontinuum/std/ops/types StdOpsScopeType)
        (only-in :tao3k/kontinuum/std/ops/interface Ops)
        (only-in :tao3k/kontinuum/std/telemetry/types
                 StdTelemetryScopeType metric-entry-name metric-entry-sum-val)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 telemetry-collect telemetry-prometheus-lines)
        (only-in :tao3k/kontinuum/std/telemetry/interface Telemetry)
        (only-in :tao3k/kontinuum/std/cache/types StdCacheScopeType)
        (only-in :tao3k/kontinuum/std/cache/interface Cache)
        (only-in :tao3k/kontinuum/std/lease/types
                 LeaseLedgerIface
                 LeaseLedgerIface-acquire!
                 LeaseLedgerIface-release!
                 LeaseLedgerIface-conserved?
                 LeaseLedgerIface-active-count
                 LeasePolicyRecord
                 LeaseDomainRecord
                 StdLeaseScopeType
                 lease-handle-id
                 lease-decision-admitted?
                 lease-decision-reason
                 lease-decision-handle
                 lease-decision-diagnostics)
        (only-in :tao3k/kontinuum/std/lease/objects
                 LeasePolicyBase.
                 HeadroomProtectedLeasePolicy.
                 EpochFencedLeasePolicy.
                 SinglePrimaryMutexLeasePolicy.
                 BoundedLeaseLedgerBase.
                 LeaseTelemetryCollector.
                 lease-admissible? lease-admissible?$clos-generic
                 lease-diagnostics lease-diagnostics$clos-generic
                 make-lease-ledger
                 lease-handle-state
                 lease-handle-active?
                 lease-handle-hibernated?
                 lease-handle-released?
                 lease-ledger-total-vector
                 lease-ledger-free-vector
                 lease-ledger-leased-vector
                 lease-ledger-active-count
                 lease-ledger-policy-epoch
                 lease-ledger-bump-epoch!
                 lease-ledger-conserved?
                 lease-ledger-acquire!
                 lease-ledger-release!
                 lease-ledger-hibernate!
                 lease-ledger-rehydrate!
                 lease-ledger-close!
                 lease-ledger-stats
                 make-lease-telemetry-collector
                 define-lease-domain)
        (only-in :tao3k/kontinuum/std/lease/interface Lease)
        (only-in :tao3k/kontinuum/std/pipelines/types StdPipelinesScopeType)
        (only-in :tao3k/kontinuum/std/pipelines/interface Pipelines)
        (only-in :tao3k/kontinuum/std/testing/types StdTestingScopeType)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        (only-in :tao3k/kontinuum/std/testing/interface Testing)
        (only-in :tao3k/kontinuum/std/algorithms/types StdAlgorithmsScopeType)
        (only-in :tao3k/kontinuum/std/algorithms/interface Algorithms)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/types
                 PlatformHeadroomPolicyRecord
                 ResidencyGuardFeatureContract)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/objects
                 PlatformHeadroomPolicyContract
                 DesktopUnifiedMemoryPolicy.
                 DedicatedVramServerPolicy.
                 EdgeConstrainedMemoryPolicy.
                 make-residency-lease-ledger
                 make-residency-telemetry-collector
                 EnableResidencyGuard)
        (only-in :tao3k/kontinuum/runtime/inference-engine/types InferenceEngineScopeType)
        (only-in :tao3k/kontinuum/runtime/inference-engine/interface InferenceEngine)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/types DecodeEngineScopeType)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/interface DecodeEngine)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/types EmmuKvScopeType)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/interface EmmuKv)
        (only-in :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
                 scheduler-steady-lane-reset!
                 scheduler-steady-lane-record-mutex!
                 scheduler-steady-lane-record-host-us!
                 scheduler-steady-lane-metrics
                 SchedulerSteadyLaneTelemetryCollector.)
        (only-in :tao3k/kontinuum/server/http-plane/metrics-routes
                 build-std-telemetry-prometheus-metrics))

(export std-lease-and-zero-any-governance-test)

;; Downstream runtime CLOS-MOP policy extension (zero changes to `std/lease/`!)
(.def (TenantQuotaLeasePolicy. self [EpochFencedLeasePolicy.])
  feature-name: 'tenant-quota-lease-policy
  implementation-name: 'downstream-tenant-cap-extension
  policy-name: 'tenant-quota-cap
  max-single-request-dim0: 100)

(.defmethod (lease-admissible? (policy (prototype TenantQuotaLeasePolicy.)) _ledger req-vec _ctx)
  (qualifier (contract-and))
  (and (s64vector? req-vec)
       (fx>= (s64vector-length req-vec) 1)
       (<= (s64vector-ref req-vec 0) (.@ policy max-single-request-dim0))))

(.defmethod (lease-diagnostics (policy (prototype TenantQuotaLeasePolicy.)) _ledger req-vec _ctx)
  (qualifier policy-append)
  (if (and (s64vector? req-vec)
           (fx>= (s64vector-length req-vec) 1)
           (> (s64vector-ref req-vec 0) (.@ policy max-single-request-dim0)))
    (list (cons 'tenant-single-request-cap-exceeded (.@ policy max-single-request-dim0)))
    '()))

;; Hygienic `define-lease-domain` macro smoke instance
(define-lease-domain %macro-lease-ledger
  (policy: HeadroomProtectedLeasePolicy.)
  (total: '(4 1024)))

;; Declarative `Std.Testing` PBT + Complexity + Microbenchmark Spec
(define-algorithm-spec StdLeaseDomainSpec. [AlgorithmVerificationSpec.]
  (engine: BoundedLeaseLedgerBase.)
  (feature: 'conserved-resource-lease-ledger)

  (properties
    (property "conserved-lifecycle-and-single-shot-release" (spec)
      (trials: 180)
      (seed: 7301)
      ((cap-mib   (gen-fixnum-range 256 2304))
       (cap-slots (gen-fixnum-range 4 20))
       (n-ops     (gen-fixnum-range 20 60)))
      (let* ((released-cb (box 0))
             (floor-mib   (quotient cap-mib 4))
             (pol         (.mix (.o headroom-floor-vec: (list 0 floor-mib))
                                HeadroomProtectedLeasePolicy.))
             (lg          (make-lease-ledger
                            (list cap-slots cap-mib)
                            pol
                            (lambda (_h) (set-box! released-cb (+ (unbox released-cb) 1)))
                            'pbt-lease))
             (live        '())
             (ok?         #t))
        (let lp ((i 0))
          (when (and ok? (fx< i n-ops))
            (let ((op (modulo (+ (* i 17) cap-slots) 5)))
              (cond
                ((or (= op 0) (= op 1))
                 (let* ((req-m (+ 1 (modulo (+ (* i 37) 13) (max 1 (quotient cap-mib 2)))))
                        (dec   (lease-ledger-acquire! lg i (list 1 req-m) #f '((pressure-level . nominal)))))
                   (when (lease-decision-admitted? dec)
                     (set! live (cons (lease-decision-handle dec) live)))))
                ((and (= op 2) (pair? live))
                 (lease-ledger-hibernate! lg (car live) #f))
                ((and (= op 3) (pair? live))
                 (lease-ledger-rehydrate! lg (car live) '((pressure-level . nominal))))
                ((and (= op 4) (pair? live))
                 (let ((h (car live)))
                   (set! live (cdr live))
                   (let ((r1 (lease-ledger-release! lg h))
                         (r2 (lease-ledger-release! lg h)))
                     (when (or (not r1) r2) (set! ok? #f))))))
              (let ((fv (lease-ledger-free-vector lg)))
                (unless (and (lease-ledger-conserved? lg)
                             (>= (s64vector-ref fv 1) floor-mib))
                  (set! ok? #f)))
              (lp (fx+ i 1)))))
        (lease-ledger-close! lg)
        (let* ((st       (lease-ledger-stats lg))
               (admitted (cdr (assq 'admitted st)))
               (released (cdr (assq 'released st)))
               (lv       (lease-ledger-leased-vector lg)))
          (and ok?
               (lease-ledger-conserved? lg)
               (= (lease-ledger-active-count lg) 0)
               (= (s64vector-ref lv 0) 0)
               (= (s64vector-ref lv 1) 0)
               (= admitted released)
               (= (unbox released-cb) admitted)))))

    (property "platform-headroom-single-primary-and-pressure-breaker" (spec)
      (trials: 180)
      (seed: 7309)
      ((total-ram (gen-fixnum-range 16384 65536))
       (p-mib     (gen-fixnum-range 1024 13312))
       (a-mib     (gen-fixnum-range 512 6656)))
      (let* ((lg   (make-residency-lease-ledger total-ram DesktopUnifiedMemoryPolicy.))
             (d1   (lease-ledger-acquire! lg 'primary-a (list 1 0 p-mib) #f '((pressure-level . nominal))))
             ;; Second primary MUST always be rejected by single-primary mutex!
             (d2   (if (lease-decision-admitted? d1)
                     (lease-ledger-acquire! lg 'primary-b (list 1 0 1024) #f '((pressure-level . nominal)))
                     #f))
             ;; Aux under WARN pressure MUST always be rejected!
             (dw   (lease-ledger-acquire! lg 'aux-warn (list 0 1 512) #f '((pressure-level . warn))))
             ;; Primary under CRITICAL pressure MUST always be rejected!
             (dc   (lease-ledger-acquire! lg 'crit-req (list 0 1 512) #f '((pressure-level . critical))))
             ;; Aux over default-aux-cap-mib (4096) MUST always be rejected!
             (da   (lease-ledger-acquire! lg 'aux-big (list 0 1 (+ 4097 (modulo a-mib 2048))) #f '((pressure-level . nominal)))))
        (lease-ledger-close! lg)
        (and (or (not d2) (not (lease-decision-admitted? d2)))
             (not (lease-decision-admitted? dw))
             (not (lease-decision-admitted? dc))
             (not (lease-decision-admitted? da))
             (lease-ledger-conserved? lg)))))

  (complexity
    (complexity-law "lease-acquire-release-const-time-across-occupancy" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let ((lg (make-lease-ledger (list (+ n 64) (* (+ n 64) 8)) LeasePolicyBase. #f 'cx-lease)))
          (let lp ((i 0))
            (when (fx< i n)
              (lease-ledger-acquire! lg i '(1 4) #f '())
              (lp (fx+ i 1))))
          lg))
      (op: (lg _n)
        (let ((d (lease-ledger-acquire! lg 'probe '(1 4) #f '())))
          (when (lease-decision-admitted? d)
            (lease-ledger-release! lg (lease-decision-handle d)))))))

  (benchmarks
    (benchmark "lease-acquire-release-and-still-stats-hot" (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (make-lease-ledger '(64 65536) LeasePolicyBase. #f 'bench-lease))
      (op: (lg)
        (let ((d (lease-ledger-acquire! lg 'hot '(1 16) #f '())))
          (when (lease-decision-admitted? d)
            (lease-ledger-release! lg (lease-decision-handle d)))
          (lease-ledger-stats lg))))))

(def std-lease-and-zero-any-governance-test
  (test-suite "Std.Lease Conserved Ledger, 11/11 Zero-Any Sealed Scopes & Live Migrations"

    (test-case "11/11 Top-Level Std.* & 4 Live Runtime Scopes Satisfy Zero-Any Sealed Records"
      (check (element? StdTypesScopeType      (.@ Types core exports))      => #t)
      (check (element? StdContractsScopeType  (.@ Contracts core exports))  => #t)
      (check (element? StdProtocolsScopeType  (.@ Protocols core exports))  => #t)
      (check (element? StdCodecScopeType      (.@ Codec core exports))      => #t)
      (check (element? StdOpsScopeType        (.@ Ops core exports))        => #t)
      (check (element? StdTelemetryScopeType  (.@ Telemetry core exports))  => #t)
      (check (element? StdCacheScopeType      (.@ Cache core exports))      => #t)
      (check (element? StdLeaseScopeType      (.@ Lease core exports))      => #t)
      (check (element? StdPipelinesScopeType  (.@ Pipelines core exports))  => #t)
      (check (element? StdTestingScopeType    (.@ Testing core exports))    => #t)
      (check (element? StdAlgorithmsScopeType (.@ Algorithms core exports)) => #t)
      ;; Live Runtime Zero-Any sealed scopes & converged residency-guard feature contract
      (check (element? ResidencyGuardFeatureContract (EnableResidencyGuard (.o)))  => #t)
      (check (element? InferenceEngineScopeType (.@ InferenceEngine core exports)) => #t)
      (check (element? DecodeEngineScopeType    (.@ DecodeEngine core exports))    => #t)
      (check (element? EmmuKvScopeType          (.@ EmmuKv core exports))          => #t)
      ;; Negative sealed: #t rogue-slot rejection
      (check (element? StdLeaseScopeType (.cc (.@ Lease core exports) rogue: 1)) => #f)
      (check (element? StdProtocolsScopeType (.cc (.@ Protocols core exports) rogue: 1)) => #f)
      (check (element? StdCodecScopeType (.cc (.@ Codec core exports) rogue: 1)) => #f)
      (check (element? EmmuKvScopeType (.cc (.@ EmmuKv core exports) rogue: 1)) => #f))

    (test-case "Std.Lease Tri-State Lifecycle, Interface Vtable, Iterable, Telemetry & Macro"
      (let* ((cb-cnt (box 0))
             (lg     (make-lease-ledger '(100 500 8 32)
                                        LeasePolicyBase.
                                        (lambda (_h) (set-box! cb-cnt (+ (unbox cb-cnt) 1)))
                                        'unit-credit))
             (iface  (cast LeaseLedgerIface lg))
             (d1     (LeaseLedgerIface-acquire! iface 'req-a '(10 200 1 8) #f '()))
             (h1     (lease-decision-handle d1)))
        (check (lease-decision-admitted? d1) => #t)
        (check (lease-handle-active? h1) => #t)
        (check (lease-handle-state h1) => 'active)
        (check (LeaseLedgerIface-conserved? iface) => #t)
        (check (LeaseLedgerIface-active-count iface) => 1)
        ;; Iterable traversal over live handles
        (let ((ids (for/collect ((h lg)) (lease-handle-id h))))
          (check ids => (list (lease-handle-id h1))))
        ;; Hibernate reclaims dims [1..3] (device/batch/kv) while keeping host dim 0!
        (check (lease-ledger-hibernate! lg h1 #f) => #t)
        (check (lease-handle-hibernated? h1) => #t)
        (check (s64vector-ref (lease-ledger-free-vector lg) 0) => 90)
        (check (s64vector-ref (lease-ledger-free-vector lg) 1) => 500)
        (check (lease-ledger-conserved? lg) => #t)
        ;; Rehydrate restores full 4D allocation!
        (check (lease-ledger-rehydrate! lg h1 '()) => #t)
        (check (lease-handle-active? h1) => #t)
        (check (s64vector-ref (lease-ledger-free-vector lg) 1) => 300)
        ;; Single-shot CAS release + idempotent double-release!
        (check (LeaseLedgerIface-release! iface h1) => #t)
        (check (LeaseLedgerIface-release! iface h1) => #f)
        (check (lease-handle-released? h1) => #t)
        (check (unbox cb-cnt) => 1)
        ;; Telemetry collector & Prometheus export
        (let* ((col     (make-lease-telemetry-collector 'unit-credit lg))
               (entries (telemetry-collect col))
               (find-m  (lambda (nm)
                          (let ((hit (find (lambda (e) (eq? (metric-entry-name e) nm)) entries)))
                            (and hit (metric-entry-sum-val hit)))))
               (lines   (telemetry-prometheus-lines col)))
          (check (find-m 'lease_unit-credit_admitted) => 1)
          (check (find-m 'lease_unit-credit_hibernated) => 1)
          (check (find-m 'lease_unit-credit_rehydrated) => 1)
          (check (find-m 'lease_unit-credit_released) => 1)
          (check (> (length lines) 4) => #t))
        ;; Macro-compiled ledger smoke check
        (check (lease-ledger-conserved? %macro-lease-ledger) => #t)))

    (test-case "CLOS-MOP Policy Extension (TenantQuotaLeasePolicy.) + Epoch Fencing"
      (let* ((lg  (make-lease-ledger '(500 500) TenantQuotaLeasePolicy. #f 'tenant-ext))
             (ep1 (lease-ledger-policy-epoch lg))
             ;; Rejected by downstream `TenantQuotaLeasePolicy.` (`150 > 100`)
             (d-cap (lease-ledger-acquire! lg 'big '(150 10) ep1 '()))
             ;; Rejected by parent `EpochFencedLeasePolicy.` (stale epoch `0 != 1`)
             (d-ep  (lease-ledger-acquire! lg 'stale '(50 10) 0 '()))
             ;; Admitted when all `contract-and` layers pass
             (d-ok  (lease-ledger-acquire! lg 'good '(50 10) ep1 '())))
        (check (lease-decision-admitted? d-cap) => #f)
        (check (assq 'tenant-single-request-cap-exceeded (lease-decision-diagnostics d-cap)) => '(tenant-single-request-cap-exceeded . 100))
        (check (lease-decision-admitted? d-ep) => #f)
        (check (pair? (assq 'stale-policy-epoch (lease-decision-diagnostics d-ep))) => #t)
        (check (lease-decision-admitted? d-ok) => #t)
        (lease-ledger-bump-epoch! lg)
        (check (lease-ledger-policy-epoch lg) => 2)
        (check (lease-ledger-close! lg) => 1)
        (check (lease-ledger-conserved? lg) => #t)))

    (test-case "Live Migrations: ResidencyGuard (`Std.Lease`) & SchedulerCredit (`Std.Telemetry`)"
      ;; 1. `Runtime.ResidencyGuard` policies satisfy native Record `PlatformHeadroomPolicyRecord`
      (check (element? PlatformHeadroomPolicyRecord DesktopUnifiedMemoryPolicy.) => #t)
      (check (element? PlatformHeadroomPolicyRecord DedicatedVramServerPolicy.) => #t)
      (check (element? PlatformHeadroomPolicyRecord EdgeConstrainedMemoryPolicy.) => #t)
      (check (element? LeasePolicyRecord DesktopUnifiedMemoryPolicy.) => #t)
      (let* ((rlg  (make-residency-lease-ledger 32768 DesktopUnifiedMemoryPolicy.))
             (rcol (make-residency-telemetry-collector 'desktop-residency rlg))
             (dp   (lease-ledger-acquire! rlg 'primary-llm '(1 0 18000) #f '((pressure-level . nominal))))
             (dp2  (lease-ledger-acquire! rlg 'second-llm '(1 0 2048) #f '((pressure-level . nominal))))
             (da   (lease-ledger-acquire! rlg 'aux-head '(0 1 2048) #f '((pressure-level . nominal)))))
        (check (lease-decision-admitted? dp) => #t)
        (check (lease-decision-admitted? dp2) => #f)
        (check (lease-decision-admitted? da) => #t)
        (check (lease-ledger-conserved? rlg) => #t)
        (check (> (length (telemetry-prometheus-lines rcol)) 4) => #t)
        (check (lease-ledger-close! rlg) => 2))
      ;; 2. `Server` `scheduler-credit.ss` still-slab fastpath telemetry + `metrics-routes.ss` Prometheus
      (scheduler-steady-lane-reset!)
      (scheduler-steady-lane-record-mutex! #t)
      (scheduler-steady-lane-record-mutex! #t)
      (scheduler-steady-lane-record-host-us! 42)
      (let* ((m     (scheduler-steady-lane-metrics))
             (lines (build-std-telemetry-prometheus-metrics)))
        (check (hash-ref m "q_mutex_skipped") => 2)
        (check (hash-ref m "host_step_us_total") => 42)
        (check (and (ormap (lambda (ln) (string-contains ln "q_mutex_skipped")) lines) #t) => #t)))

    (verify-spec-in-test-suite! StdLeaseDomainSpec.)))
