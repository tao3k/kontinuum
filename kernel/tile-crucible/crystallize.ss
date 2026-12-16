;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pareto-Optimal Tile Operator Self-Crystallization Engine
;;; (`kernel/tile-crucible/crystallize.ss`).
;;;
;;; Turns verified Pareto-winning operator candidates from a `def-tile-crucible`
;;; sweep into:
;;;   1. Canonical native POO prototype definitions (`(.def ...)` / `(.mix ...)`
;;;      with automatic `(.cc ...)` slot overrides when specialized)
;;;   2. Round-trip `dsl/tile-op-spec-v1` JSON descriptors preserving the exact
;;;      FNV-1a `content-key`, `pso-name`, `sram-bytes`, and `live-mmas`
;;;   3. Complete REUSE-compliant Gerbil `.ss` catalog modules carrying both the
;;;      crystallized Pareto prototypes and fitted `tile-solver-calibration`
;;;
;;; Strictly ZERO C/FFI, ZERO raw vendor tokens, ZERO `Any`, ZERO `eval`.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix .cc .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool List element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        "./crucible.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file))

(export
  CrystallizedWinnerEntryContract
  CrystallizedModuleArtifactContract
  resolve-op-mixin-symbols
  tile-op->dsl-spec-hash
  tile-op->dsl-spec-json
  tile-op->poo-def-sexpr-string
  crystallize-pareto-winner
  crystallize-crucible-pareto-module
  write-crystallized-pareto-module! tile-crystallize-fault-count reset-tile-crystallize-fault-count!)

(def *tile-crystallize-fault-count* (make-atomic-fxbox 0))
(def (tile-crystallize-fault-count) => :fixnum (atomic-fxbox-ref *tile-crystallize-fault-count* (memory-order acquire)))
(def (reset-tile-crystallize-fault-count!) => :void (atomic-fxbox-set! *tile-crystallize-fault-count* 0 (memory-order release)) (void))
(def (%tile-crystallize-record-fault! _e) (atomic-fxbox-fetch-add! *tile-crystallize-fault-count* 1 (memory-order relaxed)) (void))

