;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Machine Profile Functions, Dual-Contract Validation, Adaptation Engine
;;; & Wait-Free CAS Registry (`profiles/platforms/funcs.ss`).
;;;
;;; Owns strictly pure functions and registry/resolution logic — ZERO concrete
;;; machine definitions (those live in declarative POO extension modules such as
;;; `universal.ss`, `apple-silicon-pro.ss`, and `cuda-tensor.ss` backed by
;;; `./specs/*-machine.json`). ZERO wrapper macros, ZERO C/FFI, ZERO raw mutex.

(import (only-in :clan/poo/object .o .@ .call .mix .slot? object? object-revision force-object)
        (only-in :clan/poo/type element? validate)
        :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/dispatch-cache-flush-capability
                 register-dispatch-cache-flush-hook-cap!
                 invoke-dispatch-cache-flush-capability!)
        (only-in :tao3k/kontinuum/profiles/inference/json-proto-codec json-proto-datum)
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        (only-in :tao3k/kontinuum/profiles/inference/model-graph-families
                 resolve-model-graph-family
                 resolve-model-graph-family-override)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        (only-in :tao3k/kontinuum/std/algorithms/serve-startup-budget-policy
                 machine-catalog-id-canonical-symbol)
        "./types.ss")

(export
  ;; Pure Machine / Models / Ops helpers delegated from POO prototypes
  filter-hw-admissible-ops
  upsert-model-catalog-entry
  resolve-models-catalog
  validate-platform-models!
  platform-ops-descriptors
  platform-ops-calibration
  validate-platform-ops!
  validate-machine-profile!
  solve-machine-tile
  synthesize-machine-op
  explain-machine-profile
  ;; Wait-Free CAS Registry & 3-Tier Profile Resolution / DynamicConfig + AI Adaptation
  register-universal-machine-base!
  register-machine-profile!
  resolve-machine-profile
  registered-machine-profiles
  try-load-machine-profile
  load-machine-profile
  authoritative-machine-profile
  publish-authoritative-machine-profile!
  clear-authoritative-machine-profile!
  register-dispatch-cache-flush-hook!
  invoke-dispatch-cache-flush-hooks!
  active-machine-profile
  set-active-machine-profile!
  with-machine-profile platforms-funcs-fault-count reset-platforms-funcs-fault-count!)
