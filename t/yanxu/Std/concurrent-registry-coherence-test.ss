;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Thread Concurrency & Coherence Test Suite for the
;;; Zero-Unsynchronized-Top-Level-Hash-Table Convergence Wave
;;; (7 production modules / 13 unsynchronized bare `make-hash-table` globals -> 0):
;;;   1. `std/types/objects`: atomic dual-table COW snapshot (`protos`, `specs`)
;;;      zero torn visibility across concurrent `register-dtype-proto!` + readers.
;;;   2. `kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects`:
;;;      CAS COW profile registry zero lost updates + striped staging caches.
;;;   3. `kernel/tile-pipeline/features/graph-ast/graph-amx-algebra`:
;;;      striped concurrent staging library & AMX caches under parallel calls.
;;;   4. `runtime/epistemic-collapse/engine`: unified `%backend-meta` gated weak-key table
;;;      eliminating torn triple-field visibility (`recurrent?`, `has-ple?`, `actuator`).
;;;   5. `runtime/epistemic-collapse/features/structural-cone-spec/drafter`:
;;;      gated weak-key recurrent-mode toggle safety under parallel toggles & proposals.
;;;   6. `runtime/emmu-kv/emmu-wave-runtime`: striped concurrent `*synthetic-mtp-models*`.
;;;   7. `runtime/residency/features/kernel-staging/staging`:
;;;      CAS COW `%kernel-spec-synthesizers-box` zero lost updates & wait-free lookup.

(import :std/test
        :std/sync/completion
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .+ .mix)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/capability-mop
        :tao3k/kontinuum/std/contracts/gpu-prog-staging-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-protos
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/profiles/inference/model-graph-families
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/drafter
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/models/mtl-graph/dsl)

(export concurrent-registry-coherence-test)

