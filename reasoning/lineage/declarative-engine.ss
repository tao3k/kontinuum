;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Generic Declarative POO + `json-proto` Live Evolution Engine
;;; (`reasoning/lineage/declarative-engine.ss`).
;;;
;;; Architecture:
;;;   A 100% domain-agnostic Live Evolution Engine that ANY POO prototype or
;;;   `json-proto` Record-backed prototype can inherit directly via standard POO
;;;   multiple inheritance:
;;;
;;;     (def MyEvolvableConfig.
;;;       (.o (:: @ [MyConfig. Evolvable.])
;;;           evolvable_domain:    "my-domain"
;;;           evolvable_contract:  MyConfigSpec
;;;           evolvable_name_slot: 'policy_name
;;;           evolvable_genes:     (list (evolution-choice-gene "window" '(512 256))
;;;                                      (evolution-real-gene   "alpha"  0.01 0.05 0.92))
;;;           frozen_slots:        '("safety_cap" "hardware_invariants")))
;;;
;;;   Design Invariants:
;;;     1. Default-Deny Parameter Sealing: ONLY slots declaratively listed in
;;;        `evolvable_genes` (plus `evolvable_name_slot` for lineage tagging)
;;;        may be mutated. Any attempt by an Agent or mutator to touch a
;;;        `frozen_slots` entry, an undeclared slot, or an out-of-bounds value
;;;        aborts immediately via SRFI-226 `abort-to-control-prompt` (0 bytes).
;;;     2. Immutable Multi-Generation POO Lineage: Child & grandchild prototypes
;;;        are derived incrementally via `(json-proto-decode contract ov base: parent)`
;;;        (`.+`), automatically inheriting `Evolvable.` metadata and leaving
;;;        all ancestor prototypes provably unmutated (`base_immutable_ok`).
;;;     3. SRFI-226 Delimited Fitness Gating: Caller-supplied `fitness-oracle!`
;;;        evaluates each candidate; any safety violation aborts with 0-byte
;;;        rollback, preserving the Pareto-best admitted incumbent.
;;;     4. Persistent `json-proto` Snapshot Roundtrip: Serializes the champion
;;;        using only its domain `json-proto` contract (`proto->json-hash`),
;;;        reloads via `json-proto-decode`, and verifies exact field equality.

(export EvolutionGeneSpec
        EvolutionEngineSpec
        EvolutionFitnessResult
        EvolutionCandidateResult
        EvolutionEngineSummary
        Evolvable.
        EvolutionEngine.
        StrictParetoEvolutionEngine.
        evolution-choice-gene
        evolution-int-gene
        evolution-real-gene
        evolve-engine-config
        evolution-derive-checked-child
        evolution-save-snapshot!
        evolution-load-snapshot
        evolution-proto-equal?
        run-evolution-engine! lineage-declarative-engine-fault-count reset-lineage-declarative-engine-fault-count!)

(def *lineage-declarative-engine-fault-count* (make-atomic-fxbox 0))
(def (lineage-declarative-engine-fault-count) => :fixnum (atomic-fxbox-ref *lineage-declarative-engine-fault-count* (memory-order acquire)))
(def (reset-lineage-declarative-engine-fault-count!) => :void (atomic-fxbox-set! *lineage-declarative-engine-fault-count* 0 (memory-order release)) (void))
(def (%lineage-declarative-engine-record-fault! _e) (atomic-fxbox-fetch-add! *lineage-declarative-engine-fault-count* 1 (memory-order relaxed)) (void))
(def (%lineage-declarative-engine-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *lineage-declarative-engine-fault-count* 1 (memory-order relaxed)) #f)

(import (only-in :clan/poo/object .def .o .@ .ref .slot?)
        :std/encoding/json
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

;; Declarative Mutable Gene Descriptor (stored in `Evolvable.evolvable_genes`).
(def EvolutionGeneSpec
  (Record
    slot_name:    [String]
    kind:         [String]
    min_val:      [Real]
    max_val:      [Real]
    choices:      [(List Real)]
    refine_scale: [Real]))

;; Strong-Typed `json-proto` Evolution Engine Configuration Contract.
(def EvolutionEngineSpec
  (Record
    engine_name:          [String]
    generations:          [Integer]
    min_speedup_milli:    [Integer]
    min_accept_pct:       [Integer]
    max_phys_mb:          [Integer]
    max_mtl_mb:           [Integer]
    require_zero_drift:   [Bool]
    include_safety_probe: [Bool]
    promote_champion:     [Bool]))

;; Domain-Agnostic Fitness Telemetry Returned by Any Caller `fitness-oracle!`.
(def EvolutionFitnessResult
  (Record
    score_milli:     [Integer]
    speedup_milli:   [Integer]
    accept_pct:      [Integer]
    parity_pct:      [Integer]
    drift_ppm:       [Integer]
    peak_phys_mb:    [Integer]
    peak_mtl_mb:     [Integer]
    nan_inf:         [Integer]
    extra_ok:        [Bool]
    extra_reason:    [String]))

;; Per-Candidate Audit Record Emitted During Multi-Generation Evolution.
(def EvolutionCandidateResult
  (Record
    candidate_id:       [String]
    generation:         [Integer]
    lineage_depth:      [Integer]
    parent_name:        [String]
    mutation_op:        [String]
    admitted:           [Bool]
    rejection_reason:   [String]
    srfi_aborted:       [Bool]
    sealed_slot_reject: [Bool]
    rollback_bytes:     [Integer]
    speedup_milli:      [Integer]
    accept_pct:         [Integer]
    parity_pct:         [Integer]
    drift_ppm:          [Integer]
    peak_phys_mb:       [Integer]
    peak_mtl_mb:        [Integer]
    pareto_score_milli: [Integer]))

;; Generic Evolution Summary Record (domain-agnostic; caller attaches typed champion).
(def EvolutionEngineSummary
  (Record
    domain_name:            [String]
    engine_name:            [String]
    generations_run:        [Integer]
    candidates_evaluated:   [Integer]
    candidates_admitted:    [Integer]
    candidates_rejected:    [Integer]
    sealed_slot_rejects:    [Integer]
    srfi_rollbacks_proven:  [Integer]
    rollback_bytes:         [Integer]
    base_speedup_milli:     [Integer]
    champion_speedup_milli: [Integer]
    champion_accept_pct:    [Integer]
    champion_parity_pct:    [Integer]
    champion_drift_ppm:     [Integer]
    base_immutable_ok:      [Bool]
    lineage_depth:          [Integer]
    snapshot_roundtrip_ok:  [Bool]
    snapshot_path:          [String]
    active_promoted:        [Bool]
    peak_phys_mb:           [Integer]
    peak_mtl_mb:            [Integer]
    nan_inf:                [Integer]))

;; Reusable POO Mixin Prototype: ANY POO or `json-proto` prototype inherits
;; `(:: @ [MyProto. Evolvable.])` and declaratively overrides `evolvable_genes`
;; and `frozen_slots`.
(.def (Evolvable. self)
  evolvable_domain:    "generic"
  evolvable_contract:  #f
  evolvable_name_slot: 'policy_name
  evolvable_genes:     '()
  frozen_slots:        '()
  base_lineage_depth:  1)

;; Reusable Immutable Base POO Prototype for the Evolution Engine Itself.
(.def (EvolutionEngine. self)
  engine_name:          "base-evolution-engine"
  generations:          2
  min_speedup_milli:    1200
  min_accept_pct:       75
  max_phys_mb:          512
  max_mtl_mb:           512
  require_zero_drift:   #t
  include_safety_probe: #t
  promote_champion:     #t)

;; Strict Pareto Safety-Gated Engine Prototype Inheriting `(:: @ EvolutionEngine.)`.
(def StrictParetoEvolutionEngine.
  (.o (:: @ EvolutionEngine.)
      engine_name: "strict-pareto-evolution"))

;; Declarative Gene Constructors for Domain Authors.
(def (evolution-choice-gene sname choice-list)
  (let* ((nums (filter number? choice-list))
         (lo   (if (pair? nums) (exact->inexact (apply min nums)) 0.0))
         (hi   (if (pair? nums) (exact->inexact (apply max nums)) 0.0)))
    (validate EvolutionGeneSpec
              (.o slot_name:    sname
                  kind:         "choice"
                  min_val:      lo
                  max_val:      hi
                  choices:      choice-list
                  refine_scale: 1.0))))

(def (evolution-int-gene slot-name min-v max-v (scale 0.85))
  (validate EvolutionGeneSpec
            (.o slot_name:    slot-name
                kind:         "int"
                min_val:      (exact->inexact min-v)
                max_val:      (exact->inexact max-v)
                choices:      '()
                refine_scale: (exact->inexact scale))))

(def (evolution-real-gene slot-name min-v max-v (scale 0.92))
  (validate EvolutionGeneSpec
            (.o slot_name:    slot-name
                kind:         "real"
                min_val:      (exact->inexact min-v)
                max_val:      (exact->inexact max-v)
                choices:      '()
                refine_scale: (exact->inexact scale))))

(def (%hget-int h k lo hi fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (number? v) (max lo (min hi (inexact->exact (round v)))) fallback)))

(def (%hget-bool h k fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (boolean? v) v fallback)))

(def (%hget-str h k fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (and (string? v) (> (string-length v) 0)) v fallback)))

(def (%round4 x) (/ (round (* x 10000.0)) 10000.0))

;; Derive an immutable child POO engine configuration via `(:: @ base-engine)`.
(def (evolve-engine-config base-engine override-hash)
  (let* ((h (if (hash-table? override-hash) override-hash (make-hash-table)))
         (child
          (.o (:: @ base-engine)
              engine_name:          (%hget-str  h "engine_name"          (.@ base-engine engine_name))
              generations:          (%hget-int  h "generations"          2 4 (.@ base-engine generations))
              min_speedup_milli:    (%hget-int  h "min_speedup_milli"    1100 5000 (.@ base-engine min_speedup_milli))
              min_accept_pct:       (%hget-int  h "min_accept_pct"       50 100 (.@ base-engine min_accept_pct))
              max_phys_mb:          (%hget-int  h "max_phys_mb"          256 512 (.@ base-engine max_phys_mb))
              max_mtl_mb:           (%hget-int  h "max_mtl_mb"           128 512 (.@ base-engine max_mtl_mb))
              require_zero_drift:   (%hget-bool h "require_zero_drift"   (.@ base-engine require_zero_drift))
              include_safety_probe: (%hget-bool h "include_safety_probe" (.@ base-engine include_safety_probe))
              promote_champion:     (%hget-bool h "promote_champion"     (.@ base-engine promote_champion)))))
    (validate EvolutionEngineSpec child)))

(def (%find-gene genes slot-str)
  (let lp ((gs genes))
    (cond ((null? gs) #f)
          ((string=? (.@ (car gs) slot_name) slot-str) (car gs))
          (else (lp (cdr gs))))))

(def (%member-str? xs s)
  (let lp ((ls xs))
    (cond ((null? ls) #f)
          ((string=? (car ls) s) #t)
          (else (lp (cdr ls))))))

(def (%gene-value-in-bounds? gene v)
  (let ((k (.@ gene kind)))
    (cond
     ((string=? k "choice") (and (member v (.@ gene choices)) #t))
     ((string=? k "int")
      (and (integer? v) (>= v (.@ gene min_val)) (<= v (.@ gene max_val))))
     ((string=? k "real")
      (and (number? v) (>= v (.@ gene min_val)) (<= v (.@ gene max_val))))
     (else #f))))

(def (%val-equal? a b)
  (cond
   ((and (number? a) (number? b)) (< (abs (- a b)) 1e-6))
   ((and (string? a) (string? b)) (string=? a b))
   ((and (boolean? a) (boolean? b)) (eq? a b))
   (else (equal? a b))))

(def (%json-hash-equal? h1 h2)
  (let ((ks1 (hash-keys h1))
        (ks2 (hash-keys h2)))
    (and (= (length ks1) (length ks2))
         (let lp ((ks ks1))
           (cond ((null? ks) #t)
                 ((let ((k (car ks)))
                    (and (hash-key? h2 k)
                         (%val-equal? (hash-get h1 k) (hash-get h2 k))))
                  (lp (cdr ks)))
                 (else #f))))))

(def (evolution-proto-equal? contract a b)
  (%json-hash-equal? (proto->json-hash contract a)
                     (proto->json-hash contract b)))

(def +evo-decl-max-snapshot-bytes+ 16777216) ;; 16 MiB fail-closed read ceiling
(def %evo-decl-atomic-seq (make-atomic-fxbox 0))

(def (%evo-decl-lstat (path : :string))
  (with-catch %lineage-declarative-engine-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (evolution-save-snapshot! contract path proto)
  (let ((existing (%evo-decl-lstat path)))
    (when (and existing (not (eq? (host-file-info-type existing) 'regular)))
      (error "evolution-save-snapshot!: refusing non-regular target path" path)))
  (let* ((vproto   (validate contract proto))
         (js       (call-with-output-string
                     (lambda (p) (write-json p (proto->json-hash contract vproto)))))
         (seq      (fx+ 1 (atomic-fxbox+/fetch! %evo-decl-atomic-seq 1 (memory-order acquire-release))))
         (tmp      (string-append path ".evo." (number->string (host-process-current-pid)) "."
                                  (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (display js p)
          (newline p)
          (force-output p)))
      (let ((cur (%evo-decl-lstat path)))
        (when (and cur (not (eq? (host-file-info-type cur) 'regular)))
          (error "evolution-save-snapshot!: refusing non-regular target path" path)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      path
      (finally
        (unless renamed?
          (with-catch %lineage-declarative-engine-record-fault! (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (evolution-load-snapshot contract path base-proto)
  (let ((info (%evo-decl-lstat path)))
    (unless (and info
                 (eq? (host-file-info-type info) 'regular)
                 (>= (host-file-info-size info) 0)
                 (<= (host-file-info-size info) +evo-decl-max-snapshot-bytes+))
      (error "evolution-load-snapshot: refusing non-regular or oversize snapshot file" path))
    (validate contract (json-proto-decode contract path base: base-proto file?: #t))))

(def (%make-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%proto-name proto)
  (let ((nsym (.@ proto evolvable_name_slot)))
    (if (and (symbol? nsym) (.slot? proto nsym))
      (let ((v (.ref proto nsym))) (if (string? v) v "unnamed"))
      "unnamed")))

;; SRFI-226 Delimited Declarative Seal Gate + Generic Incremental POO Child Builder:
;;   Returns `(values ok? child-or-#f reason sealed-reject?)`.
;;   ONLY allows mutating slots declared in `(.@ parent evolvable_genes)` within
;;   their declared bounds (plus `evolvable_name_slot` for lineage tagging).
;;   Any attempt to mutate a `frozen_slots` entry or undeclared slot aborts via
;;   SRFI-226 `abort-to-control-prompt` with 0-byte rollback!
(def (evolution-derive-checked-child parent ov-hash)
  (let* ((contract (.@ parent evolvable_contract))
         (genes    (.@ parent evolvable_genes))
         (frozen   (.@ parent frozen_slots))
         (name-str (symbol->string (.@ parent evolvable_name_slot)))
         (tag      (make-prompt-token 'evolution-declarative-seal)))
    (let ((res
           (call-with-control-prompt
             tag
             (lambda ()
               (unless contract
                 (abort-to-control-prompt tag (cons 'invalid "missing-evolvable-contract")))
               (for-each
                 (lambda (k)
                   (let ((v (hash-get ov-hash k)))
                     (cond
                      ((string=? k name-str)
                       (unless (and (string? v) (> (string-length v) 0))
                         (abort-to-control-prompt tag (cons 'bounds "invalid-name-slot"))))
                      ((%member-str? frozen k)
                       (abort-to-control-prompt
                         tag (cons 'sealed (string-append "frozen-slot-mutation-rejected:" k))))
                      (else
                       (let ((g (%find-gene genes k)))
                         (unless g
                           (abort-to-control-prompt
                             tag (cons 'sealed (string-append "undeclared-slot-mutation-rejected:" k))))
                         (unless (%gene-value-in-bounds? g v)
                           (abort-to-control-prompt
                             tag (cons 'bounds (string-append "gene-out-of-bounds:" k)))))))))
                 (hash-keys ov-hash))
               (let ((child (validate contract (json-proto-decode contract ov-hash base: parent))))
                 (list #t child "ok" #f)))
             (lambda (payload)
               (list #f #f (cdr payload) (eq? (car payload) 'sealed))))))
      (values (car res) (cadr res) (caddr res) (cadddr res)))))

;; Build declarative Generation-1 exploration proposals round-robin across
;; ALL declared `evolvable_genes` (up to 3 proposals so every gene is explored!).
(def (%build-gen1-proposals base-proto tag-prefix)
  (let* ((genes    (.@ base-proto evolvable_genes))
         (name-key (symbol->string (.@ base-proto evolvable_name_slot)))
         (out      '())
         (idx      0))
    ;; Pass 1: First distinct mutation from EACH declared gene
    (for-each
      (lambda (g)
        (when (< idx 3)
          (let* ((sn  (.@ g slot_name))
                 (k   (.@ g kind))
                 (cur (.ref base-proto (string->symbol sn))))
            (cond
             ((string=? k "choice")
              (let ((ch (let clp ((cs (.@ g choices)))
                          (cond ((null? cs) #f)
                                ((not (%val-equal? (car cs) cur)) (car cs))
                                (else (clp (cdr cs)))))))
                (when ch
                  (set! idx (+ idx 1))
                  (let* ((cid (string-append tag-prefix "-g1-c" (number->string idx)))
                         (ov  (%make-hash `((,name-key . ,cid) (,sn . ,ch)))))
                    (set! out (cons (list cid (string-append "gene-choice:" sn) ov) out))))))
             ((string=? k "int")
              (let ((nv (inexact->exact (round (max (.@ g min_val) (min (.@ g max_val) (* cur (.@ g refine_scale))))))))
                (when (not (= nv cur))
                  (set! idx (+ idx 1))
                  (let* ((cid (string-append tag-prefix "-g1-i" (number->string idx)))
                         (ov  (%make-hash `((,name-key . ,cid) (,sn . ,nv)))))
                    (set! out (cons (list cid (string-append "gene-int:" sn) ov) out))))))
             ((string=? k "real")
              (let ((nv (%round4 (max (.@ g min_val) (min (.@ g max_val) (* cur (.@ g refine_scale)))))))
                (when (not (%val-equal? nv cur))
                  (set! idx (+ idx 1))
                  (let* ((cid (string-append tag-prefix "-g1-r" (number->string idx)))
                         (ov  (%make-hash `((,name-key . ,cid) (,sn . ,nv)))))
                    (set! out (cons (list cid (string-append "gene-real:" sn) ov) out))))))))))
      genes)
    ;; Pass 2: If fewer than 2 proposals so far, take a second choice from choice genes
    (when (< idx 2)
      (for-each
        (lambda (g)
          (when (and (< idx 2) (string=? (.@ g kind) "choice"))
            (let* ((sn  (.@ g slot_name))
                   (cur (.ref base-proto (string->symbol sn)))
                   (cs  (filter (lambda (x) (not (%val-equal? x cur))) (.@ g choices))))
              (when (>= (length cs) 2)
                (set! idx (+ idx 1))
                (let* ((ch  (cadr cs))
                       (cid (string-append tag-prefix "-g1-c" (number->string idx)))
                       (ov  (%make-hash `((,name-key . ,cid) (,sn . ,ch)))))
                  (set! out (cons (list cid (string-append "gene-choice:" sn) ov) out)))))))
        genes))
    (reverse out)))

;; Build declarative Generation-2..G elitist refinement proposal purely from `evolvable_genes`:
;; Refines continuous/integer genes while preserving the Gen-1 winning discrete choice gene
;; (only mutates a choice gene if no real/int genes are declared).
(def (%build-gen-refine-proposal parent-proto tag-prefix gen)
  (let* ((genes     (.@ parent-proto evolvable_genes))
         (name-key  (symbol->string (.@ parent-proto evolvable_name_slot)))
         (cid       (string-append tag-prefix "-g" (number->string gen) "-elite"))
         (pairs     (list (cons name-key cid)))
         (has-cont? (let lp ((gs genes))
                      (and (pair? gs)
                           (or (string=? (.@ (car gs) kind) "real")
                               (string=? (.@ (car gs) kind) "int")
                               (lp (cdr gs)))))))
    (for-each
      (lambda (g)
        (let* ((sn  (.@ g slot_name))
               (k   (.@ g kind))
               (cur (.ref parent-proto (string->symbol sn))))
          (cond
           ((string=? k "real")
            (let ((nv (%round4 (max (.@ g min_val) (min (.@ g max_val) (* cur (.@ g refine_scale)))))))
              (set! pairs (cons (cons sn nv) pairs))))
           ((string=? k "int")
            (let ((nv (inexact->exact (round (max (.@ g min_val) (min (.@ g max_val) (* cur (.@ g refine_scale))))))))
              (set! pairs (cons (cons sn nv) pairs))))
           ((and (string=? k "choice") (not has-cont?))
            (let ((alt (let clp ((cs (.@ g choices)))
                         (cond ((null? cs) cur)
                               ((not (%val-equal? (car cs) cur)) (car cs))
                               (else (clp (cdr cs)))))))
              (set! pairs (cons (cons sn alt) pairs)))))))
      genes)
    (list cid "elitist-gene-refine" (%make-hash pairs))))

;; Build a declarative frozen-slot adversarial probe (attempts to mutate `frozen_slots[0]`).
(def (%build-frozen-slot-probe base-proto tag-prefix)
  (let* ((frozen   (.@ base-proto frozen_slots))
         (name-key (symbol->string (.@ base-proto evolvable_name_slot))))
    (and (pair? frozen)
         (let* ((fsn (car frozen))
                (cid (string-append tag-prefix "-g1-sealed-probe"))
                (ov  (%make-hash `((,name-key . ,cid) (,fsn . 9999)))))
           (list cid (string-append "adversarial-sealed-slot:" fsn) ov)))))

;; SRFI-226 Delimited Fitness Safety Gate over any caller `fitness-oracle!`.
(def (%evaluate-candidate-fitness!
       cand-proto cand-id gen depth parent-name mut-op fitness-oracle! eng-cfg)
  (let* ((fit      (validate EvolutionFitnessResult (fitness-oracle! cand-proto)))
         (spd-m    (.@ fit speedup_milli))
         (acc-pct  (.@ fit accept_pct))
         (par-pct  (.@ fit parity_pct))
         (drift    (.@ fit drift_ppm))
         (phys-mb  (.@ fit peak_phys_mb))
         (mtl-mb   (.@ fit peak_mtl_mb))
         (nf       (.@ fit nan_inf))
         (score    (.@ fit score_milli))
         (tag      (make-prompt-token 'evolution-fitness-safety-gate)))
    (let ((gate
           (call-with-control-prompt
             tag
             (lambda ()
               (when (not (= par-pct 100))
                 (abort-to-control-prompt tag "token-parity-below-100"))
               (when (and (.@ eng-cfg require_zero_drift) (> drift 0))
                 (abort-to-control-prompt tag "nonzero-logit-drift-ppm"))
               (when (> nf 0)
                 (abort-to-control-prompt tag "nan-or-inf-detected"))
               (when (or (> phys-mb (.@ eng-cfg max_phys_mb))
                         (> mtl-mb (.@ eng-cfg max_mtl_mb)))
                 (abort-to-control-prompt tag "memory-ceiling-exceeded"))
               (when (< spd-m (.@ eng-cfg min_speedup_milli))
                 (abort-to-control-prompt tag "speedup-below-floor"))
               (when (< acc-pct (.@ eng-cfg min_accept_pct))
                 (abort-to-control-prompt tag "acceptance-below-floor"))
               (unless (.@ fit extra_ok)
                 (abort-to-control-prompt tag (.@ fit extra_reason)))
               (cons #t "ok"))
             (lambda (reason) (cons #f reason)))))
      (let* ((ok? (car gate))
             (rec (validate EvolutionCandidateResult
                            (.o candidate_id:       cand-id
                                generation:         gen
                                lineage_depth:      depth
                                parent_name:        parent-name
                                mutation_op:        mut-op
                                admitted:           ok?
                                rejection_reason:   (cdr gate)
                                srfi_aborted:       (not ok?)
                                sealed_slot_reject: #f
                                rollback_bytes:     0
                                speedup_milli:      spd-m
                                accept_pct:         acc-pct
                                parity_pct:         par-pct
                                drift_ppm:          drift
                                peak_phys_mb:       phys-mb
                                peak_mtl_mb:        mtl-mb
                                pareto_score_milli: (if ok? score 0)))))
        (values rec nf)))))

;; Generic Multi-Generation Evolution Engine Entry Point:
;;   Accepts ANY POO prototype inheriting `(:: @ Evolvable.)`, a caller-owned
;;   `fitness-oracle!`, engine config, snapshot path, and optional `promote-fn!`.
;;   Returns `(values EvolutionEngineSummary champion-proto candidates-list)`.
(def (run-evolution-engine! target-proto fitness-oracle!
                            engine-cfg: (eng-arg #f)
                            tag-prefix: (tag-prefix "evo")
                            snapshot-path: (snap-path (runtime-scratch-path "evolution_champion.json"))
                            promote-fn: (promote-fn! #f))
  (let* ((contract   (.@ target-proto evolvable_contract))
         (domain     (.@ target-proto evolvable_domain))
         (base-depth (.@ target-proto base_lineage_depth))
         (base-snap  (proto->json-hash contract target-proto))
         (eng-cfg    (if eng-arg
                       (validate EvolutionEngineSpec eng-arg)
                       (validate EvolutionEngineSpec StrictParetoEvolutionEngine.)))
         (gens       (.@ eng-cfg generations))
         (probe?     (.@ eng-cfg include_safety_probe))
         (promote?   (.@ eng-cfg promote_champion))
         (ev-cnt     0)
         (adm-cnt    0)
         (rej-cnt    0)
         (seal-rej   0)
         (rb-cnt     0)
         (max-pp     0)
         (max-pm     0)
         (tot-nf     0)
         (max-depth  base-depth)
         (best-rec   #f)
         (best-proto target-proto)
         (gen1-rec   #f)
         (gen1-proto target-proto)
         (gen1-depth base-depth)
         (history    '()))
    (def (record! rec proto nf)
      (set! ev-cnt (+ ev-cnt 1))
      (set! tot-nf (+ tot-nf nf))
      (set! history (cons rec history))
      (when (> (.@ rec peak_phys_mb) max-pp) (set! max-pp (.@ rec peak_phys_mb)))
      (when (> (.@ rec peak_mtl_mb) max-pm) (set! max-pm (.@ rec peak_mtl_mb)))
      (if (.@ rec admitted)
        (begin
          (set! adm-cnt (+ adm-cnt 1))
          (when (> (.@ rec lineage_depth) max-depth)
            (set! max-depth (.@ rec lineage_depth)))
          (when (or (not best-rec)
                    (> (.@ rec pareto_score_milli) (.@ best-rec pareto_score_milli))
                    (and (= (.@ rec pareto_score_milli) (.@ best-rec pareto_score_milli))
                         (> (.@ rec lineage_depth) (.@ best-rec lineage_depth))))
            (set! best-rec rec)
            (set! best-proto proto)))
        (begin
          (set! rej-cnt (+ rej-cnt 1))
          (when (.@ rec sealed_slot_reject) (set! seal-rej (+ seal-rej 1)))
          (when (.@ rec srfi_aborted) (set! rb-cnt (+ rb-cnt 1))))))
    (def (try-eval-override! parent gen pdepth cid mut-op ov-hash)
      (let-values (((ok? child reason sealed?)
                    (evolution-derive-checked-child parent ov-hash)))
        (if ok?
          (let-values (((rec nf)
                        (%evaluate-candidate-fitness!
                          child cid gen (+ pdepth 1) (%proto-name parent)
                          mut-op fitness-oracle! eng-cfg)))
            (record! rec child nf)
            (values rec child (+ pdepth 1)))
          (let ((rec (validate EvolutionCandidateResult
                               (.o candidate_id:       cid
                                   generation:         gen
                                   lineage_depth:      (+ pdepth 1)
                                   parent_name:        (%proto-name parent)
                                   mutation_op:        mut-op
                                   admitted:           #f
                                   rejection_reason:   reason
                                   srfi_aborted:       #t
                                   sealed_slot_reject: sealed?
                                   rollback_bytes:     0
                                   speedup_milli:      0
                                   accept_pct:         0
                                   parity_pct:         100
                                   drift_ppm:          0
                                   peak_phys_mb:       0
                                   peak_mtl_mb:        0
                                   pareto_score_milli: 0))))
            (record! rec parent 0)
            (values rec #f (+ pdepth 1))))))
    ;; Generation 0: Baseline Immutable Prototype Evaluation
    (let-values (((r0 nf0)
                  (%evaluate-candidate-fitness!
                    target-proto (string-append tag-prefix "-g0-base") 0 base-depth
                    domain "baseline-incumbent" fitness-oracle! eng-cfg)))
      (record! r0 target-proto nf0)
      (set! gen1-rec r0)
      (set! gen1-proto target-proto)
      (set! gen1-depth base-depth)
      ;; Generation 1: Declarative Gene Exploration + Frozen-Slot Seal Probe
      (for-each
        (lambda (prop)
          (let-values (((r c d)
                        (try-eval-override!
                          target-proto 1 base-depth (car prop) (cadr prop) (caddr prop))))
            (when (and (.@ r admitted)
                       (or (= gen1-depth base-depth)
                           (> (.@ r pareto_score_milli) (.@ gen1-rec pareto_score_milli))))
              (set! gen1-rec r)
              (set! gen1-proto c)
              (set! gen1-depth d))))
        (%build-gen1-proposals target-proto tag-prefix))
      (when probe?
        (let ((fprobe (%build-frozen-slot-probe target-proto tag-prefix)))
          (when fprobe
            (try-eval-override!
              target-proto 1 base-depth (car fprobe) (cadr fprobe) (caddr fprobe)))))
      ;; Generation 2..G: Elitist Grandchild Refinement from Generation-1 Winner
      (let glp ((g 2) (p-rec gen1-rec) (p-proto gen1-proto) (p-depth gen1-depth))
        (when (<= g gens)
          (let ((prop (%build-gen-refine-proposal p-proto tag-prefix g)))
            (let-values (((rg cg dg)
                          (try-eval-override!
                            p-proto g p-depth (car prop) (cadr prop) (caddr prop))))
              (if (and (.@ rg admitted)
                       (>= (.@ rg pareto_score_milli) (.@ p-rec pareto_score_milli)))
                (glp (+ g 1) rg cg dg)
                (glp (+ g 1) p-rec p-proto p-depth))))))
      ;; Post-Run Audit: Ancestor Immutability + Persistent JSON Snapshot Roundtrip + Promotion
      (let* ((champ-rec (or best-rec r0))
             (immut-ok  (%json-hash-equal? base-snap (proto->json-hash contract target-proto)))
             (_saved    (evolution-save-snapshot! contract snap-path best-proto))
             (reloaded  (evolution-load-snapshot contract snap-path target-proto))
             (rt-ok     (evolution-proto-equal? contract best-proto reloaded))
             (promoted? (and promote? (.@ champ-rec admitted) immut-ok rt-ok
                             (if promote-fn! (and (promote-fn! best-proto) #t) #t)))
             (summary
              (validate EvolutionEngineSummary
                        (.o domain_name:            domain
                            engine_name:            (.@ eng-cfg engine_name)
                            generations_run:        gens
                            candidates_evaluated:   ev-cnt
                            candidates_admitted:    adm-cnt
                            candidates_rejected:    rej-cnt
                            sealed_slot_rejects:    seal-rej
                            srfi_rollbacks_proven:  rb-cnt
                            rollback_bytes:         0
                            base_speedup_milli:     (.@ r0 speedup_milli)
                            champion_speedup_milli: (.@ champ-rec speedup_milli)
                            champion_accept_pct:    (.@ champ-rec accept_pct)
                            champion_parity_pct:    (.@ champ-rec parity_pct)
                            champion_drift_ppm:     (.@ champ-rec drift_ppm)
                            base_immutable_ok:      immut-ok
                            lineage_depth:          max-depth
                            snapshot_roundtrip_ok:  rt-ok
                            snapshot_path:          snap-path
                            active_promoted:        promoted?
                            peak_phys_mb:           max-pp
                            peak_mtl_mb:            max-pm
                            nan_inf:                tot-nf))))
        (values summary best-proto (reverse history))))))
