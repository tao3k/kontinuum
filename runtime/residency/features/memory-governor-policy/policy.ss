;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy
;;; Feature:   Atomic immutable unified-memory policy snapshots, lock-free CAS
;;;            monotonic-max credit tracking, antitone pressure-to-thermal TDP
;;;            coupling into `lowmem-energy-store`, exact-once shutdown fence,
;;;            telemetry collector, and tracked CLOS-MOP engine surface.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO unlocked mutable boxes.

(import "./types.ss"
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/lowmem-energy-store
        :tao3k/kontinuum/profiles/inference/concurrency-core
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/types
                 register-server-emmu-kv-memory-policy-engine!))

(export
        (interface-out MemoryGovernorPolicyIface)
        make-memory-governor-policy-iface
  +GOV-THERMAL-NORMAL-MW+
  +GOV-THERMAL-SOFT-MW+
  +GOV-THERMAL-HARD-MW+
  +GOV-THERMAL-CRIT-MW+
  (struct-out memory-envelope-snapshot)
  make-sanitized-memory-policy-snapshot
  memory-policy-snapshot-valid?
  memory-governor-policy-snapshot
  memory-governor-policy-epoch
  memory-governor-closed?
  memory-governor-close!
  memory-governor-pressure->thermal-cap-mw
  memory-governor-bind-lowmem-store!
  memory-governor-lowmem-store
  memory-governor-apply-pressure-thermal!
  memory-governor-atomic-max!
  memory-governor-last-probe-ms
  memory-governor-set-last-probe-ms!
  memory-governor-advised-kb
  memory-governor-add-advised-kb!
  memory-governor-test-probe-fn
  memory-governor-set-test-probe-fn!
  memory-governor-publish-snapshot!
  memory-governor-raise-rolling-floor!
  memory-governor-reset-policy-state!
  %gov-level
  %gov-phys-mb
  %gov-mmap-res-mb
  %gov-mmap-peak-mb
  %gov-reclaim-cold
  %gov-raw-unified-mb
  %gov-unified-mb
  %gov-soft-triggers
  %gov-hard-triggers
  %gov-crit-triggers
  %gov-crit-rejects
  %gov-idle-reclaims
  %gov-probe-chunks-saved
  %gov-zero-syscall-skips
  %gov-thermal-throttles
  pressure-code->string
  gov-policy-evaluate-pressure-level
  gov-policy-budget-mb
  gov-policy-pressure-code
  gov-policy-pressure-level
  gov-policy-preempt-on-hard?
  gov-policy-rolling-cold-layers
  gov-policy-reclaimable-cold-mb
  gov-policy-set-reclaimable-cold-bytes!
  gov-policy-record-reclaimable-cold-bytes!
  gov-policy-admit-allowed?
  gov-policy-record-reject!
  memory-governor-watermark-threshold-mb
  gov-policy-hard-headroom-mb
  memory-governor-policy-summary
  default-memory-governor-telemetry-sink
  MemoryGovernorTelemetryCollector.
  MemoryGovernorEngine.)

(def +GOV-THERMAL-NORMAL-MW+ 35000)
(def +GOV-THERMAL-SOFT-MW+   28000)
(def +GOV-THERMAL-HARD-MW+   18000)
(def +GOV-THERMAL-CRIT-MW+   12000)

