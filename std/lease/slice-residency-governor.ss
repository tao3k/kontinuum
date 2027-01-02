;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: "slice-residency-governor.ss"
;;; Feature: SliceResidencyGovernor (`REQ-DELC-52`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy residency governor
;;; unifying six serving planes under a single C4-linearized 5-mode hierarchy:
;;;   `l0-zero-gpu-relief > fail-closed-deny > offload-reclaim-only >
;;;    pressure-contracted > adaptive-pareto`
;;;
;;; Eradicates remaining static cliffs and pressure-blind paths:
;;;   - Layer-slice continuation `(lambda 0)` pressure blindness &
;;;             mid-slice lookahead/Metal execution under breaker OPEN.
;;;   - Static 192-slab KV slice cap, static 2000 ms victim horizon,
;;;             bare mutable `*kv-cfg-*`, and DRAM->HBM restore bypass under
;;;             breaker OPEN (while keeping HBM->DRAM offload reclaim ALWAYS open).
;;;   - Unguarded `actor-exec-spec-wave-core!` COW scratch forks, SSM ring
;;;             allocations, and static `max-w` / `max-workers` under pressure.
;;;   - Pressure-blind Pareto KDT 32KB SRAM admissions & online sweeps.
;;;   - Pressure-blind 4D credit admission & background VSync stealing.
;;;   - Hardcoded `20000000` avoided-DRAM constant & pressure-blind
;;;             Lane-B distillation under breaker OPEN (while L0 zero-GPU relief
;;;             stays 100% immune).
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .has?)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        :tao3k/kontinuum/std/protocols/dispatch-guard
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 make-slice-residency-port-capability
                 register-slice-residency-port-capability!))

(export
  +srg-kv-slice-warn-cap+
  +srg-kv-slice-hard-cap+
  +srg-kv-offload-reclaim-cap+
  +srg-victim-horizon-normal-ms+
  +srg-victim-horizon-warn-ms+
  +srg-victim-horizon-hard-ms+
  +srg-victim-horizon-critical-ms+
  +srg-kdt-sram-warn-cap+
  +srg-kdt-sram-hard-cap+
  +srg-default-active-footprint-bytes+
  SliceResidencyBase.
  SliceResidencyPolicy.
  DefaultSliceResidencyPolicy.
  slice-residency-classify-mode      slice-residency-classify-mode$clos-generic      slice-residency-classify-mode-guarded
  slice-residency-project-kv-slice   slice-residency-project-kv-slice$clos-generic   slice-residency-project-kv-slice-guarded
  slice-residency-project-spec-cap   slice-residency-project-spec-cap$clos-generic   slice-residency-project-spec-cap-guarded
  slice-residency-project-kdt-sram   slice-residency-project-kdt-sram$clos-generic   slice-residency-project-kdt-sram-guarded
  classify-slice-residency-mode
  slice-residency-register-horizon-probe!
  slice-residency-horizon-probe
  slice-residency-state
  slice-residency-set-active-footprint-bytes!
  slice-residency-active-footprint-bytes
  slice-residency-segment-admissible?
  slice-residency-lookahead-prefetch-admissible?
  slice-residency-kv-restore-admissible?
  slice-residency-kv-offload-admissible?
  slice-residency-kv-slice-cap
  slice-residency-kv-offload-cap
  slice-residency-victim-horizon-ms
  slice-residency-spec-verify-cap
  slice-residency-worker-fanout
  slice-residency-kdt-sweep-admissible?
  slice-residency-kdt-sram-ceiling
  slice-residency-credit-admissible?
  slice-residency-bg-vsync-admissible?
  slice-residency-l0-short-circuit-admissible?
  slice-residency-distill-admissible?
  slice-residency-avoided-dram-bytes
  SliceResidencyGovernorProto.
  slice-residency-governor?
  make-slice-residency-governor
  default-slice-residency-governor)

(declare (block) (standard-bindings) (extended-bindings))

(def +srg-kv-slice-warn-cap+               96)
(def +srg-kv-slice-hard-cap+               32)
(def +srg-kv-offload-reclaim-cap+          64)
(def +srg-victim-horizon-normal-ms+      2000)
(def +srg-victim-horizon-warn-ms+        3000)
(def +srg-victim-horizon-hard-ms+        4000)
(def +srg-victim-horizon-critical-ms+    5000)
(def +srg-kdt-sram-warn-cap+            24576)
(def +srg-kdt-sram-hard-cap+            16384)
(def +srg-default-active-footprint-bytes+ 20000000)

