;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Machine Low-Memory Floor Residency Governor
;;; (`runtime/residency-guard/memory-floor-governor.ss`, `REQ-DELC-11`, `REQ-DELC-12`):
;;; Conserved 7D `Std.Lease` UMA quotas (`[primaries, aux, total-mib, weight-spine,
;;; layer-slice, delc-kv, scratch]`), anti-pinning-deadlock reserve, deterministic
;;; 4-stage reclamation ladder, RAII wave-borrow pinning (`RT-15`), conserved
;;; live-RAM headroom debit/credit (`RT-16`), and nominal-only aux rehydration (`RT-17`).
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO unsafe `Any`.

(import :clan/poo/object
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/lease/types
                 lease-decision-admitted? lease-decision-reason
                 lease-decision-handle lease-handle-held-vec)
        (only-in :tao3k/kontinuum/std/lease/objects
                 make-lease-ledger lease-ledger-acquire! lease-ledger-release!
                 lease-ledger-hibernate! lease-ledger-rehydrate!
                 lease-ledger-conserved? lease-ledger-leased-vector lease-ledger-close!)
        "objects.ss")

(export MemoryFloorPolicy.
        SingleMachineFiveGigFloorPolicy.
        SingleMachineCoResidencyFloorPolicy.
        UnifiedMemoryFloorGovernorEngine.
        (struct-out floor-model-spec)
        (struct-out floor-admission-verdict)
        (struct-out memory-floor-gov)
        memory-floor-governor?
        floor-governor-admit-spec
        make-memory-floor-governor
        floor-governor-update-live-telemetry!
        floor-governor-register-delc-slab!
        floor-governor-register-overclock-pool!
        floor-governor-acquire-wave-borrow!
        floor-governor-release-wave-borrow!
        floor-governor-admit-allowed?
        floor-governor-run-reclaim-ladder!
        floor-governor-admit-model!
        floor-governor-release-model!
        floor-governor-rehydrate-aux!
        floor-governor-snapshot
        floor-governor-close!
        delc-session-residency-floor-telemetry)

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
;;; 2. Sealed Value Records (`final: #t`, Zero `Any`)
;;; =========================================================================

