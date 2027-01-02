;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/compiler-exec-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/compiler-exec-capability)

(include "conformance-funflow-runner.ss")

(def (%mk-batch-cap id)
  (make-compiler-batch-exec-capability
    id
    (lambda (m mb ms) (list 'bctx m mb ms))
    (lambda (_b) 'destroyed)
    (lambda (_b) 'reset)
    (lambda (_b _s pos tok) (fx+ pos tok))
    (lambda (_b _s pos tok _msk) (fx+ pos tok))
    (lambda (_m _b det) (fx+ 100 det))
    (lambda (_b idx) (fx+ 7 idx))))

(def (%mk-bitset-cap id)
  (make-compiler-bitset-capability
    id
    (lambda (vs) (list 'bs vs))
    (lambda (_bs tok) tok)
    (lambda (_bs) 'destroyed)))

(def (%mk-metal-cap id)
  (make-compiler-metal-eval-capability
    id
    (lambda () #t)
    (lambda () 'reset)
    (lambda () #t)
    (lambda () 12.5)
    (lambda () 40.0)
    (lambda () 20.0)
    (lambda (op _src fn dim bs) (list op fn dim bs))))

(def (%mk-cont-cap id)
  (make-compiler-continuation-capability
    id
    (lambda (th) (th))
    (lambda (rsn) (list 'backtrack rsn))
    (lambda (x) (and (pair? x) (eq? (car x) 'backtrack)))))

(def (%mk-rkv-cap id)
  (make-compiler-recurrent-kv-capability
    id
    (lambda (x) (and (pair? x) (eq? (car x) 'kv-pool)))
    (lambda (p) (list 'state p '()))
    (lambda (st) (list 'forked st))
    (lambda (st tok) (list 'appended st tok))
    (lambda (_st) 'reclaimed)
    (lambda (_st) '(1 2 3))
    (lambda (_p) '(live . 1))))

(def %shared-batch  (%mk-batch-cap  'shared-batch))
(def %shared-bitset (%mk-bitset-cap 'shared-bitset))
(def %shared-metal  (%mk-metal-cap  'shared-metal))
(def %shared-cont   (%mk-cont-cap   'shared-cont))
(def %shared-rkv    (%mk-rkv-cap    'shared-rkv))

(.def (CompilerExecCapabilityContractSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-exec-capability-contract-and-dispatch-safety"
  source-path:          "std/contracts/compiler-exec-capability.ss"
  boundary-probe-id:    "compiler-exec-capability-contract-and-dispatch-safety:five-slice-constructor-scope-and-domain-bounds"
  concurrency-probe-id: "compiler-exec-capability-contract-and-dispatch-safety:concurrent-8thread-scoped-five-slice-dispatch-storm"
  attack-probe-id:      "compiler-exec-capability-contract-and-dispatch-safety:attack:forged-nonproc-slice-cross-slice-reg-or-neg-arg-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sl  (cf-jint (cf-jref st "registeredSlices")))
           (sc  (cf-jint (cf-jref st "scopedDepth")))
           (ops (cf-jint (cf-jref st "dispatchedOps")))
           (rej (cf-jint (cf-jref st "rejectedForgeries"))))
      (cf-assert-true! "trace-slices-bounded" (and (fx>= sl 0) (fx<= sl 5)))
      (cf-assert-true! "trace-scope-nonneg" (fx>= sc 0))
      (cf-assert-true! "trace-ops-rej-nonneg" (and (fx>= ops 0) (fx>= rej 0)))
      (with-compiler-bitset-capability %shared-bitset
        (lambda ()
          (cf-assert-eq! "trace-bitset-dispatch" (compiler-cap-bitset-create 256) '(bs 256))))))

  boundary-check!:
  (lambda ()
    ;; 1. Predicates and eager constructor rejection of non-proc / empty-symbol
    (cf-assert-true! "batch-pred" (compiler-batch-exec-capability? %shared-batch))
    (cf-assert-true! "bitset-pred" (compiler-bitset-capability? %shared-bitset))
    (cf-assert-true! "metal-pred" (compiler-metal-eval-capability? %shared-metal))
    (cf-assert-true! "cont-pred" (compiler-continuation-capability? %shared-cont))
    (cf-assert-true! "rkv-pred" (compiler-recurrent-kv-capability? %shared-rkv))
    (cf-assert-false! "cross-pred-rej" (compiler-batch-exec-capability? %shared-bitset))
    (cf-assert-true! "reject-bad-batch-proc"
      (cf-rejects-error? (lambda () (make-compiler-batch-exec-capability 'bad 'not-a-proc values values values values values values))))
    (cf-assert-true! "reject-bad-bitset-proc"
      (cf-rejects-error? (lambda () (make-compiler-bitset-capability 'bad 'not-a-proc values values))))
    (cf-assert-true! "reject-bad-metal-proc"
      (cf-rejects-error? (lambda () (make-compiler-metal-eval-capability 'bad 'not-a-proc values values values values values values))))
    (cf-assert-true! "reject-bad-cont-proc"
      (cf-rejects-error? (lambda () (make-compiler-continuation-capability 'bad 'not-a-proc values values))))
    (cf-assert-true! "reject-bad-rkv-proc"
      (cf-rejects-error? (lambda () (make-compiler-recurrent-kv-capability 'bad 'not-a-proc values values values values values values))))
    (cf-assert-true! "reject-empty-provider-id"
      (cf-rejects-error? (lambda () (make-compiler-bitset-capability (string->symbol "") values values values))))

    ;; 2. Cross-slice registration & bad thunk rejections
    (cf-assert-true! "reject-cross-reg-batch"
      (cf-rejects-error? (lambda () (register-compiler-batch-exec-capability! %shared-bitset))))
    (cf-assert-true! "reject-cross-reg-bitset"
      (cf-rejects-error? (lambda () (register-compiler-bitset-capability! %shared-batch))))
    (cf-assert-true! "reject-cross-reg-metal"
      (cf-rejects-error? (lambda () (register-compiler-metal-eval-capability! %shared-batch))))
    (cf-assert-true! "reject-cross-reg-cont"
      (cf-rejects-error? (lambda () (register-compiler-continuation-capability! %shared-batch))))
    (cf-assert-true! "reject-cross-reg-rkv"
      (cf-rejects-error? (lambda () (register-compiler-recurrent-kv-capability! %shared-batch))))
    (cf-assert-true! "reject-with-non-thunk"
      (cf-rejects-error? (lambda () (with-compiler-bitset-capability %shared-bitset 'not-a-thunk))))

    ;; 3. Global register/active/unregister lifecycle on all 5 slices (restored via unwind-protect)
    (let ((sav-b (active-compiler-batch-exec-capability))
          (sav-s (active-compiler-bitset-capability))
          (sav-m (active-compiler-metal-eval-capability))
          (sav-c (active-compiler-continuation-capability))
          (sav-r (active-compiler-recurrent-kv-capability)))
      (unwind-protect
        (begin
          (register-compiler-batch-exec-capability! %shared-batch)
          (register-compiler-bitset-capability! %shared-bitset)
          (register-compiler-metal-eval-capability! %shared-metal)
          (register-compiler-continuation-capability! %shared-cont)
          (register-compiler-recurrent-kv-capability! %shared-rkv)
          (cf-assert-true! "active-batch" (compiler-batch-exec-capability? (active-compiler-batch-exec-capability)))
          (cf-assert-true! "active-bitset" (compiler-bitset-capability? (active-compiler-bitset-capability)))
          (cf-assert-true! "active-metal" (compiler-metal-eval-capability? (active-compiler-metal-eval-capability)))
          (cf-assert-true! "active-cont" (compiler-continuation-capability? (active-compiler-continuation-capability)))
          (cf-assert-true! "active-rkv" (compiler-recurrent-kv-capability? (active-compiler-recurrent-kv-capability)))
          ;; Unregister + fail-closed predicates
          (unregister-compiler-recurrent-kv-capability!)
          (cf-assert-false! "unbound-kv-pool-false" (compiler-cap-kv-pool? '(kv-pool 1)))
          (unregister-compiler-continuation-capability!)
          (cf-assert-false! "unbound-backtrack-false" (compiler-cap-backtrack-effect? '(backtrack x)))
          (unregister-compiler-batch-exec-capability!)
          (unregister-compiler-bitset-capability!)
          (unregister-compiler-metal-eval-capability!))
        (if sav-b (register-compiler-batch-exec-capability! sav-b) (unregister-compiler-batch-exec-capability!))
        (if sav-s (register-compiler-bitset-capability! sav-s) (unregister-compiler-bitset-capability!))
        (if sav-m (register-compiler-metal-eval-capability! sav-m) (unregister-compiler-metal-eval-capability!))
        (if sav-c (register-compiler-continuation-capability! sav-c) (unregister-compiler-continuation-capability!))
        (if sav-r (register-compiler-recurrent-kv-capability! sav-r) (unregister-compiler-recurrent-kv-capability!))))

    ;; 4. Scoped 5-slice blind MOP ops & fail-closed argument domain bounds
    (with-compiler-batch-exec-capability %shared-batch
      (lambda ()
        (cf-assert-eq! "op-bctx-create" (compiler-cap-batch-ctx-create 'm 4 64) '(bctx m 4 64))
        (cf-assert-eq! "op-bctx-destroy" (compiler-cap-batch-ctx-destroy! 'b) 'destroyed)
        (cf-assert-eq! "op-bctx-reset" (compiler-cap-batch-reset! 'b) 'reset)
        (cf-assert-eq! "op-push-unmasked" (compiler-cap-batch-push-unmasked! 'b 's 2 5) 7)
        (cf-assert-eq! "op-push-masked" (compiler-cap-batch-push! 'b 's 3 6 'msk) 9)
        (cf-assert-eq! "op-exec" (compiler-cap-batch-exec! 'm 'b 1) 101)
        (cf-assert-eq! "op-result-tok" (compiler-cap-batch-result-token 'b 2) 9)
        (cf-assert-true! "reject-zero-batch" (cf-rejects-error? (lambda () (compiler-cap-batch-ctx-create 'm 0 64))))
        (cf-assert-true! "reject-neg-pos" (cf-rejects-error? (lambda () (compiler-cap-batch-push-unmasked! 'b 's -1 5))))
        (cf-assert-true! "reject-neg-tok" (cf-rejects-error? (lambda () (compiler-cap-batch-push! 'b 's 0 -1 'msk))))
        (cf-assert-true! "reject-neg-idx" (cf-rejects-error? (lambda () (compiler-cap-batch-result-token 'b -1))))))

    (with-compiler-bitset-capability %shared-bitset
      (lambda ()
        (cf-assert-eq! "op-bs-create" (compiler-cap-bitset-create 512) '(bs 512))
        (cf-assert-eq! "op-bs-allow" (compiler-cap-bitset-allow! 'bs 42) 42)
        (cf-assert-eq! "op-bs-destroy" (compiler-cap-bitset-destroy! 'bs) 'destroyed)
        (cf-assert-true! "reject-zero-vocab" (cf-rejects-error? (lambda () (compiler-cap-bitset-create 0))))
        (cf-assert-true! "reject-neg-bs-tok" (cf-rejects-error? (lambda () (compiler-cap-bitset-allow! 'bs -1))))))

    (with-compiler-metal-eval-capability %shared-metal
      (lambda ()
        (cf-assert-true! "op-metal-avail" (compiler-cap-metal-available))
        (cf-assert-eq! "op-metal-reset" (compiler-cap-metal-eval-reset-worker!) 'reset)
        (cf-assert-true! "op-metal-healthy" (compiler-cap-metal-eval-is-healthy))
        (cf-assert-eq! "op-metal-comp-us" (compiler-cap-metal-eval-last-compile-us) 12.5)
        (cf-assert-eq! "op-metal-base-us" (compiler-cap-metal-eval-last-baseline-us) 40.0)
        (cf-assert-eq! "op-metal-cand-us" (compiler-cap-metal-eval-last-candidate-us) 20.0)
        (cf-assert-eq! "op-metal-eval" (compiler-cap-metal-eval-candidate-0ulp! 'rmsnorm "kernel" "fn_k" 64 1) '(rmsnorm "fn_k" 64 1))
        (cf-assert-true! "reject-empty-msl" (cf-rejects-error? (lambda () (compiler-cap-metal-eval-candidate-0ulp! 'rmsnorm "" "fn_k" 64 1))))
        (cf-assert-true! "reject-zero-dim" (cf-rejects-error? (lambda () (compiler-cap-metal-eval-candidate-0ulp! 'rmsnorm "k" "fn_k" 0 1))))))

    (with-compiler-continuation-capability %shared-cont
      (lambda ()
        (cf-assert-eq! "op-cont-reset" (compiler-cap-reset 42) 42)
        (cf-assert-eq! "op-cont-bt" (compiler-cap-backtrack! 'mismatch) '(backtrack mismatch))
        (cf-assert-true! "op-cont-bt-pred" (compiler-cap-backtrack-effect? '(backtrack mismatch)))
        (cf-assert-false! "op-cont-bt-pred-f" (compiler-cap-backtrack-effect? 'other))))

    (with-compiler-recurrent-kv-capability %shared-rkv
      (lambda ()
        (cf-assert-true! "op-rkv-pool-pred" (compiler-cap-kv-pool? '(kv-pool 1)))
        (cf-assert-true! "op-rkv-handle-type" (element? CompilerKvPoolHandleType '(kv-pool 1)))
        (cf-assert-false! "op-rkv-handle-rej" (element? CompilerKvPoolHandleType 'not-pool))
        (cf-assert-eq! "op-rkv-init" (compiler-cap-make-initial-paged-state '(kv-pool 1)) '(state (kv-pool 1) ()))
        (cf-assert-eq! "op-rkv-fork" (compiler-cap-state-fork 's) '(forked s))
        (cf-assert-eq! "op-rkv-append" (compiler-cap-state-append-token 's 9) '(appended s 9))
        (cf-assert-eq! "op-rkv-append-str" (compiler-cap-state-append-token 's "SELECT") '(appended s "SELECT"))
        (cf-assert-eq! "op-rkv-reclaim" (compiler-cap-state-reclaim! 's) 'reclaimed)
        (cf-assert-eq! "op-rkv-tokens" (compiler-cap-state-tokens 's) '(1 2 3))
        (cf-assert-eq! "op-rkv-stats" (compiler-cap-kv-pool-stats '(kv-pool 1)) '(live . 1))
        (cf-assert-true! "reject-neg-append-tok" (cf-rejects-error? (lambda () (compiler-cap-state-append-token 's -1))))
        (cf-assert-true! "reject-empty-append-str" (cf-rejects-error? (lambda () (compiler-cap-state-append-token 's "")))))))

  worker-setup:
  (lambda ()
    (for-each force-object (list %shared-batch %shared-bitset %shared-metal %shared-cont %shared-rkv))
    #t)

  worker-step!:
  (lambda (_ctx _w i)
    (with-compiler-batch-exec-capability %shared-batch
      (lambda ()
        (with-compiler-bitset-capability %shared-bitset
          (lambda ()
            (with-compiler-recurrent-kv-capability %shared-rkv
              (lambda ()
                (cf-assert-eq! "conc-push" (compiler-cap-batch-push-unmasked! 'b 's i 3) (fx+ i 3))
                (cf-assert-eq! "conc-allow" (compiler-cap-bitset-allow! 'bs i) i)
                (cf-assert-true! "conc-pool" (compiler-cap-kv-pool? '(kv-pool 1))))))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sl  (cf-jint (cf-jref final-st "registeredSlices")))
          (sc  (cf-jint (cf-jref final-st "scopedDepth")))
          (ops (cf-jint (cf-jref final-st "dispatchedOps")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< sl 0) (fx< sc 0) (fx< ops 0))
        (cf-assert-true! "attack-forged-nonproc-blocked"
          (cf-rejects-error? (lambda () (make-compiler-bitset-capability 'evil 123 values values))))
        (cf-assert-true! "attack-cross-slice-reg-blocked"
          (cf-rejects-error? (lambda () (register-compiler-batch-exec-capability! %shared-bitset))))
        (with-compiler-batch-exec-capability %shared-batch
          (lambda ()
            (cf-assert-true! "attack-neg-arg-blocked"
              (cf-rejects-error? (lambda () (compiler-cap-batch-push-unmasked! 'b 's -5 -1))))))))))

(def (main . args)
  (conformance-funflow-main! CompilerExecCapabilityContractSpec. args))