;;; =========================================================================
;;; 1. Lock-Free Live Horizon Probe & Active Model Footprint Bridge
;;; =========================================================================

;; Holds either `#f` (standalone healthy fallback) or a zero-arg thunk returning
;; `(values admit-gpu? pressure-level mem-admit?)`. Registered by
;; `runtime/residency/features/residency-wave-guard/guard.ss` at startup with zero cycles.
(def %srg-horizon-probe-box (make-atomic-box #f))
(def %srg-active-footprint-bytes (make-atomic-fxbox +srg-default-active-footprint-bytes+))

(def (slice-residency-register-horizon-probe! fn) => :void
  (atomic-box-set! %srg-horizon-probe-box (if (procedure? fn) fn #f) (memory-order release))
  (void))

(def (slice-residency-horizon-probe)
  (atomic-box-ref %srg-horizon-probe-box (memory-order acquire)))

(def (slice-residency-state)
  (let ((fn (atomic-box-ref %srg-horizon-probe-box (memory-order acquire))))
    (if (not (procedure? fn))
      (values #t 0 #t)
      (with-catch
        (lambda (e) (display-exception e (host-console-error-port)) (values #f 3 #f))
        (lambda ()
          (let-values (((adm? plvl madm?) (fn)))
            (values (and adm? #t)
                    (if (fixnum? plvl) (fxmax 0 (fxmin 3 (:- plvl :fixnum))) 3)
                    (and madm? #t))))))))

(def (slice-residency-set-active-footprint-bytes! (bytes : :fixnum)) => :void
  (atomic-fxbox-set! %srg-active-footprint-bytes
                     (if (fx> bytes 0) bytes +srg-default-active-footprint-bytes+)
                     (memory-order release))
  (void))

(def (slice-residency-active-footprint-bytes) => :fixnum
  (atomic-fxbox-ref %srg-active-footprint-bytes (memory-order acquire)))

;;; =========================================================================
;;; 2. C4-Linearized 5-Mode POO Hierarchy & Tracked CLOS-MOP Dispatch
;;; =========================================================================

(.def (SliceResidencyBase. self)
  mode-precedence: '(l0-zero-gpu-relief
                     fail-closed-deny
                     offload-reclaim-only
                     pressure-contracted
                     adaptive-pareto)
  kv-slice-warn-cap: +srg-kv-slice-warn-cap+
  kv-slice-hard-cap: +srg-kv-slice-hard-cap+
  kv-offload-reclaim-cap: +srg-kv-offload-reclaim-cap+
  kdt-sram-warn-cap: +srg-kdt-sram-warn-cap+
  kdt-sram-hard-cap: +srg-kdt-sram-hard-cap+
  spec-verify-warn-cap: 2
  worker-warn-cap: 2)

(.def (SliceResidencyPolicy. self [SliceResidencyBase.])
  policy-id: 'default-slice-residency
  victim-normal-ms: +srg-victim-horizon-normal-ms+
  victim-warn-ms: +srg-victim-horizon-warn-ms+
  victim-hard-ms: +srg-victim-horizon-hard-ms+
  victim-critical-ms: +srg-victim-horizon-critical-ms+)

(def DefaultSliceResidencyPolicy. SliceResidencyPolicy.)

(.defgeneric slice-residency-classify-mode (pol admit-gpu? pressure-level mem-admit? zero-gpu?))
(.defgeneric slice-residency-project-kv-slice (pol base-slabs admit-gpu? pressure-level mem-admit?))
(.defgeneric slice-residency-project-spec-cap (pol req-w admit-gpu? pressure-level mem-admit?))
(.defgeneric slice-residency-project-kdt-sram (pol base-sram admit-gpu? pressure-level mem-admit?))

(defmethod/tracked (slice-residency-classify-mode
                     (pol (prototype SliceResidencyBase.))
                     admit-gpu? pressure-level mem-admit? zero-gpu?)
  (let ((lvl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3)))
    (cond
     (zero-gpu? 'l0-zero-gpu-relief)
     ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 'fail-closed-deny)
     ((fx>= lvl 2) 'offload-reclaim-only)
     ((fx= lvl 1)  'pressure-contracted)
     (else         'adaptive-pareto))))

(defmethod/tracked (slice-residency-project-kv-slice
                     (pol (prototype SliceResidencyBase.))
                     base-slabs admit-gpu? pressure-level mem-admit?)
  (let ((base (if (fixnum? base-slabs) (fxmax 0 (:- base-slabs :fixnum)) 0))
        (lvl  (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3))
        (wcap (:- (.@ pol kv-slice-warn-cap) :fixnum))
        (hcap (:- (.@ pol kv-slice-hard-cap) :fixnum)))
    (cond
     ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 0)
     ((fx>= lvl 2) (fxmin base hcap))
     ((fx= lvl 1)  (fxmin base wcap))
     (else         base))))

(defmethod/tracked (slice-residency-project-spec-cap
                     (pol (prototype SliceResidencyBase.))
                     req-w admit-gpu? pressure-level mem-admit?)
  (let ((w    (if (fixnum? req-w) (fxmax 0 (:- req-w :fixnum)) 0))
        (lvl  (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3))
        (wcap (:- (.@ pol spec-verify-warn-cap) :fixnum)))
    (cond
     ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) -1)
     ((fx>= lvl 2) 0)
     ((fx= lvl 1)  (fxmin w wcap))
     (else         w))))

(defmethod/tracked (slice-residency-project-kdt-sram
                     (pol (prototype SliceResidencyBase.))
                     base-sram admit-gpu? pressure-level mem-admit?)
  (let ((base (if (fixnum? base-sram) (fxmax 0 (:- base-sram :fixnum)) 0))
        (lvl  (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3))
        (wcap (:- (.@ pol kdt-sram-warn-cap) :fixnum))
        (hcap (:- (.@ pol kdt-sram-hard-cap) :fixnum)))
    (cond
     ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 0)
     ((fx>= lvl 2) (fxmin base hcap))
     ((fx= lvl 1)  (fxmin base wcap))
     (else         base))))

;; O(1) `< 20 ns` revision-guarded dispatch via `Std.Protocols.DispatchGuard`
;; preserving full live `.defmethod` and `defmethod/tracked` extensibility.
(def %srg-classify-guard (make-clos-revision-guard slice-residency-classify-mode$clos-generic))
(def %srg-kv-slice-guard (make-clos-revision-guard slice-residency-project-kv-slice$clos-generic))
(def %srg-spec-cap-guard (make-clos-revision-guard slice-residency-project-spec-cap$clos-generic))
(def %srg-kdt-sram-guard (make-clos-revision-guard slice-residency-project-kdt-sram$clos-generic))
(def %srg-default-kv-warn-cap   (:- (.@ DefaultSliceResidencyPolicy. kv-slice-warn-cap) :fixnum))
(def %srg-default-kv-hard-cap   (:- (.@ DefaultSliceResidencyPolicy. kv-slice-hard-cap) :fixnum))
(def %srg-default-spec-warn-cap (:- (.@ DefaultSliceResidencyPolicy. spec-verify-warn-cap) :fixnum))
(def %srg-default-kdt-warn-cap  (:- (.@ DefaultSliceResidencyPolicy. kdt-sram-warn-cap) :fixnum))
(def %srg-default-kdt-hard-cap  (:- (.@ DefaultSliceResidencyPolicy. kdt-sram-hard-cap) :fixnum))

(def (slice-residency-classify-mode-guarded pol admit-gpu? pressure-level mem-admit? zero-gpu?) => :symbol
  (if (and (eq? pol DefaultSliceResidencyPolicy.)
           (clos-dispatch-guard-coherent? %srg-classify-guard))
    (let ((lvl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3)))
      (cond
       (zero-gpu? 'l0-zero-gpu-relief)
       ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 'fail-closed-deny)
       ((fx>= lvl 2) 'offload-reclaim-only)
       ((fx= lvl 1)  'pressure-contracted)
       (else         'adaptive-pareto)))
    (:- (slice-residency-classify-mode pol admit-gpu? pressure-level mem-admit? zero-gpu?) :symbol)))

(def (slice-residency-project-kv-slice-guarded pol base-slabs admit-gpu? pressure-level mem-admit?) => :fixnum
  (if (and (eq? pol DefaultSliceResidencyPolicy.)
           (clos-dispatch-guard-coherent? %srg-kv-slice-guard))
    (let ((base (if (fixnum? base-slabs) (fxmax 0 (:- base-slabs :fixnum)) 0))
          (lvl  (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3)))
      (cond
       ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 0)
       ((fx>= lvl 2) (fxmin base %srg-default-kv-hard-cap))
       ((fx= lvl 1)  (fxmin base %srg-default-kv-warn-cap))
       (else         base)))
    (:- (slice-residency-project-kv-slice pol base-slabs admit-gpu? pressure-level mem-admit?) :fixnum)))

(def (slice-residency-project-spec-cap-guarded pol req-w admit-gpu? pressure-level mem-admit?) => :fixnum
  (if (and (eq? pol DefaultSliceResidencyPolicy.)
           (clos-dispatch-guard-coherent? %srg-spec-cap-guard))
    (let ((w   (if (fixnum? req-w) (fxmax 0 (:- req-w :fixnum)) 0))
          (lvl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3)))
      (cond
       ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) -1)
       ((fx>= lvl 2) 0)
       ((fx= lvl 1)  (fxmin w %srg-default-spec-warn-cap))
       (else         w)))
    (:- (slice-residency-project-spec-cap pol req-w admit-gpu? pressure-level mem-admit?) :fixnum)))

(def (slice-residency-project-kdt-sram-guarded pol base-sram admit-gpu? pressure-level mem-admit?) => :fixnum
  (if (and (eq? pol DefaultSliceResidencyPolicy.)
           (clos-dispatch-guard-coherent? %srg-kdt-sram-guard))
    (let ((base (if (fixnum? base-sram) (fxmax 0 (:- base-sram :fixnum)) 0))
          (lvl  (if (fixnum? pressure-level) (:- pressure-level :fixnum) 3)))
      (cond
       ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 0)
       ((fx>= lvl 2) (fxmin base %srg-default-kdt-hard-cap))
       ((fx= lvl 1)  (fxmin base %srg-default-kdt-warn-cap))
       (else         base)))
    (:- (slice-residency-project-kdt-sram pol base-sram admit-gpu? pressure-level mem-admit?) :fixnum)))

;;; =========================================================================
;;; 3. Pure Typed Hotpath Predicates & Projections (..)
;;; =========================================================================

(def (classify-slice-residency-mode (admit-gpu? : :boolean)
                                    (pressure-level : :fixnum)
                                    (mem-admit? : :boolean)
                                    (zero-gpu? : :boolean := #f)) => :symbol
  (slice-residency-classify-mode-guarded
    DefaultSliceResidencyPolicy. admit-gpu? pressure-level mem-admit? zero-gpu?))

;; Layer-slice Metal execution & lookahead prefetch gates.
(def (slice-residency-segment-admissible? (admit-gpu? : :boolean)
                                          (pressure-level : :fixnum)
                                          (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 3)))

(def (slice-residency-lookahead-prefetch-admissible? (admit-gpu? : :boolean)
                                                     (pressure-level : :fixnum)
                                                     (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 2)))

;; KV slice DRAM->HBM restore vs HBM->DRAM offload reclaim + adaptive slab cap & victim horizon.
(def (slice-residency-kv-restore-admissible? (admit-gpu? : :boolean)
                                             (pressure-level : :fixnum)
                                             (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 3)))

;; HBM->DRAM offload RECLAIMS unified memory and MUST remain admissible even when breaker is OPEN.
(def (slice-residency-kv-offload-admissible? (_admit-gpu? : :boolean)
                                             (_pressure-level : :fixnum)
                                             (_mem-admit? : :boolean)) => :boolean
  #t)

(def (slice-residency-kv-slice-cap (base-slabs : :fixnum)
                                   (admit-gpu? : :boolean)
                                   (pressure-level : :fixnum)
                                   (mem-admit? : :boolean)) => :fixnum
  (slice-residency-project-kv-slice-guarded
    DefaultSliceResidencyPolicy. base-slabs admit-gpu? pressure-level mem-admit?))

(def (slice-residency-kv-offload-cap (base-slabs : :fixnum)
                                     (pressure-level : :fixnum)) => :fixnum
  (let ((base (fxmax 1 base-slabs)))
    (if (fx>= pressure-level 2)
      (fxmax 1 (fxmin base +srg-kv-offload-reclaim-cap+))
      base)))

(def (slice-residency-victim-horizon-ms (base-ms : :fixnum)
                                        (admit-gpu? : :boolean)
                                        (pressure-level : :fixnum)) => :fixnum
  (let ((base (fxmax 500 base-ms)))
    (cond
     ((or (not admit-gpu?) (fx>= pressure-level 3))
      (fxmax base +srg-victim-horizon-critical-ms+))
     ((fx>= pressure-level 2)
      (fxmax base +srg-victim-horizon-hard-ms+))
     ((fx= pressure-level 1)
      (fxmax base +srg-victim-horizon-warn-ms+))
     (else base))))

;; Speculative verification batch cap & fan-out worker fanout.
(def (slice-residency-spec-verify-cap (requested-w : :fixnum)
                                      (admit-gpu? : :boolean)
                                      (pressure-level : :fixnum)
                                      (mem-admit? : :boolean)) => :fixnum
  (slice-residency-project-spec-cap-guarded
    DefaultSliceResidencyPolicy. requested-w admit-gpu? pressure-level mem-admit?))

(def (slice-residency-worker-fanout (requested-workers : :fixnum)
                                    (admit-gpu? : :boolean)
                                    (pressure-level : :fixnum)
                                    (mem-admit? : :boolean)) => :fixnum
  (let ((req (fxmax 1 requested-workers)))
    (cond
     ((or (not admit-gpu?) (not mem-admit?) (fx>= pressure-level 2)) 1)
     ((fx= pressure-level 1) (fxmax 1 (fxmin req 2)))
     (else req))))

;; Pareto KDT sweep admission & adaptive SRAM ceiling.
(def (slice-residency-kdt-sweep-admissible? (admit-gpu? : :boolean)
                                            (pressure-level : :fixnum)
                                            (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 2)))

(def (slice-residency-kdt-sram-ceiling (base-sram : :fixnum)
                                       (admit-gpu? : :boolean)
                                       (pressure-level : :fixnum)
                                       (mem-admit? : :boolean)) => :fixnum
  (slice-residency-project-kdt-sram-guarded
    DefaultSliceResidencyPolicy. base-sram admit-gpu? pressure-level mem-admit?))

;; 4D credit admission & background VSync frame quantum admission.
(def (slice-residency-credit-admissible? (admit-gpu? : :boolean)
                                         (pressure-level : :fixnum)
                                         (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 3)))

(def (slice-residency-bg-vsync-admissible? (admit-gpu? : :boolean)
                                           (pressure-level : :fixnum)
                                           (mem-admit? : :boolean)
                                           (fg-waiting : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 2) (fx<= fg-waiting 0)))

;; Zero-GPU L0 short-circuit relief (ALWAYS admissible!) vs Lane-B distillation & dynamic avoided DRAM.
(def (slice-residency-l0-short-circuit-admissible? (_admit-gpu? : :boolean)
                                                   (_pressure-level : :fixnum)
                                                   (_mem-admit? : :boolean)) => :boolean
  #t)

(def (slice-residency-distill-admissible? (admit-gpu? : :boolean)
                                          (pressure-level : :fixnum)
                                          (mem-admit? : :boolean)) => :boolean
  (and admit-gpu? mem-admit? (fx< pressure-level 2)))

(def (slice-residency-avoided-dram-bytes (model-footprint-bytes : :fixnum)
                                         (prompt-bytes : :fixnum)) => :fixnum
  (let ((base (if (fx> model-footprint-bytes 0)
                model-footprint-bytes
                (slice-residency-active-footprint-bytes)))
        (pbytes (fxmax 0 prompt-bytes)))
    (fxmax 1048576 (fx+ base (fx* 4 pbytes)))))

;;; =========================================================================
;;; 4. Lock-Free SRFI-230 SliceResidencyGovernor Prototype & Telemetry
;;; =========================================================================

(.def (SliceResidencyGovernorProto. self)
  srg-tag: 'slice-residency-governor
  slice-denials-box:     (make-atomic-fxbox 0)
  lookahead-skips-box:   (make-atomic-fxbox 0)
  kv-restore-denials-box:(make-atomic-fxbox 0)
  spec-verify-denials-box:(make-atomic-fxbox 0)
  kdt-sweep-denials-box: (make-atomic-fxbox 0)
  credit-denials-box:    (make-atomic-fxbox 0)
  bg-vsync-denials-box:  (make-atomic-fxbox 0)
  distill-skips-box:     (make-atomic-fxbox 0)
  l0-relief-hits-box:    (make-atomic-fxbox 0)

  record-slice-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self slice-denials-box) 1 (memory-order relaxed))
      (void))
  record-lookahead-skip!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self lookahead-skips-box) 1 (memory-order relaxed))
      (void))
  record-kv-restore-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self kv-restore-denials-box) 1 (memory-order relaxed))
      (void))
  record-spec-verify-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self spec-verify-denials-box) 1 (memory-order relaxed))
      (void))
  record-kdt-sweep-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self kdt-sweep-denials-box) 1 (memory-order relaxed))
      (void))
  record-credit-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self credit-denials-box) 1 (memory-order relaxed))
      (void))
  record-bg-vsync-deny!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self bg-vsync-denials-box) 1 (memory-order relaxed))
      (void))
  record-distill-skip!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self distill-skips-box) 1 (memory-order relaxed))
      (void))
  record-l0-relief-hit!:
    (lambda ()
      (atomic-fxbox-fetch-add! (.@ self l0-relief-hits-box) 1 (memory-order relaxed))
      (void))
  reset-telemetry!:
    (lambda ()
      (atomic-fxbox-set! (.@ self slice-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self lookahead-skips-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self kv-restore-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self spec-verify-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self kdt-sweep-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self credit-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self bg-vsync-denials-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self distill-skips-box) 0 (memory-order release))
      (atomic-fxbox-set! (.@ self l0-relief-hits-box) 0 (memory-order release))
      (void))
  snapshot-telemetry:
    (lambda ()
      `((slice-denials      . ,(atomic-fxbox-ref (.@ self slice-denials-box) (memory-order acquire)))
        (lookahead-skips    . ,(atomic-fxbox-ref (.@ self lookahead-skips-box) (memory-order acquire)))
        (kv-restore-denials . ,(atomic-fxbox-ref (.@ self kv-restore-denials-box) (memory-order acquire)))
        (spec-verify-denials . ,(atomic-fxbox-ref (.@ self spec-verify-denials-box) (memory-order acquire)))
        (kdt-sweep-denials  . ,(atomic-fxbox-ref (.@ self kdt-sweep-denials-box) (memory-order acquire)))
        (credit-denials     . ,(atomic-fxbox-ref (.@ self credit-denials-box) (memory-order acquire)))
        (bg-vsync-denials   . ,(atomic-fxbox-ref (.@ self bg-vsync-denials-box) (memory-order acquire)))
        (distill-skips      . ,(atomic-fxbox-ref (.@ self distill-skips-box) (memory-order acquire)))
        (l0-relief-hits     . ,(atomic-fxbox-ref (.@ self l0-relief-hits-box) (memory-order acquire))))))

(def (slice-residency-governor? obj) => :boolean
  (if (and (object? obj)
           (.has? obj srg-tag)
           (eq? (.@ obj srg-tag) 'slice-residency-governor))
    #t
    #f))

(def (make-slice-residency-governor)
  (let ((gov (.o (:: @ SliceResidencyGovernorProto.)
                 slice-denials-box:      (make-atomic-fxbox 0)
                 lookahead-skips-box:    (make-atomic-fxbox 0)
                 kv-restore-denials-box: (make-atomic-fxbox 0)
                 spec-verify-denials-box:(make-atomic-fxbox 0)
                 kdt-sweep-denials-box:  (make-atomic-fxbox 0)
                 credit-denials-box:     (make-atomic-fxbox 0)
                 bg-vsync-denials-box:   (make-atomic-fxbox 0)
                 distill-skips-box:      (make-atomic-fxbox 0)
                 l0-relief-hits-box:     (make-atomic-fxbox 0))))
    ;; Eagerly materialize lazy POO method & atomic-box slots at construction time
    ;; so concurrent multi-thread `.call` / `.@` readers remain strictly wait-free.
    (.@ gov srg-tag)
    (.@ gov slice-denials-box)
    (.@ gov lookahead-skips-box)
    (.@ gov kv-restore-denials-box)
    (.@ gov spec-verify-denials-box)
    (.@ gov kdt-sweep-denials-box)
    (.@ gov credit-denials-box)
    (.@ gov bg-vsync-denials-box)
    (.@ gov distill-skips-box)
    (.@ gov l0-relief-hits-box)
    (.@ gov record-slice-deny!)
    (.@ gov record-lookahead-skip!)
    (.@ gov record-kv-restore-deny!)
    (.@ gov record-spec-verify-deny!)
    (.@ gov record-kdt-sweep-deny!)
    (.@ gov record-credit-deny!)
    (.@ gov record-bg-vsync-deny!)
    (.@ gov record-distill-skip!)
    (.@ gov record-l0-relief-hit!)
    (.@ gov reset-telemetry!)
    (.@ gov snapshot-telemetry)
    gov))

(def %default-slice-residency-governor (make-slice-residency-governor))

(def (default-slice-residency-governor)
  %default-slice-residency-governor)

(register-slice-residency-port-capability!
  (make-slice-residency-port-capability
    'native-slice-residency-port
    default-slice-residency-governor
    slice-residency-state
    slice-residency-avoided-dram-bytes
    slice-residency-distill-admissible?
    slice-residency-spec-verify-cap
    slice-residency-worker-fanout))
