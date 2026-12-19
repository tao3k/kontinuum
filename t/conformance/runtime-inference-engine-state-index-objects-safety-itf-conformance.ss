;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/inference-engine/features/engine-state-index/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .o object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/types
        :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/objects
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/interface esi-))

(include "conformance-funflow-runner.ss")

(def %p8-shared-index (create-engine-state-index))
(def %p8-shared-handle (list 'p8-engine-handle))
(def %p8-shared-state  (vector 'eng-state 42))
(engine-state-index-register! %p8-shared-index %p8-shared-handle %p8-shared-state)

(.def (RuntimeInferenceEngineStateIndexObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-inference-engine-state-index-objects-safety"
  source-path:          "runtime/inference-engine/features/engine-state-index/objects.ss"
  boundary-probe-id:    "runtime-inference-engine-state-index-objects-safety:bounds"
  concurrency-probe-id: "runtime-inference-engine-state-index-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & canonical Yuanxu Feature Scope Contract satisfaction
    (cf-assert-true! "sealed"      (engine-state-index-sealed?))
    (cf-assert-true! "facade"      (object? EngineStateIndexContract.))
    (cf-assert-true! "exports-obj" (object? EngineStateIndexExports))
    (let* ((ref (.@ esi-Feature refine))
           (ctr (.@ esi-Feature contract))
           (scope (ref (.o))))
      (cf-assert-true! "feat-contract-ok" (element? ctr scope))
      (cf-assert-true! "feat-contract-t"  (element? EngineStateIndexFeatureContract (EnableEngineStateIndex (.o)))))

    ;; 2. Full lifecycle: register, re-register (override), lookup (raw + POO fastpath + fallback), predicate rejection, unregister, stats
    (let* ((idx   (create-engine-state-index))
           (pred? (lambda (x) (and (vector? x) (fx> (vector-length x) 0) (eq? (vector-ref x 0) 'eng-state))))
           (raw-h (list 'raw-handle))
           (st1   (vector 'eng-state 1))
           (st2   (vector 'eng-state 2))
           (st3   (vector 'eng-state 3))
           (bad-s (vector 'wrong-tag 9))
           (poo-h (.o engine-state: st3)))
      ;; Unregistered non-POO handle misses; unregistered POO handle resolves via POO-slot fallback
      (cf-assert-false! "miss-raw" (engine-state-index-lookup idx raw-h pred?))
      (cf-assert-true!  "poo-fb"   (eq? (engine-state-index-lookup idx poo-h pred?) st3))

      ;; Register raw handle -> gen=1, reg=1, fallback-count=1
      (engine-state-index-register! idx raw-h st1)
      (cf-assert-true! "hit-raw-1" (eq? (engine-state-index-lookup idx raw-h pred?) st1))
      (let ((s (engine-state-index-stats idx)))
        (cf-assert-eq! "gen-1" (cdr (assq 'generation s)) 1)
        (cf-assert-eq! "reg-1" (cdr (assq 'registrations s)) 1)
        (cf-assert-eq! "cnt-1" (cdr (assq 'fallback-count s)) 1)
        (cf-assert-eq! "cow-1" (cdr (assq 'cow-fallback-hits s)) 1)
        (cf-assert-eq! "poo-1" (cdr (assq 'poo-fast-hits s)) 1))

      ;; Override existing raw handle replaces in-place without duplicate entry
      (engine-state-index-register! idx raw-h st2)
      (cf-assert-true! "hit-raw-2" (eq? (engine-state-index-lookup idx raw-h pred?) st2))
      (let ((s (engine-state-index-stats idx)))
        (cf-assert-eq! "gen-2" (cdr (assq 'generation s)) 2)
        (cf-assert-eq! "cnt-still-1" (cdr (assq 'fallback-count s)) 1))

      ;; Register POO handle overrides its slot and counts under poo-fast-hits
      (engine-state-index-register! idx poo-h st2)
      (cf-assert-true! "hit-poo-ovr" (eq? (engine-state-index-lookup idx poo-h pred?) st2))

      ;; Predicate mismatch fails closed (#f)
      (let ((bad-h (list 'bad-handle)))
        (engine-state-index-register! idx bad-h bad-s)
        (cf-assert-false! "pred-reject" (engine-state-index-lookup idx bad-h pred?))
        (cf-assert-true!  "unreg-bad"   (engine-state-index-unregister! idx bad-h)))

      ;; Unregister removes handle cleanly and returns #f on second unregister
      (cf-assert-true!  "unreg-raw-1" (engine-state-index-unregister! idx raw-h))
      (cf-assert-false! "unreg-raw-2" (engine-state-index-unregister! idx raw-h))
      (cf-assert-false! "post-unreg"  (engine-state-index-lookup idx raw-h pred?))
      ;; Unregistering POO handle falls back to its own `engine-state` slot
      (cf-assert-true!  "unreg-poo"   (engine-state-index-unregister! idx poo-h))
      (cf-assert-true!  "poo-post-fb" (eq? (engine-state-index-lookup idx poo-h pred?) st3))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((pred? (lambda (x) (and (vector? x) (fx> (vector-length x) 0) (eq? (vector-ref x 0) 'eng-state)))))
      (cf-assert-true! "p8-sealed" (engine-state-index-sealed?))
      (cf-assert-true! "p8-lookup" (eq? (engine-state-index-lookup %p8-shared-index %p8-shared-handle pred?)
                                        %p8-shared-state))
      (when (fx= (fxmodulo iter 4) 0)
        (let ((h (list 'ephemeral wid iter))
              (s (vector 'eng-state wid)))
          (engine-state-index-register! %p8-shared-index h s)
          (cf-assert-true! "p8-eph-hit" (eq? (engine-state-index-lookup %p8-shared-index h pred?) s))
          (cf-assert-true! "p8-eph-del" (engine-state-index-unregister! %p8-shared-index h))))))

  check-state!:
  (lambda (st tag)
    (let ((gen  (cf-st-get st "generation" -1))
          (act  (cf-st-get st "activeEntries" -1))
          (stle (cf-st-get st "staleLookupReturned" #f))
          (mu   (cf-st-get st "mutexUsed" #f))
          (seal (cf-st-get st "contractSealed" #f))
          (unsf (cf-st-get st "unsafeObserved" #f)))
      (cf-assert-true!  (string-append tag ":gen")  (and (fixnum? gen) (fx>= gen 0)))
      (cf-assert-true!  (string-append tag ":act")  (and (fixnum? act) (fx>= act 0)))
      (cf-assert-false! (string-append tag ":stle") stle)
      (cf-assert-false! (string-append tag ":mu")   mu)
      (cf-assert-true!  (string-append tag ":seal") seal)
      (cf-assert-false! (string-append tag ":unsf") unsf))))

(def (main . args)
  (conformance-funflow-main! RuntimeInferenceEngineStateIndexObjectsSafetySpec. args))