;; ---------------------------------------------------------------------------
;; 1. Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type CrystallizedWinnerEntryContract
  (.cc (Record proto-name:      [Symbol]
               pso-name:        [String]
               content-key:     [String]
               batch-m:         [PositiveInt]
               dim-n:           [PositiveInt]
               dim-k:           [PositiveInt]
               measured-us:     [PositiveReal]
               dram-roof-pct:   [PositiveReal]
               precision-proto: [Symbol]
               prologue-proto:  [Symbol]
               quantizer-proto: [Symbol]
               schedule-proto:  [Symbol]
               epilogue-proto:  [Symbol]
               skeleton-proto:  [Symbol]
               sexpr-source:    [String]
               dsl-spec-json:   [String])
       identity: 'kontinuum.kernel.tile-crucible.crystallized-winner-entry))

(define-type CrystallizedModuleArtifactContract
  (.cc (Record module-id:         [Symbol]
               crucible-id:       [Symbol]
               dag-digest:        [String]
               winner-count:      [NonNegativeInt]
               unique-op-count:   [NonNegativeInt]
               entries:           [(List CrystallizedWinnerEntryContract)]
               calibration-sexpr: [String]
               module-source:     [String])
       identity: 'kontinuum.kernel.tile-crucible.crystallized-module-artifact))

(def +crystallize-nonce-box+ (make-atomic-fxbox 0))

(def (%next-crystallize-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +crystallize-nonce-box+ 1 (memory-order acquire-release))
             :fixnum)))

;; ---------------------------------------------------------------------------
;; 2. Canonical POO Mixin Symbol & `dsl/tile-op-spec-v1` Round-Trip Projection
;; ---------------------------------------------------------------------------

(def (%precision-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((fp32-zero-ulp) 'Fp32ZeroUlp.)
    (else            'Fp16HighThroughput.)))

(def (%prologue-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((rmsnorm-q8)          'RmsNormQ8Prologue.)
    ((rope-rotate)         'RopeRotatePrologue.)
    ((sparse-index-gather) 'SparseIndexGatherPrologue.)
    (else                  'IdentityPrologue.)))

(def (%quant-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((fp16)    'QuantFp16.)
    ((q8_0)    'QuantQ8_0.)
    ((q4_k)    'QuantQ4_K.)
    ((q5_k)    'QuantQ5_K.)
    ((q6_k)    'QuantQ6_K.)
    ((iq4_xs)  'QuantIQ4_XS.)
    ((q2_lm64) 'QuantQ2Lm64.)
    (else      'QuantQ4_0.)))

(def (%profile-sym->canonical op) => :symbol
  (let ((pid (if (.has? op profile-id) (.@ op profile-id) 'narrow-verify-8-pad4)))
    (if (and (symbol? pid) (resolve-schedule-profile-proto pid))
      (:- pid :symbol)
      'narrow-verify-8-pad4)))

(def (%schedule-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((narrow-verify-16-pad4) 'NarrowVerify16Pad4Schedule.)
    ((narrow-verify-32-pad4) 'NarrowVerify32Pad4Schedule.)
    ((mega-prefill-64)       'MegaPrefill64Schedule.)
    ((hoisted-gemv-1)        'HoistedGemv1Schedule.)
    ((hoisted-gemv-2)        'HoistedGemv2Schedule.)
    ((hoisted-gemv-4)        'HoistedGemv4Schedule.)
    ((narrow-verify-16-pad8) 'NarrowVerify16Pad8Schedule.)
    ((narrow-verify-8-w4)    'NarrowVerify8W4Schedule.)
    ((narrow-verify-16-pad0) 'NarrowVerify16Pad0Schedule.)
    (else                    'NarrowVerify8Pad4Schedule.)))

(def (%epilogue-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((swiglu)               'SwiGluEpilogue.)
    ((warp-argmax)          'WarpArgmaxEpilogue.)
    ((softcap-argmax)       'SoftcapArgmaxEpilogue.)
    ((closed-set-shortlist) 'ClosedSetShortlistEpilogue.)
    (else                   'LinearStoreEpilogue.)))

(def (%family-sym->proto-sym (s : :symbol)) => :symbol
  (case s
    ((paired-k-mega)             'PairedKMegaMatrixOp.)
    ((zero-shift-hoisted)        'ZeroShiftHoistedGemvOp.)
    ((recurrent-gdn)             'RecurrentGdnTileOp.)
    ((epistemic-super-attention) 'AttentionSuperTileOp.)
    (else                        'PairedKVerifyMatrixOp.)))

(def (%family-sym->base-proto (s : :symbol))
  (case s
    ((paired-k-mega)             PairedKMegaMatrixOp.)
    ((zero-shift-hoisted)        ZeroShiftHoistedGemvOp.)
    ((recurrent-gdn)             RecurrentGdnTileOp.)
    ((epistemic-super-attention) AttentionSuperTileOp.)
    (else                        PairedKVerifyMatrixOp.)))

(def (resolve-op-mixin-symbols op) => :list
  (let ((prof-id (%profile-sym->canonical op)))
    `((precision . ,(%precision-sym->proto-sym (.@ op accum-prec)))
      (prologue  . ,(%prologue-sym->proto-sym  (.@ op prologue-id)))
      (quantizer . ,(%quant-sym->proto-sym     (.@ op dtype-sym)))
      (schedule  . ,(%schedule-sym->proto-sym  prof-id))
      (epilogue  . ,(%epilogue-sym->proto-sym  (.@ op epilogue-id)))
      (skeleton  . ,(%family-sym->proto-sym    (.@ op op-family))))))

(def (%reconstruct-base-mix op)
  (let* ((prof-id  (%profile-sym->canonical op))
         (pc-proto (or (resolve-precision-mixin (.@ op accum-prec)) Fp16HighThroughput.))
         (pr-proto (or (resolve-prologue-proto (.@ op prologue-id)) IdentityPrologue.))
         (q-proto  (or (resolve-quantizer-proto (.@ op dtype-sym)) QuantQ4_0.))
         (sc-proto (or (resolve-schedule-profile-proto prof-id) NarrowVerify8Pad4Schedule.))
         (ep-proto (or (resolve-epilogue-proto (.@ op epilogue-id)) LinearStoreEpilogue.))
         (sk-proto (%family-sym->base-proto (.@ op op-family))))
    (.mix pc-proto pr-proto q-proto sc-proto ep-proto sk-proto)))

(def (%compute-op-overrides op base-op)
  (let ((ovs '()))
    (when (not (fx= (.@ op bm) (.@ base-op bm)))
      (set! ovs (cons (list "bm" 'bm: (.@ op bm)) ovs)))
    (when (not (fx= (.@ op bn) (.@ base-op bn)))
      (set! ovs (cons (list "bn" 'bn: (.@ op bn)) ovs)))
    (when (not (fx= (.@ op bk) (.@ base-op bk)))
      (set! ovs (cons (list "bk" 'bk: (.@ op bk)) ovs)))
    (when (not (fx= (.@ op bank-pad) (.@ base-op bank-pad)))
      (set! ovs (cons (list "bank_pad" 'bank-pad: (.@ op bank-pad)) ovs)))
    (when (not (fx= (.@ op warps) (.@ base-op warps)))
      (set! ovs (cons (list "warps" 'warps: (.@ op warps)) ovs)))
    (when (not (fx= (.@ op min-batch) (.@ base-op min-batch)))
      (set! ovs (cons (list "min_batch" 'min-batch: (.@ op min-batch)) ovs)))
    (when (not (fx= (.@ op max-batch) (.@ base-op max-batch)))
      (set! ovs (cons (list "max_batch" 'max-batch: (.@ op max-batch)) ovs)))
    (when (and (.has? op custom-tag) (.@ op custom-tag)
               (not (equal? (.@ op custom-tag) (.@ base-op custom-tag))))
      (set! ovs (cons (list "custom_tag" 'custom-tag: (.@ op custom-tag)) ovs)))
    (reverse ovs)))

(def (%finite-real? x) => :boolean
  (and (real? x) (finite? x)))

(def (%transform-step->json-hash step)
  (let ((op-sym (if (pair? step) (car step) step)))
    (unless (symbol? op-sym)
      (error "tile-op->dsl-spec-hash: transform op must be a symbol" step))
    (case op-sym
      ((relu relu2 silu tanh)
       (hash ("op" (symbol->string op-sym))))
      ((scale)
       (unless (and (pair? step) (pair? (cdr step)) (null? (cddr step))
                    (%finite-real? (cadr step)))
         (error "tile-op->dsl-spec-hash: invalid scale transform step" step))
       (hash ("op" "scale") ("alpha" (exact->inexact (cadr step)))))
      ((bias)
       (unless (and (pair? step) (pair? (cdr step)) (null? (cddr step))
                    (%finite-real? (cadr step)))
         (error "tile-op->dsl-spec-hash: invalid bias transform step" step))
       (hash ("op" "bias") ("value" (exact->inexact (cadr step)))))
      ((softcap)
       (unless (and (pair? step) (pair? (cdr step)) (null? (cddr step))
                    (%finite-real? (cadr step)) (> (cadr step) 0.0))
         (error "tile-op->dsl-spec-hash: invalid softcap transform step (cap must be finite > 0)" step))
       (hash ("op" "softcap") ("cap" (exact->inexact (cadr step)))))
      ((clamp)
       (unless (and (pair? step) (pair? (cdr step)) (pair? (cddr step)) (null? (cdddr step))
                    (%finite-real? (cadr step)) (%finite-real? (caddr step))
                    (<= (cadr step) (caddr step)))
         (error "tile-op->dsl-spec-hash: invalid clamp transform step (lo <= hi finite required)" step))
       (hash ("op" "clamp")
             ("lo" (exact->inexact (cadr step)))
             ("hi" (exact->inexact (caddr step)))))
      (else
       (error "tile-op->dsl-spec-hash: unknown transform op" op-sym)))))

(def (tile-op->dsl-spec-hash op)
  (let* ((prof-id (%profile-sym->canonical op))
         (base-op (%reconstruct-base-mix op))
         (ovs     (%compute-op-overrides op base-op))
         (xfs     (.@ op transforms))
         (h       (hash ("schema"     +tile-op-spec-schema-id+)
                        ("base_op"    (symbol->string (.@ op op-family)))
                        ("prologue"   (symbol->string (.@ op prologue-id)))
                        ("quant"      (symbol->string (.@ op dtype-sym)))
                        ("epilogue"   (symbol->string (.@ op epilogue-id)))
                        ("profile"    (symbol->string prof-id))
                        ("accum_prec" (symbol->string (.@ op accum-prec))))))
    (when (pair? xfs)
      (hash-put! h "fused_transforms" (map %transform-step->json-hash xfs)))
    (when (pair? ovs)
      (let ((oh (make-hash-table)))
        (for-each (lambda (entry) (hash-put! oh (car entry) (caddr entry))) ovs)
        (hash-put! h "overrides" oh)))
    h))

(def (tile-op->dsl-spec-json op) => :string
  (:- (json->string (tile-op->dsl-spec-hash op)) :string))

;; ---------------------------------------------------------------------------
;; 3. Native POO Source Emitter & Deterministic Prototype Identifier Synthesis
;; ---------------------------------------------------------------------------

(def (%pascal-segment (raw : :string)) => :string
  (let ((n (string-length raw)))
    (let lp ((i 0) (cap? #t) (acc '()))
      (if (fx>= i n)
        (list->string (reverse acc))
        (let ((c (string-ref raw i)))
          (cond
            ((or (char=? c #\-) (char=? c #\_) (char=? c #\.))
             (lp (fx+ i 1) #t acc))
            ((and (char>=? c #\a) (char<=? c #\z))
             (lp (fx+ i 1) #f
                 (cons (if cap? (char-upcase c) c) acc)))
            ((or (and (char>=? c #\A) (char<=? c #\Z))
                 (and (char>=? c #\0) (char<=? c #\9)))
             (lp (fx+ i 1) #f (cons c acc)))
            (else
             (lp (fx+ i 1) cap? acc))))))))

(def (%default-winner-proto-name op) => :symbol
  (let* ((pro  (%pascal-segment (symbol->string (.@ op prologue-id))))
         (ep   (%pascal-segment (symbol->string (.@ op epilogue-id))))
         (qt   (%pascal-segment (symbol->string (.@ op dtype-sym))))
         (bm-s (number->string (.@ op bm)))
         (ck   (.@ op content-key)))
    (unless (and (string? ck) (fx> (string-length ck) 0))
      (error "crystallize: op content-key must be a non-empty string" ck))
    (let ((sfx (substring ck 0 (min 6 (string-length ck)))))
      (string->symbol
        (string-append "Crystallized" pro ep qt "M" bm-s "_" sfx "Op.")))))

(def (tile-op->poo-def-sexpr-string op (proto-name : :symbol)) => :string
  (let* ((syms    (resolve-op-mixin-symbols op))
         (base-op (%reconstruct-base-mix op))
         (ovs     (%compute-op-overrides op base-op))
         (xfs     (.@ op transforms))
         (mix-str (string-append
                    "(.mix "
                    (symbol->string (cdr (assq 'precision syms))) " "
                    (symbol->string (cdr (assq 'prologue syms))) "\n"
                    "        "
                    (symbol->string (cdr (assq 'quantizer syms))) " "
                    (symbol->string (cdr (assq 'schedule syms))) "\n"
                    "        "
                    (symbol->string (cdr (assq 'epilogue syms))) " "
                    (symbol->string (cdr (assq 'skeleton syms))) ")")))
    (if (and (null? xfs) (null? ovs))
      (string-append "(def " (symbol->string proto-name) "\n  " mix-str ")")
      (call-with-output-string
        (lambda (p)
          (display "(def " p)
          (display (symbol->string proto-name) p)
          (display "\n  (.cc " p)
          (display mix-str p)
          (when (pair? xfs)
            (display "\n    transforms: '" p)
            (write xfs p))
          (for-each
            (lambda (entry)
              (let ((slot-k (cadr entry)))
                (display "\n    " p)
                (display (if (keyword? slot-k)
                           (string-append (keyword->string slot-k) ":")
                           (symbol->string slot-k))
                         p)
                (display " " p)
                (write (caddr entry) p)))
            ovs)
          (display "))" p))))))

;; ---------------------------------------------------------------------------
;; 4. Single-Winner & Full-Module Pareto Crystallization API
;; ---------------------------------------------------------------------------

(def (crystallize-pareto-winner winner op proto-name: (pname-opt #f))
  (unless (object? winner)
    (error "crystallize-pareto-winner: expected POO winner object" winner))
  (unless (object? op)
    (error "crystallize-pareto-winner: expected POO tile-op object" op))
  (when (and pname-opt (not (symbol? pname-opt)))
    (error "crystallize-pareto-winner: proto-name must be a symbol or #f" pname-opt))
  (let* ((pname (or pname-opt (%default-winner-proto-name op)))
         (syms  (resolve-op-mixin-symbols op))
         (sexpr (tile-op->poo-def-sexpr-string op pname))
         (jstr  (tile-op->dsl-spec-json op))
         (entry (.o proto-name:      pname
                    pso-name:        (.@ op pso-name)
                    content-key:     (.@ op content-key)
                    batch-m:         (.@ winner batch-m)
                    dim-n:           (.@ winner dim-n)
                    dim-k:           (.@ winner dim-k)
                    measured-us:     (.@ winner measured-us)
                    dram-roof-pct:   (.@ winner dram-roof-pct)
                    precision-proto: (cdr (assq 'precision syms))
                    prologue-proto:  (cdr (assq 'prologue syms))
                    quantizer-proto: (cdr (assq 'quantizer syms))
                    schedule-proto:  (cdr (assq 'schedule syms))
                    epilogue-proto:  (cdr (assq 'epilogue syms))
                    skeleton-proto:  (cdr (assq 'skeleton syms))
                    sexpr-source:    sexpr
                    dsl-spec-json:   jstr)))
    (unless (element? CrystallizedWinnerEntryContract entry)
      (error "crystallize-pareto-winner: winner entry violated CrystallizedWinnerEntryContract" pname))
    entry))

(def (%format-calibration-sexpr (cal-sym : :symbol) (cal : tile-solver-calibration)) => :string
  (let ((f1 (tile-solver-calibration-coalesced-narrow-factor cal))
        (f2 (tile-solver-calibration-zero-shift-factor cal))
        (f3 (tile-solver-calibration-fp32-epilogue-factor cal)))
    (unless (and (%finite-real? f1) (> f1 0.0)
                 (%finite-real? f2) (> f2 0.0)
                 (%finite-real? f3) (> f3 0.0))
      (error "crystallize: solver calibration factors must be finite positive reals" f1 f2 f3))
    (call-with-output-string
      (lambda (p)
        (display "(def " p)
        (display (symbol->string cal-sym) p)
        (display "\n  (make-tile-solver-calibration " p)
        (write f1 p)
        (display " " p)
        (write f2 p)
        (display " " p)
        (write f3 p)
        (display "))" p)))))

(def (crystallize-crucible-pareto-module
       spec
       report
       module-id:        (mod-id-opt #f)
       base-calibration: (base-cal +default-tile-solver-calibration+))
  (when (and mod-id-opt (not (symbol? mod-id-opt)))
    (error "crystallize-crucible-pareto-module: module-id must be a symbol or #f" mod-id-opt))
  (unless (and (tile-solver-calibration? base-cal)
               (%finite-real? (tile-solver-calibration-coalesced-narrow-factor base-cal))
               (> (tile-solver-calibration-coalesced-narrow-factor base-cal) 0.0)
               (%finite-real? (tile-solver-calibration-zero-shift-factor base-cal))
               (> (tile-solver-calibration-zero-shift-factor base-cal) 0.0)
               (%finite-real? (tile-solver-calibration-fp32-epilogue-factor base-cal))
               (> (tile-solver-calibration-fp32-epilogue-factor base-cal) 0.0))
    (error "crystallize-crucible-pareto-module: base-calibration factors must be finite positive reals" base-cal))
  (unless (and (element? TileCrucibleReportContract report)
               (.@ report admitted?))
    (error "crystallize-crucible-pareto-module: crucible report is not admitted"
           (if (and (object? report) (.has? report crucible-id)) (.@ report crucible-id) 'invalid-report)
           (if (and (object? report) (.has? report reason)) (.@ report reason) 'contract-violation)))
  (let* ((cid       (.@ report crucible-id))
         (mod-id    (or mod-id-opt
                        (string->symbol
                          (string-append "crystallized-"
                                         (symbol->string cid)))))
         (cands     (if (list? spec) spec (.call spec .candidates)))
         (by-ck     (make-hash-table))
         (_fill     (for-each (lambda (op) (hash-put! by-ck (.@ op content-key) op)) cands))
         (winners   (.@ report pareto-winners))
         (seen-ck   (make-hash-table))
         (uniq-defs '())
         (uniq-syms '())
         (entries   '()))
    (for-each
      (lambda (w)
        (let* ((ck (:- (.@ w winner-content-key) :string))
               (op (hash-get by-ck ck)))
          (unless op
            (error "crystallize-crucible-pareto-module: winner content-key missing from candidates"
                   ck))
          (let* ((existing-sym (hash-get seen-ck ck))
                 (pname        (or existing-sym (%default-winner-proto-name op)))
                 (ent          (crystallize-pareto-winner w op proto-name: pname)))
            (unless existing-sym
              (hash-put! seen-ck ck pname)
              (set! uniq-syms (cons pname uniq-syms))
              (set! uniq-defs (cons (.@ ent sexpr-source) uniq-defs)))
            (set! entries (cons ent entries)))))
      winners)
    (let* ((entries*  (reverse entries))
           (syms*     (reverse uniq-syms))
           (defs*     (reverse uniq-defs))
           (cal       (calibrate-solver-from-crucible-report report base-cal))
           (cat-sym   (string->symbol (string-append "+" (symbol->string mod-id) "-pareto-catalog+")))
           (cal-sym   (string->symbol (string-append "+" (symbol->string mod-id) "-solver-calibration+")))
           (cal-sexpr (%format-calibration-sexpr cal-sym cal))
           (dag-dig   (.@ (.@ report formal-gate) dag-digest))
           (src
             (call-with-output-string
               (lambda (p)
                 (display ";;; -*- Gerbil -*-\n" p)
                 (display ";;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" p)
                 (display ";;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" p)
                 (display ";;;\n" p)
                 (display ";;; Auto-Crystallized Pareto-Optimal POO Tile Operator Catalog\n" p)
                 (display ";;; Source Crucible : " p) (display (symbol->string cid) p) (newline p)
                 (display ";;; FunFlow Digest  : " p) (display dag-dig p) (newline p)
                 (newline p)
                 (display "(import (only-in :clan/poo/object .mix .cc)\n" p)
                 (display "        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes\n" p)
                 (display "        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)\n\n" p)
                 (display "(export\n" p)
                 (for-each
                   (lambda (s)
                     (display "  " p) (display (symbol->string s) p) (newline p))
                   syms*)
                 (display "  " p) (display (symbol->string cat-sym) p) (newline p)
                 (display "  " p) (display (symbol->string cal-sym) p) (display ")\n\n" p)
                 (for-each
                   (lambda (d)
                     (display d p) (display "\n\n" p))
                   defs*)
                 (display "(def " p) (display (symbol->string cat-sym) p) (display "\n  (list" p)
                 (for-each
                   (lambda (s)
                     (display " " p) (display (symbol->string s) p))
                   syms*)
                 (display "))\n\n" p)
                 (display cal-sexpr p)
                 (newline p)))))
      (let ((art (.o module-id:         mod-id
                     crucible-id:       cid
                     dag-digest:        dag-dig
                     winner-count:      (length entries*)
                     unique-op-count:   (length syms*)
                     entries:           entries*
                     calibration-sexpr: cal-sexpr
                     module-source:     src)))
        (unless (element? CrystallizedModuleArtifactContract art)
          (error "crystallize-crucible-pareto-module: artifact violated CrystallizedModuleArtifactContract" mod-id))
        art))))

(def (write-crystallized-pareto-module! artifact (target-path : :string)) => :string
  (unless (element? CrystallizedModuleArtifactContract artifact)
    (error "write-crystallized-pareto-module!: invalid CrystallizedModuleArtifactContract"))
  (let ((plen (string-length target-path)))
    (when (or (fx= plen 0)
              (char=? (string-ref target-path (fx- plen 1)) #\/)
              (fx= (string-length (.@ artifact module-source)) 0))
      (error "write-crystallized-pareto-module!: invalid target-path or empty module-source" target-path)))
  (let ((tmp (string-append target-path ".tmp." (number->string (%next-crystallize-nonce!)))))
    (with-catch
      (lambda (exn)
        (when (host-storage-file-exists? tmp)
          (with-catch %tile-crystallize-record-fault! (lambda () (host-storage-delete-file tmp))))
        (raise exn))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (port)
            (display (.@ artifact module-source) port)
            (force-output port)))
        (host-storage-rename-file tmp target-path)
        target-path))))

(for-each force-object
  (list TileCrucibleReportContract
        CrystallizedWinnerEntryContract
        CrystallizedModuleArtifactContract))
