;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Adversarial Test Suite: Complete `profiles/` Closure Below `models/`,
;;; Authentic `:clan/poo/mop` Elevation of `ModelGraphContract` / `UniversalMachine.`
;;; / `ModelGraphFamilyRegistry`, Tier-1 Concurrency SSOT (`atomic-cell-ops`,
;;; `control-ops`), and `reasoning/temporal-causality` Runtime Decoupling.

(import :std/test
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible?
                 engine-capabilities
                 engine-diagnostics)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        (prefix-in :tao3k/kontinuum/runtime/concurrency/atomic rt-atomic.)
        (prefix-in :tao3k/kontinuum/runtime/concurrency/control rt-ctrl.)
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/profiles/inference/model-graph-families
        (prefix-in :tao3k/kontinuum/models/qwen/profiles qwen-fac.)
        (prefix-in :tao3k/kontinuum/models/gemma/profiles gemma-fac.)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/evolution/engine)

(export profiles-closure-and-mop-catalog-test)

(def profiles-closure-and-mop-catalog-test
  (test-suite "Profiles closure, POO CLOS-MOP ModelGraph/Machine catalog & Tier-1 SSOT"

    (test-case "1. ModelGraphBase. & built-in families participate in CLOS-MOP contract-and / policy-append"
      (check (element? ModelGraphContract Qwen35Profile.) => #t)
      (check (element? ModelGraphContract Gemma4Profile.) => #t)
      (check (engine-contract-admissible? Qwen35Profile. 'test) => #t)
      (check (engine-contract-admissible? Gemma4Profile. 'test) => #t)
      ;; CLOS `policy-append` aggregates family, attention-mode, and ffn-mode capabilities
      (let ((qcaps (engine-capabilities Qwen35Profile.))
            (gcaps (engine-capabilities Gemma4Profile.)))
        (check (and (memq 'qwen qcaps) (memq 'hybrid-gdn-qsa qcaps) #t) => #t)
        (check (and (memq 'gemma gcaps) (memq 'swa-global gcaps) #t) => #t))
      ;; Diagnostics include arch & family metadata
      (let ((diag (engine-diagnostics Gemma4Profile. 'test)))
        (check (cdr (assq 'arch diag)) => "gemma4")
        (check (cdr (assq 'family diag)) => "gemma"))
      ;; Single-slot `.derive` specialization preserves admissibility, while empty `arch` fails closed
      (let ((tuned (.call Gemma4Profile. .derive (.o default-softcap: 18.0)))
            (bad   (.call Gemma4Profile. .derive (.o arch: ""))))
        (check (.@ tuned default-softcap) => 18.0)
        (check (engine-contract-admissible? tuned 'test) => #t)
        (check (engine-contract-admissible? bad 'test) => #f))
      ;; Compatibility facades in `models/{qwen,gemma}/profiles.ss` are identical SSOT objects
      (check (eq? qwen-fac.Qwen35Profile. Qwen35Profile.) => #t)
      (check (eq? qwen-fac.Qwen4Profile. Qwen4Profile.) => #t)
      (check (eq? gemma-fac.Gemma4Profile. Gemma4Profile.) => #t))

    (test-case "2. UniversalMachine. & C3-MRO descendants participate in recursive CLOS-MOP contract-and"
      (for-each
        (lambda (mach)
          (check (element? MachineProfileContract mach) => #t)
          (check (engine-contract-admissible? mach 'test) => #t)
          (let ((caps (engine-capabilities mach))
                (diag (engine-diagnostics mach 'test)))
            (check (and (memq (.@ mach platform-id) caps) #t) => #t)
            (check (cdr (assq 'platform-id diag)) => (.@ mach platform-id))))
        (list UniversalMachine. AppleSiliconProMachine. CudaTensorMachine.)))

    (test-case "3. Wait-free atomic ModelGraphFamilyRegistry: CLOS contract-and gate & 3-tier precedence"
      (let* ((edge-proto (.mix (.o arch: "edge-spec-moe"
                                   family: "edge"
                                   metadata-prefix: "edge"
                                   ffn-mode: "moe-shexp-swiglu"
                                   default-softcap: 22.0)
                               ModelGraphBase.))
             (override-q35 (.call Qwen35Profile. .derive (.o default-softcap: 42.0))))
        ;; Unregistered dynamic arch fails closed to `#f`
        (unregister-model-graph-family! 'edge-spec-moe)
        (check (.call UniversalMachine. .resolve-model 'edge-spec-moe) => #f)
        ;; Malformed prototype rejected fail-closed before touching atomic registry snapshot
        (check-exception (register-model-graph-family! 'edge-bad (.o arch: 123)) true)
        (check (resolve-model-graph-family 'edge-bad) => #f)
        ;; Valid registration resolves seamlessly through UniversalMachine. without editing universal.ss
        (unwind-protect
          (begin
            (register-model-graph-family! 'edge-spec-moe edge-proto 'test-provider)
            (let ((resolved (.call UniversalMachine. .resolve-model 'edge-spec-moe)))
              (check (eq? resolved edge-proto) => #t)
              (check (.@ resolved ffn-mode) => "moe-shexp-swiglu")
              (check (and (assq 'edge-spec-moe (registered-model-graph-families)) #t) => #t))
            ;; 3-tier precedence: scopedOverride > staticCatalog > atomicFamilyRegistry
            (check (.@ (.call UniversalMachine. .resolve-model 'qwen35) default-softcap) => 0.0)
            (with-model-graph-family 'qwen35 override-q35
              (lambda ()
                (check (.@ (.call UniversalMachine. .resolve-model 'qwen35) default-softcap) => 42.0)))
            ;; Unwind restores exact static catalog value
            (check (.@ (.call UniversalMachine. .resolve-model 'qwen35) default-softcap) => 0.0)
            ;; Unwind also restores cleanly after exception inside dynamic scope
            (with-catch
              (lambda (_) 'caught)
              (lambda ()
                (with-model-graph-family 'qwen35 override-q35
                  (lambda () (error "boom-inside-override")))))
            (check (.@ (.call UniversalMachine. .resolve-model 'qwen35) default-softcap) => 0.0))
          (unregister-model-graph-family! 'edge-spec-moe))
        (check (.call UniversalMachine. .resolve-model 'edge-spec-moe) => #f)))

    (test-case "4. Tier-1 SSOT atomic-cell-ops (60-bit header bijection & tri-domain QSBR) and control-ops"
      ;; Compatibility facades in `runtime/concurrency/{atomic,control}` are identical SSOT procedures
      (check (eq? rt-atomic.cont-word-pack cont-word-pack) => #t)
      (check (eq? rt-atomic.qsbr-tri-domain-reclaimable? qsbr-tri-domain-reclaimable?) => #t)
      (check (eq? rt-ctrl.make-prompt-token make-prompt-token) => #t)
      ;; Exact 60-bit continuation header bijection across corner & large epoch values
      (for-each
        (lambda (tup)
          (let* ((st (list-ref tup 0))
                 (md (list-ref tup 1))
                 (dt (list-ref tup 2))
                 (gn (list-ref tup 3))
                 (ep (list-ref tup 4))
                 (w  (cont-word-pack st md dt gn ep)))
            (check (cont-word-state w) => st)
            (check (cont-word-mode w) => md)
            (check (cont-word-dirty? w) => dt)
            (check (cont-word-gen w) => gn)
            (check (cont-word-epoch w) => ep)))
        '((0 0 #f 0 0)
          (3 1 #t 4095 1048575)
          (2 1 #f 1337 987654321)))
      ;; Tri-domain QSBR reclamation fails closed when ANY domain lags `<= retire-ep`
      (check (qsbr-tri-domain-reclaimable? 10 10 20 20) => #f)
      (check (qsbr-tri-domain-reclaimable? 10 20 10 20) => #f)
      (check (qsbr-tri-domain-reclaimable? 10 20 20 10) => #f)
      (check (qsbr-tri-domain-reclaimable? 10 11 11 11) => #t)
      (check (qsbr-tri-domain-reclaimable? 10 11 11 #f) => #t)
      ;; Delimited prompt & commit barrier from Tier-1 `std/ops/control-ops`
      (let ((tag (make-prompt-token 'tier1-ssot)))
        (check (call-with-control-prompt tag (lambda () (+ 20 22)) (lambda (v) v)) => 42)
        (check (with-commit-barrier 'tier1-barrier (lambda () (current-commit-barrier-depth))) => 1)))

    (test-case "5. Decoupled reasoning/temporal-causality & reasoning/evolution/engine operate without runtime imports"
      (let* ((eng  (make-live-evolution-engine))
             (snap (evolution-engine-epoch-snapshot eng)))
        (check (hash-table? snap) => #t)
        (check (fixnum? (hash-get snap "epoch_id")) => #t))
      (check (procedure? make-fx-counter) => #t))))
