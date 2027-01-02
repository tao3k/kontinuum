;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Machine Low-Memory Floor Residency Governor
;;; (`runtime/residency-guard/memory-floor-governor.ss`, `REQ-DELC-11`,
;;; `REQ-DELC-12`, `REQ-DELC-26`):
;;; Conserved 7D `Std.Lease` UMA quotas (`[primaries, aux, total-mib, weight-spine,
;;; layer-slice, delc-kv, scratch]`), anti-pinning-deadlock reserve, deterministic
;;; 4-stage reclamation ladder, RAII wave-borrow pinning, conserved
;;; live-RAM headroom debit/credit, nominal-only aux rehydration,
;;; native `:std/sync/mutex-guard` + SRFI-230 atomic closed latch,
;;; and ABBA-free two-phase physical hibernate/rehydrate/evict actuators.
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO unsafe `Any`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :clan/poo/object
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard clos-dispatch-guard-coherent?)
        (only-in "types.ss"
                 lease-decision-admitted? lease-decision-reason
                 lease-decision-handle lease-handle-held-vec)
        (only-in "objects.ss"
                 make-lease-ledger lease-ledger-acquire! lease-ledger-release!
                 lease-ledger-rehydrate! lease-ledger-conserved?
                 lease-ledger-leased-vector lease-ledger-close!)
        "residency-headroom.ss"
        "memory-floor-reclaim.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 make-memory-floor-governor-port-capability
                 register-memory-floor-governor-port-capability!))

(export MemoryFloorPolicy.
        SingleMachineFiveGigFloorPolicy.
        SingleMachineCoResidencyFloorPolicy.
        UnifiedMemoryFloorGovernorEngine.
        (struct-out floor-model-spec)
        (struct-out floor-admission-verdict)
        (struct-out memory-floor-gov)
        memory-floor-governor?
        floor-governor-closed?
        floor-governor-admit-spec
        floor-governor-admit-spec$clos-generic
        floor-governor-admit-spec-guarded
        make-memory-floor-governor
        floor-governor-update-telemetry!
        floor-governor-register-delc-slab!
        floor-governor-register-overclock-pool!
        floor-governor-register-model-actuator!
        floor-governor-model-state
        floor-governor-model-borrows
        floor-governor-acquire-wave-borrow!
        floor-governor-release-wave-borrow!
        floor-governor-admit-allowed?
        floor-governor-run-reclaim-ladder!
        floor-governor-request-aux-hibernate!
        floor-governor-admit-model!
        floor-governor-release-model!
        floor-governor-rehydrate-aux!
        floor-governor-snapshot
        floor-governor-close!
        floor-governor-install-process-default!
        floor-governor-process-default
        floor-governor-bind-aux-track!
        floor-governor-aux-track-binding
        delc-session-residency-floor-telemetry)

(def memory-floor-governor? memory-floor-gov?)

;;; =========================================================================
;;; 1. POO Low-Memory Floor Policies (Extending `PlatformHeadroomPolicy.`)
;;; =========================================================================

