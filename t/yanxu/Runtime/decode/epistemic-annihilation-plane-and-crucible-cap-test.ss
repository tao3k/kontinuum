;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closure Tests for Audit Items A1 & A5:
;;;   - A1: Tier-1 blind GPU crucible capability fail-closed behavior when
;;;         unregistered, scoped `unwind-protect` RAII zero-leak buffer
;;;         reclamation across normal return & exception unwind, and live
;;;         Metal `mtl-cap-buf-alloc!` + `mtl-cap-buf-free!` slot recycling.
;;;   - A5: `DecodeEngine` `(decode +epistemic-annihilation-plane)` feature
;;;         mounting, sealed `DecodeEngineScopeType` bijection, opt-in policy
;;;         defaults (`#f`), reachability of all 5 runtime decode sub-engines,
;;;         and baseline `0-ULP` lossless decode parity isolation.

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/gpu-tape-capability
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-annihilation-plane/types eap-ty.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-annihilation-plane/interface eap-feat.))

(export epistemic-annihilation-plane-and-crucible-cap-test)

(def epistemic-annihilation-plane-and-crucible-cap-test
  (test-suite "A1 Blind GPU Crucible Capability RAII & A5 DecodeEngine Feature Mount"

    (test-case "A1: unregistered capability fails closed and live provider restores cleanly"
      (let ((saved (active-gpu-crucible-capability)))
        (check (gpu-crucible-capability? saved) => #t)
        (check (gpu-crucible-capability-id saved) => 'apple-metal-blind-tape)
        (unwind-protect
          (begin
            (unregister-gpu-crucible-capability!)
            (check (active-gpu-crucible-capability) => #f)
            (check (gpu-cap-is-healthy) => 0)
            (check (gpu-cap-healthy?) => #f)
            (check (gpu-cap-compile-pso! "kernel void f(){}" "f") => -2)
            (check (gpu-cap-buf-alloc! 256) => -1)
            (check (gpu-cap-buf-free! 0) => -1)
            (check (gpu-cap-buf-xfer! 0 0 (make-u8vector 4 0) 4 1) => -1)
            (check (gpu-cap-cb-dispatch-batch! (make-u32vector 32 0) 1 1) => 0))
          (register-gpu-crucible-capability! saved))
        (check (gpu-crucible-capability? (active-gpu-crucible-capability)) => #t)))

    (test-case "A1: with-gpu-cap-buf-scope reclaims all buffers on both normal exit and exception unwind"
      (let* ((live  (make-hash-table-eq))
             (next  (box 10))
             (frees (box 0))
             (mock  (make-gpu-crucible-capability
                      'mock-raii-cap
                      (lambda () 1)
                      (lambda (_src _fn) 1)
                      (lambda (nbytes)
                        (if (<= nbytes 0) -1
                          (let ((id (unbox next)))
                            (set-box! next (+ id 1))
                            (hash-put! live id nbytes)
                            id)))
                      (lambda (bid)
                        (if (hash-key? live bid)
                          (begin
                            (hash-remove! live bid)
                            (set-box! frees (+ (unbox frees) 1))
                            0)
                          -1))
                      (lambda (_bid _off _v _n _w) 1)
                      (lambda (_ops _n _it) 1000))))
        (with-gpu-crucible-capability mock
          (lambda ()
            ;; Normal exit frees all 3 buffers in LIFO order
            (let ((res (with-gpu-cap-buf-scope
                         (lambda ()
                           (let ((b0 (gpu-cap-buf-alloc! 64))
                                 (b1 (gpu-cap-buf-alloc! 128))
                                 (b2 (gpu-cap-buf-alloc! 256)))
                             (check (hash-length live) => 3)
                             (list b0 b1 b2))))))
              (check (length res) => 3)
              (check (hash-length live) => 0)
              (check (unbox frees) => 3)
              ;; Double-free returns -1 (idempotent fail-closed)
              (check (gpu-cap-buf-free! (car res)) => -1))
            ;; Exception unwind MUST also reclaim all allocated buffers (0 leaks)
            (let ((caught? #f))
              (with-catch
                (lambda (_e) (set! caught? #t))
                (lambda ()
                  (with-gpu-cap-buf-scope
                    (lambda ()
                      (gpu-cap-buf-alloc! 512)
                      (gpu-cap-buf-alloc! 1024)
                      (check (hash-length live) => 2)
                      (error "simulated crucible failure")))))
              (check caught? => #t)
              (check (hash-length live) => 0)
              (check (unbox frees) => 5))))))

    (test-case "A1: live Metal mtl-cap-buf-alloc! + mtl-cap-buf-free! recycles buffer slots with 0 leak"
      (when (gpu-cap-healthy?)
        (let ((ids
               (with-gpu-cap-buf-scope
                 (lambda ()
                   (let ((b0 (gpu-cap-buf-alloc! 4096))
                         (b1 (gpu-cap-buf-alloc! 4096)))
                     (check (>= b0 0) => #t)
                     (check (>= b1 0) => #t)
                     (list b0 b1))))))
          ;; After scope exit, both slots were reclaimed -> double-free returns -1
          (check (gpu-cap-buf-free! (car ids)) => -1)
          (check (gpu-cap-buf-free! (cadr ids)) => -1)
          ;; Subsequent allocation reuses one of the freed slots cleanly
          (with-gpu-cap-buf-scope
            (lambda ()
              (let ((b2 (gpu-cap-buf-alloc! 4096)))
                (check (>= b2 0) => #t)
                (check (<= b2 (max (car ids) (cadr ids))) => #t)))))))

    (test-case "A5: DecodeEngine mounts epistemic-annihilation-plane with opt-in defaults and 0-ULP baseline parity"
      (let ((dec-feats (.@ DecodeEngine features)))
        (check (and (memq 'execution-residency dec-feats) #t) => #t)
        (check (and (memq 'device-slab dec-feats) #t) => #t)
        (check (and (memq 'epistemic-annihilation-plane dec-feats) #t) => #t)
        (let* ((scope ((.@ eap-feat.Feature refine) (.o)))
               (eap   (.@ scope epistemic-annihilation-plane))
               (pol   (.@ eap policy-base)))
          (check (element? eap-ty.EpistemicAnnihilationPlaneFeatureContract scope) => #t)
          (check (.@ eap feature) => 'epistemic-annihilation-plane)
          ;; All opt-in flags default to #f (Theorem 55 baseline isolation)
          (check (.@ pol super32-annihilation-enabled?) => #f)
          (check (.@ pol chunked-cps-ffn-enabled?) => #f)
          (check (.@ pol mimo-coalescer-enabled?) => #f)
          (check (.@ pol canonical-quotient-enabled?) => #f)
          (check (.@ pol epistemic-trace-jit-enabled?) => #f)
          ;; All 5 runtime decode sub-engines reachable through DecodeEngine feature
          (check (procedure? (.@ eap cps-sram-bytes)) => #t)
          (check ((.@ eap cps-sram-bytes) 2560 1024) => 24608)
          (check (procedure? (.@ eap super32-bank-create!)) => #t)
          (check (procedure? (.@ eap mimo-run-continuous-queue!)) => #t)
          (check (procedure? (.@ eap make-bpe-quotient-session)) => #t)
          (check (procedure? (.@ eap create-trace-jit)) => #t)
          ;; Baseline lossless decode parity remains exact 0-ULP
          (let ((tel (run-decode-lossless-parity-check "entropy-cascaded" 24)))
            (check (decode-telemetry-lossless? tel) => #t)
            (check (decode-telemetry-tokens-emitted tel) => 24)))))))
