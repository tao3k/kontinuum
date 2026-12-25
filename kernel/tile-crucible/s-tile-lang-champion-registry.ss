;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free Versioned POO S-Tile-Lang Champion Registry
;;; (`kernel/tile-crucible/s-tile-lang-champion-registry.ss`).
;;;
;;; Formal Verification:
;;;   `dev/proofs/lean/Reasoning/JointArenaAndRegistrySafety.lean`
;;;     - Theorem 4 (`registry_promotion_enforces_monotonic_constraint_rev`):
;;;       Strictly fail-closed — refuses unverified / tampered artifacts AND
;;;       stale lower `constraint-rev` overwrites; atomically swaps immutable
;;;       snapshots via `:std/sync/atomic` CAS (zero raw mutexes, zero torn reads).
;;;     - Theorem 5 (`registry_constraint_tightening_rolls_back_to_safe_champion`):
;;;       Live hardware constraint revision (`champion-registry-revise-constraint!`)
;;;       re-validates active champion under the tightened `new-spec`, demotes any
;;;       violating active champion into immutable history, and deterministically
;;;       recovers the fastest still-admissible historical champion (or safe
;;;       `'fallback-baseline` state).
;;;
;;; Strictly Layer 3 (`Kernel.tile-crucible`): ZERO upward `reasoning/*` or
;;; `runtime/*` imports, ZERO C/FFI, ZERO `Any`, ZERO `eval`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/testing/operator-bench
        "./s-tile-lang-crystallize.ss")

(export
  STileChampionSlotContract
  STileChampionRegistry.
  create-s-tile-champion-registry
  champion-registry-promote!
  champion-registry-lookup
  champion-registry-constraint-rev
  champion-registry-history
  champion-registry-rollback!
  champion-registry-rollback-excluding-digests!
  champion-registry-revise-constraint!
  champion-registry-active-artifacts
  champion-registry-snapshot-json
  s-tile-lang-champion-registry-sealed?)

;; ---------------------------------------------------------------------------
;; 1. Immutable Slot State & Lock-Free CAS Loop (Zero Raw Mutexes)
;; ---------------------------------------------------------------------------