;; Streaming residency specification for a single model/role candidate.
;; Separates `full-disk-mib` (e.g., 20 GiB GGUF on SSD) from the actual
;; streaming physical UMA footprint `weight-spine-mib + layer-slice-mib + scratch-mib`.
(defstruct floor-model-spec
  ((model-id          : :symbol)
   (role              : :symbol)   ;; 'primary | 'aux-decision
   (weight-spine-mib  : :fixnum)   ;; pinned embed + lm_head + hot/looped core
   (layer-slice-mib   : :fixnum)   ;; evictable rolling cold-layer window
   (scratch-mib       : :fixnum)   ;; working activation / KV frontier scratch
   (full-disk-mib     : :fixnum))  ;; total on-disk checkpoint size (telemetry only)
  id: tao3k/kontinuum#floor-model-spec
  transparent: #t
  final: #t)

(defstruct floor-admission-verdict
  ((admitted?           : :boolean)
   (reason              : :symbol)
   (model-id            : :symbol)
   (streaming-mib       : :fixnum)
   (reclaimed-mib       : :fixnum)
   (remaining-floor-mib : :fixnum)
   (reclaim-trace       : :list))
  id: tao3k/kontinuum#floor-admission-verdict
  transparent: #t
  final: #t)

(defstruct %model-entry
  ((model-id         : :symbol)
   (role             : :symbol)
   (weight-spine-mib : :fixnum)
   (layer-slice-mib  : :fixnum)
   (scratch-mib      : :fixnum)
   (full-disk-mib    : :fixnum)
   (hibernated?      : :boolean)
   (in-flight-borrows : :fixnum)
   base-handle
   slice-handle)
  final: #t)

(defstruct %delc-slab-entry
  ((slab-id          : :symbol)
   (tier             : :symbol)   ;; 'liquid | 'crystalline | 'symbolic
   (resident-mib     : :fixnum)
   (crystalline-mib  : :fixnum)
   (pinned-spine?    : :boolean)
   (active-epoch?    : :boolean)
   (in-flight-borrows : :fixnum)
   lease-handle)
  final: #t)

(defstruct %overclock-entry
  ((pool-id          : :symbol)
   (resident-mib     : :fixnum)
   (c4-rank          : :fixnum)
   (in-flight-borrows : :fixnum)
   lease-handle)
  final: #t)

(defstruct memory-floor-gov
  (mu
   policy
   (total-ram-mib          : :fixnum)
   (os-reserve-mib         : :fixnum)
   (effective-floor-mib    : :fixnum)
   (min-working-scratch-mib : :fixnum)
   (max-pinned-mib         : :fixnum)
   (aux-cap-mib            : :fixnum)
   ledger
   models-tbl
   slabs-tbl
   oc-tbl
   (live-avail-box         : :box)
   (pressure-box           : :box)
   (pinned-mib-box         : :box)
   (reclaim-kv-box         : :box)
   (reclaim-oc-box         : :box)
   (reclaim-slice-box      : :box)
   (reclaim-aux-box        : :box)
   (admit-ok-box           : :box)
   (admit-deny-box         : :box)
   (coresidency-block-box  : :box))
  final: #t)

(def memory-floor-governor? memory-floor-gov?)

(def (%with-floor-lock (gov : memory-floor-gov) thunk)
  (let ((m (memory-floor-gov-mu gov)))
    (mutex-lock! m)
    (unwind-protect (thunk) (mutex-unlock! m))))

(def (%floor-ctx gov (res-kind #f))
  (let ((base (list (cons 'pressure-level (unbox (memory-floor-gov-pressure-box gov)))
                    (cons 'live-avail-mib (unbox (memory-floor-gov-live-avail-box gov))))))
    (if res-kind (cons (cons 'residency-kind res-kind) base) base)))

(def (%resident-total-mib (gov : memory-floor-gov)) => :fixnum
  (s64vector-ref (lease-ledger-leased-vector (memory-floor-gov-ledger gov)) 2))

(def (%free-floor-mib (gov : memory-floor-gov)) => :fixnum
  (fxmax 0 (fx- (memory-floor-gov-effective-floor-mib gov)
                (%resident-total-mib gov))))

;; RT-16: Conserved live-available RAM headroom debit/credit under lock so
;; consecutive admissions between OS telemetry polls NEVER double-spend OS headroom.
(def (%debit-live-avail-locked! (gov : memory-floor-gov) (delta-mib : :fixnum))
  (when (fx> delta-mib 0)
    (let ((b (memory-floor-gov-live-avail-box gov)))
      (set-box! b (fxmax 0 (fx- (unbox b) delta-mib))))))

(def (%credit-live-avail-locked! (gov : memory-floor-gov) (delta-mib : :fixnum))
  (when (fx> delta-mib 0)
    (let ((b (memory-floor-gov-live-avail-box gov)))
      (set-box! b (fxmin (memory-floor-gov-total-ram-mib gov) (fx+ (unbox b) delta-mib))))))

(def (floor-governor-admit-allowed? (gov : memory-floor-gov)) => :boolean
  (%with-floor-lock gov
    (lambda ()
      (let ((pres (unbox (memory-floor-gov-pressure-box gov)))
            (lav  (unbox (memory-floor-gov-live-avail-box gov)))
            (rsv  (memory-floor-gov-os-reserve-mib gov)))
        (and (not (eq? pres 'critical))
             (fx>= lav rsv)
             (fx>= (%free-floor-mib gov) 0))))))

;;; =========================================================================
;;; 3. Construction & Live OS Pressure / Available-RAM Updates
;;; =========================================================================

(def (make-memory-floor-governor (total-ram-mib : :fixnum)
                                 (policy SingleMachineFiveGigFloorPolicy.)
                                 memory-floor-mib: (floor-override #f)
                                 live-avail-mib: (init-avail #f))
  => memory-floor-gov
  (unless (and (fx> total-ram-mib 0) (element? PlatformHeadroomPolicyContract policy))
    (error "make-memory-floor-governor: invalid RAM or policy" total-ram-mib policy))
  (let* ((os-rsv    (.call PlatformHeadroomPolicy. .compute-os-reserve-mib policy total-ram-mib))
         (host-cap  (fx- total-ram-mib os-rsv))
         (cfg-floor (or floor-override (.@ policy memory-floor-mib)))
         (eff-floor (fxmin host-cap cfg-floor))
         (min-scr   (.@ policy min-working-scratch-mib))
         (pin-pct   (fxmax 10 (fxmin 90 (.@ policy max-pin-ratio-pct))))
         (max-pin   (fxmin (fx- eff-floor min-scr)
                           (quotient (* eff-floor pin-pct) 100)))
         (aux-cap   (fxmin (.@ policy default-aux-cap-mib) eff-floor))
         (floor-rsv (fx- total-ram-mib eff-floor)))
    (unless (and (fx> host-cap 0)
                 (>= (* os-rsv 100) (* total-ram-mib 25))
                 (fx> eff-floor min-scr)
                 (fx> max-pin 0)
                 (= (.@ policy max-active-primaries) 1))
      (error "make-memory-floor-governor: infeasible floor or OS headroom"
             total-ram-mib os-rsv eff-floor min-scr))
    ;; 7D conserved ledger: [primaries, aux, total-mib, weight-spine, layer-slice, delc-kv, scratch]
    (let* ((pol-with-floor (.mix (.o headroom-floor-vec: (list 0 0 floor-rsv 0 0 0 0)
                                     os-reserve-mib: os-rsv
                                     default-aux-cap-mib: aux-cap
                                     max-primaries: 1)
                                 policy))
           (lg (make-lease-ledger
                 (list 1 (.@ policy max-active-aux) total-ram-mib
                       eff-floor eff-floor eff-floor eff-floor)
                 pol-with-floor
                 #f
                 'memory-floor-governor))
           (avail0 (if (and (exact-integer? init-avail) (>= init-avail 0))
                     init-avail
                     total-ram-mib))
           (pct0   (quotient (* avail0 100) (fxmax 1 total-ram-mib)))
           (pres0  (classify-os-pressure-from-avail-pct pct0)))
      (make-memory-floor-gov
        (make-mutex 'memory-floor-governor)
        policy
        total-ram-mib os-rsv eff-floor min-scr max-pin aux-cap
        lg
        (make-hash-table-eq)
        (make-hash-table-eq)
        (make-hash-table-eq)
        (box avail0)
        (box pres0)
        (box 0)
        (box 0) (box 0) (box 0) (box 0)
        (box 0) (box 0) (box 0)))))

(def (floor-governor-update-live-telemetry! (gov : memory-floor-gov)
                                            (live-avail-mib : :fixnum)
                                            (pressure-override #f))
  => :symbol
  (%with-floor-lock gov
    (lambda ()
      (let* ((clamped (fxmax 0 (fxmin (memory-floor-gov-total-ram-mib gov) live-avail-mib)))
             (pct     (quotient (* clamped 100) (fxmax 1 (memory-floor-gov-total-ram-mib gov))))
             (lvl     (if (memq pressure-override '(nominal warn critical))
                        pressure-override
                        (classify-os-pressure-from-avail-pct pct))))
        (set-box! (memory-floor-gov-live-avail-box gov) clamped)
        (set-box! (memory-floor-gov-pressure-box gov) lvl)
        lvl))))

;;; =========================================================================
;;; 4. DELC-GraphKV Slab & Speculative Overclock Registration
;;; =========================================================================

(def (floor-governor-register-delc-slab! (gov : memory-floor-gov)
                                         (slab-id : :symbol)
                                         (tier : :symbol)
                                         (resident-mib : :fixnum)
                                         (pinned-spine? : :boolean := #f)
                                         (active-epoch? : :boolean := #f))
  => :boolean
  (%with-floor-lock gov
    (lambda ()
      (let* ((slabs (memory-floor-gov-slabs-tbl gov))
             (cur-p (unbox (memory-floor-gov-pinned-mib-box gov)))
             (max-p (memory-floor-gov-max-pinned-mib gov)))
        (cond
          ((or (hash-key? slabs slab-id)
               (not (memq tier '(liquid crystalline symbolic)))
               (fx<= resident-mib 0))
           #f)
          ;; Anti-pinning-deadlock reserve check
          ((and pinned-spine? (fx> (fx+ cur-p resident-mib) max-p))
           #f)
          (else
           (let* ((live-av (unbox (memory-floor-gov-live-avail-box gov)))
                  (os-rsv  (memory-floor-gov-os-reserve-mib gov))
                  (pres    (unbox (memory-floor-gov-pressure-box gov)))
                  (req     (list 0 0 resident-mib 0 0 resident-mib 0)))
             (if (not (live-available-ram-admit? resident-mib live-av os-rsv pres))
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
                       (set-box! (memory-floor-gov-pinned-mib-box gov) (fx+ cur-p resident-mib)))
                     #t)))))))))))

(def (floor-governor-register-overclock-pool! (gov : memory-floor-gov)
                                              (pool-id : :symbol)
                                              (resident-mib : :fixnum)
                                              (c4-rank : :fixnum := 128))
  => :boolean
  (%with-floor-lock gov
    (lambda ()
      (let ((ocs     (memory-floor-gov-oc-tbl gov))
            (live-av (unbox (memory-floor-gov-live-avail-box gov)))
            (os-rsv  (memory-floor-gov-os-reserve-mib gov))
            (pres    (unbox (memory-floor-gov-pressure-box gov))))
        (if (or (hash-key? ocs pool-id) (fx<= resident-mib 0)
                (not (live-available-ram-admit? resident-mib live-av os-rsv pres)))
          #f
          (let* ((req (list 0 0 resident-mib 0 resident-mib 0 0))
                 (dec (lease-ledger-acquire! (memory-floor-gov-ledger gov)
                                             pool-id req #f (%floor-ctx gov 'layer-slice))))
            (if (not (lease-decision-admitted? dec))
              #f
              (begin
                (hash-put! ocs pool-id
                  (make-%overclock-entry pool-id resident-mib c4-rank 0
                                         (lease-decision-handle dec)))
                (%debit-live-avail-locked! gov resident-mib)
                #t))))))))

;; RT-15: RAII / Lease-Pinned Execution Wave Borrows (closes Use-After-Hibernate & Use-After-Condense!).
(def (%floor-update-borrow-locked! (gov : memory-floor-gov) (kind : :symbol)
                                   (tid : :symbol) (delta : :fixnum)) => :boolean
  (let* ((ac? (fx> delta 0)))
    (case kind
      ((model)
       (let ((ent (hash-get (memory-floor-gov-models-tbl gov) tid)))
         (and ent (if ac? (not (%model-entry-hibernated? ent)) (fx> (%model-entry-in-flight-borrows ent) 0))
              (begin (set! (%model-entry-in-flight-borrows ent)
                           (fx+ (%model-entry-in-flight-borrows ent) delta)) #t))))
      ((delc-slab)
       (let ((ent (hash-get (memory-floor-gov-slabs-tbl gov) tid)))
         (and ent (if ac? (not (eq? (%delc-slab-entry-tier ent) 'symbolic))
                        (fx> (%delc-slab-entry-in-flight-borrows ent) 0))
              (begin (set! (%delc-slab-entry-in-flight-borrows ent)
                           (fx+ (%delc-slab-entry-in-flight-borrows ent) delta)) #t))))
      ((overclock)
       (let ((ent (hash-get (memory-floor-gov-oc-tbl gov) tid)))
         (and ent (if ac? (fx> (%overclock-entry-resident-mib ent) 0)
                        (fx> (%overclock-entry-in-flight-borrows ent) 0))
              (begin (set! (%overclock-entry-in-flight-borrows ent)
                           (fx+ (%overclock-entry-in-flight-borrows ent) delta)) #t))))
      (else #f))))

(def (floor-governor-acquire-wave-borrow! (gov : memory-floor-gov)
                                          (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (%with-floor-lock gov (lambda () (%floor-update-borrow-locked! gov target-kind target-id 1))))

(def (floor-governor-release-wave-borrow! (gov : memory-floor-gov)
                                          (target-kind : :symbol) (target-id : :symbol)) => :boolean
  (%with-floor-lock gov (lambda () (%floor-update-borrow-locked! gov target-kind target-id -1))))

;;; =========================================================================
;;; 5. Deterministic 4-Stage Low-Memory Reclamation Ladder
;;; =========================================================================

(def (%reclaim-stage1-delc-kv-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let ((lg    (memory-floor-gov-ledger gov))
        (slabs (memory-floor-gov-slabs-tbl gov))
        (freed 0)
        (evs   '()))
    ;; Pass 1a: Liquid -> Crystalline (4x condensation), non-pinned, non-active-epoch & unborrowed only (RT-15)
    (for-each
      (lambda (ent)
        (when (fx< freed need)
          (using (e ent :- %delc-slab-entry)
            (when (and (eq? e.tier 'liquid) (not e.pinned-spine?) (not e.active-epoch?)
                       (fx= e.in-flight-borrows 0))
              (let ((delta (fx- e.resident-mib e.crystalline-mib)))
                (when (and (fx> delta 0)
                           (lease-ledger-hibernate! lg e.lease-handle (list 0 0 delta 0 0 delta 0)))
                  (set! (%delc-slab-entry-tier ent) 'crystalline)
                  (set! (%delc-slab-entry-resident-mib ent) e.crystalline-mib)
                  (set! freed (fx+ freed delta))
                  (set! evs (cons (list 'delc-kv-liquid->crystalline e.slab-id delta) evs))))))))
      (hash-values slabs))
    ;; Pass 1b: Crystalline -> Symbolic (0 MiB), releasing remaining unborrowed slab bytes
    (for-each
      (lambda (ent)
        (when (fx< freed need)
          (using (e ent :- %delc-slab-entry)
            (when (and (eq? e.tier 'crystalline) (not e.pinned-spine?) (not e.active-epoch?)
                       (fx= e.in-flight-borrows 0) (fx> e.resident-mib 0))
              (let ((delta e.resident-mib))
                (when (lease-ledger-release! lg e.lease-handle)
                  (set! (%delc-slab-entry-tier ent) 'symbolic)
                  (set! (%delc-slab-entry-resident-mib ent) 0)
                  (set! freed (fx+ freed delta))
                  (set! evs (cons (list 'delc-kv-crystalline->symbolic e.slab-id delta) evs))))))))
      (hash-values slabs))
    (when (fx> freed 0)
      (let ((b (memory-floor-gov-reclaim-kv-box gov)))
        (set-box! b (fx+ (unbox b) freed))))
    (values freed (reverse evs))))

(def (%insert-oc-desc ent xs)
  (cond ((null? xs) (list ent))
        ((fx> (%overclock-entry-c4-rank ent) (%overclock-entry-c4-rank (car xs))) (cons ent xs))
        (else (cons (car xs) (%insert-oc-desc ent (cdr xs))))))

(def (%sort-oc-desc xs)
  (let lp ((ys xs) (acc '()))
    (if (null? ys) acc (lp (cdr ys) (%insert-oc-desc (car ys) acc)))))

(def (%reclaim-stage2-overclock-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let* ((lg    (memory-floor-gov-ledger gov))
         (ocs   (memory-floor-gov-oc-tbl gov))
         ;; Sort descending by C4 rank (leaf-first shedding!)
         (cands (%sort-oc-desc (hash-values ocs)))
         (freed 0)
         (evs   '()))
    (for-each
      (lambda (ent)
        (when (fx< freed need)
          (using (e ent :- %overclock-entry)
            (when (and (fx= e.in-flight-borrows 0) (fx> e.resident-mib 0)
                       (lease-ledger-release! lg e.lease-handle))
              (hash-remove! ocs e.pool-id)
              (set! freed (fx+ freed e.resident-mib))
              (set! evs (cons (list 'overclock-hot-pool-shed e.pool-id e.resident-mib) evs))))))
      cands)
    (when (fx> freed 0)
      (let ((b (memory-floor-gov-reclaim-oc-box gov)))
        (set-box! b (fx+ (unbox b) freed))))
    (values freed (reverse evs))))

(def (%reclaim-stage3-layer-slices-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let ((lg    (memory-floor-gov-ledger gov))
        (mdls  (memory-floor-gov-models-tbl gov))
        (freed 0)
        (evs   '()))
    (for-each
      (lambda (ent)
        (when (fx< freed need)
          (using (e ent :- %model-entry)
            (when (and (not e.hibernated?) (fx= e.in-flight-borrows 0)
                       e.slice-handle (fx> e.layer-slice-mib 0))
              (let* ((rem  (fx- need freed))
                     (take (fxmin e.layer-slice-mib rem)))
                (if (fx>= take e.layer-slice-mib)
                  (when (lease-ledger-release! lg e.slice-handle)
                    (set! (%model-entry-slice-handle ent) #f)
                    (set! (%model-entry-layer-slice-mib ent) 0)
                    (set! freed (fx+ freed e.layer-slice-mib))
                    (set! evs (cons (list 'cold-layer-slice-evict e.model-id e.layer-slice-mib) evs)))
                  (when (lease-ledger-hibernate! lg e.slice-handle (list 0 0 take 0 take 0 0))
                    (set! (%model-entry-layer-slice-mib ent) (fx- e.layer-slice-mib take))
                    (set! freed (fx+ freed take))
                    (set! evs (cons (list 'cold-layer-slice-evict e.model-id take) evs)))))))))
      (hash-values mdls))
    (when (fx> freed 0)
      (let ((b (memory-floor-gov-reclaim-slice-box gov)))
        (set-box! b (fx+ (unbox b) freed))))
    (values freed (reverse evs))))

(def (%reclaim-stage4-aux-hibernate-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let ((lg    (memory-floor-gov-ledger gov))
        (mdls  (memory-floor-gov-models-tbl gov))
        (freed 0)
        (evs   '()))
    (for-each
      (lambda (ent)
        (when (fx< freed need)
          (using (e ent :- %model-entry)
            (when (and (eq? e.role 'aux-decision) (not e.hibernated?) (fx= e.in-flight-borrows 0))
              (let ((slice-f 0))
                (when (and e.slice-handle (lease-ledger-release! lg e.slice-handle))
                  (set! slice-f e.layer-slice-mib)
                  (set! (%model-entry-slice-handle ent) #f)
                  (set! (%model-entry-layer-slice-mib ent) 0))
                (let* ((held  (lease-handle-held-vec e.base-handle))
                       (tot-m (s64vector-ref held 2)))
                  (when (and (> tot-m 0) (lease-ledger-hibernate! lg e.base-handle #f))
                    (set! (%model-entry-hibernated? ent) #t)
                    (let ((pb (memory-floor-gov-pinned-mib-box gov)))
                      (set-box! pb (fxmax 0 (fx- (unbox pb) e.weight-spine-mib))))
                    (let ((tot-f (fx+ slice-f tot-m)))
                      (set! freed (fx+ freed tot-f))
                      (set! evs (cons (list 'aux-hibernate e.model-id tot-f) evs))))))))))
      (hash-values mdls))
    (when (fx> freed 0)
      (let ((b (memory-floor-gov-reclaim-aux-box gov)))
        (set-box! b (fx+ (unbox b) freed))))
    (values freed (reverse evs))))

(def (%run-reclaim-ladder-locked! (gov : memory-floor-gov)
                                  (deficit-mib : :fixnum)
                                  (allow-aux-hibernate? : :boolean)
                                  (pin-deficit-mib : :fixnum := 0))
  (if (and (fx<= deficit-mib 0) (fx<= pin-deficit-mib 0))
    (values 0 '())
    (let ((total 0) (trace '()))
      (when (fx> deficit-mib 0)
        (let-values (((f1 e1) (%reclaim-stage1-delc-kv-locked! gov deficit-mib)))
          (set! total (fx+ total f1)) (set! trace (append trace e1))))
      (when (fx< total deficit-mib)
        (let-values (((f2 e2) (%reclaim-stage2-overclock-locked! gov (fx- deficit-mib total))))
          (set! total (fx+ total f2)) (set! trace (append trace e2))))
      (when (fx< total deficit-mib)
        (let-values (((f3 e3) (%reclaim-stage3-layer-slices-locked! gov (fx- deficit-mib total))))
          (set! total (fx+ total f3)) (set! trace (append trace e3))))
      ;; Stage 4 runs whenever total deficit remains OR pinned spine headroom deficit requires aux hibernation!
      (when (and allow-aux-hibernate?
                 (or (fx< total deficit-mib) (fx> pin-deficit-mib 0)))
        (let ((need4 (fxmax (fxmax 0 (fx- deficit-mib total)) pin-deficit-mib)))
          (let-values (((f4 e4) (%reclaim-stage4-aux-hibernate-locked! gov need4)))
            (set! total (fx+ total f4)) (set! trace (append trace e4)))))
      (%credit-live-avail-locked! gov total)
      (values total trace))))

(def (floor-governor-run-reclaim-ladder! (gov : memory-floor-gov)
                                         (deficit-mib : :fixnum)
                                         (allow-aux-hibernate? : :boolean := #f))
  (%with-floor-lock gov
    (lambda () (%run-reclaim-ladder-locked! gov deficit-mib allow-aux-hibernate?))))

;;; =========================================================================
;;; 6. Safe Single-Machine Low-Memory & Co-Residency Admission Gate
;;; =========================================================================

(.def (UnifiedMemoryFloorGovernorEngine. @ [])
  feature-name: 'unified-memory-floor-residency-governor
  implementation-name: 'conserved-seven-dim-four-stage-reclaim-floor-governor
  zero-ffi?: #t)

(.defgeneric floor-governor-admit-spec (engine gov spec))

(def (%deny-verdict! gov mid smib rec-mib trace reason (coresid? #f))
  (let ((db (memory-floor-gov-admit-deny-box gov)))
    (set-box! db (fx+ (unbox db) 1)))
  (when coresid?
    (let ((cb (memory-floor-gov-coresidency-block-box gov)))
      (set-box! cb (fx+ (unbox cb) 1))))
  (make-floor-admission-verdict #f reason mid smib rec-mib (%free-floor-mib gov) trace))

(defmethod/tracked (floor-governor-admit-spec
                     (_eng (prototype UnifiedMemoryFloorGovernorEngine.))
                     gov
                     spec)
  (%with-floor-lock gov
    (lambda ()
      (using (s spec :- floor-model-spec)
        (let* ((mid     s.model-id)
               (role    s.role)
               (sp-mib  s.weight-spine-mib)
               (sl-mib  s.layer-slice-mib)
               (sc-mib  s.scratch-mib)
               (smib    (fx+ sp-mib (fx+ sl-mib sc-mib)))
               (eff-fl  (memory-floor-gov-effective-floor-mib gov))
               (pres    (unbox (memory-floor-gov-pressure-box gov)))
               (live-av (unbox (memory-floor-gov-live-avail-box gov)))
               (os-rsv  (memory-floor-gov-os-reserve-mib gov))
               (cur-pin (unbox (memory-floor-gov-pinned-mib-box gov)))
               (max-pin (memory-floor-gov-max-pinned-mib gov))
               (mdls    (memory-floor-gov-models-tbl gov))
               (existing-count (hash-length mdls)))
          (cond
            ((or (not (memq role '(primary aux-decision)))
                 (fx< sp-mib 0) (fx< sl-mib 0) (fx< sc-mib 0) (fx<= smib 0))
             (%deny-verdict! gov mid smib 0 '() 'invalid-model-spec))
            ((hash-key? mdls mid)
             (%deny-verdict! gov mid smib 0 '() 'duplicate-model-id))
            ((eq? pres 'critical)
             (%deny-verdict! gov mid smib 0 '() 'os-pressure-critical-circuit-open (fx> existing-count 0)))
            ((and (eq? role 'aux-decision) (eq? pres 'warn))
             (%deny-verdict! gov mid smib 0 '() 'os-pressure-warn-deny-aux (fx> existing-count 0)))
            ((and (eq? role 'aux-decision) (fx> smib (memory-floor-gov-aux-cap-mib gov)))
             (%deny-verdict! gov mid smib 0 '() 'aux-cap-exceeded (fx> existing-count 0)))
            ((fx> smib eff-fl)
             (%deny-verdict! gov mid smib 0 '() 'exceeds-hard-memory-floor (fx> existing-count 0)))
            (else
             ;; Trigger deterministic 4-stage reclamation if free floor or pinned reserve is tight
             (let* ((free0    (%free-floor-mib gov))
                    (need-f   (fxmax 0 (fx- smib free0)))
                    (need-p   (fxmax 0 (fx- (fx+ cur-pin sp-mib) max-pin))))
               (let-values (((rec-mib rtrace)
                             (if (or (fx> need-f 0) (fx> need-p 0))
                               (%run-reclaim-ladder-locked! gov need-f (eq? role 'primary) need-p)
                               (values 0 '()))))
                 (let ((pin-after  (unbox (memory-floor-gov-pinned-mib-box gov)))
                       (free-after (%free-floor-mib gov))
                       (lav-after  (unbox (memory-floor-gov-live-avail-box gov))))
                   (cond
                     ((fx> (fx+ pin-after sp-mib) max-pin)
                      (%deny-verdict! gov mid smib rec-mib rtrace
                                      'pinning-deadlock-reserve-breached (fx> existing-count 0)))
                     ((fx> smib free-after)
                      (%deny-verdict! gov mid smib rec-mib rtrace
                                      'memory-floor-exceeded-after-reclaim (fx> existing-count 0)))
                     ((not (live-available-ram-admit? smib lav-after os-rsv pres))
                      (%deny-verdict! gov mid smib rec-mib rtrace
                                      'live-ram-headroom-breached (fx> existing-count 0)))
                     (else
                      (let* ((lg       (memory-floor-gov-ledger gov))
                             (p-slot   (if (eq? role 'primary) 1 0))
                             (a-slot   (if (eq? role 'aux-decision) 1 0))
                             (base-mib (fx+ sp-mib sc-mib))
                             (req-base (list p-slot a-slot base-mib sp-mib 0 0 sc-mib))
                             (ctx-base (list (cons 'pressure-level pres)
                                             (cons 'live-avail-mib lav-after)))
                             (dec-base (lease-ledger-acquire! lg mid req-base #f ctx-base)))
                        (if (not (lease-decision-admitted? dec-base))
                          (%deny-verdict! gov mid smib rec-mib rtrace
                                          (lease-decision-reason dec-base) (fx> existing-count 0))
                          (let* ((bh       (lease-decision-handle dec-base))
                                 (dec-sl   (if (fx> sl-mib 0)
                                             (lease-ledger-acquire!
                                               lg (string->symbol (string-append (symbol->string mid) ":slices"))
                                               (list 0 0 sl-mib 0 sl-mib 0 0) #f
                                               (list (cons 'residency-kind 'layer-slice)
                                                     (cons 'pressure-level pres)
                                                     (cons 'live-avail-mib (fxmax 0 (fx- lav-after base-mib)))))
                                             #f)))
                            (if (and dec-sl (not (lease-decision-admitted? dec-sl)))
                              (begin
                                ;; Atomic rollback of base handle on slice-handle denial!
                                (lease-ledger-release! lg bh)
                                (%deny-verdict! gov mid smib rec-mib rtrace
                                                (lease-decision-reason dec-sl) (fx> existing-count 0)))
                              (begin
                                (hash-put! mdls mid
                                  (make-%model-entry mid role sp-mib sl-mib sc-mib s.full-disk-mib #f 0
                                                     bh (and dec-sl (lease-decision-handle dec-sl))))
                                (%debit-live-avail-locked! gov smib)
                                (set-box! (memory-floor-gov-pinned-mib-box gov)
                                          (fx+ pin-after sp-mib))
                                (let ((ab (memory-floor-gov-admit-ok-box gov)))
                                  (set-box! ab (fx+ (unbox ab) 1)))
                                (make-floor-admission-verdict
                                  #t 'admitted mid smib rec-mib (%free-floor-mib gov) rtrace))))))))))))))))))

(def (floor-governor-admit-model! (gov : memory-floor-gov) (spec : floor-model-spec))
  => floor-admission-verdict
  (floor-governor-admit-spec UnifiedMemoryFloorGovernorEngine. gov spec))

(def (floor-governor-release-model! (gov : memory-floor-gov) (model-id : :symbol))
  => :boolean
  (%with-floor-lock gov
    (lambda ()
      (let* ((lg   (memory-floor-gov-ledger gov))
             (mdls (memory-floor-gov-models-tbl gov))
             (ent  (hash-get mdls model-id)))
        (if (or (not ent) (fx> (%model-entry-in-flight-borrows ent) 0))
          #f
          (using (e ent :- %model-entry)
            (let ((rel-mib (fx+ (s64vector-ref (lease-handle-held-vec e.base-handle) 2)
                                (if e.slice-handle e.layer-slice-mib 0))))
              (when e.slice-handle
                (lease-ledger-release! lg e.slice-handle)
                (set! (%model-entry-slice-handle ent) #f))
              (let ((rel? (lease-ledger-release! lg e.base-handle)))
                (when rel?
                  (hash-remove! mdls model-id)
                  (%credit-live-avail-locked! gov rel-mib)
                  (unless e.hibernated?
                    (let ((pb (memory-floor-gov-pinned-mib-box gov)))
                      (set-box! pb (fxmax 0 (fx- (unbox pb) e.weight-spine-mib))))))
                rel?))))))))

(def (floor-governor-rehydrate-aux! (gov : memory-floor-gov) (model-id : :symbol))
  => :boolean
  (%with-floor-lock gov
    (lambda ()
      (let* ((mdls (memory-floor-gov-models-tbl gov))
             (ent  (hash-get mdls model-id))
             (pres (unbox (memory-floor-gov-pressure-box gov))))
        ;; RT-17: Strictly require 'nominal OS pressure (blocks BOTH 'warn and 'critical!)
        ;; plus live-RAM headroom, floor headroom, and anti-pinning-deadlock reserve!
        (if (not (and ent (eq? pres 'nominal)
                      (eq? (%model-entry-role ent) 'aux-decision)
                      (%model-entry-hibernated? ent)))
          #f
          (using (e ent :- %model-entry)
            (let* ((cur-pin  (unbox (memory-floor-gov-pinned-mib-box gov)))
                   (max-pin  (memory-floor-gov-max-pinned-mib gov))
                   (lav      (unbox (memory-floor-gov-live-avail-box gov)))
                   (os-rsv   (memory-floor-gov-os-reserve-mib gov))
                   (rehy-mib (fx+ e.weight-spine-mib e.scratch-mib)))
              (if (or (fx> (fx+ cur-pin e.weight-spine-mib) max-pin)
                      (fx> rehy-mib (%free-floor-mib gov))
                      (not (live-available-ram-admit? rehy-mib lav os-rsv pres)))
                #f
                (let ((ok? (lease-ledger-rehydrate! (memory-floor-gov-ledger gov)
                                                    e.base-handle
                                                    (%floor-ctx gov))))
                  (when ok?
                    (set! (%model-entry-hibernated? ent) #f)
                    (%debit-live-avail-locked! gov rehy-mib)
                    (set-box! (memory-floor-gov-pinned-mib-box gov)
                              (fx+ cur-pin e.weight-spine-mib)))
                  ok?)))))))))

(def (floor-governor-snapshot (gov : memory-floor-gov))
  (%with-floor-lock gov
    (lambda ()
      (let* ((lg (memory-floor-gov-ledger gov))
             (lv (lease-ledger-leased-vector lg))
             (res-tot (s64vector-ref lv 2))
             (eff-fl  (memory-floor-gov-effective-floor-mib gov)))
        (hash ("total_ram_mib"               (memory-floor-gov-total-ram-mib gov))
              ("os_reserve_mib"              (memory-floor-gov-os-reserve-mib gov))
              ("effective_floor_mib"         eff-fl)
              ("min_working_scratch_mib"     (memory-floor-gov-min-working-scratch-mib gov))
              ("max_pinned_mib"              (memory-floor-gov-max-pinned-mib gov))
              ("active_primaries"            (s64vector-ref lv 0))
              ("active_aux"                  (s64vector-ref lv 1))
              ("resident_total_mib"          res-tot)
              ("weight_spine_mib"            (s64vector-ref lv 3))
              ("layer_slice_mib"             (s64vector-ref lv 4))
              ("delc_kv_mib"                 (s64vector-ref lv 5))
              ("scratch_mib"                 (s64vector-ref lv 6))
              ("pinned_mib"                  (unbox (memory-floor-gov-pinned-mib-box gov)))
              ("headroom_mib"                (fxmax 0 (fx- eff-fl res-tot)))
              ("live_avail_mib"              (unbox (memory-floor-gov-live-avail-box gov)))
              ("pressure_level"              (unbox (memory-floor-gov-pressure-box gov)))
              ("conserved"                   (lease-ledger-conserved? lg))
              ("reclaim_kv_condensed_mib"    (unbox (memory-floor-gov-reclaim-kv-box gov)))
              ("reclaim_overclock_shed_mib"  (unbox (memory-floor-gov-reclaim-oc-box gov)))
              ("reclaim_layer_slice_evicted_mib" (unbox (memory-floor-gov-reclaim-slice-box gov)))
              ("reclaim_aux_hibernated_mib"  (unbox (memory-floor-gov-reclaim-aux-box gov)))
              ("admissions_ok"               (unbox (memory-floor-gov-admit-ok-box gov)))
              ("admissions_denied"           (unbox (memory-floor-gov-admit-deny-box gov)))
              ("co_residency_blocks"         (unbox (memory-floor-gov-coresidency-block-box gov))))))))

(def (floor-governor-close! (gov : memory-floor-gov)) => :fixnum
  (%with-floor-lock gov
    (lambda ()
      (let ((n (lease-ledger-close! (memory-floor-gov-ledger gov))))
        (hash-clear! (memory-floor-gov-models-tbl gov))
        (hash-clear! (memory-floor-gov-slabs-tbl gov))
        (hash-clear! (memory-floor-gov-oc-tbl gov))
        (set-box! (memory-floor-gov-pinned-mib-box gov) 0)
        n))))

;; Compact live-session residency-floor summary for `delc-graph-session.ss`.
(def %default-session-floor-gov
  (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy. live-avail-mib: 20480))

(def (delc-session-residency-floor-telemetry)
  (let ((snap (floor-governor-snapshot %default-session-floor-gov)))
    (list (cons 'effective-floor-mib (hash-get snap "effective_floor_mib"))
          (cons 'conserved?          (hash-get snap "conserved"))
          (cons 'pressure            (hash-get snap "pressure_level")))))
