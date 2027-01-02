;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Machine Memory Floor State & ABBA-Free 4-Stage Reclamation Ladder
;;; (`runtime/residency-guard/memory-floor-reclaim.ss`, `REQ-DELC-26`):
;;; Sealed state records, native `:std/sync/mutex-guard` lock wrapper, SRFI-230
;;; atomic closed latch, and two-phase physical hibernate/evict reclamation
;;; (executes physical Metal release callbacks outside `fg.mu` with zero ABBA
;;; deadlock and zero phantom credit on actuator failure).
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO unsafe `Any`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate call-with-completion-fifo-gate)
        (only-in "types.ss" lease-handle-held-vec)
        (only-in "objects.ss"
                 lease-ledger-release! lease-ledger-hibernate!
                 lease-ledger-leased-vector)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export (struct-out floor-model-spec)
        (struct-out floor-admission-verdict)
        (struct-out %model-entry)
        (struct-out %delc-slab-entry)
        (struct-out %overclock-entry)
        (struct-out memory-floor-gov)
        floor-governor-closed?
        %with-floor-lock
        %floor-ctx
        %resident-total-mib
        %free-floor-mib
        %debit-live-avail-locked!
        %credit-live-avail-locked!
        %inc-box!
        %prepare-stage4-aux-hibernate-locked!
        %finish-pending-aux-hibernates!
        %run-reclaim-ladder!)

;;; =========================================================================
;;; 1. Sealed Value Records (`final: #t`, Zero `Any`)
;;; =========================================================================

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
  ((model-id          : :symbol)
   (role              : :symbol)
   (weight-spine-mib  : :fixnum)
   (layer-slice-mib   : :fixnum)
   (scratch-mib       : :fixnum)
   (full-disk-mib     : :fixnum)
   (state             : :symbol)   ;; 'active | 'evicting-slices | 'hibernating | 'hibernated | 'rehydrating
   (in-flight-borrows : :fixnum)
   base-handle
   slice-handle
   hibernate-fn                    ;; #f | (() -> boolean)
   rehydrate-fn                    ;; #f | (() -> boolean)
   evict-slices-fn)                ;; #f | ((take-mib) -> fixnum)
  final: #t)

