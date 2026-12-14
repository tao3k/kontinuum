;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite: Total Substrate-Bridge & Higher-Plane Physical Boundary
;;; Decoupling (`t/yanxu/Std/total-substrate-boundary-decoupling-test.ss`).
;;;
;;; Verifies:
;;;   1. All 8 orthogonal Tier-1 substrate-control POO capability slices
;;;      (`+substrate-port-slice-names+` cardinality = 8) bind atomically via
;;;      `with-hermetic-substrate-ports` and restore exact nested LIFO state.
;;;   2. All 8 `runtime/substrate-bridge/*` native providers auto-dock onto
;;;      their bijective Tier-1 slices and are cleanly isolated under
;;;      `with-hermetic-substrate-ports` without physical state mutation.
;;;   3. `models/mtl-graph/compiler.ss` (`compile-model-sparse-residency-controller`)
;;;      executes 100% hermetically via `SparseExpertResidencyPortCap.` with
;;;      zero direct substrate-bridge import.
;;;   4. `HostProcessCap.` executable lookup searches zero physical host OS
;;;      directories when `with-hermetic-world` is active.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
        :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        :tao3k/kontinuum/runtime/substrate-bridge/sparse-expert-residency
        :tao3k/kontinuum/runtime/substrate-bridge/dispatch-residency-governor
        :tao3k/kontinuum/runtime/substrate-bridge/slice-residency-governor
        :tao3k/kontinuum/runtime/substrate-bridge/memory-floor-governor
        :tao3k/kontinuum/runtime/substrate-bridge/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-platforms
        :tao3k/kontinuum/runtime/substrate-bridge/platform-catalog
        :tao3k/kontinuum/runtime/substrate-bridge/profile-bundle
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler
                 compile-model-sparse-residency-controller))

(export total-substrate-boundary-decoupling-test)

