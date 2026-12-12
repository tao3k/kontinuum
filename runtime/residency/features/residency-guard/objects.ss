;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Platform-Adaptive Residency & OS-Headroom Guardrail Module
;;; (`runtime/residency-guard/objects.ss`, `REQ-EMMU-55`):
;;;   - Strictly separated from `runtime/oopp-prefill/` and `runtime/epistemic-attention/`.
;;;   - Owns cross-platform physical memory headroom reservation, live OS pressure
;;;     circuit-breaking (`'nominal | 'warn | 'critical`), single-primary mutual
;;;     exclusion (`active-primaries <= 1`), and Easy-mode bounded auxiliary decision
;;;     model admission (`aux-decision <= aux-cap-mib`).
;;;   - Open-world `:clan/poo/object` platform profiles (ZERO hardcoded model names
;;;     or fixed machine GiB assumptions; desktop unified-memory, server discrete-VRAM,
;;;     and edge policies compose cleanly via `.cc`).
;;;   - Pure Plane-2 Gerbil-POO (ZERO direct native FFI imports; ZERO server-layer imports).

(import :clan/poo/object
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/type Type. define-type String Bool Symbol Object element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 contract-and policy-append)
        (only-in :tao3k/kontinuum/std/lease/objects
                 SinglePrimaryMutexLeasePolicy.
                 lease-admissible? lease-admissible?$clos-generic
                 lease-diagnostics lease-diagnostics$clos-generic
                 lease-reclaim-vector lease-reclaim-vector$clos-generic
                 make-lease-ledger
                 make-lease-telemetry-collector)
        (only-in :tao3k/kontinuum/std/lease/types lease-handle-held-vec)
        "types.ss")

(export +residency-guard-contract-version+
        (struct-out residency-admission-state)
        (struct-out residency-admission-decision)
        ResidencyAdmissionStateType
        PlatformHeadroomPolicyContract
        PlatformHeadroomPolicy.
        DesktopUnifiedMemoryPolicy.
        DedicatedVramServerPolicy.
        EdgeConstrainedMemoryPolicy.
        PlatformResidencyGuard.
        TdpPowerEnvelopePolicy.
        DesktopEfficiencyTdpPolicy.
        make-platform-headroom-policy
        make-residency-guard-state
        make-residency-lease-ledger
        make-residency-telemetry-collector
        evaluate-residency-admission
        admit-model-residency
        release-model-residency
        update-os-memory-pressure
        classify-os-pressure-from-avail-pct
        apply-os-pressure-sample
        select-tdp-paced-qos-tier
        live-available-ram-admit?
        ResidencyGuardExports
        EnableResidencyGuard)

(def +residency-guard-contract-version+ 1)