(defstruct memory-envelope-snapshot
  ((budget-mb           : :fixnum)
   (soft-pct            : :fixnum)
   (hard-pct            : :fixnum)
   (crit-pct            : :fixnum)
   (probe-ms            : :fixnum)
   (preempt-hard?       : :boolean)
   (rolling-cold-layers : :fixnum)
   (analytic-floor      : :fixnum)
   (policy-epoch        : :fixnum))
  final: #t transparent: #t)

(def (make-sanitized-memory-policy-snapshot
       (budget-mb : :fixnum)
       (raw-soft : :fixnum)
       (raw-hard : :fixnum)
       (raw-crit : :fixnum)
       (raw-probe-ms : :fixnum)
       (preempt-hard? : :boolean)
       (rolling-cold : :fixnum)
       (analytic-floor : :fixnum)
       (policy-epoch : :fixnum)) => memory-envelope-snapshot
  (let* ((eff-b (fxmax 0 budget-mb))
         (eff-s (fxmax 50 (fxmin 95 raw-soft)))
         (eff-h (fxmax (fx+ eff-s 1) (fxmin 98 raw-hard)))
         (eff-c (fxmax (fx+ eff-h 1) (fxmin 100 raw-crit)))
         (eff-p (fxmax 10 (fxmin 5000 raw-probe-ms)))
         (eff-a (if (fx> eff-b 0) (fxmax 0 analytic-floor) 0))
         (eff-r (fxmax eff-a (fxmax 0 rolling-cold))))
    (make-memory-envelope-snapshot
      eff-b eff-s eff-h eff-c eff-p preempt-hard? eff-r eff-a (fxmax 1 policy-epoch))))

(def (memory-policy-snapshot-valid? (snap : memory-envelope-snapshot)) => :boolean
  (using (s snap :- memory-envelope-snapshot)
    (and (fx>= s.budget-mb 0)
         (fx>= s.soft-pct 50)
         (fx< s.soft-pct s.hard-pct)
         (fx< s.hard-pct s.crit-pct)
         (fx<= s.crit-pct 100)
         (fx>= s.probe-ms 10)
         (fx<= s.probe-ms 5000)
         (fx>= s.rolling-cold-layers 0)
         (fx>= s.analytic-floor 0)
         (fx>= s.policy-epoch 1))))

(def (%default-policy-snapshot)
  (make-sanitized-memory-policy-snapshot 0 80 92 98 250 #t 0 0 1))

;; Single atomic-box publishing immutable memory policy snapshots via lock-free CAS (0 mutexes).
(def %gov-policy-snap-box    (make-atomic-box (%default-policy-snapshot)))
(def %gov-closed-b           (make-atomic-fxbox 0))
(def %gov-lowmem-store-box   (make-atomic-box #f))
(def %gov-test-probe-box     (make-atomic-box #f))
(def %gov-last-probe-ms-box  (make-atomic-fxbox 0))
(def %gov-advised-kb-box     (make-atomic-fxbox 0))

;; Pressure level encoding for wait-free atomic reads: 0=normal, 1=soft, 2=hard, 3=critical.
(def %gov-level              (make-atomic-fxbox 0))
(def %gov-phys-mb            (make-atomic-fxbox 0))
(def %gov-mmap-res-mb        (make-atomic-fxbox 0))
(def %gov-mmap-peak-mb       (make-atomic-fxbox 0))
(def %gov-reclaim-cold       (make-atomic-fxbox 0))
(def %gov-raw-unified-mb     (make-atomic-fxbox 0))
(def %gov-unified-mb         (make-atomic-fxbox 0))
(def %gov-soft-triggers      (make-atomic-fxbox 0))
(def %gov-hard-triggers      (make-atomic-fxbox 0))
(def %gov-crit-triggers      (make-atomic-fxbox 0))
(def %gov-crit-rejects       (make-atomic-fxbox 0))
(def %gov-idle-reclaims      (make-atomic-fxbox 0))
(def %gov-probe-chunks-saved (make-atomic-fxbox 0))
(def %gov-zero-syscall-skips (make-atomic-fxbox 0))
(def %gov-thermal-throttles  (make-atomic-fxbox 0))

;; Lock-free CAS monotonic-max primitive: never drops concurrent higher values.
(def (memory-governor-atomic-max! fxbox (cand : :fixnum)) => :fixnum
  (let loop ()
    (let ((cur (atomic-fxbox-ref fxbox (memory-order acquire))))
      (if (fx<= cand cur)
        cur
        (let ((prev (atomic-fxbox-compare-and-swap! fxbox cur cand (memory-order acquire-release))))
          (if (fx= prev cur)
            cand
            (loop)))))))

(def (memory-governor-policy-snapshot) => memory-envelope-snapshot
  (:- (atomic-box-ref %gov-policy-snap-box (memory-order acquire))
      memory-envelope-snapshot))

(def (memory-governor-policy-epoch) => :fixnum
  (using (s (memory-governor-policy-snapshot) :- memory-envelope-snapshot)
    s.policy-epoch))

(def (memory-governor-closed?) => :boolean
  (fx= (atomic-fxbox-ref %gov-closed-b (memory-order acquire)) 1))

(def (memory-governor-close!) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap! %gov-closed-b 1 (memory-order acquire-release)) 0))
        (lm     (atomic-box-ref %gov-lowmem-store-box (memory-order acquire))))
    (when (lowmem-energy-store? lm)
      (lowmem-close! lm))
    first?))

;; Antitone pressure-to-thermal ceiling mapping: hard/critical strictly block 32000 mW Cube.
(def (memory-governor-pressure->thermal-cap-mw (level : :fixnum)) => :fixnum
  (cond
    ((fx<= level 0) +GOV-THERMAL-NORMAL-MW+)
    ((fx=  level 1) +GOV-THERMAL-SOFT-MW+)
    ((fx=  level 2) +GOV-THERMAL-HARD-MW+)
    (else           +GOV-THERMAL-CRIT-MW+)))

(def (memory-governor-bind-lowmem-store! store-opt) => :void
  (atomic-box-set! %gov-lowmem-store-box
                   (if (lowmem-energy-store? store-opt) store-opt #f)
                   (memory-order release))
  (void))

(def (memory-governor-lowmem-store)
  (atomic-box-ref %gov-lowmem-store-box (memory-order acquire)))

(def (memory-governor-apply-pressure-thermal! (level : :fixnum)) => :fixnum
  (let* ((eff-lvl (fxmax 0 (fxmin 3 level)))
         (target  (memory-governor-pressure->thermal-cap-mw eff-lvl))
         (lm      (atomic-box-ref %gov-lowmem-store-box (memory-order acquire))))
    (when (and (not (memory-governor-closed?))
               (lowmem-energy-store? lm)
               (not (lowmem-closed? lm)))
      (let ((cur (lowmem-thermal-cap-fast lm)))
        (unless (fx= cur target)
          (lowmem-recalibrate-thermal! lm target)
          (when (fx< target cur)
            (atomic-fxbox-fetch-add! %gov-thermal-throttles 1 (memory-order relaxed))))))
    target))

(def (memory-governor-last-probe-ms) => :fixnum
  (atomic-fxbox-ref %gov-last-probe-ms-box (memory-order acquire)))

(def (memory-governor-set-last-probe-ms! (now : :integer)) => :void
  (let ((clamped (if (fixnum? now) now 0)))
    (atomic-fxbox-set! %gov-last-probe-ms-box clamped (memory-order release)))
  (void))

(def (memory-governor-advised-kb) => :fixnum
  (atomic-fxbox-ref %gov-advised-kb-box (memory-order acquire)))

(def (memory-governor-add-advised-kb! (delta-kb : :integer)) => :void
  (when (and (fixnum? delta-kb) (fx> delta-kb 0))
    (atomic-fxbox-fetch-add! %gov-advised-kb-box delta-kb (memory-order relaxed)))
  (void))

(def (memory-governor-test-probe-fn)
  (atomic-box-ref %gov-test-probe-box (memory-order acquire)))

(def (memory-governor-set-test-probe-fn! fn) => :void
  (atomic-box-set! %gov-test-probe-box (if (procedure? fn) fn #f) (memory-order release))
  (void))

;; Lock-free CAS atomic snapshot publish; resets probe throttle when watermarks or budget shift.
(def (memory-governor-publish-snapshot!
       (budget-mb : :fixnum)
       (raw-soft : :fixnum)
       (raw-hard : :fixnum)
       (raw-crit : :fixnum)
       (raw-probe-ms : :fixnum)
       (preempt-hard? : :boolean)
       (rolling-cold : :fixnum)
       (keep-floor? : :boolean := #t)) => memory-envelope-snapshot
  (if (memory-governor-closed?)
    (memory-governor-policy-snapshot)
    (:-
      (let cas ()
        (let* ((old (memory-governor-policy-snapshot))
               (old-rc (:- (memory-envelope-snapshot-rolling-cold-layers old) :fixnum))
               (afloor (cond
                         ((or (not keep-floor?) (fx<= budget-mb 0)) 0)
                         ((fx< rolling-cold old-rc) (fxmax 0 rolling-cold))
                         (else (:- (memory-envelope-snapshot-analytic-floor old) :fixnum))))
               (next (make-sanitized-memory-policy-snapshot
                       budget-mb raw-soft raw-hard raw-crit raw-probe-ms
                       preempt-hard? rolling-cold afloor
                       (fx+ (:- (memory-envelope-snapshot-policy-epoch old) :fixnum) 1)))
               (new-rc (:- (memory-envelope-snapshot-rolling-cold-layers next) :fixnum)))
          (if (eq? (atomic-box-compare-and-swap! %gov-policy-snap-box old next (memory-order acquire-release)) old)
            (begin
              (when (or (fx<= new-rc 0) (fx< new-rc old-rc))
                (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release)))
              (when (or (not (fx= (:- (memory-envelope-snapshot-budget-mb next) :fixnum)
                                  (:- (memory-envelope-snapshot-budget-mb old) :fixnum)))
                        (not (fx= (:- (memory-envelope-snapshot-soft-pct next) :fixnum)
                                  (:- (memory-envelope-snapshot-soft-pct old) :fixnum)))
                        (not (fx= (:- (memory-envelope-snapshot-hard-pct next) :fixnum)
                                  (:- (memory-envelope-snapshot-hard-pct old) :fixnum)))
                        (not (fx= (:- (memory-envelope-snapshot-crit-pct next) :fixnum)
                                  (:- (memory-envelope-snapshot-crit-pct old) :fixnum)))
                        (not (fx= (:- (memory-envelope-snapshot-rolling-cold-layers next) :fixnum)
                                  (:- (memory-envelope-snapshot-rolling-cold-layers old) :fixnum))))
                (atomic-fxbox-set! %gov-last-probe-ms-box 0 (memory-order release)))
              next)
            (cas))))
      memory-envelope-snapshot)))

;; Monotonically raise analytic rolling-cold floor via lock-free CAS on `%gov-policy-snap-box`.
(def (memory-governor-raise-rolling-floor! (auto-rc : :fixnum)) => :fixnum
  (if (or (memory-governor-closed?) (fx<= auto-rc 0))
    (gov-policy-rolling-cold-layers)
    (:-
      (let cas ()
        (let* ((old (memory-governor-policy-snapshot))
               (cur-rc (:- (memory-envelope-snapshot-rolling-cold-layers old) :fixnum)))
          (if (fx<= auto-rc cur-rc)
            cur-rc
            (let ((next (make-sanitized-memory-policy-snapshot
                          (:- (memory-envelope-snapshot-budget-mb old) :fixnum)
                          (:- (memory-envelope-snapshot-soft-pct old) :fixnum)
                          (:- (memory-envelope-snapshot-hard-pct old) :fixnum)
                          (:- (memory-envelope-snapshot-crit-pct old) :fixnum)
                          (:- (memory-envelope-snapshot-probe-ms old) :fixnum)
                          (:- (memory-envelope-snapshot-preempt-hard? old) :boolean)
                          auto-rc
                          auto-rc
                          (fx+ (:- (memory-envelope-snapshot-policy-epoch old) :fixnum) 1))))
              (if (eq? (atomic-box-compare-and-swap! %gov-policy-snap-box old next (memory-order acquire-release)) old)
                auto-rc
                (cas))))))
      :fixnum)))

(def (memory-governor-reset-policy-state!) => :void
  (begin
    (atomic-fxbox-set! %gov-closed-b 0 (memory-order release))
    (atomic-box-set! %gov-policy-snap-box (%default-policy-snapshot) (memory-order release))
    (atomic-box-set! %gov-test-probe-box #f (memory-order release))
    (atomic-box-set! %gov-lowmem-store-box #f (memory-order release))
    (atomic-fxbox-set! %gov-last-probe-ms-box 0 (memory-order release))
    (atomic-fxbox-set! %gov-advised-kb-box 0 (memory-order release))
    (atomic-fxbox-set! %gov-level 0 (memory-order release))
    (atomic-fxbox-set! %gov-phys-mb 0 (memory-order release))
    (atomic-fxbox-set! %gov-mmap-res-mb 0 (memory-order release))
    (atomic-fxbox-set! %gov-mmap-peak-mb 0 (memory-order release))
    (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release))
    (atomic-fxbox-set! %gov-raw-unified-mb 0 (memory-order release))
    (atomic-fxbox-set! %gov-unified-mb 0 (memory-order release))
    (atomic-fxbox-set! %gov-soft-triggers 0 (memory-order release))
    (atomic-fxbox-set! %gov-hard-triggers 0 (memory-order release))
    (atomic-fxbox-set! %gov-crit-triggers 0 (memory-order release))
    (atomic-fxbox-set! %gov-crit-rejects 0 (memory-order release))
    (atomic-fxbox-set! %gov-idle-reclaims 0 (memory-order release))
    (atomic-fxbox-set! %gov-probe-chunks-saved 0 (memory-order release))
    (atomic-fxbox-set! %gov-zero-syscall-skips 0 (memory-order release))
    (atomic-fxbox-set! %gov-thermal-throttles 0 (memory-order release)))
  (void))

(def (pressure-code->string (code : :fixnum)) => :string
  (cond ((fx= code 1) "soft")
        ((fx= code 2) "hard")
        ((fx>= code 3) "critical")
        (else "normal")))

(def (gov-policy-evaluate-pressure-level (true-unified-mb : :fixnum)
                                         (budget-mb : :fixnum)
                                         (soft-pct : :fixnum := 80)
                                         (hard-pct : :fixnum := 92)
                                         (crit-pct : :fixnum := 98)) => :fixnum
  (if (fx<= budget-mb 0)
    0
    (let ((pct (quotient (* true-unified-mb 100) budget-mb)))
      (cond ((>= pct crit-pct) 3)
            ((>= pct hard-pct) 2)
            ((>= pct soft-pct) 1)
            (else 0)))))

(def (gov-policy-budget-mb) => :fixnum
  (using (s (memory-governor-policy-snapshot) :- memory-envelope-snapshot)
    s.budget-mb))

(def (gov-policy-pressure-code) => :fixnum
  (atomic-fxbox-ref %gov-level (memory-order acquire)))

(def (gov-policy-pressure-level) => :string
  (pressure-code->string (gov-policy-pressure-code)))

(def (gov-policy-preempt-on-hard?) => :boolean
  (using (s (memory-governor-policy-snapshot) :- memory-envelope-snapshot)
    s.preempt-hard?))

(def (gov-policy-rolling-cold-layers) => :fixnum
  (using (s (memory-governor-policy-snapshot) :- memory-envelope-snapshot)
    s.rolling-cold-layers))

(def (gov-policy-reclaimable-cold-mb) => :fixnum
  (atomic-fxbox-ref %gov-reclaim-cold (memory-order acquire)))

(def (gov-policy-set-reclaimable-cold-bytes! (bytes : :fixnum)) => :void
  (unless (memory-governor-closed?)
    (let ((rc (gov-policy-rolling-cold-layers)))
      (if (or (fx<= rc 0) (fx<= bytes 0))
        (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release))
        (atomic-fxbox-set! %gov-reclaim-cold (fxquotient bytes (* 1024 1024)) (memory-order release)))))
  (void))

(def (gov-policy-record-reclaimable-cold-bytes! (bytes : :fixnum)) => :void
  (unless (memory-governor-closed?)
    (let ((rc (gov-policy-rolling-cold-layers)))
      (if (or (fx<= rc 0) (fx<= bytes 0))
        (atomic-fxbox-set! %gov-reclaim-cold 0 (memory-order release))
        (memory-governor-atomic-max! %gov-reclaim-cold (fxquotient bytes (* 1024 1024))))))
  (void))

(def (gov-policy-admit-allowed?) => :boolean
  (let ((budget (gov-policy-budget-mb))
        (lvl    (gov-policy-pressure-code)))
    (and (not (memory-governor-closed?))
         (or (fx<= budget 0) (fx< lvl 3)))))

(def (gov-policy-record-reject!) => :void
  (atomic-fxbox-fetch-add! %gov-crit-rejects 1 (memory-order relaxed))
  (void))

(def (memory-governor-watermark-threshold-mb (budget-mb : :fixnum) (pct : :fixnum)) => :fixnum
  (if (or (fx<= budget-mb 0) (fx<= pct 0))
    0
    (quotient (+ (* budget-mb pct) 99) 100)))

(def (gov-policy-hard-headroom-mb)
  (let* ((snap   (memory-governor-policy-snapshot))
         (budget (:- (memory-envelope-snapshot-budget-mb snap) :fixnum)))
    (if (fx<= budget 0)
      #f
      (let* ((hard-t (memory-governor-watermark-threshold-mb
                       budget (:- (memory-envelope-snapshot-hard-pct snap) :fixnum)))
             (uni    (atomic-fxbox-ref %gov-unified-mb (memory-order acquire))))
        (- hard-t uni)))))

(def (memory-governor-policy-summary)
  (let* ((snap (memory-governor-policy-snapshot))
         (lvl  (gov-policy-pressure-code)))
    (list (cons 'policy-epoch        (memory-envelope-snapshot-policy-epoch snap))
          (cons 'budget-mb           (memory-envelope-snapshot-budget-mb snap))
          (cons 'soft-pct            (memory-envelope-snapshot-soft-pct snap))
          (cons 'hard-pct            (memory-envelope-snapshot-hard-pct snap))
          (cons 'crit-pct            (memory-envelope-snapshot-crit-pct snap))
          (cons 'rolling-cold-layers (memory-envelope-snapshot-rolling-cold-layers snap))
          (cons 'pressure-code       lvl)
          (cons 'thermal-cap-mw      (memory-governor-pressure->thermal-cap-mw lvl))
          (cons 'reclaimable-cold-mb (gov-policy-reclaimable-cold-mb))
          (cons 'thermal-throttles   (atomic-fxbox-ref %gov-thermal-throttles (memory-order acquire)))
          (cons 'valid-snapshot?     (memory-policy-snapshot-valid? snap))
          (cons 'closed?             (memory-governor-closed?)))))

(def default-memory-governor-telemetry-sink
  (make-still-telemetry-sink
    12
    '(policy-epoch pressure-code thermal-cap-mw reclaim-cold-mb thermal-throttles crit-rejects)))

(.def (MemoryGovernorTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'memory-governor-policy-telemetry
  implementation-name: 'atomic-snapshot-memory-governor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-memory-governor-telemetry-sink)

(defmethod/tracked (telemetry-collect (self (prototype MemoryGovernorTelemetryCollector.)))
  (qualifier policy-append)
  (let* ((snap  (memory-governor-policy-snapshot))
         (lvl   (gov-policy-pressure-code))
         (tcap  (memory-governor-pressure->thermal-cap-mw lvl))
         (rcold (gov-policy-reclaimable-cold-mb))
         (tthr  (atomic-fxbox-ref %gov-thermal-throttles (memory-order acquire)))
         (crej  (atomic-fxbox-ref %gov-crit-rejects (memory-order acquire)))
         (sink  (.@ self telemetry-sink)))
    (when (still-telemetry-sink? sink)
      (telemetry-sink-record-slot! sink 0 (memory-envelope-snapshot-policy-epoch snap))
      (telemetry-sink-record-slot! sink 1 lvl)
      (telemetry-sink-record-slot! sink 2 tcap)
      (telemetry-sink-record-slot! sink 3 rcold)
      (telemetry-sink-record-slot! sink 4 tthr)
      (telemetry-sink-record-slot! sink 5 crej))
    (list (make-metric-entry 'memory-governor-policy-epoch 1 (memory-envelope-snapshot-policy-epoch snap) 1 (memory-envelope-snapshot-policy-epoch snap))
          (make-metric-entry 'memory-governor-pressure-code 1 lvl 0 3)
          (make-metric-entry 'memory-governor-thermal-cap-mw 1 tcap +GOV-THERMAL-CRIT-MW+ +GOV-THERMAL-NORMAL-MW+)
          (make-metric-entry 'memory-governor-reclaim-cold-mb 1 rcold 0 rcold))))

(.def (MemoryGovernorEngine. self [AlgorithmEngineBase.])
  feature-name:        'memory-governor-policy
  implementation-name: 'atomic-snapshot-cas-thermal-coupled-memory-governor
  zero-ffi?:           #t
  zero-ulp-exact?:     #t)

(defmethod/tracked (engine-contract-admissible? (eng (prototype MemoryGovernorEngine.)) ctx)
  (qualifier contract-and)
  (and (not (memory-governor-closed?))
       (memory-policy-snapshot-valid? (memory-governor-policy-snapshot))))

(defmethod/tracked (engine-capabilities (eng (prototype MemoryGovernorEngine.)))
  (qualifier policy-append)
  '(atomic-immutable-policy-snapshot
    cas-monotonic-max-cold-credit
    antitone-pressure-thermal-coupling
    exact-once-memory-governor-close))

(defmethod/tracked (engine-specialize (eng (prototype MemoryGovernorEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  (let* ((lvl (gov-policy-pressure-code))
         (cap (memory-governor-pressure->thermal-cap-mw lvl)))
    (list (cons 'mode 'atomic-unified-memory-stability)
          (cons 'pressure-code lvl)
          (cons 'thermal-cap-mw cap)
          (cons 'cube-allowed? (fx>= cap 32000)))))

(defmethod/tracked (engine-specialize (eng (prototype MemoryGovernorEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-memory-and-thermal-guard)
        (cons 'pressure-code (gov-policy-pressure-code))
        (cons 'thermal-cap-mw (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code)))))

(defmethod/tracked (engine-specialize (eng (prototype MemoryGovernorEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'recurrent-core-protected-memory-envelope)
        (cons 'rolling-cold-layers (gov-policy-rolling-cold-layers))
        (cons 'thermal-cap-mw (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code)))))

(defstruct %memory-governor-policy-adapter () final: #t)

(defmethod {policy-snapshot %memory-governor-policy-adapter}
  (lambda (_self) (memory-governor-policy-snapshot)))
(defmethod {policy-epoch %memory-governor-policy-adapter}
  (lambda (_self) (memory-governor-policy-epoch)))
(defmethod {closed? %memory-governor-policy-adapter}
  (lambda (_self) (memory-governor-closed?)))
(defmethod {pressure->thermal-cap-mw %memory-governor-policy-adapter}
  (lambda (_self level) (memory-governor-pressure->thermal-cap-mw level)))
(defmethod {pressure-code->string %memory-governor-policy-adapter}
  (lambda (_self code) (pressure-code->string code)))
(defmethod {evaluate-pressure-level %memory-governor-policy-adapter}
  (lambda (_self true-unified-mb budget-mb soft-pct hard-pct crit-pct)
    (gov-policy-evaluate-pressure-level true-unified-mb budget-mb soft-pct hard-pct crit-pct)))
(defmethod {budget-mb %memory-governor-policy-adapter}
  (lambda (_self) (gov-policy-budget-mb)))
(defmethod {pressure-code %memory-governor-policy-adapter}
  (lambda (_self) (gov-policy-pressure-code)))
(defmethod {pressure-level %memory-governor-policy-adapter}
  (lambda (_self) (gov-policy-pressure-level)))
(defmethod {admit-allowed? %memory-governor-policy-adapter}
  (lambda (_self) (gov-policy-admit-allowed?)))
(defmethod {watermark-threshold-mb %memory-governor-policy-adapter}
  (lambda (_self budget-mb pct) (memory-governor-watermark-threshold-mb budget-mb pct)))
(defmethod {policy-summary %memory-governor-policy-adapter}
  (lambda (_self) (memory-governor-policy-summary)))
(defmethod {reset-policy-state! %memory-governor-policy-adapter}
  (lambda (_self) (memory-governor-reset-policy-state!)))

(def (make-memory-governor-policy-iface)
  (MemoryGovernorPolicyIface (make-%memory-governor-policy-adapter)))

(register-server-emmu-kv-memory-policy-engine! MemoryGovernorEngine.)