(def total-substrate-boundary-decoupling-test
  (test-suite "Total Substrate-Bridge & Higher-Plane Boundary Decoupling"

    (test-case "All 8 native substrate-bridge providers auto-dock onto bijective Tier-1 slices"
      (check (length +substrate-port-slice-names+) => 8)
      (check (.@ (active-sparse-expert-residency-port-capability) provider-id)
             => 'native-sparse-expert-residency-port)
      (check (.@ (active-dispatch-residency-port-capability) provider-id)
             => 'native-dispatch-residency-port)
      (check (.@ (active-slice-residency-port-capability) provider-id)
             => 'native-slice-residency-port)
      (check (.@ (active-memory-floor-governor-port-capability) provider-id)
             => 'native-memory-floor-governor-port)
      (check (.@ (active-hybrid-offload-router-port-capability) provider-id)
             => 'native-hybrid-offload-router-port)
      (check (.@ (active-execution-platform-port-capability) provider-id)
             => 'native-execution-platform-port)
      (check (.@ (active-platform-catalog-port-capability) provider-id)
             => 'native-platform-catalog-port)
      (check (.@ (active-profile-bundle-port-capability) provider-id)
             => 'native-profile-bundle-port)
      (check (substrate-ports-all-hermetic?) => #f))

    (test-case "Composite 8-slice with-hermetic-substrate-ports binds all 8 and LIFO-unwinds cleanly"
      (let* ((w1 (make-hermetic-substrate-ports id: 'hermetic-outer))
             (w2 (make-hermetic-substrate-ports
                   id: 'hermetic-inner
                   catalog-cap: (make-hermetic-platform-catalog-port 'hermetic-cat-inner 2 1))))
        (check (hermetic-substrate-ports? w1) => #t)
        (with-hermetic-substrate-ports w1
          (lambda ()
            (check (substrate-ports-all-hermetic?) => #t)
            (check (substrate-probe-model-format-kind "/virtual/model") => 0)
            (check (substrate-resolve-linear-det-flag "metal" "det" 0) => 0)
            ;; Exercise dispatch & slice hermetic governors via POO .call
            (check (substrate-dispatch-fanout-admissible? #t 0 #t 4) => #t)
            (check (substrate-dispatch-adaptive-spec-cap 8 #t 2) => 0)
            (.call (substrate-dispatch-default-governor) record-fanout-deny!)
            (check (.call (substrate-dispatch-default-governor) fanout-denies-count) => 1)
            (let-values (((adm? plvl madm?) (substrate-slice-live-state)))
              (check adm? => #t)
              (check plvl => 0)
              (check madm? => #t))
            (.call (substrate-slice-default-governor) record-l0-relief-hit!)
            (check (.call (substrate-slice-default-governor) l0-relief-hits-count) => 1)
            ;; Exercise memory floor & hybrid offload & profile bundle hermetically
            (let ((fg '(hermetic-floor-gov . 1))
                  (sp '(hermetic-floor-spec . aux-test)))
              (check (substrate-floor-gov? fg) => #t)
              (check (substrate-floor-gov-effective-floor-mib fg) => 8192)
              (check (substrate-floor-model-spec? sp) => #t)
              (check (substrate-floor-model-spec-id sp) => 'aux-test)
              (let ((v (substrate-floor-admit-model! fg sp)))
                (check (substrate-floor-verdict-admitted? v) => #t)
                (check (substrate-floor-verdict-reason v) => 'hermetic-admitted))
              (substrate-floor-bind-aux-track! fg 'aux-test)
              (check (cdr (substrate-floor-aux-track-binding)) => 'aux-test)
              (check (substrate-floor-acquire-wave-borrow! fg 'model 'aux-test) => #t)
              (check (substrate-floor-release-wave-borrow! fg 'model 'aux-test) => #t))
            (let ((hr (substrate-hybrid-make-offload-router 4 8 1024 2048 4096)))
              (check (.@ hr n-layers) => 4)
              (check (.@ hr n-experts) => 8))
            ;; Profile bundle hermetic install + rollback
            (check (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 1 11 22 33 44 55) => 1)
            (check (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 2 11 22 33 66 77) => 1)
            (check (substrate-profile-bundle-active-digest) => 77)
            (check (substrate-profile-bundle-active-policy-digest) => 66)
            (check (substrate-profile-bundle-active-generation) => 2)
            (check (substrate-profile-bundle-rollback!) => 1)
            (check (substrate-profile-bundle-active-digest) => 55)
            (check (substrate-profile-bundle-rollback-count) => 1)
            ;; Nested inner override
            (with-hermetic-substrate-ports w2
              (lambda ()
                (check (substrate-ports-all-hermetic?) => #t)
                (check (substrate-probe-model-format-kind "/virtual/model") => 2)
                (check (substrate-resolve-linear-det-flag "metal" "det" 0) => 1)))
            ;; Outer restored exactly
            (check (substrate-probe-model-format-kind "/virtual/model") => 0)))
        ;; Native docked providers restored exactly after unwind
        (check (substrate-ports-all-hermetic?) => #f)
        (check (.@ (active-platform-catalog-port-capability) provider-id)
               => 'native-platform-catalog-port)
        (check (.@ (active-profile-bundle-port-capability) provider-id)
               => 'native-profile-bundle-port)))

    (test-case "models/mtl-graph/compiler executes hermetically via SparseExpertResidencyPortCap."
      (let ((w (make-hermetic-substrate-ports)))
        (with-hermetic-substrate-ports w
          (lambda ()
            (let ((ctrl (compile-model-sparse-residency-controller 2 3 4096 8192 65536)))
              (check (.@ ctrl budget-bytes) => 65536)
              (check (length (substrate-sparse-expert-partition-micro-waves 1024 '(a b c))) => 1))))))

    (test-case "HostProcessCap. executable lookup leaks zero host OS prefixes under hermetic world"
      (let ((hw (make-hermetic-world env-entries: '(("PATH" . "/vbin"))
                                     vfs-entries: '(("/vbin/tool-x" . "ok")))))
        (with-hermetic-world hw
          (lambda ()
            (check (host-process-resolve-executable "tool-x") => "/vbin/tool-x")
            ;; Real host binaries like "sh" / "clang" must NOT leak from /bin or /usr/bin!
            (check (host-process-resolve-executable "sh") => #f)
            (check (host-process-resolve-executable "clang") => #f)))))))
