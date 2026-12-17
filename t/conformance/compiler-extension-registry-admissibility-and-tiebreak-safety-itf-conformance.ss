;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/extension-registry/objects.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-capability
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/compiler/extension-registry/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ExtensionRegistryAdmissibilitySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-extension-registry-admissibility-and-tiebreak-safety"
  source-path:          "compiler/extension-registry/objects.ss"
  boundary-probe-id:    "compiler-extension-registry-admissibility-and-tiebreak-safety:bounds"
  concurrency-probe-id: "compiler-extension-registry-admissibility-and-tiebreak-safety:p8-storm"
  attack-probe-id:      "compiler-extension-registry-admissibility-and-tiebreak-safety:attack:dup-id-or-unverified"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bs   (cf-jint (cf-jref st "batchSize")))
           (dev  (cf-jint (cf-jref st "deviceCode")))
           (det? (cf-jbool (cf-jref st "deterministicMode")))
           (tier (cf-jint (cf-jref st "kvTier")))
           (sel  (cf-jint (cf-jref st "selectedExtId")))
           (cnt  (cf-jint (cf-jref st "admittedCount")))
           (reg  (make-regime-context 'replay-regime bs dev det? tier 4096)))
      (cf-assert-true! "replay-regime-valid" (regime-context-valid? reg))
      (let-values (((best admitted _rejected) (admit-and-select (default-kernel-manifests) reg)))
        (cf-assert-true! "replay-best-exists" (extension-manifest? best))
        (cf-assert-eq! "replay-best-id" (extension-manifest-ext-id best) sel)
        (cf-assert-eq! "replay-admitted-count" (length admitted) cnt))))

  boundary-check!:
  (lambda ()
    ;; 1. Default manifests all valid and distinct
    (let ((ms (default-kernel-manifests)))
      (cf-assert-eq! "default-count" (length ms) 5)
      (for-each (lambda (m) (cf-assert-true! "default-valid" (extension-manifest-valid? m))) ms))

    ;; 2. Exact batch & KV tier boundary transitions on default manifests
    (let* ((r-b1   (make-regime-context 'b1 1 +dev-amx+ #f 0 128))
           (r-b3   (make-regime-context 'b3 3 +dev-amx+ #f 0 128))
           (r-b4   (make-regime-context 'b4 4 +dev-amx+ #f 0 128))
           (r-b128 (make-regime-context 'b128 128 +dev-amx+ #f 1 128))
           (r-b129 (make-regime-context 'b129 129 +dev-amx+ #f 0 128))
           (r-t1   (make-regime-context 't1 2 +dev-amx+ #f 1 128))
           (r-t2   (make-regime-context 't2 2 +dev-amx+ #f 2 128))
           (r-det  (make-regime-context 'det 16 +dev-amx+ #t 1 128))
           (r-cuda (make-regime-context 'cuda 16 +dev-cuda+ #t 2 128)))
      (cf-assert-eq! "sel-b1" (car (select-admissible-kernel r-b1)) 'ext.gemv.low-latency-single)
      (cf-assert-eq! "sel-b3" (car (select-admissible-kernel r-b3)) 'ext.gemv.low-latency-single)
      (cf-assert-eq! "sel-b4" (car (select-admissible-kernel r-b4)) 'ext.gemm.amx-coalesced)
      (cf-assert-eq! "sel-b128" (car (select-admissible-kernel r-b128)) 'ext.gemm.amx-coalesced)
      (cf-assert-eq! "sel-b129-none" (car (select-admissible-kernel r-b129)) 'none)
      (cf-assert-eq! "sel-t1-skips-gemv" (car (select-admissible-kernel r-t1)) 'ext.gemm.deterministic-fixed-tile)
      (cf-assert-eq! "sel-t2-none" (car (select-admissible-kernel r-t2)) 'none)
      (cf-assert-eq! "sel-det-0ulp" (car (select-admissible-kernel r-det)) 'ext.gemm.deterministic-fixed-tile)
      (cf-assert-eq! "sel-cuda-exact" (car (select-admissible-kernel r-cuda)) 'ext.gemm.cuda-sm90-flash)
      ;; Unverified candidate (id=5) is always rejected even though cost=99 < 161
      (cf-assert-true! "unverified-rejected"
        (and (memq 'ext.gemm.unverified-experimental (cdr (select-admissible-kernel r-b4))) #t)))

    ;; 3. Order-independent deterministic tie-breaking by ascending ext-id
    (let* ((m-hi (make-extension-manifest 20 'ext.tie.hi 'kont.ir.linear 1 64 +dev-amx+ #t 1 200 #t))
           (m-lo (make-extension-manifest 10 'ext.tie.lo 'kont.ir.linear 1 64 +dev-amx+ #t 1 200 #t))
           (reg  (make-regime-context 'tie 8 +dev-amx+ #t 1 128)))
      (let-values (((b1 _a1 _r1) (admit-and-select (list m-hi m-lo) reg))
                   ((b2 _a2 _r2) (admit-and-select (list m-lo m-hi) reg)))
        (cf-assert-eq! "tie-order-1" (extension-manifest-ext-id b1) 10)
        (cf-assert-eq! "tie-order-2" (extension-manifest-ext-id b2) 10)))

    ;; 4. Duplicate ext-id collision & domain boundary rejections
    (let ((reg (make-regime-context 'ok 4 +dev-amx+ #f 0 128))
          (m1  (make-extension-manifest 7 'ext.good 'kont.ir.linear 1 16 +dev-amx+ #t 1 100 #t))
          (m2  (make-extension-manifest 7 'ext.evil 'kont.ir.linear 1 16 +dev-amx+ #f 0 50 #f)))
      (cf-assert-rejects! "dup-ext-id-rejected" (lambda () (admit-and-select (list m1 m2) reg)))
      (cf-assert-false! "manifest-id-zero"
        (extension-manifest-valid? (make-extension-manifest 0 'a 'd 1 4 +dev-amx+ #t 0 10 #t)))
      (cf-assert-false! "manifest-min-gt-max"
        (extension-manifest-valid? (make-extension-manifest 1 'a 'd 8 4 +dev-amx+ #t 0 10 #t)))
      (cf-assert-false! "manifest-bad-dev"
        (extension-manifest-valid? (make-extension-manifest 1 'a 'd 1 4 4 #t 0 10 #t)))
      (cf-assert-false! "manifest-neg-tier"
        (extension-manifest-valid? (make-extension-manifest 1 'a 'd 1 4 +dev-amx+ #t -1 10 #t)))
      (cf-assert-false! "manifest-zero-cost"
        (extension-manifest-valid? (make-extension-manifest 1 'a 'd 1 4 +dev-amx+ #t 0 0 #t)))
      (cf-assert-false! "regime-zero-batch"
        (regime-context-valid? (make-regime-context 'z 0 +dev-amx+ #f 0 128)))
      (cf-assert-false! "regime-bad-dev"
        (regime-context-valid? (make-regime-context 'd 4 0 #f 0 128)))
      (cf-assert-false! "regime-neg-tier"
        (regime-context-valid? (make-regime-context 't 4 +dev-amx+ #f -1 128)))
      (cf-assert-false! "regime-zero-vocab"
        (regime-context-valid? (make-regime-context 'v 4 +dev-amx+ #f 0 0)))
      (cf-assert-rejects! "admit-rejects-bad-regime"
        (lambda () (admit-and-select (list m1) (make-regime-context 'z 0 +dev-amx+ #f 0 128))))
      (cf-assert-rejects! "admit-rejects-bad-manifest"
        (lambda () (admit-and-select (list (make-extension-manifest 0 'a 'd 1 4 +dev-amx+ #t 0 10 #t)) reg))))

    ;; 5. Pure-Scheme hermetic closed-loop verification of reverse-order cleanup & zero leaks
    (let* ((live-seqs (make-atomic-fxbox 0))
           (live-bits (make-atomic-fxbox 0))
           (nop (lambda _args 0))
           (eng-cap (make-substrate-engine-capability
                      'hermetic-eng
                      (lambda (_b) 1)
                      (lambda _args 'm-handle)
                      (lambda (_m) (void))
                      (lambda (_m) 4096)
                      (lambda _args 'd-ctx)
                      (lambda (_c) (void))
                      (lambda _args 1)))
           (arena-cap (make-substrate-arena-capability
                        'hermetic-arena
                        (lambda (x) (eq? x 'a-handle))
                        (lambda (x) (eq? x 's-handle))
                        (lambda (_cap _bytes) 'a-handle)
                        (lambda (_a) (void))
                        nop nop nop nop nop nop nop
                        (lambda (_a) (atomic-fxbox-ref live-seqs (memory-order acquire)))
                        nop nop nop
                        (lambda (_a _max)
                          (atomic-fxbox-fetch-add! live-seqs 1 (memory-order relaxed))
                          's-handle)
                        (lambda (_s)
                          (atomic-fxbox-fetch-add! live-seqs 1 (memory-order relaxed))
                          's-handle)
                        nop
                        (lambda (_s)
                          (atomic-fxbox-fetch-add! live-seqs -1 (memory-order relaxed))
                          (void))
                        nop nop nop))
           (batch-cap (make-compiler-batch-exec-capability
                        'hermetic-batch
                        (lambda (_m _b _s) 'b-handle)
                        (lambda (_bc) (void))
                        (lambda (_bc) (void))
                        (lambda (_bc _sq _p _tok) (void))
                        (lambda (_bc _sq _p _tok _mk) (void))
                        (lambda (_m _bc _det) (void))
                        (lambda (_bc b) (fx+ 4 (fx* (fxmodulo b 8) 6)))))
           (bit-cap (make-compiler-bitset-capability
                      'hermetic-bitset
                      (lambda (_v)
                        (atomic-fxbox-fetch-add! live-bits 1 (memory-order relaxed))
                        'bs-handle)
                      (lambda (_bs _tok) (void))
                      (lambda (_bs)
                        (atomic-fxbox-fetch-add! live-bits -1 (memory-order relaxed))
                        (void)))))
      (let ((rep (with-substrate-engine-capability eng-cap
                   (lambda ()
                     (with-substrate-arena-capability arena-cap
                       (lambda ()
                         (with-compiler-batch-exec-capability batch-cap
                           (lambda ()
                             (with-compiler-bitset-capability bit-cap
                               (lambda () (run-compiler-to-c11-closed-loop)))))))))))
        (cf-assert-eq! "closed-loop-regimes" (closed-loop-report-regimes-verified rep) 3)
        (cf-assert-true! "closed-loop-zero-leak" (closed-loop-report-zero-leak? rep))
        (cf-assert-eq! "closed-loop-live-seqs-zero" (atomic-fxbox-ref live-seqs (memory-order acquire)) 0)
        (cf-assert-eq! "closed-loop-live-bits-zero" (atomic-fxbox-ref live-bits (memory-order acquire)) 0))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((det? (fx= (fxmodulo (fx+ tid iter) 2) 0))
           (bs   (if (fx= (fxmodulo iter 3) 0) 2 16))
           (reg  (make-regime-context 'conc bs +dev-amx+ det? 0 128))
           (res  (select-admissible-kernel reg))
           (expected (cond (det? 'ext.gemm.deterministic-fixed-tile)
                           ((fx<= bs 3) 'ext.gemv.low-latency-single)
                           (else 'ext.gemm.amx-coalesced))))
      (cf-assert-eq! "worker-selection" (car res) expected)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bs   (cf-jint (cf-jref final-st "batchSize")))
          (dev  (cf-jint (cf-jref final-st "deviceCode")))
          (tier (cf-jint (cf-jref final-st "kvTier"))))
      (cf-assert-false! "attack-bad-regime"
        (regime-context-valid? (make-regime-context 'atk bs dev #t tier 128)))
      (cf-assert-rejects! "attack-admit-bad-regime"
        (lambda () (admit-and-select (default-kernel-manifests)
                                     (make-regime-context 'atk bs dev #t tier 128))))
      ;; Also verify duplicate ext-id privilege escalation attack fails closed
      (let ((good (make-extension-manifest 5 'ext.good 'kont.ir.linear 1 16 +dev-amx+ #t 1 500 #t))
            (evil (make-extension-manifest 5 'ext.evil 'kont.ir.linear 1 16 +dev-amx+ #f 0 10 #f))
            (ok-r (make-regime-context 'ok 8 +dev-amx+ #t 0 128)))
        (cf-assert-rejects! "attack-dup-id-escalation"
          (lambda () (admit-and-select (list good evil) ok-r)))))))

(def (main . args)
  (conformance-funflow-main! ExtensionRegistryAdmissibilitySpec. args))