(defstruct %delc-slab-entry
  ((slab-id           : :symbol)
   (tier              : :symbol)   ;; 'liquid | 'crystalline | 'symbolic
   (resident-mib      : :fixnum)
   (crystalline-mib   : :fixnum)
   (pinned-spine?     : :boolean)
   (active-epoch?     : :boolean)
   (in-flight-borrows : :fixnum)
   lease-handle)
  final: #t)

(defstruct %overclock-entry
  ((pool-id           : :symbol)
   (resident-mib      : :fixnum)
   (c4-rank           : :fixnum)
   (in-flight-borrows : :fixnum)
   lease-handle)
  final: #t)

(defstruct memory-floor-gov
  (mu policy
   (total-ram-mib           : :fixnum)
   (os-reserve-mib          : :fixnum)
   (effective-floor-mib     : :fixnum)
   (min-working-scratch-mib : :fixnum)
   (max-pinned-mib          : :fixnum)
   (aux-cap-mib             : :fixnum)
   ledger models-tbl slabs-tbl oc-tbl
   live-avail-box
   pressure-box
   pinned-mib-box
   reclaim-kv-box
   reclaim-oc-box
   reclaim-slice-box
   reclaim-aux-box
   admit-ok-box
   admit-deny-box
   coresidency-block-box
   closed-box                      ;; SRFI-230 atomic-fxbox (0=open, 1=closed)
   actuator-fail-box)
  final: #t)

(def (floor-governor-closed? (gov : memory-floor-gov)) => :boolean
  (not (fx= (atomic-fxbox-ref (memory-floor-gov-closed-box gov) 'acquire) 0)))

(def (%with-floor-lock (gov : memory-floor-gov) thunk)
  (call-with-completion-fifo-gate (memory-floor-gov-mu gov) thunk))

(def (%floor-ctx gov (res-kind #f))
  (let ((base (list (cons 'pressure-level (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)))
                    (cons 'live-avail-mib (atomic-fxbox-ref (memory-floor-gov-live-avail-box gov) (memory-order acquire))))))
    (if res-kind (cons (cons 'residency-kind res-kind) base) base)))

(def (%resident-total-mib (gov : memory-floor-gov)) => :fixnum
  (s64vector-ref (lease-ledger-leased-vector (memory-floor-gov-ledger gov)) 2))

(def (%free-floor-mib (gov : memory-floor-gov)) => :fixnum
  (fxmax 0 (fx- (memory-floor-gov-effective-floor-mib gov) (%resident-total-mib gov))))

(def (%debit-live-avail-locked! (gov : memory-floor-gov) (delta-mib : :fixnum))
  (when (fx> delta-mib 0)
    (let ((b (memory-floor-gov-live-avail-box gov)))
      (atomic-fxbox-update! b (lambda (cur) (fxmax 0 (fx- cur delta-mib)))))))

;; Only credit synthetic `live-avail` headroom outside `'critical` pressure; under `'critical`
;; (or OS probe failure), ONLY a verified OS telemetry sample may restore `live-avail-mib`.
(def (%credit-live-avail-locked! (gov : memory-floor-gov) (delta-mib : :fixnum))
  (when (and (fx> delta-mib 0)
             (not (eq? (atomic-box-ref (memory-floor-gov-pressure-box gov) (memory-order acquire)) 'critical)))
    (let ((b (memory-floor-gov-live-avail-box gov)))
      (atomic-fxbox-update! b (lambda (cur) (fxmin (memory-floor-gov-total-ram-mib gov) (fx+ cur delta-mib)))))))

(def (%inc-box! b (delta : :fixnum := 1))
  (atomic-fxbox-fetch-add! b delta (memory-order relaxed)))

;;; =========================================================================
;;; 2. Deterministic 4-Stage Low-Memory Reclamation Ladder (ABBA-Free Phase-2)
;;; =========================================================================

(def (%reclaim-stage1-delc-kv-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let ((lg (memory-floor-gov-ledger gov)) (slabs (memory-floor-gov-slabs-tbl gov))
        (freed 0) (evs '()))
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
    (when (fx> freed 0) (%inc-box! (memory-floor-gov-reclaim-kv-box gov) freed))
    (values freed (reverse evs))))

(def (%insert-oc-desc ent xs)
  (cond ((null? xs) (list ent))
        ((fx> (%overclock-entry-c4-rank ent) (%overclock-entry-c4-rank (car xs))) (cons ent xs))
        (else (cons (car xs) (%insert-oc-desc ent (cdr xs))))))

(def (%sort-oc-desc xs)
  (let lp ((ys xs) (acc '())) (if (null? ys) acc (lp (cdr ys) (%insert-oc-desc (car ys) acc)))))

(def (%reclaim-stage2-overclock-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let* ((lg (memory-floor-gov-ledger gov)) (ocs (memory-floor-gov-oc-tbl gov))
         (cands (%sort-oc-desc (hash-values ocs))) (freed 0) (evs '()))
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
    (when (fx> freed 0) (%inc-box! (memory-floor-gov-reclaim-oc-box gov) freed))
    (values freed (reverse evs))))

;; Stage 3 Phase 1 (locked): commits actuator-free slice evictions immediately
;; (saving `old-slice` BEFORE zeroing `layer-slice-mib`) and transitions
;; actuator-backed entries to `'evicting-slices` so physical `evict-slices-fn`
;; callbacks execute strictly OUTSIDE `fg.mu` (zero ABBA deadlock).
(def (%prepare-stage3-layer-slices-locked! (gov : memory-floor-gov) (need : :fixnum))
  (let ((lg (memory-floor-gov-ledger gov)) (mdls (memory-floor-gov-models-tbl gov))
        (freed 0) (planned 0) (evs '()) (pending '()))
    (for-each
      (lambda (ent)
        (when (fx< (fx+ freed planned) need)
          (using (e ent :- %model-entry)
            (when (and (eq? e.state 'active) (fx= e.in-flight-borrows 0)
                       e.slice-handle (fx> e.layer-slice-mib 0))
              (let* ((old-slice e.layer-slice-mib)
                     (req-take  (fxmin old-slice (fx- need (fx+ freed planned)))))
                (if (procedure? e.evict-slices-fn)
                  (begin
                    (set! (%model-entry-state ent) 'evicting-slices)
                    (set! planned (fx+ planned req-take))
                    (set! pending (cons (list ent e.evict-slices-fn req-take) pending)))
                  (if (fx>= req-take old-slice)
                    (when (lease-ledger-release! lg e.slice-handle)
                      (set! (%model-entry-slice-handle ent) #f)
                      (set! (%model-entry-layer-slice-mib ent) 0)
                      (set! freed (fx+ freed old-slice))
                      (set! evs (cons (list 'cold-layer-slice-evict e.model-id old-slice) evs)))
                    (when (lease-ledger-hibernate! lg e.slice-handle (list 0 0 req-take 0 req-take 0 0))
                      (set! (%model-entry-layer-slice-mib ent) (fx- old-slice req-take))
                      (set! freed (fx+ freed req-take))
                      (set! evs (cons (list 'cold-layer-slice-evict e.model-id req-take) evs))))))))))
      (hash-values mdls))
    (when (fx> freed 0) (%inc-box! (memory-floor-gov-reclaim-slice-box gov) freed))
    (values freed (reverse evs) (reverse pending))))

;; Stage 3 Phase 2 (unlocked physical callbacks, locked ledger commit):
;; executes physical `evict-slices-fn` outside `fg.mu`, then re-acquires `fg.mu`
;; to commit ledger release/hibernate and credit `reclaim-slice-box` + `live-avail-mib`.
(def (%finish-pending-stage3-evicts! (gov : memory-floor-gov) pending)
  (if (null? pending)
    (values 0 '())
    (let ((results
           (map (lambda (item)
                  (let* ((ent      (car item))
                         (efn      (cadr item))
                         (req-take (caddr item))
                         (raw-r    (with-catch
                                     (lambda (e)
                                       (display "[memory-floor-reclaim] evict-slices actuator failed: " (host-console-error-port))
                                       (display-exception e (host-console-error-port))
                                       0)
                                     (lambda () (efn req-take)))))
                    (list ent req-take raw-r)))
                pending)))
      (%with-floor-lock gov
        (lambda ()
          (let ((lg (memory-floor-gov-ledger gov)) (freed 0) (evs '()))
            (for-each
              (lambda (res)
                (let* ((ent      (car res))
                       (req-take (cadr res))
                       (raw-r    (caddr res)))
                  (when (eq? (%model-entry-state ent) 'evicting-slices)
                    (set! (%model-entry-state ent) 'active)
                    (using (e ent :- %model-entry)
                      (let* ((old-slice e.layer-slice-mib)
                             (take (if (and (not (floor-governor-closed? gov))
                                            e.slice-handle
                                            (fixnum? raw-r) (fx> raw-r 0)
                                            (fx> old-slice 0))
                                     (fxmin old-slice (fxmin req-take raw-r))
                                     0)))
                        (if (fx<= take 0)
                          (%inc-box! (memory-floor-gov-actuator-fail-box gov))
                          (if (fx>= take old-slice)
                            (when (lease-ledger-release! lg e.slice-handle)
                              (set! (%model-entry-slice-handle ent) #f)
                              (set! (%model-entry-layer-slice-mib ent) 0)
                              (set! freed (fx+ freed old-slice))
                              (set! evs (cons (list 'cold-layer-slice-evict e.model-id old-slice) evs)))
                            (when (lease-ledger-hibernate! lg e.slice-handle (list 0 0 take 0 take 0 0))
                              (set! (%model-entry-layer-slice-mib ent) (fx- old-slice take))
                              (set! freed (fx+ freed take))
                              (set! evs (cons (list 'cold-layer-slice-evict e.model-id take) evs))))))))))
              results)
            (when (fx> freed 0)
              (%inc-box! (memory-floor-gov-reclaim-slice-box gov) freed)
              (%credit-live-avail-locked! gov freed))
            (values freed (reverse evs))))))))

(def (%commit-aux-hibernate-locked! (gov : memory-floor-gov) (ent : %model-entry)) => :fixnum
  (using (e ent :- %model-entry)
    (let ((lg (memory-floor-gov-ledger gov)) (slice-f 0))
      (when (and e.slice-handle (lease-ledger-release! lg e.slice-handle))
        (set! slice-f e.layer-slice-mib)
        (set! (%model-entry-slice-handle ent) #f)
        (set! (%model-entry-layer-slice-mib ent) 0))
      (let* ((held  (lease-handle-held-vec e.base-handle))
             (tot-m (s64vector-ref held 2)))
        (if (and (> tot-m 0) (lease-ledger-hibernate! lg e.base-handle #f))
          (begin
            (set! (%model-entry-state ent) 'hibernated)
            (let ((pb (memory-floor-gov-pinned-mib-box gov)))
              (atomic-fxbox-update! pb (lambda (cur) (fxmax 0 (fx- cur e.weight-spine-mib)))))
            (let ((tot-f (fx+ slice-f tot-m)))
              (%inc-box! (memory-floor-gov-reclaim-aux-box gov) tot-f)
              tot-f))
          (begin
            (set! (%model-entry-state ent) 'active)
            (when (fx> slice-f 0)
              (%inc-box! (memory-floor-gov-reclaim-slice-box gov) slice-f))
            slice-f))))))

(def (%prepare-stage4-aux-hibernate-locked! (gov : memory-floor-gov) (need : :fixnum)
                                            (only-id #f))
  (let ((freed 0) (evs '()) (pending '()))
    (for-each
      (lambda (ent)
        (when (and (or (not only-id) (eq? (%model-entry-model-id ent) only-id))
                   (or only-id (fx< freed need)))
          (using (e ent :- %model-entry)
            (when (and (eq? e.role 'aux-decision)
                       (eq? e.state 'active)
                       (fx= e.in-flight-borrows 0))
              (if (procedure? e.hibernate-fn)
                (begin
                  (set! (%model-entry-state ent) 'hibernating)
                  (set! pending (cons (cons ent e.hibernate-fn) pending)))
                (let ((tot-f (%commit-aux-hibernate-locked! gov ent)))
                  (when (fx> tot-f 0)
                    (set! freed (fx+ freed tot-f))
                    (set! evs (cons (list 'aux-hibernate e.model-id tot-f) evs)))))))))
      (hash-values (memory-floor-gov-models-tbl gov)))
    (values freed (reverse evs) (reverse pending))))

(def (%finish-pending-aux-hibernates! (gov : memory-floor-gov) pending)
  (if (null? pending)
    (values 0 '())
    (let ((results
           (map (lambda (p)
                  (let* ((ent (car p))
                         (hfn (cdr p))
                         (ok? (and (with-catch
                                     (lambda (e)
                                       (display "[memory-floor-reclaim] aux-hibernate actuator failed: " (host-console-error-port))
                                       (display-exception e (host-console-error-port))
                                       #f)
                                     hfn)
                                   #t)))
                    (cons ent ok?)))
                pending)))
      (%with-floor-lock gov
        (lambda ()
          (let ((freed 0) (evs '()))
            (for-each
              (lambda (r)
                (let ((ent (car r)) (ok? (cdr r)))
                  (when (eq? (%model-entry-state ent) 'hibernating)
                    (if (and ok? (not (floor-governor-closed? gov)))
                      (let ((tot-f (%commit-aux-hibernate-locked! gov ent)))
                        (when (fx> tot-f 0)
                          (set! freed (fx+ freed tot-f))
                          (set! evs (cons (list 'aux-hibernate (%model-entry-model-id ent) tot-f) evs))))
                      (begin
                        (set! (%model-entry-state ent) 'active)
                        (%inc-box! (memory-floor-gov-actuator-fail-box gov)))))))
              results)
            (%credit-live-avail-locked! gov freed)
            (values freed (reverse evs))))))))

(def (%run-reclaim-ladder! (gov : memory-floor-gov)
                           (deficit-mib : :fixnum)
                           (allow-aux-hibernate? : :boolean)
                           (pin-deficit-mib : :fixnum := 0))
  (if (or (floor-governor-closed? gov) (and (fx<= deficit-mib 0) (fx<= pin-deficit-mib 0)))
    (values 0 '())
    (let-values (((tot1 trace1 pend3)
                  (%with-floor-lock gov
                    (lambda ()
                      (if (floor-governor-closed? gov)
                        (values 0 '() '())
                        (let ((total 0) (trace '()) (p3 '()))
                          (when (fx> deficit-mib 0)
                            (let-values (((f1 e1) (%reclaim-stage1-delc-kv-locked! gov deficit-mib)))
                              (set! total (fx+ total f1)) (set! trace (append trace e1))))
                          (when (fx< total deficit-mib)
                            (let-values (((f2 e2) (%reclaim-stage2-overclock-locked! gov (fx- deficit-mib total))))
                              (set! total (fx+ total f2)) (set! trace (append trace e2))))
                          (when (fx< total deficit-mib)
                            (let-values (((f3 e3 p3-new) (%prepare-stage3-layer-slices-locked! gov (fx- deficit-mib total))))
                              (set! total (fx+ total f3))
                              (set! trace (append trace e3))
                              (set! p3 p3-new)))
                          (%credit-live-avail-locked! gov total)
                          (values total trace p3)))))))
      (let-values (((tot3 trace3) (%finish-pending-stage3-evicts! gov pend3)))
        (let* ((after3-tot   (fx+ tot1 tot3))
               (after3-trace (append trace1 trace3)))
          (if (not (and allow-aux-hibernate?
                        (not (floor-governor-closed? gov))
                        (or (fx< after3-tot deficit-mib) (fx> pin-deficit-mib 0))))
            (values after3-tot after3-trace)
            (let-values (((tot4a trace4a pend4)
                          (%with-floor-lock gov
                            (lambda ()
                              (if (floor-governor-closed? gov)
                                (values 0 '() '())
                                (let ((need4 (fxmax (fxmax 0 (fx- deficit-mib after3-tot)) pin-deficit-mib)))
                                  (let-values (((f4 e4 p4) (%prepare-stage4-aux-hibernate-locked! gov need4 #f)))
                                    (%credit-live-avail-locked! gov f4)
                                    (values f4 e4 p4))))))))
              (let-values (((tot4b trace4b) (%finish-pending-aux-hibernates! gov pend4)))
                (values (fx+ after3-tot (fx+ tot4a tot4b))
                        (append after3-trace trace4a trace4b))))))))))