(.def (MemoryFloorPolicy. @ PlatformHeadroomPolicy.)
  feature-name: 'unified-memory-floor-residency-policy
  implementation-name: 'conserved-seven-dim-delc-kv-and-layer-slice-floor-policy
  policy-id: "single-machine-memory-floor-policy"
  platform-kind: 'desktop-unified
  min-os-reserve-pct: 31
  min-os-reserve-floor-mib: 8192
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 3200
  unified-memory?: #t
  memory-floor-mib: 5120
  min-working-scratch-mib: 256
  max-pin-ratio-pct: 75
  reclaim-ladder-order: '(delc-kv-condense overclock-hot-pool-shed cold-layer-slice-evict aux-hibernate))

(.def (SingleMachineFiveGigFloorPolicy. @ MemoryFloorPolicy.)
  policy-id: "single-machine-five-gib-streaming-floor"
  memory-floor-mib: 5120
  min-working-scratch-mib: 256
  default-aux-cap-mib: 2800
  max-pin-ratio-pct: 75)

(.def (SingleMachineCoResidencyFloorPolicy. @ MemoryFloorPolicy.)
  policy-id: "single-machine-dual-role-co-residency-floor"
  memory-floor-mib: 16384
  min-working-scratch-mib: 512
  default-aux-cap-mib: 3200
  max-pin-ratio-pct: 75)

;;; =========================================================================
;;; 2. Construction, Telemetry, Actuator Binding & Admission Queries
;;; =========================================================================

(def (floor-governor-admit-allowed? (gov : memory-floor-gov)) => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov
          (lambda ()
            (and (not (floor-governor-closed? gov))
                 (let ((pres (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                       (lav  (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                       (rsv  (memory-floor-gov-os-reserve-mib gov)))
                   (and (not (eq? pres 'critical))
                        (fx>= lav rsv)
                        (fx>= (%free-floor-mib gov) 0))))))
        :boolean)))

(def (make-memory-floor-governor (total-ram-mib : :fixnum)
                                 (policy SingleMachineFiveGigFloorPolicy.)
                                 memory-floor-mib: (floor-override #f)
                                 live-avail-mib: (init-avail #f))
  => memory-floor-gov
  (unless (and (fx> total-ram-mib 0) (element? PlatformHeadroomPolicyContract policy))
    (error "make-memory-floor-governor: invalid RAM or policy" total-ram-mib policy))
  (let* ((os-rsv    (.call policy .compute-os-reserve-mib policy total-ram-mib))
         (host-cap  (fx- total-ram-mib os-rsv))
         (cfg-floor (or floor-override (.@ policy memory-floor-mib)))
         (eff-floor (fxmin host-cap cfg-floor))
         (min-scr   (.@ policy min-working-scratch-mib))
         (pin-pct   (fxmax 10 (fxmin 90 (.@ policy max-pin-ratio-pct))))
         (max-pin   (fxmin (fx- eff-floor min-scr) (quotient (* eff-floor pin-pct) 100)))
         (aux-cap   (fxmin (.@ policy default-aux-cap-mib) eff-floor))
         (floor-rsv (fx- total-ram-mib eff-floor)))
    (unless (and (fx> host-cap 0)
                 (.call policy .reserve-feasible? policy total-ram-mib os-rsv)
                 (fx> eff-floor min-scr)
                 (fx> max-pin 0)
                 (= (.@ policy max-active-primaries) 1))
      (error "make-memory-floor-governor: infeasible floor or OS headroom"
             total-ram-mib os-rsv eff-floor min-scr))
    (let* ((pol-with-floor (.mix (.o headroom-floor-vec: (list 0 0 floor-rsv 0 0 0 0)
                                     os-reserve-mib: os-rsv
                                     default-aux-cap-mib: aux-cap
                                     max-primaries: 1)
                                 policy))
           (lg     (make-lease-ledger
                     (list 1 (.@ policy max-active-aux) total-ram-mib
                           eff-floor eff-floor eff-floor eff-floor)
                     pol-with-floor #f 'memory-floor-governor))
           (avail0 (if (and (exact-integer? init-avail) (>= init-avail 0)) init-avail total-ram-mib))
           (pct0   (quotient (* avail0 100) (fxmax 1 total-ram-mib)))
           (pres0  (classify-os-pressure-from-avail-pct pct0)))
      (make-memory-floor-gov
        (make-completion-fifo-gate 'memory-floor-governor) policy
        total-ram-mib os-rsv eff-floor min-scr max-pin aux-cap
        lg (make-hash-table-eq) (make-hash-table-eq) (make-hash-table-eq)
        (make-atomic-fxbox avail0) (make-atomic-box pres0) (make-atomic-fxbox 0)
        (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
        (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
        (make-atomic-fxbox 0) (make-atomic-fxbox 0)))))

(def (floor-governor-update-telemetry! (gov : memory-floor-gov)
                                            (live-avail-mib : :fixnum)
                                            (pressure-override #f))
  => :symbol
  (if (floor-governor-closed? gov)
    'critical
    (:- (%with-floor-lock gov
          (lambda ()
            (if (floor-governor-closed? gov)
              'critical
              (let* ((clamped (fxmax 0 (fxmin (memory-floor-gov-total-ram-mib gov) live-avail-mib)))
                     (pct     (quotient (* clamped 100) (fxmax 1 (memory-floor-gov-total-ram-mib gov))))
                     (lvl     (if (memq pressure-override '(nominal warn critical))
                                pressure-override
                                (classify-os-pressure-from-avail-pct pct))))
                (atomic-fxbox-set! (memory-floor-gov-live-avail-box gov) clamped (memory-order release))
                (atomic-box-set! (memory-floor-gov-pressure-box gov) lvl (memory-order release))
                lvl))))
        :symbol)))

(def (floor-governor-register-model-actuator! (gov : memory-floor-gov)
                                              (model-id : :symbol)
                                              hibernate-fn: (hfn #f)
                                              rehydrate-fn: (rfn #f)
                                              evict-slices-fn: (efn #f))
  => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov
          (lambda ()
            (let ((ent (and (not (floor-governor-closed? gov))
                            (hash-get (memory-floor-gov-models-tbl gov) model-id))))
              (if (not ent)
                #f
                (begin
                  (set! (%model-entry-hibernate-fn ent) (and (procedure? hfn) hfn))
                  (set! (%model-entry-rehydrate-fn ent) (and (procedure? rfn) rfn))
                  (set! (%model-entry-evict-slices-fn ent) (and (procedure? efn) efn))
                  #t)))))
        :boolean)))

(def (floor-governor-model-state (gov : memory-floor-gov) (model-id : :symbol)) => :symbol
  (if (floor-governor-closed? gov)
    'closed
    (:- (%with-floor-lock gov
          (lambda ()
            (let ((ent (hash-get (memory-floor-gov-models-tbl gov) model-id)))
              (if ent (%model-entry-state ent) 'unmounted))))
        :symbol)))

(def (floor-governor-model-borrows (gov : memory-floor-gov) (model-id : :symbol)) => :fixnum
  (if (floor-governor-closed? gov)
    0
    (:- (%with-floor-lock gov
          (lambda ()
            (let ((ent (hash-get (memory-floor-gov-models-tbl gov) model-id)))
              (if ent (%model-entry-in-flight-borrows ent) 0))))
        :fixnum)))

;;; =========================================================================
;;; 3. DELC-GraphKV Slabs, Overclock Pools & RAII Wave-Borrow Pinning
;;; =========================================================================

(def (floor-governor-register-delc-slab! (gov : memory-floor-gov)
                                         (slab-id : :symbol)
                                         (tier : :symbol)
                                         (resident-mib : :fixnum)
                                         (pinned-spine? : :boolean := #f)
                                         (active-epoch? : :boolean := #f))
  => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov
          (lambda ()
            (let* ((slabs (memory-floor-gov-slabs-tbl gov))
                   (cur-p (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
                   (max-p (memory-floor-gov-max-pinned-mib gov)))
              (cond
                ((or (floor-governor-closed? gov)
                     (hash-key? slabs slab-id)
                     (not (memq tier '(liquid crystalline symbolic)))
                     (fx<= resident-mib 0)
                     (and pinned-spine? (fx> (fx+ cur-p resident-mib) max-p)))
                 #f)
                (else
                 (let* ((live-av (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                        (os-rsv  (memory-floor-gov-os-reserve-mib gov))
                        (pres    (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                        (req     (list 0 0 resident-mib 0 0 resident-mib 0)))
                   (if (not (available-ram-admit? resident-mib live-av os-rsv pres))
                     #f
                     (let ((dec (lease-ledger-acquire! (memory-floor-gov-ledger gov)
                                                       slab-id req #f (%floor-ctx gov 'delc-kv))))
                       (if (not (lease-decision-admitted? dec))
                         #f
                         (let ((crys-mib (if (eq? tier 'liquid) (fxmax 1 (fxquotient resident-mib 4)) resident-mib)))
                           (hash-put! slabs slab-id
                             (make-%delc-slab-entry slab-id tier resident-mib crys-mib
                                                    pinned-spine? active-epoch? 0
                                                    (lease-decision-handle dec)))
                           (%debit-live-avail-locked! gov resident-mib)
                           (when pinned-spine?
                             (atomic-fxbox-set! (memory-floor-gov-pinned-mib-box gov) (fx+ cur-p resident-mib) (memory-order release)))
                           #t))))))))))
        :boolean)))

(def (floor-governor-register-overclock-pool! (gov : memory-floor-gov)
                                              (pool-id : :symbol)
                                              (resident-mib : :fixnum)
                                              (c4-rank : :fixnum := 128))
  => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov
          (lambda ()
            (let ((ocs     (memory-floor-gov-oc-tbl gov))
                  (live-av (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                  (os-rsv  (memory-floor-gov-os-reserve-mib gov))
                  (pres    (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire))))
              (if (or (floor-governor-closed? gov)
                      (hash-key? ocs pool-id) (fx<= resident-mib 0)
                      (not (available-ram-admit? resident-mib live-av os-rsv pres)))
                #f
                (let* ((req (list 0 0 resident-mib 0 resident-mib 0 0))
                       (dec (lease-ledger-acquire! (memory-floor-gov-ledger gov)
                                                   pool-id req #f (%floor-ctx gov 'layer-slice))))
                  (if (not (lease-decision-admitted? dec))
                    #f
                    (begin
                      (hash-put! ocs pool-id
                        (make-%overclock-entry pool-id resident-mib c4-rank 0 (lease-decision-handle dec)))
                      (%debit-live-avail-locked! gov resident-mib)
                      #t)))))))
        :boolean)))

(def (%floor-update-borrow-locked! (gov : memory-floor-gov) (kind : :symbol)
                                   (tid : :symbol) (delta : :fixnum)) => :boolean
  (let ((ac? (fx> delta 0)))
    (if (and ac? (floor-governor-closed? gov))
      #f
      (case kind
        ((model)
         (let ((ent (hash-get (memory-floor-gov-models-tbl gov) tid)))
           (and ent
                (if ac? (eq? (%model-entry-state ent) 'active) (fx> (%model-entry-in-flight-borrows ent) 0))
                (begin (set! (%model-entry-in-flight-borrows ent) (fx+ (%model-entry-in-flight-borrows ent) delta)) #t))))
        ((delc-slab)
         (let ((ent (hash-get (memory-floor-gov-slabs-tbl gov) tid)))
           (and ent
                (if ac? (not (eq? (%delc-slab-entry-tier ent) 'symbolic)) (fx> (%delc-slab-entry-in-flight-borrows ent) 0))
                (begin (set! (%delc-slab-entry-in-flight-borrows ent) (fx+ (%delc-slab-entry-in-flight-borrows ent) delta)) #t))))
        ((overclock)
         (let ((ent (hash-get (memory-floor-gov-oc-tbl gov) tid)))
           (and ent
                (if ac? (fx> (%overclock-entry-resident-mib ent) 0) (fx> (%overclock-entry-in-flight-borrows ent) 0))
                (begin (set! (%overclock-entry-in-flight-borrows ent) (fx+ (%overclock-entry-in-flight-borrows ent) delta)) #t))))
        (else #f)))))

(def (floor-governor-acquire-wave-borrow! (gov : memory-floor-gov)
                                          (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov (lambda () (%floor-update-borrow-locked! gov target-kind target-id 1)))
        :boolean)))

(def (floor-governor-release-wave-borrow! (gov : memory-floor-gov)
                                          (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (:- (%with-floor-lock gov (lambda () (%floor-update-borrow-locked! gov target-kind target-id -1)))
      :boolean))

(def (floor-governor-run-reclaim-ladder! (gov : memory-floor-gov)
                                         (deficit-mib : :fixnum)
                                         (allow-aux-hibernate? : :boolean := #f))
  (%run-reclaim-ladder! gov deficit-mib allow-aux-hibernate? 0))

(def (floor-governor-request-aux-hibernate! (gov : memory-floor-gov) (model-id : :symbol)) => :boolean
  (if (floor-governor-closed? gov)
    #f
    (let-values (((f1 _e1 pend)
                  (%with-floor-lock gov
                    (lambda ()
                      (if (floor-governor-closed? gov)
                        (values 0 '() '())
                        (let-values (((f e p) (%prepare-stage4-aux-hibernate-locked! gov 1 model-id)))
                          (%credit-live-avail-locked! gov f)
                          (values f e p)))))))
      (let-values (((f2 _e2) (%finish-pending-aux-hibernates! gov pend)))
        (fx> (fx+ f1 f2) 0)))))

;;; =========================================================================
;;; 4. Safe Single-Machine Low-Memory & Co-Residency Admission Gate
;;; =========================================================================

(.def (UnifiedMemoryFloorGovernorEngine. @ [])
  feature-name: 'unified-memory-floor-residency-governor
  implementation-name: 'conserved-seven-dim-four-stage-reclaim-floor-governor
  zero-ffi?: #t)

(.defgeneric floor-governor-admit-spec (engine gov spec))

(def (%deny-verdict! gov mid smib rec-mib trace reason (coresid? #f))
  (%inc-box! (memory-floor-gov-admit-deny-box gov))
  (when coresid? (%inc-box! (memory-floor-gov-coresidency-block-box gov)))
  (make-floor-admission-verdict #f reason mid smib rec-mib (%free-floor-mib gov) trace))

(def (%floor-governor-admit-spec-core gov spec)
  (using (s spec :- floor-model-spec)
    (let* ((mid s.model-id) (role s.role)
           (sp-mib s.weight-spine-mib) (sl-mib s.layer-slice-mib) (sc-mib s.scratch-mib)
           (smib (fx+ sp-mib (fx+ sl-mib sc-mib))))
      (let-values (((early-verdict need-f need-p)
                    (%with-floor-lock gov
                      (lambda ()
                        (let* ((eff-fl (memory-floor-gov-effective-floor-mib gov))
                               (pres   (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                               (cur-p  (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
                               (max-p  (memory-floor-gov-max-pinned-mib gov))
                               (mdls   (memory-floor-gov-models-tbl gov))
                               (ecnt   (hash-length mdls)))
                          (cond
                            ((floor-governor-closed? gov)
                             (values (%deny-verdict! gov mid smib 0 '() 'governor-closed) 0 0))
                            ((or (not (memq role '(primary aux-decision)))
                                 (fx< sp-mib 0) (fx< sl-mib 0) (fx< sc-mib 0) (fx<= smib 0))
                             (values (%deny-verdict! gov mid smib 0 '() 'invalid-model-spec) 0 0))
                            ((hash-key? mdls mid)
                             (values (%deny-verdict! gov mid smib 0 '() 'duplicate-model-id) 0 0))
                            ((eq? pres 'critical)
                             (values (%deny-verdict! gov mid smib 0 '() 'os-pressure-critical-circuit-open (fx> ecnt 0)) 0 0))
                            ((and (eq? role 'aux-decision) (eq? pres 'warn))
                             (values (%deny-verdict! gov mid smib 0 '() 'os-pressure-warn-deny-aux (fx> ecnt 0)) 0 0))
                            ((and (eq? role 'aux-decision) (fx> smib (memory-floor-gov-aux-cap-mib gov)))
                             (values (%deny-verdict! gov mid smib 0 '() 'aux-cap-exceeded (fx> ecnt 0)) 0 0))
                            ((fx> smib eff-fl)
                             (values (%deny-verdict! gov mid smib 0 '() 'exceeds-hard-memory-floor (fx> ecnt 0)) 0 0))
                            (else
                             (values #f
                                     (fxmax 0 (fx- smib (%free-floor-mib gov)))
                                     (fxmax 0 (fx- (fx+ cur-p sp-mib) max-p))))))))))
        (if early-verdict
          early-verdict
          (let-values (((rec-mib rtrace)
                        (if (or (fx> need-f 0) (fx> need-p 0))
                          (%run-reclaim-ladder! gov need-f (eq? role 'primary) need-p)
                          (values 0 '()))))
            (%with-floor-lock gov
              (lambda ()
                (let* ((pres (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                       (os-rsv (memory-floor-gov-os-reserve-mib gov))
                       (max-pin (memory-floor-gov-max-pinned-mib gov))
                       (pin-after (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
                       (free-after (%free-floor-mib gov))
                       (lav-after (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                       (mdls (memory-floor-gov-models-tbl gov))
                       (ecnt (hash-length mdls)))
                  (cond
                    ((floor-governor-closed? gov)
                     (%deny-verdict! gov mid smib rec-mib rtrace 'governor-closed (fx> ecnt 0)))
                    ((hash-key? mdls mid)
                     (%deny-verdict! gov mid smib rec-mib rtrace 'duplicate-model-id (fx> ecnt 0)))
                    ((eq? pres 'critical)
                     (%deny-verdict! gov mid smib rec-mib rtrace 'os-pressure-critical-circuit-open (fx> ecnt 0)))
                    ((and (eq? role 'aux-decision) (eq? pres 'warn))
                     (%deny-verdict! gov mid smib rec-mib rtrace 'os-pressure-warn-deny-aux (fx> ecnt 0)))
                    ((fx> (fx+ pin-after sp-mib) max-pin)
                     (%deny-verdict! gov mid smib rec-mib rtrace 'pinning-deadlock-reserve-breached (fx> ecnt 0)))
                    ((fx> smib free-after)
                     (%deny-verdict! gov mid smib rec-mib rtrace 'memory-floor-exceeded-after-reclaim (fx> ecnt 0)))
                    ((not (available-ram-admit? smib lav-after os-rsv pres))
                     (%deny-verdict! gov mid smib rec-mib rtrace 'live-ram-headroom-breached (fx> ecnt 0)))
                    (else
                     (let* ((lg (memory-floor-gov-ledger gov))
                            (p-slot (if (eq? role 'primary) 1 0))
                            (a-slot (if (eq? role 'aux-decision) 1 0))
                            (base-mib (fx+ sp-mib sc-mib))
                            (req-base (list p-slot a-slot base-mib sp-mib 0 0 sc-mib))
                            (ctx-base (list (cons 'pressure-level pres) (cons 'live-avail-mib lav-after)))
                            (dec-base (lease-ledger-acquire! lg mid req-base #f ctx-base)))
                       (if (not (lease-decision-admitted? dec-base))
                         (%deny-verdict! gov mid smib rec-mib rtrace (lease-decision-reason dec-base) (fx> ecnt 0))
                         (let* ((bh (lease-decision-handle dec-base))
                                (dec-sl (if (fx> sl-mib 0)
                                          (lease-ledger-acquire!
                                            lg (string->symbol (string-append (symbol->string mid) ":slices"))
                                            (list 0 0 sl-mib 0 sl-mib 0 0) #f
                                            (list (cons 'residency-kind 'layer-slice)
                                                  (cons 'pressure-level pres)
                                                  (cons 'live-avail-mib (fxmax 0 (fx- lav-after base-mib)))))
                                          #f)))
                           (if (and dec-sl (not (lease-decision-admitted? dec-sl)))
                             (begin
                               (lease-ledger-release! lg bh)
                               (%deny-verdict! gov mid smib rec-mib rtrace (lease-decision-reason dec-sl) (fx> ecnt 0)))
                             (begin
                               (hash-put! mdls mid
                                 (make-%model-entry mid role sp-mib sl-mib sc-mib s.full-disk-mib 'active 0
                                                    bh (and dec-sl (lease-decision-handle dec-sl)) #f #f #f))
                               (%debit-live-avail-locked! gov smib)
                               (atomic-fxbox-set! (memory-floor-gov-pinned-mib-box gov) (fx+ pin-after sp-mib) (memory-order release))
                               (%inc-box! (memory-floor-gov-admit-ok-box gov))
                               (make-floor-admission-verdict
                                 #t 'admitted mid smib rec-mib (%free-floor-mib gov) rtrace)))))))))))))))))

(defmethod/tracked (floor-governor-admit-spec
                     (_eng (prototype UnifiedMemoryFloorGovernorEngine.))
                     gov
                     spec)
  (%floor-governor-admit-spec-core gov spec))

(def %floor-governor-admit-spec-guard
  (make-clos-dual-channel-guard 'floor-governor-admit-spec floor-governor-admit-spec$clos-generic))

(def (floor-governor-admit-spec-guarded eng gov spec)
  (if (and (eq? eng UnifiedMemoryFloorGovernorEngine.)
           (clos-dispatch-guard-coherent? %floor-governor-admit-spec-guard))
    (%floor-governor-admit-spec-core gov spec)
    (floor-governor-admit-spec eng gov spec)))

(def (floor-governor-admit-model! (gov : memory-floor-gov) (spec : floor-model-spec))
  => floor-admission-verdict
  (floor-governor-admit-spec-guarded UnifiedMemoryFloorGovernorEngine. gov spec))

(def (floor-governor-release-model! (gov : memory-floor-gov) (model-id : :symbol)) => :boolean
  (if (floor-governor-closed? gov)
    #f
    (:- (%with-floor-lock gov
          (lambda ()
            (let* ((lg   (memory-floor-gov-ledger gov))
                   (mdls (memory-floor-gov-models-tbl gov))
                   (ent  (hash-get mdls model-id)))
              (if (or (not ent)
                      (fx> (%model-entry-in-flight-borrows ent) 0)
                      (not (memq (%model-entry-state ent) '(active hibernated))))
                #f
                (using (e ent :- %model-entry)
                  (let ((was-active? (eq? e.state 'active))
                        (rel-mib (fx+ (s64vector-ref (lease-handle-held-vec e.base-handle) 2)
                                      (if e.slice-handle e.layer-slice-mib 0))))
                    (when e.slice-handle
                      (lease-ledger-release! lg e.slice-handle)
                      (set! (%model-entry-slice-handle ent) #f))
                    (let ((rel? (lease-ledger-release! lg e.base-handle)))
                      (when rel?
                        (hash-remove! mdls model-id)
                        (%credit-live-avail-locked! gov rel-mib)
                        (when was-active?
                          (let ((pb (memory-floor-gov-pinned-mib-box gov)))
                            (atomic-fxbox-update! pb (lambda (cur) (fxmax 0 (fx- cur e.weight-spine-mib)))))))
                      rel?)))))))
        :boolean)))

;; ABBA-free two-phase nominal-only aux rehydration.
(def (floor-governor-rehydrate-aux! (gov : memory-floor-gov) (model-id : :symbol)) => :boolean
  (if (floor-governor-closed? gov)
    #f
    (let-values (((status ent rfn hfn)
                  (%with-floor-lock gov
                    (lambda ()
                      (let* ((ent  (and (not (floor-governor-closed? gov))
                                        (hash-get (memory-floor-gov-models-tbl gov) model-id)))
                             (pres (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire))))
                        (if (not (and ent (eq? pres 'nominal)
                                      (eq? (%model-entry-role ent) 'aux-decision)
                                      (eq? (%model-entry-state ent) 'hibernated)))
                          (values 'deny #f #f #f)
                          (using (e ent :- %model-entry)
                            (let* ((cur-pin  (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
                                   (max-pin  (memory-floor-gov-max-pinned-mib gov))
                                   (lav      (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                                   (os-rsv   (memory-floor-gov-os-reserve-mib gov))
                                   (rehy-mib (fx+ e.weight-spine-mib e.scratch-mib)))
                              (cond
                                ((or (fx> (fx+ cur-pin e.weight-spine-mib) max-pin)
                                     (fx> rehy-mib (%free-floor-mib gov))
                                     (not (available-ram-admit? rehy-mib lav os-rsv pres)))
                                 (values 'deny #f #f #f))
                                ((procedure? e.rehydrate-fn)
                                 (set! (%model-entry-state ent) 'rehydrating)
                                 (values 'run-actuator ent e.rehydrate-fn e.hibernate-fn))
                                (else
                                 (let ((ok? (lease-ledger-rehydrate! (memory-floor-gov-ledger gov)
                                                                     e.base-handle (%floor-ctx gov))))
                                   (when ok?
                                     (set! (%model-entry-state ent) 'active)
                                     (%debit-live-avail-locked! gov rehy-mib)
                                     (atomic-fxbox-set! (memory-floor-gov-pinned-mib-box gov)
                                                        (fx+ cur-pin e.weight-spine-mib) (memory-order release)))
                                   (values (if ok? 'ok 'deny) #f #f #f))))))))))))
      (case status
        ((ok) #t)
        ((deny) #f)
        ((run-actuator)
         (let* ((mounted? (and (with-catch
                                 (lambda (e)
                                   (display "[memory-floor-governor] rehydrate actuator failed: " (host-console-error-port))
                                   (display-exception e (host-console-error-port))
                                   #f)
                                 rfn)
                               #t))
                (res
                 (%with-floor-lock gov
                   (lambda ()
                     (if (not (and mounted? (not (floor-governor-closed? gov))
                                   (eq? (%model-entry-state ent) 'rehydrating)))
                       (begin
                         (when (eq? (%model-entry-state ent) 'rehydrating)
                           (set! (%model-entry-state ent) 'hibernated))
                         (%inc-box! (memory-floor-gov-actuator-fail-box gov))
                         (if mounted? 'rollback-phys 'fail))
                       (using (e ent :- %model-entry)
                         (let* ((pres (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                                (cur-pin (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
                                (max-pin (memory-floor-gov-max-pinned-mib gov))
                                (lav (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
                                (os-rsv (memory-floor-gov-os-reserve-mib gov))
                                (rehy-mib (fx+ e.weight-spine-mib e.scratch-mib)))
                           (if (and (eq? pres 'nominal)
                                    (fx<= (fx+ cur-pin e.weight-spine-mib) max-pin)
                                    (fx<= rehy-mib (%free-floor-mib gov))
                                    (available-ram-admit? rehy-mib lav os-rsv pres)
                                    (lease-ledger-rehydrate! (memory-floor-gov-ledger gov)
                                                             e.base-handle (%floor-ctx gov)))
                             (begin
                               (set! (%model-entry-state ent) 'active)
                               (%debit-live-avail-locked! gov rehy-mib)
                               (atomic-fxbox-set! (memory-floor-gov-pinned-mib-box gov)
                                                  (fx+ cur-pin e.weight-spine-mib) (memory-order release))
                               'ok)
                             (begin
                               (set! (%model-entry-state ent) 'hibernated)
                               (%inc-box! (memory-floor-gov-actuator-fail-box gov))
                               'rollback-phys)))))))))
           (when (and (eq? res 'rollback-phys) (procedure? hfn))
             (with-catch
               (lambda (e)
                 (display (string-append "[memory-floor-governor] rollback hibernate fault: "
                                         (error-message e) "\n")
                          (host-console-error-port)))
               hfn))
           (eq? res 'ok)))
        (else #f)))))

(def (floor-governor-snapshot (gov : memory-floor-gov))
  (%with-floor-lock gov
    (lambda ()
      (let* ((lg (memory-floor-gov-ledger gov))
             (lv (lease-ledger-leased-vector lg))
             (res-tot (s64vector-ref lv 2))
             (eff-fl  (memory-floor-gov-effective-floor-mib gov)))
        (hash ("closed"                          (floor-governor-closed? gov))
              ("total_ram_mib"                   (memory-floor-gov-total-ram-mib gov))
              ("os_reserve_mib"                  (memory-floor-gov-os-reserve-mib gov))
              ("effective_floor_mib"             eff-fl)
              ("min_working_scratch_mib"         (memory-floor-gov-min-working-scratch-mib gov))
              ("max_pinned_mib"                  (memory-floor-gov-max-pinned-mib gov))
              ("active_primaries"                (s64vector-ref lv 0))
              ("active_aux"                      (s64vector-ref lv 1))
              ("resident_total_mib"              res-tot)
              ("weight_spine_mib"                (s64vector-ref lv 3))
              ("layer_slice_mib"                 (s64vector-ref lv 4))
              ("delc_kv_mib"                     (s64vector-ref lv 5))
              ("scratch_mib"                     (s64vector-ref lv 6))
              ("pinned_mib"                      (atomic-fxbox-ref (memory-floor-gov-pinned-mib-box gov) (memory-order acquire)))
              ("headroom_mib"                    (fxmax 0 (fx- eff-fl res-tot)))
              ("live_avail_mib"                  (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire)))
              ("pressure_level"                  (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
              ("conserved"                       (lease-ledger-conserved? lg))
              ("reclaim_kv_condensed_mib"        (atomic-fxbox-ref (memory-floor-gov-reclaim-kv-box gov) (memory-order acquire)))
              ("reclaim_overclock_shed_mib"      (atomic-fxbox-ref (memory-floor-gov-reclaim-oc-box gov) (memory-order acquire)))
              ("reclaim_layer_slice_evicted_mib" (atomic-fxbox-ref (memory-floor-gov-reclaim-slice-box gov) (memory-order acquire)))
              ("reclaim_aux_hibernated_mib"      (atomic-fxbox-ref (memory-floor-gov-reclaim-aux-box gov) (memory-order acquire)))
              ("admissions_ok"                   (atomic-fxbox-ref (memory-floor-gov-admit-ok-box gov) (memory-order acquire)))
              ("admissions_denied"               (atomic-fxbox-ref (memory-floor-gov-admit-deny-box gov) (memory-order acquire)))
              ("co_residency_blocks"             (atomic-fxbox-ref (memory-floor-gov-coresidency-block-box gov) (memory-order acquire)))
              ("actuator_failures"               (atomic-fxbox-ref (memory-floor-gov-actuator-fail-box gov) (memory-order acquire))))))))

(def (floor-governor-close! (gov : memory-floor-gov)) => :fixnum
  (let ((prev (atomic-fxbox-compare-and-swap! (memory-floor-gov-closed-box gov) 0 1 'acquire-release)))
    (if (not (fx= prev 0))
      0
      (:- (%with-floor-lock gov
            (lambda ()
              (let ((n (lease-ledger-close! (memory-floor-gov-ledger gov))))
                (hash-clear! (memory-floor-gov-models-tbl gov))
                (hash-clear! (memory-floor-gov-slabs-tbl gov))
                (hash-clear! (memory-floor-gov-oc-tbl gov))
                (atomic-fxbox-set! (memory-floor-gov-pinned-mib-box gov) 0 (memory-order release))
                n)))
          :fixnum))))

;;; =========================================================================
;;; 5. Process-Wide Single-Authority Bindings (Zero Circular Dependencies)
;;; =========================================================================

(def %active-floor-gov-box (make-atomic-box #f))
(def %aux-track-binding-box (make-atomic-box #f))
;; Scale-invariant neutral fallback governor derived from `SingleMachineFiveGigFloorPolicy.`
;; (zero desktop-32GB magic constants).
(def %fallback-session-floor-gov
  (let* ((pol   SingleMachineFiveGigFloorPolicy.)
         (floor (:- (.@ pol memory-floor-mib) :fixnum))
         (host  (fx* floor 2)))
    (make-memory-floor-governor host pol live-avail-mib: floor)))

(def (floor-governor-install-process-default! fg) => :boolean
  (cond
    ((not fg) (atomic-box-set! %active-floor-gov-box #f 'release) #t)
    ((memory-floor-gov? fg) (atomic-box-set! %active-floor-gov-box fg 'release) #t)
    (else #f)))

(def (floor-governor-process-default)
  (atomic-box-ref %active-floor-gov-box 'acquire))

(def (floor-governor-bind-aux-track! fg (model-id : :symbol := 'aux-decision)) => :void
  (atomic-box-set! %aux-track-binding-box (if (memory-floor-gov? fg) (cons fg model-id) #f) 'release)
  (void))

(def (floor-governor-aux-track-binding)
  (atomic-box-ref %aux-track-binding-box 'acquire))

(def (delc-session-residency-floor-telemetry)
  (let* ((fg   (or (floor-governor-process-default) %fallback-session-floor-gov))
         (snap (floor-governor-snapshot fg)))
    (list (cons 'effective-floor-mib (hash-get snap "effective_floor_mib"))
          (cons 'conserved?          (hash-get snap "conserved"))
          (cons 'pressure            (hash-get snap "pressure_level"))
          (cons 'live-bound?         (if (floor-governor-process-default) #t #f)))))

(register-memory-floor-governor-port-capability!
  (make-memory-floor-governor-port-capability
    'native-memory-floor-governor-port
    memory-floor-gov?
    memory-floor-gov-effective-floor-mib
    floor-model-spec?
    floor-model-spec-model-id
    floor-admission-verdict-admitted?
    floor-admission-verdict-reason
    floor-governor-admit-model!
    floor-governor-release-model!
    (lambda (gov mid hfn rfn efn)
      (floor-governor-register-model-actuator! gov mid hibernate-fn: hfn rehydrate-fn: rfn evict-slices-fn: efn))
    floor-governor-install-process-default!
    (lambda (fg mid) (floor-governor-bind-aux-track! fg mid))
    floor-governor-aux-track-binding
    floor-governor-acquire-wave-borrow!
    floor-governor-release-wave-borrow!
    floor-governor-close!))