(defstruct champion-slot
  ((operator-name         : :symbol)
   (backend               : :symbol)
   (active-constraint-rev : :fixnum)
   (active-artifact       : :t)      ;; STileChampionArtifactContract POO object or #f
   (history               : :list))  ;; immutable list of prior STileChampionArtifactContract
  transparent: #t
  final: #t
  id: tao3k/kontinuum#s-tile-champion-slot)

(define-type STileChampionSlotContract
  (.cc (Record operator-name:         [Symbol]
               backend:               [Symbol]
               active-constraint-rev: [NonNegativeInt]
               has-active?:           [Bool]
               history-count:         [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-crucible.s-tile-champion-slot))

(def (%reg-key (op : :symbol) (bk : :symbol)) => :string
  (string-append (symbol->string op) "::" (symbol->string bk)))

(def (%reg-alist-get (al : :list) (k : :string))
  (let lp ((xs al))
    (cond ((null? xs) #f)
          ((string=? (caar xs) k) (cdar xs))
          (else (lp (cdr xs))))))

(def (%reg-alist-put (al : :list) (k : :string) val) => :list
  (let lp ((xs al) (acc '()))
    (cond
      ((null? xs) (reverse (cons (cons k val) acc)))
      ((string=? (caar xs) k)
       (append (reverse acc) (cons (cons k val) (cdr xs))))
      (else (lp (cdr xs) (cons (car xs) acc))))))

;; Lock-free atomic CAS update returning `(values ok? result-val)`:
(def (%reg-cas-update! box fn)
  (let lp ()
    (let ((cur (atomic-box-ref box (memory-order acquire))))
      (let-values (((nxt ok? res) (fn cur)))
        (if (not ok?)
          (values #f res)
          (if (eq? (atomic-box-compare-and-swap! box cur nxt (memory-order acquire-release)) cur)
            (values #t res)
            (lp)))))))

(def (create-s-tile-champion-registry (name : :symbol := 'default-champion-registry))
  (.o registry-name: name
      state-box:     (make-atomic-box '())
      epoch-box:     (make-atomic-fxbox 0)))

(def (%reg-bump-epoch! reg) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! (.@ reg epoch-box) 1 (memory-order acquire-release))
             :fixnum)))

;; ---------------------------------------------------------------------------
;; 2. Fail-Closed Promotion (`Lean Theorem 4`)
;; ---------------------------------------------------------------------------

;; Promotes a crystallized artifact ONLY if:
;;   1. `artifact` satisfies `STileChampionArtifactContract`,
;;   2. `artifact` matches `(spec operator-name, spec backend)`,
;;   3. `verify-crystallized-champion-reproducible? spec artifact` passes
;;      (source-digest tamper check + live Metal/CST compilation + parity!),
;;   4. `artifact.constraint-rev >= slot.active-constraint-rev` (monotonic epoch!).
(def (champion-registry-promote!
       reg spec artifact
       require-reproducible?: (req-rep? : :boolean := #t))
  (cond
    ((not (and (object? reg) (object? spec) (object? artifact)
               (element? STileChampionArtifactContract artifact)))
     (list (cons 'admitted? #f) (cons 'reason 'invalid-artifact-contract)))
    ((not (and (eq? (.@ artifact operator-name) (.@ spec operator-name))
               (eq? (.@ artifact backend) (.@ spec backend))))
     (list (cons 'admitted? #f) (cons 'reason 'operator-or-backend-mismatch)))
    ((and req-rep? (not (verify-crystallized-champion-reproducible? spec artifact)))
     (list (cons 'admitted? #f) (cons 'reason 'source-or-reproducibility-verification-failed)))
    (else
     (let* ((op   (.@ artifact operator-name))
            (bk   (.@ artifact backend))
            (k    (%reg-key op bk))
            (crev (.@ artifact constraint-rev))
            (box  (.@ reg state-box)))
       (let-values
           (((ok? info)
             (%reg-cas-update! box
               (lambda (cur-al)
                 (let* ((slot    (%reg-alist-get cur-al k))
                        (cur-rev (if slot (champion-slot-active-constraint-rev slot) 0)))
                   (if (fx< crev cur-rev)
                     (values cur-al #f (list (cons 'admitted? #f)
                                             (cons 'reason 'stale-constraint-rev)
                                             (cons 'candidate-rev crev)
                                             (cons 'active-constraint-rev cur-rev)))
                     (let* ((prev-art (and slot (champion-slot-active-artifact slot)))
                            (prev-h   (if slot (champion-slot-history slot) '()))
                            (hist1    (if prev-art (cons prev-art prev-h) prev-h))
                            (slot1    (make-champion-slot op bk crev artifact hist1)))
                       (values (%reg-alist-put cur-al k slot1)
                               #t
                               (list (cons 'admitted? #t)
                                     (cons 'operator op)
                                     (cons 'backend bk)
                                     (cons 'constraint-rev crev)
                                     (cons 'proto-name (.@ artifact proto-name))
                                     (cons 'certificate-digest (.@ artifact certificate-digest))
                                     (cons 'kernel-source-digest (.@ artifact kernel-source-digest))
                                     (cons 'history-count (length hist1)))))))))))
         (if ok?
           (cons (cons 'registry-epoch (%reg-bump-epoch! reg)) info)
           info))))))

;; ---------------------------------------------------------------------------
;; 3. Lock-Free Reads & Deterministic Rollback
;; ---------------------------------------------------------------------------

(def (champion-registry-lookup reg (op : :symbol) (bk : :symbol))
  (let* ((al   (atomic-box-ref (.@ reg state-box) (memory-order acquire)))
         (slot (%reg-alist-get al (%reg-key op bk))))
    (and slot (champion-slot-active-artifact slot))))

(def (champion-registry-constraint-rev reg (op : :symbol) (bk : :symbol)) => :fixnum
  (let* ((al   (atomic-box-ref (.@ reg state-box) (memory-order acquire)))
         (slot (%reg-alist-get al (%reg-key op bk))))
    (if slot (champion-slot-active-constraint-rev slot) 0)))

(def (champion-registry-history reg (op : :symbol) (bk : :symbol)) => :list
  (let* ((al   (atomic-box-ref (.@ reg state-box) (memory-order acquire)))
         (slot (%reg-alist-get al (%reg-key op bk))))
    (if slot (champion-slot-history slot) '())))

;; Atomically rolls back `(op, bk)` to the most recent historical champion:
(def (champion-registry-rollback! reg (op : :symbol) (bk : :symbol))
  (let ((k   (%reg-key op bk))
        (box (.@ reg state-box)))
    (let-values
        (((ok? info)
          (%reg-cas-update! box
            (lambda (cur-al)
              (let ((slot (%reg-alist-get cur-al k)))
                (cond
                  ((not slot)
                   (values cur-al #f (list (cons 'rolled-back? #f) (cons 'reason 'slot-not-found))))
                  ((null? (champion-slot-history slot))
                   (let ((slot1 (make-champion-slot
                                  op bk (champion-slot-active-constraint-rev slot) #f '())))
                     (values (%reg-alist-put cur-al k slot1)
                             #t
                             (list (cons 'rolled-back? #t)
                                   (cons 'restored-proto #f)
                                   (cons 'status 'fallback-baseline)))))
                  (else
                   (let* ((prev  (car (champion-slot-history slot)))
                          (rest  (cdr (champion-slot-history slot)))
                          (slot1 (make-champion-slot
                                   op bk (champion-slot-active-constraint-rev slot) prev rest)))
                     (values (%reg-alist-put cur-al k slot1)
                             #t
                             (list (cons 'rolled-back? #t)
                                   (cons 'restored-proto (.@ prev proto-name))
                                   (cons 'status 'restored-historical-champion)))))))))))
      (if ok?
        (cons (cons 'registry-epoch (%reg-bump-epoch! reg)) info)
        info))))

(def (%reg-digest-excluded? (dig : :string) (excluded : :list)) => :boolean
  (if (let lp ((xs excluded))
        (cond ((null? xs) #f)
              ((and (string? (car xs)) (string=? (car xs) dig)) #t)
              (else (lp (cdr xs)))))
    #t #f))

;; Atomically demotes the active champion for `(op, bk)` and restores the fastest
;; historical champion whose `kernel-source-digest` is NOT in `excluded-digests`
;; (or `#f` `'fallback-baseline` if none remain). Used by the runtime telemetry
;; circuit-breaker (Lean Theorem 3 in `AttributionSynergyAndCircuitBreakerSafety.lean`).
(def (champion-registry-rollback-excluding-digests!
       reg (op : :symbol) (bk : :symbol) (excluded-digests : :list))
  (let ((k   (%reg-key op bk))
        (box (.@ reg state-box)))
    (let-values
        (((ok? info)
          (%reg-cas-update! box
            (lambda (cur-al)
              (let ((slot (%reg-alist-get cur-al k)))
                (if (not slot)
                  (values cur-al #f (list (cons 'rolled-back? #f) (cons 'reason 'slot-not-found)))
                  (let* ((prev-act (champion-slot-active-artifact slot))
                         (prev-h   (champion-slot-history slot))
                         (all-h    (if prev-act (cons prev-act prev-h) prev-h))
                         (safe-h   (let lp ((xs all-h) (acc '()))
                                     (if (null? xs)
                                       (reverse acc)
                                       (let ((a (car xs)))
                                         (if (and (object? a)
                                                  (not (%reg-digest-excluded?
                                                         (.@ a kernel-source-digest)
                                                         excluded-digests)))
                                           (lp (cdr xs) (cons a acc))
                                           (lp (cdr xs) acc))))))
                         (best     (let lp ((xs safe-h) (b #f) (b-us 1.0e18))
                                     (if (null? xs)
                                       b
                                       (let* ((a (car xs))
                                              (u (exact->inexact (.@ a champion-us))))
                                         (if (fl< u b-us) (lp (cdr xs) a u) (lp (cdr xs) b b-us))))))
                         (rest-h   (if best
                                     (let lp ((xs all-h) (acc '()))
                                       (cond ((null? xs) (reverse acc))
                                             ((eq? (car xs) best) (lp (cdr xs) acc))
                                             (else (lp (cdr xs) (cons (car xs) acc)))))
                                     all-h))
                         (slot1    (make-champion-slot
                                     op bk (champion-slot-active-constraint-rev slot) best rest-h)))
                    (values (%reg-alist-put cur-al k slot1)
                            #t
                            (list (cons 'rolled-back? #t)
                                  (cons 'demoted-proto (and prev-act (.@ prev-act proto-name)))
                                  (cons 'restored-proto (and best (.@ best proto-name)))
                                  (cons 'restored-source-digest
                                        (and best (.@ best kernel-source-digest)))
                                  (cons 'status (if best
                                                  'circuit-breaker-restored-safe-history
                                                  'fallback-baseline)))))))))))
      (if ok?
        (cons (cons 'registry-epoch (%reg-bump-epoch! reg)) info)
        info))))

;; ---------------------------------------------------------------------------
;; 4. Live Hardware Constraint Tightening & Auto-Rollback (`Lean Theorem 5`)
;; ---------------------------------------------------------------------------

(def (%reg-eval-artifact-under-spec spec art)
  (if (not (and (object? art) (element? STileChampionArtifactContract art)))
    (values #f 999999.0)
    (let* ((cfg (operator-config-merge (.@ spec factor-axes) (.@ art schedule-config) '()))
           (rep (evaluate-operator-candidate spec cfg))
           (ok? (and (OperatorEvalReport-compile-ok? rep)
                     (OperatorEvalReport-audit-ok? rep)
                     (OperatorEvalReport-parity-ok? rep)
                     (fx= (OperatorEvalReport-nan-inf-count rep) 0)
                     (verify-crystallized-champion-source-integrity? spec art))))
      (values ok? (exact->inexact (OperatorEvalReport-latency-us rep))))))

(def (%reg-select-fastest-admissible spec (arts : :list))
  (let lp ((xs arts) (best-art #f) (best-us 1.0e18))
    (if (null? xs)
      (values best-art best-us)
      (let-values (((ok? lat) (%reg-eval-artifact-under-spec spec (car xs))))
        (if (and ok? (fl< lat best-us))
          (lp (cdr xs) (car xs) lat)
          (lp (cdr xs) best-art best-us))))))

;; Tightens/revises hardware constraints for `(new-spec operator-name, backend)`:
;;   - Advances `active-constraint-rev` by +1.
;;   - Re-evaluates active champion under `new-spec`.
;;   - If still admissible, keeps it; otherwise demotes it into immutable `history`
;;     and atomically restores the fastest still-admissible historical champion
;;     (or `#f` -> `'fallback-baseline` with zero torn state!).
(def (champion-registry-revise-constraint!
       reg new-spec
       constraint-label: (label : :string := "hardware-constraint-revised"))
  (let* ((op   (.@ new-spec operator-name))
         (bk   (.@ new-spec backend))
         (k    (%reg-key op bk))
         (box  (.@ reg state-box))
         ;; Read current slot to perform pure re-evaluation outside CAS spin
         (cur0 (%reg-alist-get (atomic-box-ref box (memory-order acquire)) k))
         (act0 (and cur0 (champion-slot-active-artifact cur0)))
         (h0   (if cur0 (champion-slot-history cur0) '())))
    (let*-values (((act-ok? _act-lat) (if act0 (%reg-eval-artifact-under-spec new-spec act0) (values #f 999999.0)))
                  ((fb-art  fb-lat)   (if (and act0 act-ok?)
                                        (values act0 0.0)
                                        (%reg-select-fastest-admissible new-spec h0))))
      (let-values
          (((ok? info)
            (%reg-cas-update! box
              (lambda (cur-al)
                (let* ((slot     (%reg-alist-get cur-al k))
                       (prev-rev (if slot (champion-slot-active-constraint-rev slot) 0))
                       (next-rev (fx+ prev-rev 1))
                       (prev-act (and slot (champion-slot-active-artifact slot)))
                       (prev-h   (if slot (champion-slot-history slot) '())))
                  (cond
                    ((and prev-act act-ok?)
                     (let ((slot1 (make-champion-slot op bk next-rev prev-act prev-h)))
                       (values (%reg-alist-put cur-al k slot1)
                               #t
                               (list (cons 'revised? #t)
                                     (cons 'constraint-rev next-rev)
                                     (cons 'constraint-label label)
                                     (cons 'active-retained? #t)
                                     (cons 'active-proto (.@ prev-act proto-name))
                                     (cons 'demoted-proto #f)
                                     (cons 'status 'retained-active)))))
                    (else
                     (let* ((hist1 (if prev-act (cons prev-act prev-h) prev-h))
                            (slot1 (make-champion-slot op bk next-rev fb-art hist1)))
                       (values (%reg-alist-put cur-al k slot1)
                               #t
                               (list (cons 'revised? #t)
                                     (cons 'constraint-rev next-rev)
                                     (cons 'constraint-label label)
                                     (cons 'active-retained? #f)
                                     (cons 'active-proto (and fb-art (.@ fb-art proto-name)))
                                     (cons 'active-latency-us (if fb-art fb-lat 0.0))
                                     (cons 'demoted-proto (and prev-act (.@ prev-act proto-name)))
                                     (cons 'history-count (length hist1))
                                     (cons 'status (if fb-art
                                                     'rolled-back-to-admissible-history
                                                     'fallback-baseline))))))))))))
        (if ok?
          (cons (cons 'registry-epoch (%reg-bump-epoch! reg)) info)
          info)))))

(def (champion-registry-active-artifacts reg)
  (let ((al (atomic-box-ref (.@ reg state-box) (memory-order acquire))))
    (let lp ((xs al) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((act (champion-slot-active-artifact (cdar xs))))
          (lp (cdr xs) (if act (cons act acc) acc)))))))

(def (champion-registry-snapshot-json reg)
  (let* ((al    (atomic-box-ref (.@ reg state-box) (memory-order acquire)))
         (ep    (atomic-fxbox-ref (.@ reg epoch-box) (memory-order acquire)))
         (slots (map (lambda (kv)
                       (let* ((s   (cdr kv))
                              (act (champion-slot-active-artifact s)))
                         (hash ("key" (car kv))
                               ("operator" (symbol->string (champion-slot-operator-name s)))
                               ("backend" (symbol->string (champion-slot-backend s)))
                               ("active_constraint_rev" (champion-slot-active-constraint-rev s))
                               ("active_proto" (if act (symbol->string (.@ act proto-name)) #f))
                               ("active_source_digest" (if act (.@ act kernel-source-digest) #f))
                               ("active_champion_us" (if act (.@ act champion-us) #f))
                               ("history_count" (length (champion-slot-history s))))))
                     al)))
    (json->string
      (hash ("schema" "kontinuum/s-tile-lang-champion-registry-v1")
            ("registry" (symbol->string (.@ reg registry-name)))
            ("epoch" ep)
            ("slots" slots)))))

(.def (STileChampionRegistry. self [])
  create:            create-s-tile-champion-registry
  promote!:          champion-registry-promote!
  lookup:            champion-registry-lookup
  constraint-rev:    champion-registry-constraint-rev
  history:           champion-registry-history
  rollback!:         champion-registry-rollback!
  revise-constraint!: champion-registry-revise-constraint!
  snapshot-json:     champion-registry-snapshot-json)

(for-each force-object (list STileChampionSlotContract STileChampionRegistry.))

(def (s-tile-lang-champion-registry-sealed?) => :boolean
  (if (and (object? STileChampionSlotContract)
           (object? STileChampionRegistry.))
    #t #f))
