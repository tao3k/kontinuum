;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF conformance, attack-replay, boundary, and 8-thread SMP
;;; concurrency oracle for `std/contracts/gpu-tape-capability.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/std/contracts/gpu-tape-capability)

(include "itf-harness.ss")

(def (itf-not-unsafe st)
  (let ((u (jref st "unsafeObserved")))
    (when (eq? u #t)
      (error "ITF unsafeObserved=true"))))

(def (itf-assert-true label v)
  (unless v (error (string-append "assertion failed: " label))))

(def (itf-assert-false label v)
  (when v (error (string-append "assertion failed (expected #f): " label))))

(def (itf-assert-eq label a b)
  (unless (equal? a b)
    (error (string-append "assertion failed: " label) a b)))

(def (itf-rejects-error? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (make-mock-cap id next-id-box freed-count-box)
  (make-gpu-crucible-capability
    id
    (lambda () 1)
    (lambda (_src _fn) 7)
    (lambda (_bytes) (atomic-fxbox-fetch-add! next-id-box 1 (memory-order acquire-release)))
    (lambda (_bid) (atomic-fxbox-fetch-add! freed-count-box 1 (memory-order acquire-release)) 0)
    (lambda (_bid _off _vec _len _isw) 0)
    (lambda (_ops n-ops iters) (fx* n-ops (fx* iters 100)))))

(def (check-boundary-guards!)
  ;; 1. Unregistered fail-closed sentinel codes
  (unregister-gpu-crucible-capability!)
  (itf-assert-eq "unreg-healthy" (gpu-cap-is-healthy) 0)
  (itf-assert-false "unreg-healthy?" (gpu-cap-healthy?))
  (itf-assert-eq "unreg-pso" (gpu-cap-compile-pso! "kernel void f(){}" "f") -2)
  (itf-assert-eq "unreg-alloc" (gpu-cap-buf-alloc! 64) -1)
  (itf-assert-eq "unreg-free" (gpu-cap-buf-free! 1) -1)
  (itf-assert-eq "unreg-xfer" (gpu-cap-buf-xfer! 1 0 (make-u8vector 4 0) 4 1) -1)
  (itf-assert-eq "unreg-disp" (gpu-cap-cb-dispatch-batch! (make-u32vector 32 0) 1 1) 0)

  ;; 2. Constructor validation: empty id, 'unregistered sentinel id, non-proc handlers
  (let ((ok-fn (lambda _ 0)))
    (itf-assert-true "empty-id-reject"
      (itf-rejects-error? (lambda () (make-gpu-crucible-capability (string->symbol "") ok-fn ok-fn ok-fn ok-fn ok-fn ok-fn))))
    (itf-assert-true "unreg-id-reject"
      (itf-rejects-error? (lambda () (make-gpu-crucible-capability 'unregistered ok-fn ok-fn ok-fn ok-fn ok-fn ok-fn))))
    (itf-assert-true "non-proc-reject"
      (itf-rejects-error? (lambda () (make-gpu-crucible-capability 'bad-cap 'not-proc ok-fn ok-fn ok-fn ok-fn ok-fn))))
    (itf-assert-true "non-proc-scope-thunk"
      (itf-rejects-error? (lambda () (with-gpu-cap-buf-scope 'not-a-thunk)))))

  ;; 3. Registered capability, RAII scope dedup (no double-free!), unwind on exception, and bounds
  (let* ((nid (make-atomic-fxbox 10))
         (freed (make-atomic-fxbox 0))
         (cap (make-mock-cap 'itf-mock-gpu nid freed)))
    (itf-assert-true "cap-pred" (gpu-crucible-capability? cap))
    (itf-assert-eq "cap-id" (gpu-crucible-capability-id cap) 'itf-mock-gpu)
    (register-gpu-crucible-capability! cap)
    (itf-assert-true "active-cap" (gpu-crucible-capability? (active-gpu-crucible-capability)))
    (itf-assert-eq "reg-healthy" (gpu-cap-is-healthy) 1)
    (itf-assert-true "reg-healthy?" (gpu-cap-healthy?))
    (itf-assert-eq "reg-pso-ok" (gpu-cap-compile-pso! "kernel void k(){}" "k") 7)
    ;; Empty MSL src / fn-name fail closed to -2
    (itf-assert-eq "pso-empty-src" (gpu-cap-compile-pso! "" "k") -2)
    (itf-assert-eq "pso-empty-fn" (gpu-cap-compile-pso! "kernel void k(){}" "") -2)
    ;; Invalid alloc/free fail closed to -1
    (itf-assert-eq "alloc-0" (gpu-cap-buf-alloc! 0) -1)
    (itf-assert-eq "alloc-neg" (gpu-cap-buf-alloc! -64) -1)
    (itf-assert-eq "free-neg" (gpu-cap-buf-free! -1) -1)
    ;; Xfer bounds: valid read (0) & write (1), reject neg buf-id, neg off, <=0 len, bad is-write
    (let ((v (make-u8vector 16 0)))
      (itf-assert-eq "xfer-write-ok" (gpu-cap-buf-xfer! 1 0 v 16 1) 0)
      (itf-assert-eq "xfer-read-ok" (gpu-cap-buf-xfer! 1 0 v 16 0) 0)
      (itf-assert-eq "xfer-neg-bid" (gpu-cap-buf-xfer! -1 0 v 16 1) -1)
      (itf-assert-eq "xfer-neg-off" (gpu-cap-buf-xfer! 1 -4 v 16 1) -1)
      (itf-assert-eq "xfer-zero-len" (gpu-cap-buf-xfer! 1 0 v 0 1) -1)
      (itf-assert-eq "xfer-bad-mode" (gpu-cap-buf-xfer! 1 0 v 16 2) -1))
    ;; Dispatch batch bounds: valid 1 & 2 ops, reject <=0 n-ops, <=0 iters, short ops-u32
    (let ((ops64 (make-u32vector 64 0))
          (ops31 (make-u32vector 31 0)))
      (itf-assert-eq "disp-ok" (gpu-cap-cb-dispatch-batch! ops64 2 3) 600)
      (itf-assert-eq "disp-0ops" (gpu-cap-cb-dispatch-batch! ops64 0 1) 0)
      (itf-assert-eq "disp-0iters" (gpu-cap-cb-dispatch-batch! ops64 1 0) 0)
      (itf-assert-eq "disp-short-vec" (gpu-cap-cb-dispatch-batch! ops31 1 1) 0)
      (itf-assert-eq "disp-short-2ops" (gpu-cap-cb-dispatch-batch! (make-u32vector 40 0) 2 1) 0))
    ;; RAII scope dedup & unwind on both normal return and exception
    (atomic-fxbox-set! freed 0 (memory-order release))
    (with-gpu-cap-buf-scope
      (lambda ()
        (let* ((sc (current-gpu-cap-buf-scope))
               (b1 (gpu-cap-buf-alloc! 128))
               (b2 (gpu-cap-buf-alloc! 256)))
          ;; Duplicate track of b1 and negative track must NOT create duplicate frees!
          (gpu-cap-scope-track! sc b1)
          (gpu-cap-scope-track! sc -5)
          (itf-assert-eq "scope-live-2" (gpu-cap-scope-live-count sc) 2)
          (itf-assert-true "b1-b2-distinct" (not (fx= b1 b2))))))
    (itf-assert-eq "scope-freed-exact-2" (atomic-fxbox-ref freed (memory-order acquire)) 2)
    ;; Exception unwind also frees exact allocated buffers
    (atomic-fxbox-set! freed 0 (memory-order release))
    (itf-assert-true "scope-exn-unwind"
      (itf-rejects-error?
        (lambda ()
          (with-gpu-cap-buf-scope
            (lambda ()
              (gpu-cap-buf-alloc! 64)
              (error "boom-in-scope"))))))
    (itf-assert-eq "scope-exn-freed-1" (atomic-fxbox-ref freed (memory-order acquire)) 1)
    (unregister-gpu-crucible-capability!))

  (emit-refute-probe! "boundary"
    "gpu-crucible-capability-and-raii-scope-safety:sentinel-id-dedup-raii-xfer-and-dispatch-bounds"))

(def (check-concurrency-storm!)
  (let* ((nid (make-atomic-fxbox 100))
         (freed (make-atomic-fxbox 0))
         (cap (make-mock-cap 'mt-mock-gpu nid freed))
         (ops32 (make-u32vector 32 0))
         (buf (make-u8vector 16 0)))
    (with-gpu-crucible-capability cap
      (lambda ()
        (let ((threads
               (let lp ((tid 0) (acc '()))
                 (if (fx>= tid 8)
                   acc
                   (let ((t (spawn
                              (lambda ()
                                (with-gpu-crucible-capability cap
                                  (lambda ()
                                    (let iter ((k 0))
                                      (when (fx< k 10)
                                        (with-gpu-cap-buf-scope
                                          (lambda ()
                                            (let* ((sc (current-gpu-cap-buf-scope))
                                                   (b1 (gpu-cap-buf-alloc! 64))
                                                   (b2 (gpu-cap-buf-alloc! 64)))
                                              ;; Duplicate track under concurrency
                                              (gpu-cap-scope-track! sc b1)
                                              (unless (and (fx>= b1 0) (fx>= b2 0)
                                                           (fx= (gpu-cap-scope-live-count sc) 2)
                                                           (fx= (gpu-cap-buf-xfer! b1 0 buf 16 1) 0)
                                                           (= (gpu-cap-cb-dispatch-batch! ops32 1 2) 200))
                                                (error "concurrent gpu-cap invariant failed" tid k)))))
                                        (iter (fx+ k 1))))))))))
                     (lp (fx+ tid 1) (cons t acc)))))))
          (for-each thread-join! threads))))
    (itf-assert-eq "mt-total-freed" (atomic-fxbox-ref freed (memory-order acquire)) 160))
  (emit-refute-probe! "concurrency"
    "gpu-crucible-capability-and-raii-scope-safety:concurrent-8thread-raii-scope-and-capability-storm"))

(def (replay-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jref doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true "trace-nonempty" (pair? states))
        (let* ((nid (make-atomic-fxbox 1))
               (freed (make-atomic-fxbox 0))
               (cap (make-mock-cap 'trace-mock-gpu nid freed)))
          (with-gpu-crucible-capability cap
            (lambda ()
              (for-each
                (lambda (st)
                  (itf-not-unsafe st)
                  (let ((mode (jint (jref st "lastXferMode")))
                        (nops (jint (jref st "lastDispatchOps")))
                        (live (jint (jref st "liveBufs")))
                        (fr   (jint (jref st "freedBufs")))
                        (tot  (jint (jref st "totalTracked"))))
                    (itf-assert-eq "trace-total-conservation" tot (fx+ live fr))
                    (itf-assert-eq "trace-xfer-valid" (gpu-cap-buf-xfer! 1 0 (make-u8vector 8 0) 8 mode) 0)
                    (when (fx> nops 0)
                      (itf-assert-true "trace-disp-pos"
                        (> (gpu-cap-cb-dispatch-batch! (make-u32vector (fx* nops 32) 0) nops 1) 0)))))
                states))))))))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state")))
    (itf-assert-true "attack-final-unsafe" (eq? (jref final-st "unsafeObserved") #t))
    (let* ((nid (make-atomic-fxbox 1))
           (freed (make-atomic-fxbox 0))
           (cap (make-mock-cap 'attack-mock-gpu nid freed)))
      (with-gpu-crucible-capability cap
        (lambda ()
          (with-gpu-cap-buf-scope
            (lambda ()
              (let* ((sc (current-gpu-cap-buf-scope))
                     (b1 (gpu-cap-buf-alloc! 64)))
                (gpu-cap-scope-track! sc b1))))
          (itf-assert-eq "attack-double-free-blocked" (atomic-fxbox-ref freed (memory-order acquire)) 1)
          (itf-assert-eq "attack-bad-xfer-blocked" (gpu-cap-buf-xfer! 1 0 (make-u8vector 8 0) 8 9) -1)
          (itf-assert-eq "attack-short-disp-blocked" (gpu-cap-cb-dispatch-batch! (make-u32vector 16 0) 1 1) 0))))
    (emit-refute-probe! "backward-refute"
      "gpu-crucible-capability-and-raii-scope-safety:attack:duplicate-scope-double-free-oob-xfer-or-short-dispatch-bypass")
    (displayln "[ATTACK-REJECTED] gpu-crucible-capability-and-raii-scope-safety")
    (exit 1)))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
     (for-each replay-trace! (cdr args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK gpu-crucible-capability-and-raii-scope-safety"))
    ((pair? args)
     (replay-trace! (car args))
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK gpu-crucible-capability-and-raii-scope-safety"))
    (else
     (check-boundary-guards!)
     (check-concurrency-storm!)
     (displayln "CONFORMANCE-OK gpu-crucible-capability-and-raii-scope-safety"))))
