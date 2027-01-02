;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/continuation/control-sync-governor.ss`.

(import :std/sync/atomic
        :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s host-storage-create-directory host-storage-delete-file)
        :tao3k/kontinuum/runtime/continuation/control-sync-governor)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeContinuationControlSyncGovernorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-continuation-control-sync-governor-safety"
  source-path:          "runtime/continuation/control-sync-governor.ss"
  boundary-probe-id:    "runtime-continuation-control-sync-governor-safety:bounds"
  concurrency-probe-id: "runtime-continuation-control-sync-governor-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & summary invariants
    (cf-assert-true! "sealed"   (control-sync-governor-sealed?))
    (cf-assert-true! "coord"    (object? ControlSyncGovernorCoordinator.))
    (cf-assert-eq!   "zero-mu"  (.@ ControlSyncGovernorCoordinator. raw-control-plane-mutex-count) 0)
    (let ((sum (control-sync-governor-summary)))
      (cf-assert-eq! "sum-mu"   (cdr (assq 'raw-mutex-count sum)) 0))

    ;; 2. Lock-free CAS atomic helpers: max!, ior!, next-seq!
    (let ((bmax (make-atomic-fxbox 5))
          (bior (make-atomic-fxbox 1))
          (bseq (make-atomic-fxbox 0)))
      (cf-assert-eq! "max-lag"  (atomic-fxbox-max! bmax 3) 5)
      (cf-assert-eq! "max-eq"   (atomic-fxbox-max! bmax 5) 5)
      (cf-assert-eq! "max-adv"  (atomic-fxbox-max! bmax 9) 9)
      (cf-assert-eq! "ior-0"    (atomic-fxbox-ior! bior 0) 1)
      (cf-assert-eq! "ior-id"   (atomic-fxbox-ior! bior 1) 1)
      (cf-assert-eq! "ior-add"  (atomic-fxbox-ior! bior 4) 5)
      (cf-assert-eq! "seq-1"    (atomic-fxbox-next-seq! bseq) 1)
      (cf-assert-eq! "seq-2"    (atomic-fxbox-next-seq! bseq) 2))

    ;; 3. Lazy-once oracle session cache
    (let* ((builds 0)
           (oc (create-oracle-session-cache 'test-oc (lambda () (set! builds (fx+ builds 1)) 'prog-v1))))
      (cf-assert-false! "oc-pre"   (oracle-cache-compiled? oc))
      (cf-assert-eq!    "oc-get1"  (oracle-cache-get-program oc) 'prog-v1)
      (cf-assert-true!  "oc-post"  (oracle-cache-compiled? oc))
      (cf-assert-eq!    "oc-get2"  (oracle-cache-get-program oc) 'prog-v1)
      (cf-assert-eq!    "oc-once"  builds 1)
      (cf-assert-eq!    "oc-sess"  (oracle-cache-open-session! oc (lambda (p) (cons 'sess p))) '(sess . prog-v1)))

    ;; 4. Wait-free bounded COW cache + overflow ownership transfer + duplicate cleanup
    (let* ((destroyed 0)
           (neg-c (create-cow-bounded-cache 'neg-c -3))
           (cc    (create-cow-bounded-cache 'test-cc 2)))
      (cf-assert-eq! "neg-cap" (cow-cache-max-cap neg-c) 0)
      (cf-assert-eq! "cc-cap"  (cow-cache-max-cap cc) 2)
      (cf-assert-eq! "cc-len0" (cow-cache-length cc) 0)
      (cf-assert-false! "cc-miss0" (cow-cache-ref cc 'k1))
      (let-values (((v1 o1 h1) (cow-cache-get-or-insert! cc 'k1 (lambda () 'v1) (lambda (_) (set! destroyed (fx+ destroyed 1))))))
        (cf-assert-eq! "k1-v" v1 'v1) (cf-assert-false! "k1-o" o1) (cf-assert-false! "k1-h" h1))
      (let-values (((v1b o1b h1b) (cow-cache-get-or-insert! cc 'k1 (lambda () 'v1-dup) (lambda (_) (set! destroyed (fx+ destroyed 1))))))
        (cf-assert-eq! "k1h-v" v1b 'v1) (cf-assert-false! "k1h-o" o1b) (cf-assert-true! "k1h-h" h1b))
      (let-values (((v2 o2 h2) (cow-cache-get-or-insert! cc 'k2 (lambda () 'v2) (lambda (_) (set! destroyed (fx+ destroyed 1))))))
        (cf-assert-eq! "k2-v" v2 'v2) (cf-assert-false! "k2-o" o2) (cf-assert-false! "k2-h" h2))
      (cf-assert-eq! "cc-len2" (cow-cache-length cc) 2)
      (cf-assert-eq! "cc-ref2" (cow-cache-ref cc 'k2) 'v2)
      ;; Overflow returns owned? = #t and does NOT grow cache beyond max-cap
      (let-values (((v3 o3 h3) (cow-cache-get-or-insert! cc 'k3 (lambda () 'v3) (lambda (_) (set! destroyed (fx+ destroyed 1))))))
        (cf-assert-eq! "k3-v" v3 'v3) (cf-assert-true! "k3-o" o3) (cf-assert-false! "k3-h" h3))
      (cf-assert-eq! "cc-cap-held" (cow-cache-length cc) 2)
      (cf-assert-eq! "cc-dest0" destroyed 0))

    ;; 5. Exact u32, admissibility predicate & bounded atomic S-exp I/O
    (cf-assert-true!  "u32-0"   (valid-exact-u32? 0))
    (cf-assert-true!  "u32-max" (valid-exact-u32? +control-sync-max-u32+))
    (cf-assert-false! "u32-neg" (valid-exact-u32? -1))
    (cf-assert-false! "u32-ovf" (valid-exact-u32? (+ +control-sync-max-u32+ 1)))
    (cf-assert-false! "u32-flt" (valid-exact-u32? 1.5))
    (cf-assert-true!  "adm-eq"  (control-sync-cow-cache-admissible? 4 4 5 5))
    (cf-assert-false! "adm-ovf" (control-sync-cow-cache-admissible? 5 4 5 6))
    (cf-assert-false! "adm-reg" (control-sync-cow-cache-admissible? 2 4 6 5))
    (cf-assert-false! "adm-neg" (control-sync-cow-cache-admissible? -1 4 1 2))

    (reset-control-sync-governor-fault-count!)
    (cf-assert-eq! "flt-0" (control-sync-governor-fault-count) 0)
    (let* ((dir  (host-cache-subpath "ctrl-sync-cf-test"))
           (path (string-append dir "/state.sexp"))
           (seq  (make-atomic-fxbox 0)))
      (with-catch (lambda (_) (void)) (lambda () (host-storage-create-directory dir)))
      (%assert-throws! "wr-epath" (lambda () (write-atomic-sexp! "" "tag" seq '(ok))))
      (%assert-throws! "wr-etag"  (lambda () (write-atomic-sexp! path "" seq '(ok))))
      (write-atomic-sexp! path "cf" seq '(epoch 42 ok))
      (cf-assert-true!  "rd-ok"   (equal? (read-bounded-regular-sexp path 1024) '(epoch 42 ok)))
      (cf-assert-false! "rd-tiny" (read-bounded-regular-sexp path 2))
      (cf-assert-false! "rd-miss" (read-bounded-regular-sexp (string-append dir "/nope.sexp") 1024))
      (cf-assert-true!  "flt-inc" (fx>= (control-sync-governor-fault-count) 1))
      (with-catch (lambda (_) (void)) (lambda () (host-storage-delete-file path)))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (control-sync-governor-sealed?))
    (let ((b (make-atomic-fxbox wid)))
      (cf-assert-eq! "p8-max" (atomic-fxbox-max! b (fx+ wid 3)) (fx+ wid 3))
      (cf-assert-true! "p8-adm" (control-sync-cow-cache-admissible? 2 4 wid (fx+ wid 3)))))

  check-state!:
  (lambda (st tag)
    (let ((ep     (cf-st-get st "epochMax" 0))
          (ce     (cf-st-get st "cowEntries" -1))
          (cap    (cf-st-get st "cowCap" 0))
          (mu     (cf-st-get st "rawMutexCount" 1))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":ep")     (and (fixnum? ep) (fx>= ep 1)))
      (cf-assert-true!  (string-append tag ":cow")    (control-sync-cow-cache-admissible? ce cap 1 ep))
      (cf-assert-eq!    (string-append tag ":mu")     mu 0)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeContinuationControlSyncGovernorSafetySpec. args))