;;; Typed final state tracked by the platform-adaptive Residency Guardrail.
(defstruct residency-admission-state
  ((platform-kind    : :symbol)   ;; 'desktop-unified | 'server-discrete-vram | 'edge
   (total-ram-mib    : :fixnum)
   (os-reserve-mib   : :fixnum)
   (aux-cap-mib      : :fixnum)
   (wired-mib        : :fixnum)
   (active-primaries : :fixnum)
   (active-aux       : :fixnum)
   (pressure-level   : :symbol))  ;; 'nominal | 'warn | 'critical
  id: tao3k/kontinuum#residency-admission-state
  transparent: #t
  final: #t)

;;; Structured fail-closed admission verdict with machine-readable reason.
(defstruct residency-admission-decision
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (remaining-budget-mib : :fixnum)
   (reclaim-required?    : :boolean))
  id: tao3k/kontinuum#residency-admission-decision
  transparent: #t
  final: #t)

(define-type (ResidencyAdmissionStateType @ Type.)
  .element?: residency-admission-state?)

(def PlatformHeadroomPolicyContract
  PlatformHeadroomPolicyRecord)

;;; =========================================================================
;;; 1. Open-World Platform-Specific Headroom Policies (Inheriting `Std.Lease`)
;;; =========================================================================

(.def (PlatformHeadroomPolicy. self [SinglePrimaryMutexLeasePolicy.])
  feature-name: 'platform-headroom-residency-policy
  implementation-name: 'clos-mop-platform-headroom-and-single-primary-policy
  policy-name: 'platform-headroom-residency
  policy-id: "abstract-platform-headroom-policy"
  platform-kind: 'generic
  min-os-reserve-pct: 25
  min-os-reserve-floor-mib: 4096
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 4096
  unified-memory?: #t
  primary-dim-index: 0
  max-primaries: 1
  .compute-os-reserve-mib:
    (lambda (policy total-ram-mib)
      (let* ((pct (.@ policy min-os-reserve-pct))
             (flr (.@ policy min-os-reserve-floor-mib))
             (pct-mib (quotient (+ (* total-ram-mib pct) 99) 100)))
        (max flr pct-mib)))
  .reserve-feasible?:
    (lambda (_policy total-ram-mib os-rsv)
      (>= (* os-rsv 100) (* total-ram-mib 25))))

;; Extend `Std.Lease` `contract-and` admission to enforce role attribution,
;; auxiliary-model cap, warn-pressure aux-blocking, and live-RAM headroom on
;; residency ledgers `[primaries, aux, mib, ...]`.
(def (%residency-ctx-ref ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(.defmethod (lease-admissible? (policy (prototype PlatformHeadroomPolicy.)) ledger req-vec ctx)
  (qualifier (contract-and))
  (if (and (s64vector? req-vec) (fx>= (s64vector-length req-vec) 3))
    (let* ((prim-req  (s64vector-ref req-vec 0))
           (aux-req   (s64vector-ref req-vec 1))
           (mib-req   (s64vector-ref req-vec 2))
           (pressure  (%residency-ctx-ref ctx 'pressure-level 'nominal))
           (res-kind  (%residency-ctx-ref ctx 'residency-kind #f))
           (reh-h     (%residency-ctx-ref ctx 'rehydrate-handle #f))
           (reh-aux?  (and reh-h (> (s64vector-ref (lease-handle-held-vec reh-h) 1) 0)))
           (live-av   (%residency-ctx-ref ctx 'live-avail-mib #f))
           (aux-cap   (.@ policy default-aux-cap-mib))
           (fl-vec    (.@ policy headroom-floor-vec))
           (os-rsv    (cond
                        ((and (.slot? policy 'os-reserve-mib) (> (.ref policy 'os-reserve-mib) 0))
                         (.ref policy 'os-reserve-mib))
                        ((and (list? fl-vec) (>= (length fl-vec) 3)) (list-ref fl-vec 2))
                        (else 0)))
           (valid-role? (cond
                          ((and (> prim-req 0) (> aux-req 0)) #f)
                          ((or (> prim-req 0) (> aux-req 0) reh-h) #t)
                          ((and (memq res-kind '(weight-spine layer-slice delc-kv scratch))
                                (> mib-req 0)) #t)
                          (else (= mib-req 0))))
           (eff-aux?  (or (> aux-req 0) reh-aux?))
           (live-ok?  (or (not (and (exact-integer? live-av) (> mib-req 0) (> os-rsv 0)))
                          (live-available-ram-admit? mib-req live-av os-rsv pressure))))
      (and valid-role?
           live-ok?
           (or (not eff-aux?) (not (eq? pressure 'warn)))
           (or (not eff-aux?) (<= mib-req aux-cap))))
    #t))

(.defmethod (lease-diagnostics (policy (prototype PlatformHeadroomPolicy.)) ledger req-vec ctx)
  (qualifier policy-append)
  (if (and (s64vector? req-vec) (fx>= (s64vector-length req-vec) 3))
    (let* ((prim-req  (s64vector-ref req-vec 0))
           (aux-req   (s64vector-ref req-vec 1))
           (mib-req   (s64vector-ref req-vec 2))
           (pressure  (%residency-ctx-ref ctx 'pressure-level 'nominal))
           (res-kind  (%residency-ctx-ref ctx 'residency-kind #f))
           (reh-h     (%residency-ctx-ref ctx 'rehydrate-handle #f))
           (reh-aux?  (and reh-h (> (s64vector-ref (lease-handle-held-vec reh-h) 1) 0)))
           (eff-aux?  (or (> aux-req 0) reh-aux?))
           (live-av   (%residency-ctx-ref ctx 'live-avail-mib #f))
           (aux-cap   (.@ policy default-aux-cap-mib))
           (fl-vec    (.@ policy headroom-floor-vec))
           (os-rsv    (cond
                        ((and (.slot? policy 'os-reserve-mib) (> (.ref policy 'os-reserve-mib) 0))
                         (.ref policy 'os-reserve-mib))
                        ((and (list? fl-vec) (>= (length fl-vec) 3)) (list-ref fl-vec 2))
                        (else 0)))
           (out       '()))
      (when (and (> prim-req 0) (> aux-req 0))
        (set! out (cons (cons 'ambiguous-multi-role-request #t) out)))
      (when (and (= prim-req 0) (= aux-req 0) (not reh-h) (> mib-req 0)
                 (not (memq res-kind '(weight-spine layer-slice delc-kv scratch))))
        (set! out (cons (cons 'unattributed-residency-role mib-req) out)))
      (when (and (exact-integer? live-av) (> mib-req 0) (> os-rsv 0)
                 (not (live-available-ram-admit? mib-req live-av os-rsv pressure)))
        (set! out (cons (cons 'live-ram-headroom-breached live-av) out)))
      (when (and eff-aux? (eq? pressure 'warn))
        (set! out (cons (cons 'os-pressure-warn-deny-aux pressure) out)))
      (when (and eff-aux? (> mib-req aux-cap))
        (set! out (cons (cons 'aux-cap-exceeded aux-cap) out)))
      out)
    '()))

;; RT-11a: Hibernating a residency lease reclaims memory dimensions `[2..n-1]`
;; ONLY while retaining `[primaries (0), aux (1)]` role mutex ownership!
(.defmethod (lease-reclaim-vector (_policy (prototype PlatformHeadroomPolicy.)) handle)
  (let* ((held (lease-handle-held-vec handle))
         (n    (s64vector-length held))
         (out  (make-s64vector n 0)))
    (let lp ((i 2))
      (when (fx< i n)
        (s64vector-set! out i (s64vector-ref held i))
        (lp (fx+ i 1))))
    out))

;;; Desktop unified-memory policy (e.g., macOS 32 GiB desktop):
;;; Reserves >= 30% (and at least 10 GiB on 32 GiB systems) strictly for the OS,
;;; compositor, browser, IDE, and interactive desktop workloads so GPU compute
;;; NEVER triggers swap stutter or VM thrash! Strictly forbids 2 primary models.
(.def (DesktopUnifiedMemoryPolicy. @ PlatformHeadroomPolicy.)
  policy-id: "desktop-unified-memory-smooth-os"
  platform-kind: 'desktop-unified
  min-os-reserve-pct: 31
  min-os-reserve-floor-mib: 8192
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 4096
  unified-memory?: #t)

;;; Dedicated discrete-VRAM server policy (host OS RAM is separate from GPU VRAM):
;;; Still preserves >= 25% host/VRAM safety headroom and single-primary mutex by default.
(.def (DedicatedVramServerPolicy. @ PlatformHeadroomPolicy.)
  policy-id: "server-dedicated-vram-policy"
  platform-kind: 'server-discrete-vram
  min-os-reserve-pct: 25
  min-os-reserve-floor-mib: 4096
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 4096
  unified-memory?: #f)

;;; Edge / tight-memory desktop policy (reserves >= 35% for OS stability).
(.def (EdgeConstrainedMemoryPolicy. @ PlatformHeadroomPolicy.)
  policy-id: "edge-constrained-memory-policy"
  platform-kind: 'edge
  min-os-reserve-pct: 35
  min-os-reserve-floor-mib: 4096
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 2048
  unified-memory?: #t)

(def (make-platform-headroom-policy (base-policy DesktopUnifiedMemoryPolicy.)
                                    policy-id: (pid #f)
                                    min-os-reserve-pct: (pct #f)
                                    min-os-reserve-floor-mib: (flr #f)
                                    default-aux-cap-mib: (acap #f))
  (let ((p (.cc base-policy
                policy-id: (or pid (.@ base-policy policy-id))
                min-os-reserve-pct: (or pct (.@ base-policy min-os-reserve-pct))
                min-os-reserve-floor-mib: (or flr (.@ base-policy min-os-reserve-floor-mib))
                default-aux-cap-mib: (or acap (.@ base-policy default-aux-cap-mib)))))
    (unless (and (element? PlatformHeadroomPolicyContract p)
                 (>= (.@ p min-os-reserve-pct) 25)
                 (= (.@ p max-active-primaries) 1))
      (error "Invalid PlatformHeadroomPolicy (must enforce >=25% OS headroom & single-primary mutex)" p))
    p))

;;; =========================================================================
;;; 2. Platform-Adaptive Residency Guardrail & Live Memory Pressure Breaker
;;; =========================================================================

(.def PlatformResidencyGuard.
  contract-version: +residency-guard-contract-version+
  .budget-mib:
    (lambda (st)
      (using (s st :- residency-admission-state)
        (- s.total-ram-mib s.os-reserve-mib)))
  .evaluate:
    (lambda (st role model-mib)
      (using (s st :- residency-admission-state)
        (let* ((budget (- s.total-ram-mib s.os-reserve-mib))
               (rem (- budget s.wired-mib)))
          (cond
           ((<= model-mib 0)
            (make-residency-admission-decision #f 'invalid-model-size rem #f))
           ((< (* s.os-reserve-mib 100) (* s.total-ram-mib 25))
            (make-residency-admission-decision #f 'os-reserve-below-25pct rem #t))
           ((eq? s.pressure-level 'critical)
            (make-residency-admission-decision #f 'os-pressure-critical-circuit-open rem #t))
           ((and (eq? role 'aux-decision) (eq? s.pressure-level 'warn))
            (make-residency-admission-decision #f 'os-pressure-warn-deny-aux rem #t))
           ((eq? role 'primary)
            (cond
             ((>= s.active-primaries 1)
              (make-residency-admission-decision #f 'single-primary-mutex-violation rem #f))
             ((> (+ s.wired-mib model-mib) budget)
              (make-residency-admission-decision #f 'os-headroom-budget-exceeded rem #t))
             (else
              (make-residency-admission-decision #t 'admitted (- rem model-mib) #f))))
           ((eq? role 'aux-decision)
            (cond
             ((>= s.active-aux 1)
              (make-residency-admission-decision #f 'aux-slot-occupied rem #f))
             ((> model-mib s.aux-cap-mib)
              (make-residency-admission-decision #f 'aux-cap-exceeded rem #f))
             ((> (+ s.wired-mib model-mib) budget)
              (make-residency-admission-decision #f 'os-headroom-budget-exceeded rem #t))
             (else
              (make-residency-admission-decision #t 'admitted (- rem model-mib) #f))))
           (else
            (make-residency-admission-decision #f 'unknown-model-role rem #f)))))))

(def (make-residency-guard-state (total-ram-mib : :fixnum)
                                 (policy DesktopUnifiedMemoryPolicy.)
                                 aux-cap-mib: (aux-cap #f))
  => residency-admission-state
  (unless (and (> total-ram-mib 0) (element? PlatformHeadroomPolicyContract policy))
    (error "make-residency-guard-state: invalid RAM or policy" total-ram-mib policy))
  (let* ((res-mib (.call policy .compute-os-reserve-mib policy total-ram-mib))
         (budget (- total-ram-mib res-mib))
         (eff-aux (min (or aux-cap (.@ policy default-aux-cap-mib)) budget)))
    (unless (and (> budget 0) (.call policy .reserve-feasible? policy total-ram-mib res-mib))
      (error "make-residency-guard-state: insufficient OS headroom" total-ram-mib res-mib))
    (make-residency-admission-state
      (.@ policy platform-kind) total-ram-mib res-mib eff-aux 0 0 0 'nominal)))

(def (make-residency-lease-ledger (total-ram-mib : :fixnum)
                                  (policy DesktopUnifiedMemoryPolicy.))
  (unless (and (> total-ram-mib 0) (element? PlatformHeadroomPolicyContract policy))
    (error "make-residency-lease-ledger: invalid RAM or policy" total-ram-mib policy))
  (let* ((res-mib (.call policy .compute-os-reserve-mib policy total-ram-mib))
         (budget  (- total-ram-mib res-mib))
         (_       (unless (and (> budget 0)
                               (.call policy .reserve-feasible? policy total-ram-mib res-mib)
                               (= (.@ policy max-active-primaries) 1))
                    (error "make-residency-lease-ledger: insufficient OS headroom or invalid mutex"
                           total-ram-mib res-mib policy)))
         (pol-with-floor (.mix (.o headroom-floor-vec: (list 0 0 res-mib)
                                   max-primaries: (.@ policy max-active-primaries))
                               policy)))
    (make-lease-ledger
      (list (.@ policy max-active-primaries)
            (.@ policy max-active-aux)
            total-ram-mib)
      pol-with-floor
      #f
      (.@ policy platform-kind))))

(def (make-residency-telemetry-collector (collector-name : :symbol) ledger)
  (make-lease-telemetry-collector collector-name ledger))

(def (evaluate-residency-admission st (role : :symbol) (model-mib : :fixnum))
  => residency-admission-decision
  (.call PlatformResidencyGuard. .evaluate st role model-mib))

(def (admit-model-residency st (role : :symbol) (model-mib : :fixnum))
  => residency-admission-state
  (let ((dec (evaluate-residency-admission st role model-mib)))
    (using (d dec :- residency-admission-decision)
      (unless d.admitted?
        (error "PlatformResidencyGuard.: admission denied" d.reason role model-mib st)))
    (using (s st :- residency-admission-state)
      (make-residency-admission-state
        s.platform-kind s.total-ram-mib s.os-reserve-mib s.aux-cap-mib
        (+ s.wired-mib model-mib)
        (if (eq? role 'primary) (+ s.active-primaries 1) s.active-primaries)
        (if (eq? role 'aux-decision) (+ s.active-aux 1) s.active-aux)
        s.pressure-level))))

(def (release-model-residency st (role : :symbol) (model-mib : :fixnum))
  => residency-admission-state
  (using (s st :- residency-admission-state)
    (unless (and (>= model-mib 0) (<= model-mib s.wired-mib)
                 (if (eq? role 'primary) (>= s.active-primaries 1) (>= s.active-aux 1)))
      (error "PlatformResidencyGuard.: invalid release" role model-mib st))
    (make-residency-admission-state
      s.platform-kind s.total-ram-mib s.os-reserve-mib s.aux-cap-mib
      (- s.wired-mib model-mib)
      (if (eq? role 'primary) (- s.active-primaries 1) s.active-primaries)
      (if (eq? role 'aux-decision) (- s.active-aux 1) s.active-aux)
      s.pressure-level)))

(def (update-os-memory-pressure st (level : :symbol))
  => residency-admission-state
  (unless (memq level '(nominal warn critical))
    (error "PlatformResidencyGuard.: invalid OS pressure level" level))
  (using (s st :- residency-admission-state)
    (make-residency-admission-state
      s.platform-kind s.total-ram-mib s.os-reserve-mib s.aux-cap-mib
      s.wired-mib s.active-primaries s.active-aux level)))

;;; Deterministic OS VM pressure classification (`REQ-EMMU-57`):
;;;   >= 25% available -> 'nominal
;;;   15..24% available -> 'warn (blocks auxiliary decision models)
;;;   < 15% available -> 'critical (circuit-breaker open: blocks all new wirings)
(def (classify-os-pressure-from-avail-pct (avail-pct : :fixnum))
  => :symbol
  (cond
   ((>= avail-pct 25) 'nominal)
   ((>= avail-pct 15) 'warn)
   (else 'critical)))

(def (apply-os-pressure-sample st (avail-pct : :fixnum))
  => residency-admission-state
  (update-os-memory-pressure st (classify-os-pressure-from-avail-pct avail-pct)))

;;; =========================================================================
;;; 3. Power-Proportional SoC TDP Heterogeneous Pacing Policy (`REQ-EMMU-60`)
;;; =========================================================================

(.def TdpPowerEnvelopePolicy.
  soc-tdp-mw: 30000
  efficiency-cluster-mw: 1200
  gpu-boost-mw: 28000
  p-cores-reserved-for-os: 8
  e-core-workers: 4
  .tdp-safe?:
    (lambda (policy)
      (and (> (.@ policy soc-tdp-mw) 0)
           (> (.@ policy p-cores-reserved-for-os) 0)
           (<= (+ (.@ policy efficiency-cluster-mw) (.@ policy gpu-boost-mw))
               (.@ policy soc-tdp-mw))))
  .select-qos-tier:
    (lambda (policy cpu-e-core-us gpu-ffn-us)
      (cond
       ((<= gpu-ffn-us 0) 'utility-paced)
       ((and (> (.@ policy p-cores-reserved-for-os) 0)
             (<= cpu-e-core-us gpu-ffn-us))
        'efficiency-background)
       ((<= cpu-e-core-us (+ gpu-ffn-us (quotient gpu-ffn-us 2)))
        'utility-paced)
       (else 'interactive-performance))))

(.def (DesktopEfficiencyTdpPolicy. @ TdpPowerEnvelopePolicy.)
  soc-tdp-mw: 30000
  efficiency-cluster-mw: 1200
  gpu-boost-mw: 28000
  p-cores-reserved-for-os: 8
  e-core-workers: 4)

(def (select-tdp-paced-qos-tier (cpu-e-core-us : :fixnum)
                                (gpu-ffn-us : :fixnum)
                                (policy DesktopEfficiencyTdpPolicy.))
  => :symbol
  (unless (.call TdpPowerEnvelopePolicy. .tdp-safe? policy)
    (error "TdpPowerEnvelopePolicy.: SoC power envelope or OS P-Core reserve violated" policy))
  (.call TdpPowerEnvelopePolicy. .select-qos-tier policy cpu-e-core-us gpu-ffn-us))

;;; Live Available-RAM Multi-Session Admission Gate (`REQ-EMMU-60`):
;;; Even if static `(total - reserve)` could fit a model, fail closed if
;;; concurrent OS apps/sessions leave `live-avail-mib < model-mib + min-headroom-mib`.
(def (live-available-ram-admit? (model-mib : :fixnum)
                                (live-avail-mib : :fixnum)
                                (min-headroom-mib : :fixnum)
                                (pressure-level : :symbol))
  => :boolean
  (and (not (eq? pressure-level 'critical))
       (> model-mib 0)
       (> min-headroom-mib 0)
       (< min-headroom-mib live-avail-mib)
       (<= (+ model-mib min-headroom-mib) live-avail-mib)))

(def ResidencyGuardExports
  (.o (feature := 'residency-guard)
      (implementation := 'platform-adaptive-residency-and-os-headroom-guardrail)
      (library := 'tao3k/kontinuum/runtime/residency/features/residency-guard/interface)
      (make-platform-headroom-policy := make-platform-headroom-policy)
      (make-residency-guard-state := make-residency-guard-state)
      (evaluate-residency-admission := evaluate-residency-admission)
      (admit-model-residency := admit-model-residency)
      (release-model-residency := release-model-residency)
      (select-tdp-paced-qos-tier := select-tdp-paced-qos-tier)
      (live-available-ram-admit? := live-available-ram-admit?)))

(def (EnableResidencyGuard (inherited :~ object?))
  (.o (:: self inherited)
      (residency-guard := ResidencyGuardExports)))
