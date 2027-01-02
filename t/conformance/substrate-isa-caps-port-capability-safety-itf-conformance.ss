;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/substrate-isa-caps-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 make-host-os-telemetry-capability
                 with-host-os-telemetry-capability)
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability)

(include "conformance-funflow-runner.ss")

(.def (SubstrateIsaCapsPortSpec. @ ConformanceFunflowSpec.)
  target-name:          "substrate-isa-caps-port-capability-safety"
  source-path:          "std/contracts/substrate-isa-caps-port-capability.ss"
  boundary-probe-id:    "substrate-isa-caps-port-capability-safety:signed-manifest-32bit-isa-zero-policy-and-cap-bounds"
  concurrency-probe-id: "substrate-isa-caps-port-capability-safety:concurrent-8thread-hermetic-isa-cache-and-verify-storm"
  attack-probe-id:      "substrate-isa-caps-port-capability-safety:attack:isa-truncation-forged-manifest-or-nonzero-policy-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((rm (cf-jint (cf-jref st "roleMask")))
           (pb (cf-jint (cf-jref st "policyBits")))
           (im (cf-jint (cf-jref st "isaMask")))
           (pt (cf-jint (cf-jref st "poolThreads")))
           (kb (cf-jint (cf-jref st "kTileBlks")))
           (port (make-hermetic-substrate-isa-caps-port
                   'trace-isa-port
                   isa-mask: im
                   pool-threads: pt
                   k-tile-blks: kb
                   role-mask: rm
                   policy-bits: pb)))
      (cf-assert-true! "trace-role-ok" (substrate-role-admissible? rm pb))
      (with-substrate-isa-caps-port-capability port
        (lambda ()
          (let ((c1 (query-substrate-caps))
                (c2 (active-substrate-caps)))
            (cf-assert-true! "trace-caps-valid" (substrate-caps-valid? c1))
            (cf-assert-eq! "trace-digest-eq" (substrate-caps-digest c1) (substrate-caps-digest c2))
            (cf-assert-eq! "trace-threads" (substrate-caps-pool-threads c2) pt)
            (cf-assert-eq! "trace-sdot" (substrate-has-sdot?) (fx= (fxand im +cap-arm-sdot+) +cap-arm-sdot+)))))))

  boundary-check!:
  (lambda ()
    ;; 1. Role admissibility & signed manifest validity
    (cf-assert-eq! "role-min-ok" (substrate-role-admissible? 1 0) #t)
    (cf-assert-eq! "role-max-ok" (substrate-role-admissible? +substrate-role-allowed-mask+ 0) #t)
    (cf-assert-eq! "role-0-bad" (substrate-role-admissible? 0 0) #f)
    (cf-assert-eq! "role-16-bad" (substrate-role-admissible? 16 0) #f)
    (cf-assert-eq! "policy-nonzero-bad" (substrate-role-admissible? 15 1) #f)

    ;; 2. Hardened 32-bit ISA/geometry truncation collision protection
    (let* ((good (build-signed-substrate-caps
                   isa-mask: (fxior +cap-plan-bytecode+ +cap-arm-sdot+ +cap-arm-i8mm+)
                   pool-threads: 4 k-tile-blks: 4 r-panel-rows: 4 deltanet-col-tile: 16))
           (tampered-dg (make-substrate-caps
                          +substrate-fw-magic+ +substrate-fw-abi-version+ 15 0
                          +cap-arm-sdot+ 4 4 4 16 0 (+ 1 (substrate-caps-digest good))))
           (bad-magic (make-substrate-caps
                        #x12345678 +substrate-fw-abi-version+ 15 0 +cap-arm-sdot+ 4 4 4 16 0 1))
           (bad-abi (make-substrate-caps
                      +substrate-fw-magic+ 99 15 0 +cap-arm-sdot+ 4 4 4 16 0 1))
           (bad-rsv (let* ((r (make-substrate-caps +substrate-fw-magic+ +substrate-fw-abi-version+ 15 0 +cap-arm-sdot+ 4 4 4 16 1 0))
                           (d (substrate-caps-compute-digest r)))
                      (make-substrate-caps +substrate-fw-magic+ +substrate-fw-abi-version+ 15 0 +cap-arm-sdot+ 4 4 4 16 1 d)))
           (overflow-isa (let* ((ov (+ #x100000000 +cap-arm-sdot+))
                                (r (make-substrate-caps +substrate-fw-magic+ +substrate-fw-abi-version+ 15 0 ov 4 4 4 16 0 0))
                                (d (substrate-caps-compute-digest r)))
                           (make-substrate-caps +substrate-fw-magic+ +substrate-fw-abi-version+ 15 0 ov 4 4 4 16 0 d))))
      (cf-assert-eq! "good-valid" (substrate-caps-valid? good) #t)
      (cf-assert-eq! "tampered-dg-invalid" (substrate-caps-valid? tampered-dg) #f)
      (cf-assert-eq! "bad-magic-invalid" (substrate-caps-valid? bad-magic) #f)
      (cf-assert-eq! "bad-abi-invalid" (substrate-caps-valid? bad-abi) #f)
      (cf-assert-eq! "bad-rsv-invalid" (substrate-caps-valid? bad-rsv) #f)
      (cf-assert-eq! "overflow-isa-invalid" (substrate-caps-valid? overflow-isa) #f)
      ;; Hardened `substrate-caps-has-isa?` blocks tampered manifests, non-positive masks, and partial multi-bit matches
      (cf-assert-eq! "has-isa-single-ok" (substrate-caps-has-isa? good +cap-arm-sdot+) #t)
      (cf-assert-eq! "has-isa-multi-both-ok" (substrate-caps-has-isa? good (fxior +cap-arm-sdot+ +cap-arm-i8mm+)) #t)
      (cf-assert-eq! "has-isa-partial-multi-rejected" (substrate-caps-has-isa? good (fxior +cap-arm-sdot+ +cap-q4k-i8mm+)) #f)
      (cf-assert-eq! "has-isa-zero-bit-rejected" (substrate-caps-has-isa? good 0) #f)
      (cf-assert-eq! "has-isa-tampered-rejected" (substrate-caps-has-isa? tampered-dg +cap-arm-sdot+) #f))

    ;; 3. Build & hermetic port fail-closed parameter checks
    (cf-assert-true! "build-rejects-neg-isa"
      (cf-rejects-error? (lambda () (build-signed-substrate-caps isa-mask: -1))))
    (cf-assert-true! "build-rejects-policy-bits"
      (cf-rejects-error? (lambda () (build-signed-substrate-caps policy-bits: 1))))
    (cf-assert-true! "build-rejects-zero-ktb"
      (cf-rejects-error? (lambda () (build-signed-substrate-caps k-tile-blks: 0))))
    (cf-assert-true! "hermetic-rejects-bad-threads"
      (cf-rejects-error? (lambda () (make-hermetic-substrate-isa-caps-port 'bad-thr pool-threads: 0))))
    (cf-assert-true! "hermetic-rejects-bad-policy"
      (cf-rejects-error? (lambda () (make-hermetic-substrate-isa-caps-port 'bad-pol policy-bits: 2))))
    (cf-assert-true! "reg-rejects-noncap"
      (cf-rejects-error? (lambda () (register-substrate-isa-caps-port-capability! 'not-a-cap))))
    (cf-assert-true! "with-rejects-noncap"
      (cf-rejects-error? (lambda () (with-substrate-isa-caps-port-capability 'not-a-cap (lambda () 1)))))

    ;; 4. Rogue provider fail-closed enforcement on `query-substrate-caps` & `active-substrate-caps`
    (let* ((bad-caps (make-substrate-caps +substrate-fw-magic+ +substrate-fw-abi-version+ 15 1 #xFFFFFFFF 4 4 4 16 0 1))
           (rogue (make-substrate-isa-caps-port-capability
                    'rogue-isa-cap
                    (lambda () bad-caps)
                    (lambda () bad-caps))))
      (cf-assert-eq! "rogue-is-cap" (substrate-isa-caps-port-capability? rogue) #t)
      (with-substrate-isa-caps-port-capability rogue
        (lambda ()
          (cf-assert-true! "rogue-query-blocked" (cf-rejects-error? (lambda () (query-substrate-caps))))
          (cf-assert-true! "rogue-active-blocked" (cf-rejects-error? (lambda () (active-substrate-caps)))))))

    ;; 5. Exercise all public ISA facade predicates under default & minimal masks
    (cf-assert-eq! "default-boundary-ok" (substrate-framework-boundary-admissible?) #t)
    (let ((tel8  (make-host-os-telemetry-capability
                   'tel-8core (lambda () 'darwin) (lambda () 16384) (lambda () 65536) (lambda () 8)))
          (def-h (make-hermetic-substrate-isa-caps-port 'default-thr-check)))
      (with-host-os-telemetry-capability tel8
        (lambda ()
          (with-substrate-isa-caps-port-capability def-h
            (lambda ()
              (cf-assert-eq! "default-hermetic-uses-max-proc-count"
                (substrate-caps-pool-threads (active-substrate-caps))
                8))))))
    (cf-assert-true! "default-all-predicates-true"
      (and (substrate-has-sdot?) (substrate-has-i8mm?) (substrate-has-q4k-i8mm?)
           (substrate-has-fused-glu-i8mm?) (substrate-has-q6k-i8mm?)
           (substrate-has-mixed-layer-graph?) (substrate-has-rmsnorm-q8-fused?)
           (substrate-has-stream-sparse-lmhead?) (substrate-has-gdn-chunked-wy?)
           (substrate-has-gdn-prefix-commit?) (substrate-has-emmu-super32-attn?)
           (substrate-has-emmu-strat-gdn-wy?) (substrate-has-emmu-batched-super32?)
           (substrate-has-emmu-neon-strat-codec?) (substrate-has-emmu-fused-pipeline?)
           (substrate-has-emmu-fp16-kv-2d?) (substrate-has-emmu-int8-i8mm-kv?)
           (substrate-has-emmu-mixed-kv-1024x?) (substrate-has-emmu-tier-migrate-overlap?)
           (substrate-has-emmu-merkle-hybrid?) (substrate-has-emmu-spec-tree-i8mm-gdn?)
           (substrate-has-emmu-metal-async-ffn?)))
    (let ((zero-isa-port (make-hermetic-substrate-isa-caps-port 'zero-isa isa-mask: 0 pool-threads: 2)))
      (with-substrate-isa-caps-port-capability zero-isa-port
        (lambda ()
          (cf-assert-eq! "zero-isa-boundary-false" (substrate-framework-boundary-admissible?) #f)
          (cf-assert-eq! "zero-isa-sdot-false" (substrate-has-sdot?) #f)))))

  properties:
  (list
    (cf-property 'signed-manifest-digest-deterministic-and-nonzero
      (gen-fixnum-range 1 15)
      (lambda (_spec rm)
        (let ((c1 (build-signed-substrate-caps role-mask: rm pool-threads: 4))
              (c2 (build-signed-substrate-caps role-mask: rm pool-threads: 4)))
          (and (substrate-caps-valid? c1)
               (> (substrate-caps-digest c1) 0)
               (= (substrate-caps-digest c1) (substrate-caps-digest c2)))))
      trials: 16 seed: 32501)
    (cf-property 'nonzero-policy-always-rejected
      (gen-fixnum-range 1 32)
      (lambda (_spec pbits)
        (and (not (substrate-role-admissible? 15 pbits))
             (cf-rejects-error? (lambda () (build-signed-substrate-caps policy-bits: pbits)))))
      trials: 16 seed: 32502))

  worker-setup:
  (lambda ()
    (make-hermetic-substrate-isa-caps-port 'smp-shared-isa-port
      isa-mask: (fxior +cap-plan-bytecode+ +cap-arm-sdot+ +cap-arm-i8mm+)
      pool-threads: #f))

  worker-step!:
  (lambda (shared-port tid iter)
    (with-substrate-isa-caps-port-capability shared-port
      (lambda ()
        (let ((c (active-substrate-caps)))
          (cf-assert-true! "smp-valid" (substrate-caps-valid? c))
          (cf-assert-eq! "smp-boundary" (substrate-framework-boundary-admissible?) #t)
          (cf-assert-eq! "smp-i8mm" (substrate-has-i8mm?) #t)
          (cf-assert-eq! "smp-no-q4k" (substrate-has-q4k-i8mm?) #f)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((rm (cf-jint (cf-jref final-st "roleMask")))
          (pb (cf-jint (cf-jref final-st "policyBits")))
          (im (cf-jint (cf-jref final-st "isaMask")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (not (substrate-role-admissible? rm pb)) (fx< im 0))
        (cf-assert-true! "attack-rejects-forged-build"
          (cf-rejects-error? (lambda () (build-signed-substrate-caps role-mask: rm policy-bits: pb isa-mask: im))))
        (error "REJECTED_SUBSTRATE_ISA_CAPS_PORT_ATTACK" rm pb im)))))

(def (main . args)
  (conformance-funflow-main! SubstrateIsaCapsPortSpec. args))
