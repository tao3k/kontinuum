;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/macros.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/macros)

(include "conformance-funflow-runner.ss")

(.def (KernelTileCrucibleMacrosSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-crucible-macros-safety"
  source-path:          "kernel/tile-crucible/macros.ss"
  boundary-probe-id:    "kernel-tile-crucible-macros-safety:bounds"
  concurrency-probe-id: "kernel-tile-crucible-macros-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed grammar LUTs & exact section counts
    (cf-assert-true!  "macros-sealed" (tile-crucible-macros-sealed?))
    (cf-assert-true!  "top-hw"        (tile-crucible-top-clause-known? 'hardware))
    (cf-assert-true!  "top-json"      (tile-crucible-top-clause-known? 'json-specs))
    (cf-assert-true!  "top-formal"    (tile-crucible-top-clause-known? 'formal-funflow))
    (cf-assert-true!  "top-axes"      (tile-crucible-top-clause-known? 'axes))
    (cf-assert-true!  "top-workload"  (tile-crucible-top-clause-known? 'workload))
    (cf-assert-true!  "top-inv"       (tile-crucible-top-clause-known? 'invariants))
    (cf-assert-false! "top-unk"       (tile-crucible-top-clause-known? 'bogus-section))
    (cf-assert-false! "top-notsym"    (tile-crucible-top-clause-known? "axes"))

    (cf-assert-eq! "cnt-formal"   (tile-crucible-section-subclause-count 'formal-funflow) 4)
    (cf-assert-eq! "cnt-axes"     (tile-crucible-section-subclause-count 'axes) 7)
    (cf-assert-eq! "cnt-workload" (tile-crucible-section-subclause-count 'workload) 5)
    (cf-assert-eq! "cnt-inv"      (tile-crucible-section-subclause-count 'invariants) 5)
    (cf-assert-eq! "cnt-scalar"   (tile-crucible-section-subclause-count 'hardware) 0)
    (cf-assert-eq! "cnt-unk"      (tile-crucible-section-subclause-count 'nonexistent) 0)

    ;; 2. O(1) subclause -> POO slot mapping across all 4 sections
    (cf-assert-eq!    "slot-units"     (tile-crucible-subclause->slot 'formal-funflow 'units) 'formal-units)
    (cf-assert-eq!    "slot-cas-l2"    (tile-crucible-subclause->slot 'formal-funflow 'cas-l2) 'formal-cas-dir)
    (cf-assert-eq!    "slot-prec"      (tile-crucible-subclause->slot 'axes 'precision) 'precisions)
    (cf-assert-eq!    "slot-xform"     (tile-crucible-subclause->slot 'axes 'transforms) 'transforms)
    (cf-assert-eq!    "slot-shapes"    (tile-crucible-subclause->slot 'workload 'shapes) 'shapes)
    (cf-assert-eq!    "slot-canary"    (tile-crucible-subclause->slot 'invariants 'dps-canary-guard?) 'check-canary?)
    (cf-assert-eq!    "slot-oracle"    (tile-crucible-subclause->slot 'invariants 'fp64-batch-invariance?) 'check-oracle?)
    (cf-assert-false! "slot-unk-sub"   (tile-crucible-subclause->slot 'axes 'unknown-axis))
    (cf-assert-false! "slot-unk-sec"   (tile-crucible-subclause->slot 'hardware 'units))
    (cf-assert-false! "slot-notsym"    (tile-crucible-subclause->slot 'axes "precision"))

    ;; 3. Fail-closed runtime declarative clause validator (arity, unknown, duplicates)
    (cf-assert-true! "spec-valid"
      (tile-crucible-clause-spec-valid?
        '((hardware apple-m2-pro)
          (json-specs specs)
          (formal-funflow (units u1) (policy strict))
          (axes (precision fp16) (quant q8_0) (schedule tiled))
          (workload (shapes s1) (batches b1))
          (invariants (dps-canary-guard? #t) (cow-fusion-safe? #t)))))
    (cf-assert-false! "spec-empty"      (tile-crucible-clause-spec-valid? '()))
    (cf-assert-false! "spec-nonlist"    (tile-crucible-clause-spec-valid? 'not-a-list))
    (cf-assert-false! "spec-unk-sec"    (tile-crucible-clause-spec-valid? '((bogus 1))))
    (cf-assert-false! "spec-dup-sec"    (tile-crucible-clause-spec-valid? '((hardware h1) (hardware h2))))
    (cf-assert-false! "spec-bad-scalar" (tile-crucible-clause-spec-valid? '((hardware h1 h2))))
    (cf-assert-false! "spec-unk-sub"    (tile-crucible-clause-spec-valid? '((axes (bogus x)))))
    (cf-assert-false! "spec-dup-sub"    (tile-crucible-clause-spec-valid? '((axes (precision fp16) (precision bf16)))))
    (cf-assert-false! "spec-bad-sub-ar" (tile-crucible-clause-spec-valid? '((axes (precision fp16 extra))))))

  state-check!:
  (lambda (st _idx)
    (let* ((ts (cf-jint  (cf-jref st "topSections")))
           (as (cf-jint  (cf-jref st "axesSubclauses")))
           (hd (cf-jbool (cf-jref st "hasDuplicate")))
           (hu (cf-jbool (cf-jref st "hasUnknown")))
           (ms (cf-jbool (cf-jref st "macrosSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-dup"    hd)
      (cf-assert-false! "st-no-unk"    hu)
      (cf-assert-true!  "st-sealed"    (and ms (tile-crucible-macros-sealed?)))
      (cf-assert-eq!    "st-top-cnt"   ts 6)
      (cf-assert-eq!    "st-axes-cnt"  as (tile-crucible-section-subclause-count 'axes))))

  concurrency-step!:
  (lambda (wid it)
    (let ((sec (if (fx= (fxmodulo (fx+ wid it) 2) 0) 'axes 'invariants)))
      (cf-assert-true! "w-sealed" (tile-crucible-macros-sealed?))
      (cf-assert-true! "w-known"  (tile-crucible-top-clause-known? sec))
      (cf-assert-true! "w-valid"
        (tile-crucible-clause-spec-valid?
          '((hardware m2) (axes (precision fp16) (quant q4_0)))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((hd (cf-jbool (cf-jref final-st "hasDuplicate")))
          (hu (cf-jbool (cf-jref final-st "hasUnknown"))))
      (cf-assert-true!  "atk-dup-flag" hd)
      (cf-assert-true!  "atk-unk-flag" hu)
      (cf-assert-false! "atk-rej-dup"  (tile-crucible-clause-spec-valid? '((axes (quant q4) (quant q8)))))
      (cf-assert-false! "atk-rej-unk"  (tile-crucible-clause-spec-valid? '((unknown-clause x)))))))

(def (main . args)
  (conformance-funflow-main! KernelTileCrucibleMacrosSafetySpec. args))