(def *platforms-funcs-fault-count* (make-atomic-fxbox 0)) (def (platforms-funcs-fault-count) => :fixnum (atomic-fxbox-ref *platforms-funcs-fault-count* (memory-order acquire))) (def (reset-platforms-funcs-fault-count!) => :void (atomic-fxbox-set! *platforms-funcs-fault-count* 0 (memory-order release)) (void)) (def (%platforms-funcs-record-fault-err! e)
  (atomic-fxbox-fetch-add! *platforms-funcs-fault-count* 1 (memory-order relaxed))
  (cons 'err e))

;; ---------------------------------------------------------------------------
;; 1. Pure Helpers Backing `UniversalModels.` / `UniversalOps.` / `UniversalMachine.`
;; ---------------------------------------------------------------------------

(def (%platforms-funcs-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *platforms-funcs-fault-count* 1 (memory-order relaxed))
  #f)

(def (filter-hw-admissible-ops op-list hw)
  (if (not (and (list? op-list) (object? hw)))
    '()
    (let ((max-sram (.@ hw core-sram-bytes))
          (max-mma  (.@ hw max-live-mma-tiles)))
      (filter (lambda (op)
                (and (object? op)
                     (fx<= (.@ op sram-bytes) max-sram)
                     (fx<= (.@ op live-mmas) max-mma)))
              op-list))))

(def (upsert-model-catalog-entry cat (arch : :symbol) proto)
  (let lp ((r (if (list? cat) cat '())) (seen? #f) (acc '()))
    (cond
      ((null? r)
       (if seen? (reverse acc) (cons (cons arch proto) (reverse acc))))
      ((and (pair? (car r)) (eq? (caar r) arch))
       (lp (cdr r) #t (cons (cons arch proto) acc)))
      (else
       (lp (cdr r) seen? (cons (car r) acc))))))

;; Deterministic 3-tier resolution precedence (Lean 4 Theorem
;; `model_graph_family_registry_contract_and_override_precedence`):
;;   1. Dynamic scoped override (`with-model-graph-family`)
;;   2. Machine profile's static `models-ext.catalog`
;;   3. Open wait-free atomic POO CLOS-MOP `ModelGraphFamilyRegistry`
(def (resolve-models-catalog models-ext arch)
  (let ((sym (%as-sym arch)))
    (and sym
         (or (resolve-model-graph-family-override sym)
             (and (object? models-ext)
                  (let ((hit (assq sym (.@ models-ext catalog))))
                    (and hit (cdr hit))))
             (resolve-model-graph-family sym)))))

(def (%fast-validate! contract val)
  (unless (element? contract val)
    (validate contract val))
  val)

(def +validated-machine-cache-box+ (make-atomic-box (make-hash-table-eq)))

(def (%machine-revision-sig mach)
  (and (object? mach)
       (.slot? mach 'hardware)
       (.slot? mach 'models)
       (.slot? mach 'ops)
       (let ((hw (.@ mach hardware))
             (md (.@ mach models))
             (op (.@ mach ops)))
         (and (object? hw) (object? md) (object? op)
              (list (object-revision mach)
                    (object-revision hw)
                    (object-revision md)
                    (object-revision op))))))

(def (validate-platform-models! models-ext)
  (%fast-validate! PlatformModelsContract models-ext)
  models-ext)

(def (platform-ops-descriptors ops-ext)
  (append (tile-op-catalog-descriptors (.@ ops-ext ops))
          +baseline-fallback-tile-descriptors+))

(def (platform-ops-calibration ops-ext)
  (make-tile-solver-calibration
    (exact->inexact (.@ ops-ext coalesced-narrow-factor))
    (exact->inexact (.@ ops-ext zero-shift-factor))
    (exact->inexact (.@ ops-ext fp32-epilogue-factor))))

(def (validate-platform-ops! ops-ext hw)
  (%fast-validate! PlatformOpsContract ops-ext)
  (let ((max-sram (.@ hw core-sram-bytes))
        (max-mma  (.@ hw max-live-mma-tiles)))
    (for-each
      (lambda (op)
        (when (fx> (.@ op sram-bytes) max-sram)
          (error "PlatformOpsContract hardware SRAM ceiling exceeded"
                 (.@ op pso-name) (.@ op sram-bytes) max-sram))
        (when (fx> (.@ op live-mmas) max-mma)
          (error "PlatformOpsContract hardware live-MMA ceiling exceeded"
                 (.@ op pso-name) (.@ op live-mmas) max-mma)))
      (.@ ops-ext ops)))
  ops-ext)

(def (%materialize-machine-profile! mach)
  (when (object? mach)
    (force-object mach)
    (let ((hw (.@ mach hardware))
          (md (.@ mach models))
          (op (.@ mach ops)))
      (when (object? hw) (force-object hw))
      (when (object? md)
        (force-object md)
        (for-each
          (lambda (entry)
            (when (and (pair? entry) (object? (cdr entry)))
              (force-object (cdr entry))))
          (.@ md catalog)))
      (when (object? op)
        (force-object op)
        (for-each
          (lambda (tile-op)
            (when (object? tile-op)
              (force-object tile-op)))
          (.@ op ops)))))
  mach)

(def (validate-machine-profile! mach)
  (if (not (object? mach))
    (validate MachineProfileContract mach)
    (let* ((sig  (%machine-revision-sig mach))
           (hit? (and sig
                      (equal? (hash-get (atomic-box-ref +validated-machine-cache-box+ (memory-order acquire))
                                        mach)
                              sig))))
      (if hit?
        mach
        (let ((hw (.@ mach hardware)))
          (%fast-validate! AcceleratorProfileContract hw)
          (validate-platform-models! (.@ mach models))
          (validate-platform-ops! (.@ mach ops) hw)
          (%fast-validate! MachineProfileContract mach)
          (%materialize-machine-profile! mach)
          (let ((post-sig (%machine-revision-sig mach)))
            (when post-sig
              (let lp ()
                (let* ((cur (atomic-box-ref +validated-machine-cache-box+ (memory-order acquire)))
                       (nxt (if (fx>= (hash-length cur) 256)
                              (make-hash-table-eq)
                              (hash-copy cur))))
                  (hash-put! nxt mach post-sig)
                  (unless (eq? (atomic-box-compare-and-swap! +validated-machine-cache-box+ cur nxt (memory-order acquire-release)) cur)
                    (lp))))))
          mach)))))

(def (solve-machine-tile mach op-kind dtype B N K (sxhalf? #t) (require-0ulp-body? #t))
  (let* ((ops-ext (.@ mach ops))
         (cat-id  (machine-catalog-id-canonical-symbol (.@ mach platform-id) (object-revision mach))))
    (solve-tile-dispatch-plan-for-catalog
      (.@ mach hardware)
      cat-id
      (.@ ops-ext descriptors)
      (.@ ops-ext calibration)
      op-kind dtype B N K sxhalf? require-0ulp-body?)))

(def (synthesize-machine-op mach spec-or-json)
  (let ((lims (.@ mach op-limits)))
    (if (string? spec-or-json)
      (synthesize-tile-op-from-json spec-or-json lims)
      (synthesize-tile-op-from-spec spec-or-json lims))))

(def (explain-machine-profile mach)
  (let ((hw (.@ mach hardware)))
    `((platform-id     . ,(.@ mach platform-id))
      (adaptation-tier . ,(.@ mach adaptation-tier))
      (backend-id      . ,(.@ hw backend-id))
      (core-sram-bytes . ,(.@ hw core-sram-bytes))
      (max-live-mma    . ,(.@ hw max-live-mma-tiles))
      (models-ext      . ,(.@ (.@ mach models) extension-id))
      (model-count     . ,(length (.@ (.@ mach models) catalog)))
      (ops-ext         . ,(.@ (.@ mach ops) extension-id))
      (op-count        . ,(length (.@ (.@ mach ops) ops))))))

;; ---------------------------------------------------------------------------
;; 2. Wait-Free CAS-COW Platform Registry
;; ---------------------------------------------------------------------------

(def +machine-registry-box+  (make-atomic-box (make-hash-table)))
(def +universal-base-cell+   (make-atomic-box #f))

(def (%as-sym v)
  (cond
    ((symbol? v) v)
    ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
    (else #f)))

(def (register-universal-machine-base! base)
  (validate-machine-profile! base)
  (atomic-box-set! +universal-base-cell+ base (memory-order release))
  base)

(def (%universal-base)
  (let ((b (atomic-box-ref +universal-base-cell+ (memory-order acquire))))
    (unless b (error "UniversalMachine. base prototype not initialized"))
    b))

(def *active-machine-profile* (make-parameter #f))
(def +default-active-machine-box+ (make-atomic-box #f))
(def +authoritative-active-machine-box+ (make-atomic-box #f))

(def (register-machine-profile! mach)
  (validate-machine-profile! mach)
  (let ((pid (.@ mach platform-id)))
    (let lp ()
      (let* ((cur (atomic-box-ref +machine-registry-box+ (memory-order acquire)))
             (nxt (hash-copy cur)))
        (hash-put! nxt pid mach)
        (unless (eq? (atomic-box-compare-and-swap! +machine-registry-box+ cur nxt (memory-order acquire-release)) cur)
          (lp))))
    (when (eq? pid 'macos-apple-pro)
      (atomic-box-set! +default-active-machine-box+ mach (memory-order release)))
    mach))

(def (resolve-machine-profile name-or-sym)
  (let ((pid (%as-sym name-or-sym)))
    (and pid
         (hash-get (atomic-box-ref +machine-registry-box+ (memory-order acquire)) pid))))

(def (registered-machine-profiles) => :list
  (:- (hash-keys (atomic-box-ref +machine-registry-box+ (memory-order acquire)))
      :list))

;; ---------------------------------------------------------------------------
;; 3. DynamicConfig Overlay & 4-Gate AI Synthesis (Pure Native `.mix` + `=>`)
;; ---------------------------------------------------------------------------

(def (%alist-entries? xs) => :boolean
  (if (and (list? xs)
           (let lp ((r xs))
             (cond ((null? r) #t)
                   ((pair? (car r)) (lp (cdr r)))
                   (else #f))))
    #t
    #f))

(def (%obj-entries raw)
  (cond
    ((WAList? raw)        (json->alist raw))
    ((hash-table? raw)    (hash->list raw))
    ((%alist-entries? raw) raw)
    (else                 #f)))

(def (%obj-get raw (kstr : :string) (ksym : :symbol) (default #f))
  (let ((ents (%obj-entries raw)))
    (if (not ents)
      default
      (let ((p1 (assoc kstr ents)))
        (if p1 (cdr p1)
            (let ((p2 (assq ksym ents)))
              (if p2 (cdr p2) default)))))))

(def (%key->string k)
  (cond ((string? k) k) ((symbol? k) (symbol->string k)) (else #f)))

(def (%datum->json-hash raw)
  (let ((ents (%obj-entries raw)))
    (if (not ents)
      #f
      (let ((ht (make-hash-table)))
        (let lp ((r ents))
          (cond
            ((null? r) ht)
            ((pair? (car r))
             (let ((ks (%key->string (caar r))))
               (if (not ks)
                 #f
                 (begin (hash-put! ht ks (cdar r)) (lp (cdr r))))))
            (else #f)))))))

(def (%compose-mixins mixins base)
  (let lp ((ms mixins))
    (if (null? ms) base (.mix (car ms) (lp (cdr ms))))))

(def (%apply-hw-overlay base hw-raw)
  (if (not hw-raw)
    (values #t base)
    (let ((ht (%datum->json-hash hw-raw)))
      (if (not ht)
        (values #f 'invalid-dynamic-hardware-overlay)
        (let ((res (with-catch %platforms-funcs-record-fault-err!
                               (lambda ()
                                 (let* ((patch (json-proto-datum AcceleratorProfileContract ht))
                                        (next  (.mix (.o hardware: => (lambda (h) (.mix patch h))) base)))
                                   (validate AcceleratorProfileContract (.@ next hardware))
                                   (cons 'ok next))))))
          (if (eq? (car res) 'ok) (values #t (cdr res)) (values #f 'hardware-contract-violation)))))))

(def (%apply-models-overlay base models-raw)
  (if (not models-raw)
    (values #t base)
    (let ((ents (%obj-entries models-raw)))
      (if (not ents)
        (values #f 'invalid-dynamic-models-overlay)
        (let lp ((r ents) (cur base))
          (if (null? r)
            (values #t cur)
            (let* ((entry (car r))
                   (asym  (and (pair? entry) (%as-sym (car entry))))
                   (ht    (and (pair? entry) (%datum->json-hash (cdr entry)))))
              (if (not (and asym ht))
                (values #f 'invalid-dynamic-model-entry)
                (let ((res (with-catch
                             %platforms-funcs-record-fault-err!
                             (lambda ()
                               (let* ((patch (json-proto-datum ModelGraphContract ht))
                                      (next  (.mix
                                               (.o models: =>
                                                 (lambda (m)
                                                   (let* ((prev  (resolve-models-catalog m asym))
                                                          (grown (.mix patch (or prev ModelGraphBase.))))
                                                     (validate ModelGraphContract grown)
                                                     (.mix (.o extension-id: 'dynamic-models
                                                               catalog: => (lambda (cat)
                                                                             (upsert-model-catalog-entry cat asym grown)))
                                                           m))))
                                               cur)))
                                 (validate-platform-models! (.@ next models))
                                 (cons 'ok next))))))
                  (if (eq? (car res) 'ok)
                    (lp (cdr r) (cdr res))
                    (values #f (list 'model-contract-violation asym))))))))))))

(def (%apply-ops-overlay-and-ai base ops-raw ai-specs)
  (cond
    ((and ops-raw (not (%obj-entries ops-raw)))
     (values #f 'invalid-dynamic-ops-overlay))
    ((not (list? ai-specs))
     (values #f 'invalid-ai-op-specs))
    (else
     (let* ((cal-cn (and ops-raw (%obj-get ops-raw "coalesced-narrow-factor" 'coalesced-narrow-factor #f)))
            (cal-zs (and ops-raw (%obj-get ops-raw "zero-shift-factor" 'zero-shift-factor #f)))
            (cal-fp (and ops-raw (%obj-get ops-raw "fp32-epilogue-factor" 'fp32-epilogue-factor #f)))
            (o-spcs-raw (and ops-raw (%obj-get ops-raw "specs" 'specs #f))))
       (cond
         ((and o-spcs-raw (not (list? o-spcs-raw)))
          (values #f 'invalid-dynamic-ops-specs))
         ((and cal-cn (not (and (real? cal-cn) (finite? cal-cn) (> cal-cn 0))))
          (values #f 'invalid-coalesced-narrow-factor))
         ((and cal-zs (not (and (real? cal-zs) (finite? cal-zs) (> cal-zs 0))))
          (values #f 'invalid-zero-shift-factor))
         ((and cal-fp (not (and (real? cal-fp) (finite? cal-fp) (> cal-fp 0))))
          (values #f 'invalid-fp32-epilogue-factor))
         (else
          (let ((all-sp (append (if o-spcs-raw o-spcs-raw '()) ai-specs))
                (hw (.@ base hardware)))
            (let lp ((rem all-sp) (acc '()))
              (if (null? rem)
                (let* ((synth-ops (reverse acc))
                       (cur1 (if (or cal-cn cal-zs cal-fp)
                               (.mix (.o ops: =>
                                       (lambda (o)
                                         (let ((o1 o))
                                           (when cal-cn (set! o1 (.mix (.o coalesced-narrow-factor: cal-cn) o1)))
                                           (when cal-zs (set! o1 (.mix (.o zero-shift-factor: cal-zs) o1)))
                                           (when cal-fp (set! o1 (.mix (.o fp32-epilogue-factor: cal-fp) o1)))
                                           o1)))
                                     base)
                               base))
                       (cur2 (if (pair? synth-ops)
                               (.mix (.o ops: =>
                                       (lambda (o)
                                         (.mix (.o extension-id: 'dynamic-ai-ops
                                                   ops: => (lambda (xs) (append synth-ops xs)))
                                               o)))
                                     cur1)
                               cur1)))
                  (values #t cur2))
                (let* ((sp  (car rem))
                       (res (if (string? sp)
                              (synthesize-tile-op-from-json sp hw)
                              (synthesize-tile-op-from-spec sp hw))))
                  (if (.@ res admitted?)
                    (lp (cdr rem) (cons (.@ res op-proto) acc))
                    (values #f (list 'ai-op-rejected (.@ res reason))))))))))))))

(def (%parse-dynamic-overlay raw)
  (cond
    ((not raw) (values #t #f))
    ((string? raw)
     (let ((p (with-catch %platforms-funcs-record-fault-false!
                          (lambda () (read-json (open-input-string raw))))))
       (if p (values #t p) (values #f 'malformed-dynamic-overlay-json))))
    ((%obj-entries raw) (values #t raw))
    (else (values #f 'invalid-dynamic-overlay))))

;; ---------------------------------------------------------------------------
;; 4. 3-Tier Deterministic Machine Profile Loader & Active Parameter
;; ---------------------------------------------------------------------------

(def (try-load-machine-profile (platform-spec #f)
                               hardware:        (hw-opt #f)
                               mixins:          (extra-mixins '())
                               dynamic-overlay: (dyn-raw #f)
                               ai-op-specs:     (ai-specs '()))
  (cond
    ((and hw-opt (not (object? hw-opt)))
     (values #f 'invalid-hardware-override))
    ((not (and (list? extra-mixins) (let lp ((ms extra-mixins)) (or (null? ms) (and (object? (car ms)) (lp (cdr ms)))))))
     (values #f 'invalid-machine-mixins))
    (else
     (let-values (((dyn-ok? dyn) (%parse-dynamic-overlay dyn-raw)))
       (if (not dyn-ok?)
         (values #f dyn)
         (let* ((spec   (or platform-spec 'macos-apple-pro))
                (hit?   (and (not (object? spec)) (resolve-machine-profile spec)))
                (base0  (cond
                          ((object? spec) spec)
                          (hit?           hit?)
                          (else
                           (let ((pid (or (%as-sym spec) 'universal)))
                             (.mix (.o platform-id:     pid
                                       adaptation-tier: 'universal-fallback)
                                   (%universal-base))))))
                (base1  (if hw-opt (.mix (.o hardware: hw-opt) base0) base0))
                (base2  (if (pair? extra-mixins) (%compose-mixins extra-mixins base1) base1)))
           (let-values (((hw-ok? w1) (%apply-hw-overlay base2 (and dyn (%obj-get dyn "hardware" 'hardware #f)))))
             (if (not hw-ok?)
               (values #f w1)
               (let-values (((m-ok? w2) (%apply-models-overlay w1 (and dyn (%obj-get dyn "models" 'models #f)))))
                 (if (not m-ok?)
                   (values #f w2)
                   (let-values (((o-ok? w3) (%apply-ops-overlay-and-ai w2 (and dyn (%obj-get dyn "ops" 'ops #f)) ai-specs)))
                     (if (not o-ok?)
                       (values #f w3)
                       (let* ((adapted? (or (pair? extra-mixins) (not (not dyn)) (pair? ai-specs)))
                              (tier     (cond
                                          ((eq? (.@ w3 adaptation-tier) 'profile-verified)
                                           (if adapted? 'dynamic-ai-adapted 'profile-verified))
                                          (adapted? 'dynamic-ai-adapted)
                                          (else     'universal-fallback)))
                              (final    (if (eq? tier (.@ w3 adaptation-tier))
                                          w3
                                          (.mix (.o adaptation-tier: tier) w3)))
                              (v-res    (with-catch %platforms-funcs-record-fault-err!
                                                    (lambda () (validate-machine-profile! final) (cons 'ok final)))))
                         (if (eq? (car v-res) 'ok)
                           (values #t (cdr v-res))
                           (values #f (list 'machine-profile-contract-violation (cdr v-res)))))))))))))))))

(def (load-machine-profile (platform-spec #f)
                           hardware:        (hw-opt #f)
                           mixins:          (extra-mixins '())
                           dynamic-overlay: (dyn-raw #f)
                           ai-op-specs:     (ai-specs '()))
  (let-values (((ok? res)
                (try-load-machine-profile
                  platform-spec
                  hardware: hw-opt
                  mixins: extra-mixins
                  dynamic-overlay: dyn-raw
                  ai-op-specs: ai-specs)))
    (unless ok?
      (error "load-machine-profile: contract admission failed" res))
    res))

(def (authoritative-machine-profile)
  (or (atomic-box-ref +authoritative-active-machine-box+ (memory-order acquire))
      (atomic-box-ref +default-active-machine-box+ (memory-order acquire))
      (resolve-machine-profile 'macos-apple-pro)
      (%universal-base)))

(def (publish-authoritative-machine-profile! mach)
  (validate-machine-profile! mach)
  (atomic-box-set! +authoritative-active-machine-box+ mach (memory-order release))
  mach)

(def (register-dispatch-cache-flush-hook! (fn : :procedure)) => :void
  (register-dispatch-cache-flush-hook-cap! fn))

(def (invoke-dispatch-cache-flush-hooks!) => :void
  (invoke-dispatch-cache-flush-capability!))

(def (clear-authoritative-machine-profile!) => :void
  (atomic-box-set! +authoritative-active-machine-box+ #f (memory-order release))
  (void))

(def (active-machine-profile)
  (or (*active-machine-profile*)
      (atomic-box-ref +authoritative-active-machine-box+ (memory-order acquire))
      (atomic-box-ref +default-active-machine-box+ (memory-order acquire))
      (resolve-machine-profile 'macos-apple-pro)
      (%universal-base)))

(def (set-active-machine-profile! mach)
  (validate-machine-profile! mach)
  (*active-machine-profile* mach)
  mach)

(def (with-machine-profile mach thunk)
  (validate-machine-profile! mach)
  (parameterize ((*active-machine-profile* mach))
    (thunk)))
