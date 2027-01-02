;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/protocols/types.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/protocols/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(defstruct fake-non-stage-struct (x y) transparent: #t)

(defstruct real-stage-struct (id) transparent: #t)
(defmethod {stage-name real-stage-struct} (lambda (self) (real-stage-struct-id self)))
(defmethod {stage-run real-stage-struct} (lambda (self ctx) ctx))

(def %replay-counter (make-atomic-fxbox 0))

(.def (StdProtocolsTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-protocols-types-and-epoch-safety"
  source-path:          "std/protocols/types.ss"
  boundary-probe-id:    "std-protocols-types-and-epoch-safety:bounds"
  concurrency-probe-id: "std-protocols-types-and-epoch-safety:p8-storm"
  attack-probe-id:      "std-protocols-types-and-epoch-safety:attack:struct-bypass-or-leak"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((ep   (cf-jint (cf-jref st "epoch")))
           (reg  (cf-jbool (cf-jref st "registered")))
           (rsz  (cf-jint (cf-jref st "registrySize")))
           (sv   (cf-jbool (cf-jref st "stageHandleValid")))
           (seq  (atomic-fxbox-fetch-add! %replay-counter 1 (memory-order acquire-release)))
           (sym  (string->symbol (string-append "w42-replay-gf-" (number->string seq))))
           (sz0  (clos-epoch-registry-size)))
      (cf-assert-true! "replay-ep-ge-1" (fx>= ep 1))
      (cf-assert-true! "replay-stage-valid" sv)
      (cf-assert-true! "replay-real-stage-ok" (element? EpistemicStageHandleType (make-real-stage-struct 'st-ok)))
      (cf-assert-false! "replay-fake-struct-rejected" (element? EpistemicStageHandleType (make-fake-non-stage-struct 1 2)))
      (if (not reg)
        (begin
          (cf-assert-eq! "replay-unreg-rsz-0" rsz 0)
          (cf-assert-eq! "replay-unreg-ep" (clos-current-epoch sym) +clos-initial-epoch+)
          (cf-assert-false! "replay-unreg-still-unreg" (clos-epoch-registered? sym))
          (cf-assert-eq! "replay-no-read-leak" (clos-epoch-registry-size) sz0))
        (begin
          (cf-assert-eq! "replay-reg-rsz-1" rsz 1)
          (let lp ((cur 1))
            (when (fx< cur ep)
              (cf-assert-eq! "replay-bump" (clos-bump-epoch! sym) (fx+ cur 1))
              (lp (fx+ cur 1))))
          (cf-assert-eq! "replay-final-ep" (clos-current-epoch sym) ep)
          (cf-assert-true! "replay-now-reg" (clos-epoch-registered? sym))))))

  boundary-check!:
  (lambda ()
    ;; 1. Non-empty symbol & NonDefaultComponentSymbol / NonDefaultStageSymbol
    (cf-assert-true! "nes-ok" (non-empty-symbol? 'alpha))
    (cf-assert-false! "nes-empty" (non-empty-symbol? '||))
    (cf-assert-false! "nes-str" (non-empty-symbol? "alpha"))

    (cf-assert-true! "comp-ok" (element? NonDefaultComponentSymbol 'my-comp))
    (cf-assert-false! "comp-default" (element? NonDefaultComponentSymbol 'unspecified-component))
    (cf-assert-false! "comp-empty" (element? NonDefaultComponentSymbol '||))

    (cf-assert-true! "stage-ok" (element? NonDefaultStageSymbol 'my-stage))
    (cf-assert-false! "stage-default" (element? NonDefaultStageSymbol 'unspecified-stage))
    (cf-assert-false! "stage-empty" (element? NonDefaultStageSymbol '||))

    (cf-assert-true! "zero-ffi-true" (element? ZeroFfiTrueType #t))
    (cf-assert-false! "zero-ffi-false" (element? ZeroFfiTrueType #f))

    ;; 2. Fail-closed EpistemicStageHandleType (no arbitrary ##structure? bypass!)
    (let ((real-s (make-real-stage-struct 'stage-a))
          (fake-s (make-fake-non-stage-struct 10 20)))
      (cf-assert-true! "real-stage-accepted" (element? EpistemicStageHandleType real-s))
      (cf-assert-false! "fake-struct-rejected" (element? EpistemicStageHandleType fake-s))
      (cf-assert-false! "int-rejected" (element? EpistemicStageHandleType 42)))

    ;; 3. Zero-allocation O(1) read-only clos-current-epoch & monotonic clos-bump-epoch!
    (let* ((sz-before (clos-epoch-registry-size))
           (probe-sym 'w42-never-registered-probe-gf))
      (cf-assert-false! "probe-not-reg" (clos-epoch-registered? probe-sym))
      (cf-assert-false! "probe-box-none" (clos-epoch-box-if-present probe-sym))
      (cf-assert-eq! "probe-ep-1" (clos-current-epoch probe-sym) +clos-initial-epoch+)
      (cf-assert-false! "probe-still-not-reg" (clos-epoch-registered? probe-sym))
      (cf-assert-eq! "registry-size-unchanged" (clos-epoch-registry-size) sz-before))

    ;; Empty symbol rejected fail-closed
    (cf-assert-rejects! "empty-sym-current" (lambda () (clos-current-epoch '||)))
    (cf-assert-rejects! "empty-sym-box" (lambda () (clos-epoch-box-for '||)))
    (cf-assert-rejects! "empty-sym-bump" (lambda () (clos-bump-epoch! '||)))

    ;; Monotonic bump & single-box identity convergence
    (let* ((gf 'w42-boundary-live-gf)
           (b1 (clos-epoch-box-for gf))
           (b2 (clos-epoch-box-for gf)))
      (cf-assert-true! "box-same-eq" (eq? b1 b2))
      (cf-assert-true! "box-registered" (clos-epoch-registered? gf))
      (cf-assert-true! "box-if-present-eq" (eq? (clos-epoch-box-if-present gf) b1))
      (let* ((e0 (clos-current-epoch gf))
             (e1 (clos-bump-epoch! gf))
             (e2 (clos-bump-epoch! gf)))
        (cf-assert-eq! "bump-1" e1 (fx+ e0 1))
        (cf-assert-eq! "bump-2" e2 (fx+ e0 2))
        (cf-assert-eq! "cur-matches" (clos-current-epoch gf) e2))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((shared-gf 'w42-p8-shared-gf)
           (cold-gf   (string->symbol (string-append "w42-p8-unreg-" (number->string tid) "-" (number->string iter))))
           (b1        (clos-epoch-box-for shared-gf))
           (b2        (clos-epoch-box-for shared-gf))
           (e-cur     (clos-current-epoch shared-gf)))
      (cf-assert-true! "w-box-eq" (eq? b1 b2))
      (cf-assert-true! "w-ep-pos" (fx>= e-cur 1))
      (cf-assert-eq! "w-cold-ep-1" (clos-current-epoch cold-gf) +clos-initial-epoch+)
      (cf-assert-false! "w-cold-not-reg" (clos-epoch-registered? cold-gf))
      (cf-assert-true! "w-bump-gt" (fx> (clos-bump-epoch! shared-gf) 1))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sz0 (clos-epoch-registry-size)))
      (cf-assert-false! "attack-fake-struct-rejected"
        (element? EpistemicStageHandleType (make-fake-non-stage-struct 99 100)))
      (cf-assert-eq! "attack-unreg-no-leak"
        (clos-current-epoch 'w42-attack-unreg-gf) +clos-initial-epoch+)
      (cf-assert-false! "attack-unreg-not-added"
        (clos-epoch-registered? 'w42-attack-unreg-gf))
      (cf-assert-eq! "attack-registry-size-stable"
        (clos-epoch-registry-size) sz0)
      (cf-assert-rejects! "attack-empty-gf"
        (lambda () (clos-bump-epoch! '||))))))

(def (main . args)
  (conformance-funflow-main! StdProtocolsTypesSpec. args))