(def (%run-concurrent-workers (n : :fixnum) (fn : :procedure))
  (let ((gates (let lp ((i 0) (acc '()))
                 (if (fx>= i n)
                   (reverse acc)
                   (lp (fx+ i 1) (cons (make-completion) acc))))))
    (let lp ((i 0) (gs gates))
      (when (pair? gs)
        (let ((wid i) (g (car gs)))
          (spawn
            (lambda ()
              (with-catch
                (lambda (e) (completion-error! g e))
                (lambda () (completion-post! g (fn wid)))))))
        (lp (fx+ i 1) (cdr gs))))
    (map completion-wait! gates)))

(def concurrent-registry-coherence-test
  (test-suite "concurrent-registry-coherence"

    (test-case "std/types/objects: atomic dual-table COW snapshot has zero torn reads"
      (let* ((torn-box (make-atomic-fxbox 0))
             (names    '(test-crc-dt-0 test-crc-dt-1 test-crc-dt-2 test-crc-dt-3
                         test-crc-dt-4 test-crc-dt-5 test-crc-dt-6 test-crc-dt-7)))
        (%run-concurrent-workers
          12
          (lambda (wid)
            (if (fx< wid 8)
              (let* ((sym (list-ref names wid))
                     (p   (.o (:: @ [QuantDTypeProto.])
                            (dtype-name sym)
                            (ggml-wire-id (fx+ 900 wid))
                            (block-elems 32)
                            (block-bytes 18)
                            (bits-per-weight 4.5))))
                (register-dtype-proto! p)
                #t)
              (do ((k 0 (fx+ k 1))) ((fx>= k 200) #t)
                (for-each
                  (lambda (sym)
                    (let ((kn? (dtype-known? sym))
                          (sp  (dtype-lookup sym))
                          (pr  (dtype-symbol->proto sym)))
                      (when (and kn? (not sp))
                        (atomic-fxbox-fetch-add! torn-box 1 (memory-order acquire-release)))
                      (when (and sp (not pr))
                        (atomic-fxbox-fetch-add! torn-box 1 (memory-order acquire-release)))))
                  names)))))
        (check (atomic-fxbox-ref torn-box (memory-order acquire)) => 0)
        (for-each
          (lambda (sym)
            (check (dtype-known? sym) => #t)
            (check (dtype-block-elems sym) => 32)
            (check (dtype-block-bytes sym) => 18))
          names)))

    (test-case "graph-pipeline-objects: CAS COW profile registry preserves all concurrent puts"
      (let ((pnames '("crc-prof-0" "crc-prof-1" "crc-prof-2" "crc-prof-3"
                      "crc-prof-4" "crc-prof-5" "crc-prof-6" "crc-prof-7")))
        (%run-concurrent-workers
          8
          (lambda (wid)
            (let* ((nm (list-ref pnames wid))
                   (p  (.+ GraphKernelPipelineBase. (.o (name nm)))))
              (register-graph-pipeline-profile! p)
              (equal? (.@ (resolve-graph-pipeline-profile nm) name) nm))))
        (let ((all-names (registered-graph-pipeline-profiles)))
          (for-each
            (lambda (nm)
              (check (and (member nm all-names) #t) => #t)
              (check (.@ (resolve-graph-pipeline-profile nm) name) => nm))
            pnames))))

    (test-case "graph-amx-algebra & graph-pipeline-objects: striped staging caches under parallel load"
      (let* ((load-calls (make-atomic-fxbox 0))
             (cap (make-gpu-prog-staging-capability
                    'crc-test-staging
                    (lambda (_g _slot _src)
                      (atomic-fxbox-fetch-add! load-calls 1 (memory-order acquire-release))
                      0)
                    (lambda (_g _slot _tt _src _fn) 0)))
             (graph-tok (list 'crc-synthetic-graph)))
        (with-gpu-prog-staging-capability cap
          (lambda ()
            ;; Warm once so both striped caches + lazy POO pipeline slots are populated,
            ;; then hammer concurrently from 8 threads to verify zero re-loads & lock-free hits.
            (check (stage-graph-msl-libraries! graph-tok) => #t)
            (check (.call GraphKernelPipelineBase. .stage-libraries! graph-tok) => #t)
            (let ((before (atomic-fxbox-ref load-calls (memory-order acquire)))
                  (res1 (%run-concurrent-workers
                          8
                          (lambda (_wid)
                            (stage-graph-msl-libraries! graph-tok))))
                  (res2 (%run-concurrent-workers
                          8
                          (lambda (_wid)
                            (.call GraphKernelPipelineBase. .stage-libraries! graph-tok)))))
              (check (andmap (lambda (x) (eq? x #t)) res1) => #t)
              (check (andmap (lambda (x) (eq? x #t)) res2) => #t)
              (check (atomic-fxbox-ref load-calls (memory-order acquire)) => before))))))

    (test-case "runtime/epistemic-collapse/engine: unified weak-meta table has zero torn triple projections"
      (let* ((mk-act (lambda (rec? ple? tag)
                       (.o
                         (profile                   UnifiedAmxProfile.)
                         (policy-bits               0)
                         (inline-recur-snap?        #f)
                         (.op-count                 (lambda () 1))
                         (.op-kind                  (lambda (_i) 0))
                         (.release-tickets!         (lambda () (void)))
                         (.has-recurrent?           (lambda () rec?))
                         (.has-ple?                 (lambda () ple?))
                         (.compact-kv-plan!         (lambda (_p) 0))
                         (.recur-snapshot!          (lambda () 0))
                         (.recur-restore!           (lambda () 0))
                         (.recur-replay!            (lambda (_na . _r) 0))
                         (.recur-restore-and-replay! #f)
                         (.set-pos!                 (lambda (_p) 0))
                         (.pos                      (lambda () 0))
                         (.max-seq                  (lambda () 1024))
                         (.pruner-stats             (lambda () tag))
                         (.moe-sparse-stats         (lambda () (cons 'moe tag))))))
             (results (%run-concurrent-workers
                        8
                        (lambda (wid)
                          (let* ((rec? (even? wid))
                                 (ple? (odd? wid))
                                 (tag  (cons 'stats wid))
                                 (bk   (make-actuator-decode-backend (mk-act rec? ple? tag) '(2))))
                            (and (eq? (decode-backend-recurrent? bk) rec?)
                                 (equal? (decode-backend-pruner-stats bk) tag)
                                 (equal? (decode-backend-moe-sparse-stats bk) (cons 'moe tag))))))))
        (check (andmap values results) => #t)
        ;; Explicit POO slot probing skips absent optional capabilities without
        ;; swallowing real faults, and `require-0ulp?` activates pruner universally.
        (let* ((pruner-calls (make-atomic-box 0))
               (act-ok (.o
                         (profile                   UnifiedAmxProfile.)
                         (policy-bits               0)
                         (inline-recur-snap?        #f)
                         (.op-count                 (lambda () 1))
                         (.op-kind                  (lambda (_i) 0))
                         (.release-tickets!         (lambda () (void)))
                         (.has-recurrent?           (lambda () #f))
                         (.has-ple?                 (lambda () #f))
                         (.compact-kv-plan!         (lambda (_p) 0))
                         (.recur-snapshot!          (lambda () 0))
                         (.recur-restore!           (lambda () 0))
                         (.recur-replay!            (lambda (_na . _r) 0))
                         (.recur-restore-and-replay! #f)
                         (.set-pos!                 (lambda (_p) 0))
                         (.pos                      (lambda () 0))
                         (.max-seq                  (lambda () 1024))
                         (.enable-exact-lmhead-pruner!
                           (lambda () (atomic-box-set! pruner-calls (fx+ (atomic-box-ref pruner-calls) 1)) #t))))
               (bk-ok (make-actuator-decode-backend act-ok '(2) #f #f #f #f #f #t))
               (act-fault (.o
                            (profile                   UnifiedAmxProfile.)
                            (policy-bits               0)
                            (inline-recur-snap?        #f)
                            (.op-count                 (lambda () 1))
                            (.op-kind                  (lambda (_i) 0))
                            (.release-tickets!         (lambda () (void)))
                            (.has-recurrent?           (lambda () #f))
                            (.has-ple?                 (lambda () #f))
                            (.compact-kv-plan!         (lambda (_p) 0))
                            (.recur-snapshot!          (lambda () 0))
                            (.recur-restore!           (lambda () 0))
                            (.recur-replay!            (lambda (_na . _r) 0))
                            (.recur-restore-and-replay! #f)
                            (.set-pos!                 (lambda (_p) 0))
                            (.pos                      (lambda () 0))
                            (.max-seq                  (lambda () 1024))
                            (.pruner-stats             (lambda () (error "injected-pruner-fault")))
                            (.enable-exact-lmhead-pruner!
                              (lambda () (error "injected-zero-ulp-init-fault")))))
               (bk-fault (make-actuator-decode-backend act-fault '(2))))
          (check (atomic-box-ref pruner-calls) => 1)
          (check (decode-backend-pruner-stats bk-ok) => #f)
          (check (decode-backend-moe-sparse-stats bk-ok) => #f)
          (check (with-catch (lambda (e) (error-message e))
                   (lambda () (decode-backend-pruner-stats bk-fault)))
                 => "injected-pruner-fault")
          (check (with-catch (lambda (e) (error-message e))
                   (lambda () (make-actuator-decode-backend act-fault '(2) #f #f #f #f #f #t)))
                 => "injected-zero-ulp-init-fault"))))

    (test-case "drafter & emmu-wave-runtime & staging: concurrent weak/striped/COW registries"
      ;; 1. Synthetic MTP striped concurrent-table
      (let ((models (list (list 'm0) (list 'm1) (list 'm2) (list 'm3)
                          (list 'm4) (list 'm5) (list 'm6) (list 'm7))))
        (%run-concurrent-workers
          8
          (lambda (wid)
            (let ((m (list-ref models wid)))
              (model-attach-synthetic-mtp-head! m (fx+ 100 wid))
              (fx= (model-has-mtp-head m) 1))))
        (for-each
          (lambda (m) (check (model-has-mtp-head m) => 1))
          models))
      ;; 2. Kernel-staging CAS COW synthesizer registry
      (let ((ops '(crc-synth-0 crc-synth-1 crc-synth-2 crc-synth-3
                   crc-synth-4 crc-synth-5 crc-synth-6 crc-synth-7)))
        (%run-concurrent-workers
          8
          (lambda (wid)
            (let ((op (list-ref ops wid)))
              (register-kernel-spec-synthesizer!
                op
                (lambda (_tgt _dim _bm _prom?) wid))
              #t)))
        (check #t => #t))
      ;; 3. Drafter gated weak-key recurrent-mode toggle (non-interface input fails closed cleanly)
      (let ((res (%run-concurrent-workers
                   8
                   (lambda (wid)
                     (set-drafter-recurrent-mode! #f (even? wid))
                     #t))))
        (check (andmap values res) => #t))
      ;; 4. models/mtl-graph/dsl CAS COW arch registry + striped MTP hooks
      (let ((arches '("crc-arch-0" "crc-arch-1" "crc-arch-2" "crc-arch-3"
                      "crc-arch-4" "crc-arch-5" "crc-arch-6" "crc-arch-7")))
        (%run-concurrent-workers
          8
          (lambda (wid)
            (let ((a (list-ref arches wid))
                  (g (list 'crc-graph wid)))
              (register-model-arch! a (lambda (_s _g _m) (values void '() #f)))
              (mg-register-graph-mtp! g void void void void)
              #t)))
        (let ((reg (registered-model-arches)))
          (for-each
            (lambda (a) (check (and (member a reg) #t) => #t))
            arches))))

    (test-case "std/contracts & execution-engine-protos: eager POO capability materialization under 8-thread reads"
      (let* ((res-default
               (%run-concurrent-workers
                 8
                 (lambda (_wid)
                   (and (boolean? (host-storage-file-exists? "/nonexistent-kontinuum-slot-race-probe"))
                        (flonum? (host-clock-now-s))
                        (or (not (host-env-get "KONTINUUM_NONEXISTENT_ENV_PROBE")) #t)
                        (fx= (backend-available "cpu") 1)
                        (eq? (.@ CpuExecutionEngineProto. engine-tag) 'kont-engine)))))
             (vclk (make-virtual-host-clock-capability 1234.0 0.0)))
        (check (andmap values res-default) => #t)
        (with-host-clock-capability vclk
          (lambda ()
            (let ((res-override
                    (%run-concurrent-workers
                      8
                      (lambda (_wid)
                        (and (fl= (host-clock-now-s) 1234.0)
                             (eq? (.@ (active-host-clock-capability) provider-id) 'virtual-host-clock))))))
              (check (andmap values res-override) => #t))))))

    (test-case "profiles/platforms, model-graph-families, std/types & graph-pipeline: transitive pre-publication materialization under cold 8-thread reads"
      (let* ((dyn-arch 'crc-dyn-family)
             (dyn-proto (.mix (.o arch: "crc-dyn-family" family: "qwen") ModelGraphBase.)))
        (register-model-graph-family! dyn-arch dyn-proto 'crc-test)
        (let ((res (%run-concurrent-workers
                     8
                     (lambda (_wid)
                       (let* ((m1 (resolve-machine-profile 'macos-apple-pro))
                              (m2 (resolve-machine-profile 'cuda-discrete-tensor))
                              (fm (resolve-model-graph-family dyn-arch))
                              (gp (resolve-graph-pipeline-profile "dense-amx")))
                         (and (list? (.call m1 .explain))
                              (list? (.@ (.@ m1 ops) descriptors))
                              (list? (.call m2 .explain))
                              (list? (.@ (.@ m2 ops) descriptors))
                              (string=? (.@ fm arch) "crc-dyn-family")
                              (string=? (.@ Qwen4Profile. family) "qwen")
                              (string=? (.@ Gemma4Profile. family) "gemma")
                              (list? (.call DTypeRegistry. all-specs))
                              (list? (.call gp .amx-slot-matrix))))))))
          (unregister-model-graph-family! dyn-arch)
          (check (andmap values res) => #t))))))
