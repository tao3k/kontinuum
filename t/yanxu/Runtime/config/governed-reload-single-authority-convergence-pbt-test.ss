;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Runtime Config Governance, Atomic Hot-Reload &
;;; Zero-Raw-Mutex Convergence Verification Suite
;;; (`t/yanxu/Runtime/config/governed-reload-single-authority-convergence-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        :std/encoding/json
        (only-in :std/misc/ports read-file-string)
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/config-guard
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/governed-reload
        :tao3k/kontinuum/runtime/config/types
        :tao3k/kontinuum/runtime/config/interface
        :tao3k/kontinuum/runtime/config/features/governed-reload/types
        :tao3k/kontinuum/runtime/config/features/governed-reload/objects
        :tao3k/kontinuum/runtime/config/features/governed-reload/interface)

(export governed-reload-single-authority-convergence-pbt-test)

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing alist key" k))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path #f)) 'directory)
      (begin
        (for-each (lambda (ent) (%rm-rf! (path-expand ent path)))
                  (directory-files (list path: path ignore-hidden: 'dot-and-dot-dot)))
        (delete-directory path))
      (delete-file path))))

(def (%expect-error? thunk)
  (with-catch (lambda (_e) #t)
    (lambda () (thunk) #f)))

(define-algorithm-spec ConfigGovernanceConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: ConfigGovernanceCoordinator.)
  (feature: 'config-single-authority-governed-reload)
  (properties
    (property "regime-strict-cold-lock-and-trial-metrics-bounds-hold" (spec)
      (trials: 120)
      (seed: 20261211)
      ((jitter (gen-fixnum-range -20 40))
       (score  (gen-fixnum-range -50 2000))
       (energy (gen-fixnum-range -10 1000))
       (ram    (gen-fixnum-range -10 2048))
       (ver-i  (gen-fixnum-range 0 1))
       (exp-i  (gen-fixnum-range 0 1)))
      (let* ((ver? (fx= ver-i 1))
             (exp? (fx= exp-i 1))
             (cn-ok? (eq? (config-coordinator-strict-cold-lock? 'cold-novelty exp?) #t))
             (rb-ok? (eq? (config-coordinator-strict-cold-lock? 'recurrent-barrier exp?) exp?))
             (expected-ok?
               (and ver?
                    (fx>= jitter 0) (fx<= jitter +CFG-EVO-MAX-HOST-JITTER-PCT+)
                    (fx>= score 0) (fx>= energy 0) (fx>= ram 0))))
        (let-values (((ok? _reason _msg)
                      (config-verify-trial-metrics
                        ver? jitter score energy ram +CFG-EVO-MAX-HOST-JITTER-PCT+)))
          (and cn-ok? rb-ok? (eq? ok? expected-ok?)))))

    (property "non-resurrecting-rollback-walks-strictly-backward-and-terminates" (spec)
      (trials: 40)
      (seed: 20261212)
      ((v-a (gen-fixnum-range 200 600))
       (v-b (gen-fixnum-range 650 1050))
       (v-c (gen-fixnum-range 1100 1450)))
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface. max-history: 4))
             (base-slice (.@ (dynamic-config-active-proto rt 'serving) slice-us)))
        (let-values (((ok1 g1 _u1) (dynamic-config-reload-json! rt 'serving
                                     (string-append "{\"slice-us\": " (number->string v-a) "}")))
                     ((ok2 g2 _u2) (dynamic-config-reload-json! rt 'serving
                                     (string-append "{\"slice-us\": " (number->string v-b) "}")))
                     ((ok3 g3 _u3) (dynamic-config-reload-json! rt 'serving
                                     (string-append "{\"slice-us\": " (number->string v-c) "}"))))
          (and ok1 ok2 ok3 (fx= g1 2) (fx= g2 3) (fx= g3 4)
               (let-values (((rb1 gr1 _m1) (dynamic-config-rollback! rt 'serving)))
                 (let ((s1 (.@ (dynamic-config-active-proto rt 'serving) slice-us)))
                   (let-values (((rb2 gr2 _m2) (dynamic-config-rollback! rt 'serving)))
                     (let ((s2 (.@ (dynamic-config-active-proto rt 'serving) slice-us)))
                       (let-values (((rb3 gr3 _m3) (dynamic-config-rollback! rt 'serving)))
                         (let ((s3 (.@ (dynamic-config-active-proto rt 'serving) slice-us)))
                           (let-values (((rb4 gr4 _m4) (dynamic-config-rollback! rt 'serving)))
                             (and rb1 rb2 rb3 (not rb4)
                                  (fx= gr1 5) (fx= gr2 6) (fx= gr3 7) (fx= gr4 7)
                                  (fx= s1 v-b) (fx= s2 v-a) (fx= s3 base-slice)
                                  (fx= (%aget (dynamic-config-telemetry rt 'serving) 'history-len) 1)))))))))))))

    (property "path-confinement-and-safe-identifiers-reject-traversal-and-accept-nested" (spec)
      (trials: 60)
      (seed: 20261213)
      ((idx (gen-fixnum-range 1 999)))
      (let* ((root "/tmp/kontinuum-confine-prop-root")
             (good-rel (string-append "./nested/case-" (number->string idx) ".json"))
             (good-sym (string->symbol (string-append "case-" (number->string idx))))
             (bad-sym  (string->symbol (string-append "../escape-" (number->string idx)))))
        (and (config-safe-identifier-symbol? good-sym)
             (not (config-safe-identifier-symbol? bad-sym))
             (string? (config-confine-path! root good-rel "prop"))
             (%expect-error? (lambda () (config-confine-path! root "../outside.json" "prop")))
             (%expect-error? (lambda () (config-confine-path! root "a/../../outside.json" "prop")))
             (%expect-error? (lambda () (config-confine-path! root "/etc/hosts" "prop"))))))

    (property "sealed-shadow-promotion-blocks-cross-domain-and-stale-gen" (spec)
      (trials: 40)
      (seed: 20261214)
      ((sl (gen-fixnum-range 300 1400)))
      (let ((rt-a (make-dynamic-config-runtime DefaultConfigInterface.))
            (rt-b (make-dynamic-config-runtime DefaultConfigInterface.)))
        (let-values (((ok? bg sh)
                      (dynamic-config-eval-shadow-candidate
                        rt-a 'serving
                        (string-append "{\"slice-us\": " (number->string sl) "}") #f)))
          (and ok? (fx= bg 1)
               ;; Cross-domain promotion MUST fail closed
               (let-values (((c-ok? _cg c-err) (dynamic-config-promote-if-gen! rt-a 'concurrency bg sh)))
                 (and (not c-ok?) (eq? c-err 'invalid-or-forged-shadow-snapshot)))
               ;; Cross-runtime promotion MUST fail closed
               (let-values (((r-ok? _rg r-err) (dynamic-config-promote-if-gen! rt-b 'serving bg sh)))
                 (and (not r-ok?) (eq? r-err 'invalid-or-forged-shadow-snapshot)))
               ;; Genuine same-runtime same-domain promotion succeeds cleanly
               (let-values (((p-ok? pg _pd) (dynamic-config-promote-if-gen! rt-a 'serving bg sh)))
                 (and p-ok? (fx= pg 2)
                      (fx= (.@ (dynamic-config-active-proto rt-a 'serving) slice-us) sl))))))))

  (complexity
    (law "lockfree-pinned-wave-and-atomic-snapshot-o-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
          (let lp ((i 0))
            (when (fx< i n)
              (dynamic-config-reload-json!
                rt 'serving
                (string-append "{\"slice-us\": "
                               (number->string (fx+ 400 (fx* (fxmodulo i 10) 50)))
                               "}"))
              (lp (fx+ i 1))))
          rt))
      (op: (rt _n)
        (dynamic-config-with-pinned
          rt 'serving
          (lambda (g _p d)
            (fx+ g (host-symbiotic-serving-desc-slice-us d)))))))

  (benchmarks
    (benchmark "lockfree-pinned-wave-hotpath" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt)
        (dynamic-config-with-pinned
          rt 'serving
          (lambda (g _p d)
            (fx+ g (host-symbiotic-serving-desc-slice-us d))))))))

(def governed-reload-single-authority-convergence-pbt-test
  (test-suite "Single-Authority Runtime Config Governance & Zero-Raw-Mutex Convergence"
    (verify-spec-in-test-suite! ConfigGovernanceConvergenceSpec.)

    (test-case "Yuanxu Feature contract, sealed ConfigRuntimeScopeType, and tracked CLOS-MOP regimes"
      (let* ((core-exports (.@ (.@ ConfigRuntime core) exports))
             (refined      ((.@ Feature refine) core-exports))
             (feat-exports (.@ refined governed-reload))
             (coord        (.@ feat-exports governance-coordinator))
             (rt           (make-dynamic-config-runtime DefaultConfigInterface.)))
        (validate ConfigRuntimeScopeType core-exports)
        (validate ConfigRuntimeScopeType refined)
        (validate ConfigGovernedReloadFeatureContract refined)
        (check (eq? coord ConfigGovernanceCoordinator.) => #t)
        (check (engine-contract-admissible? coord (list (cons 'runtime rt) (cons 'domain 'serving))) => #t)
        (let ((caps (engine-capabilities coord)))
          (check (and (memq 'post-composition-cold-slot-immutability caps) #t) => #t)
          (check (and (memq 'unforgeable-domain-runtime-gen-shadow-seal caps) #t) => #t)
          (check (and (memq 'non-resurrecting-monotonic-rollback-ring caps) #t) => #t)
          (check (and (memq 'single-atomic-box-tear-free-serving-snapshot caps) #t) => #t))
        (let ((cn (engine-specialize coord ColdNoveltyServingRegime.))
              (rb (engine-specialize coord RecurrentBarrierServingRegime.)))
          (check (%aget cn 'regime-key) => 'cold-novelty)
          (check (%aget cn 'strict-cold-slot-lock?) => #t)
          (check (%aget rb 'regime-key) => 'recurrent-barrier)
          (check (%aget rb 'single-atomic-serve-snapshot?) => #t))))

    (test-case "Scheme constant and computed overlays enforce cold-slot immutability and retired tombstones"
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (http (make-dynamic-config-http-dispatch rt))
             (orig-workers (.@ (dynamic-config-active-proto rt 'concurrency) pool-workers))
             (orig-pbits   (.@ (dynamic-config-active-proto rt 'serving) policy-bits)))
        ;; 1. Scheme constant cold-slot override rejected
        (let-values (((ok? g _err)
                      (dynamic-config-reload-scheme! rt 'concurrency "(poo-overlay (pool-workers 99))")))
          (check ok? => #f)
          (check g => 1)
          (check (.@ (dynamic-config-active-proto rt 'concurrency) pool-workers) => orig-workers))
        ;; 2. Scheme $computed cold-slot override rejected
        (let-values (((ok? g _err)
                      (dynamic-config-reload-scheme!
                        rt 'concurrency
                        "(poo-overlay ($computed pool-workers (lambda (self super) (+ 1 (super)))))")))
          (check ok? => #f)
          (check g => 1)
          (check (.@ (dynamic-config-active-proto rt 'concurrency) pool-workers) => orig-workers))
        ;; 3. Scheme retired tombstone rejected
        (let-values (((ok? g _err)
                      (dynamic-config-reload-scheme!
                        rt 'serving "(poo-overlay (unbounded-beam-width 64))")))
          (check ok? => #f)
          (check g => 1))
        ;; 4. Shadow candidate Scheme cold-slot override rejected
        (let-values (((ok? _g _err)
                      (dynamic-config-eval-shadow-candidate
                        rt 'serving #f "(poo-overlay (policy-bits 1))")))
          (check ok? => #f)
          (check (.@ (dynamic-config-active-proto rt 'serving) policy-bits) => orig-pbits))
        ;; 5. HTTP admin dispatch fails closed with 422/404/409 (zero unhandled exceptions)
        (let-values (((c-scheme _ct1 _b1)
                      (http "POST" "/v1/admin/config/concurrency/scheme" "(poo-overlay (pool-workers 12))"))
                     ((c-unk-get _ct2 _b2)
                      (http "GET" "/v1/admin/config/nonexistent-domain" ""))
                     ((c-ret-get _ct3 _b3)
                      (http "GET" "/v1/admin/config/static-beam" ""))
                     ((c-unk-rb _ct4 _b4)
                      (http "POST" "/v1/admin/config/nonexistent-domain/rollback" ""))
                     ((c-nodir-sync _ct5 _b5)
                      (http "POST" "/v1/admin/config/sync" "")))
          (check c-scheme => 422)
          (check c-unk-get => 404)
          (check c-ret-get => 404)
          (check c-unk-rb => 404)
          (check c-nodir-sync => 409))))

    (test-case "Forged raw vectors and cross-domain shadow promotions fail closed"
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (p0   (dynamic-config-active-proto rt 'serving))
             (d0   (dynamic-config-active-desc rt 'serving))
             (raw7 (vector 2 p0 d0 #f #f #f #f))
             (fake11 (vector 2 p0 d0 #f #f #f #f (cons 'shadow-config-seal '()) 'serving 1 rt)))
        (let-values (((ok1 g1 err1) (dynamic-config-promote-if-gen! rt 'serving 1 raw7))
                     ((ok2 g2 err2) (dynamic-config-promote-if-gen! rt 'serving 1 fake11)))
          (check ok1 => #f)
          (check g1 => 1)
          (check err1 => 'invalid-or-forged-shadow-snapshot)
          (check ok2 => #f)
          (check g2 => 1)
          (check err2 => 'invalid-or-forged-shadow-snapshot))))

    (test-case "Directory interface path confinement blocks parent traversal and external paths"
      (let ((cdir "/tmp/kontinuum-cfg-path-confine-test"))
        (%rm-rf! cdir)
        (try
          (create-directory* cdir)
          (call-with-output-file (path-expand "interface.ss" cdir)
            (lambda (p)
              (display "(config-interface (domain serving (json \"../../../etc/passwd\")))\n" p)))
          (check (%expect-error? (lambda () (dynamic-config-parse-dir-interface cdir))) => #t)
          (call-with-output-file (path-expand "interface.ss" cdir)
            (lambda (p)
              (display "(config-interface (domain serving (json \"/etc/hosts\")))\n" p)))
          (check (%expect-error? (lambda () (dynamic-config-parse-dir-interface cdir))) => #t)
          (finally (%rm-rf! cdir)))))

    (test-case "Six-actor concurrent reload, rollback, lock-free wave pin unwind, and tear-free serving snapshot stress"
      (let ((cdir "/tmp/kontinuum-cfg-actor-stress-dir"))
        (%rm-rf! cdir)
        (try
          (create-directory* cdir)
          (let-values (((rt _n) (bootstrap-serve-dynamic-config! cdir)))
            (set-serve-dynamic-config-poll-stride! 4)
            (let* ((torn-b   (make-atomic-fxbox 0))
                   (err-b    (make-atomic-fxbox 0))
                   (done-b   (make-atomic-fxbox 0))
                   (orig-pb  (.@ (dynamic-config-active-proto rt 'serving) policy-bits))
                   (make-worker
                     (lambda (wid)
                       (spawn/name
                         (string->symbol (string-append "cfg-actor-" (number->string wid)))
                         (lambda ()
                           (with-catch
                             (lambda (_e) (atomic-fxbox-fetch-add! err-b 1 (memory-order acquire-release)))
                             (lambda ()
                               (let lp ((i 0))
                                 (when (fx< i 35)
                                   (cond
                                    ((fx= wid 0)
                                     (let ((sl (fx+ 500 (fx* (fxmodulo i 10) 50))))
                                       (dynamic-config-reload-json!
                                         rt 'serving
                                         (string-append "{\"slice-us\": " (number->string sl) "}"))
                                       (refresh-serve-dynamic-config-cache! rt)))
                                    ((fx= wid 1)
                                     (dynamic-config-reload-scheme!
                                       rt 'serving
                                       "(poo-overlay (policy-bits 1))")
                                     (dynamic-config-rollback! rt 'serving)
                                     (refresh-serve-dynamic-config-cache! rt))
                                    ((fx= wid 2)
                                     ;; Intentional exception inside pinned wave MUST unwind pin count cleanly!
                                     (with-catch void
                                       (lambda ()
                                         (dynamic-config-with-pinned
                                           rt 'serving
                                           (lambda (g p d)
                                             (unless (fx= (.@ p slice-us)
                                                          (host-symbiotic-serving-desc-slice-us d))
                                               (atomic-fxbox-fetch-add! torn-b 1 (memory-order acquire-release)))
                                             (when (fx= (fxmodulo i 3) 0)
                                               (error "intentional-wave-unwind" g)))))))
                                    (else
                                     ;; Concurrent serving actors verifying tear-free `(gen, proto, desc)` coherence
                                     (poll-serve-dynamic-config-throttled!)
                                     (let-values (((sg sp sd) (active-serve-config-snapshot 'serving)))
                                       (when (or (not (fx>= sg 1))
                                                 (not (host-symbiotic-serving-desc? sd))
                                                 (not (fx= (.@ sp slice-us)
                                                           (host-symbiotic-serving-desc-slice-us sd)))
                                                 (not (fx= (.@ sp policy-bits) orig-pb)))
                                         (atomic-fxbox-fetch-add! torn-b 1 (memory-order acquire-release))))))
                                   (lp (fx+ i 1))))))
                           (atomic-fxbox-fetch-add! done-b 1 (memory-order acquire-release))))))
                   (threads (map make-worker '(0 1 2 3 4 5))))
              (for-each thread-join! threads)
              (check (atomic-fxbox-ref done-b (memory-order acquire)) => 6)
              (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
              (check (atomic-fxbox-ref torn-b (memory-order acquire)) => 0)
              (let ((tel (dynamic-config-telemetry rt 'serving)))
                (check (%aget tel 'pinned-waves) => 0)
                (check (%aget tel 'weight-reloads) => 0)
                (check (%aget tel 'torn-reads) => 0)
                (check (%aget tel 'broken-activations) => 0)
                (check (.@ (dynamic-config-active-proto rt 'serving) policy-bits) => orig-pb))))
          (finally (%rm-rf! cdir)))))

    (test-case "Six-actor concurrent evolution stress enforces monotonic winner score, accounting conservation, and atomic leaf writes"
      (let ((cdir "/tmp/kontinuum-cfg-evo-stress-dir"))
        (%rm-rf! cdir)
        (try
          (create-directory* cdir)
          (let* ((rt  (make-dynamic-config-runtime DefaultConfigInterface. config-dir: cdir))
                 (_sy (dynamic-config-sync-dir! rt cdir))
                 (drv (make-config-evolution-driver rt))
                 (err-b (make-atomic-fxbox 0))
                 (reg-b (make-atomic-fxbox 0))
                 (done-b (make-atomic-fxbox 0))
                 (make-evo-actor
                   (lambda (wid)
                     (spawn/name
                       (string->symbol (string-append "evo-actor-" (number->string wid)))
                       (lambda ()
                         (with-catch
                           (lambda (_e) (atomic-fxbox-fetch-add! err-b 1 (memory-order acquire-release)))
                           (lambda ()
                             (let lp ((i 0))
                               (when (fx< i 16)
                                 (let ((before (config-evo-case-best-score drv 'serving 'stress-case)))
                                   (cond
                                    ((fx= wid 0)
                                     ;; Negative jitter MUST fail closed
                                     (config-evo-trial-candidate!
                                       drv 'serving 'stress-case "{\"vsync-yield-us\": 210}" #f
                                       (lambda (_g _p _d) (values #t -4 99999 100 512))))
                                    ((fx= wid 1)
                                     ;; Throwing trial callback MUST fail closed cleanly
                                     (config-evo-trial-candidate!
                                       drv 'serving 'stress-case "{\"vsync-yield-us\": 220}" #f
                                       (lambda (_g _p _d) (error "simulated-trial-crash"))))
                                    ((fx= wid 2)
                                     ;; Cold-slot Scheme attack MUST fail contract-rejected
                                     (config-evo-trial-candidate!
                                       drv 'serving 'stress-case #f "(poo-overlay (policy-bits 1))"
                                       (lambda (_g _p _d) (values #t 3 99999 100 512))))
                                    (else
                                     ;; Competing valid candidates with rising scores
                                     (let ((sc (fx+ 500 (fx* wid 100) (fx* i 25)))
                                           (vy (fx+ 150 (fx* (fxmodulo (fx+ wid i) 8) 30))))
                                       (config-evo-trial-candidate!
                                         drv 'serving 'stress-case
                                         (string-append "{\"vsync-yield-us\": " (number->string vy) "}")
                                         #f
                                         (lambda (_g _p _d) (values #t 5 sc 250 1024))))))
                                   (let ((after (config-evo-case-best-score drv 'serving 'stress-case)))
                                     (when (fx< after before)
                                       (atomic-fxbox-fetch-add! reg-b 1 (memory-order acquire-release)))))
                                 (lp (fx+ i 1))))))
                         (atomic-fxbox-fetch-add! done-b 1 (memory-order acquire-release))))))
                 (threads (map make-evo-actor '(0 1 2 3 4 5))))
            (for-each thread-join! threads)
            (check (atomic-fxbox-ref done-b (memory-order acquire)) => 6)
            (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
            (check (atomic-fxbox-ref reg-b (memory-order acquire)) => 0)
            (let* ((sm    (config-evo-summary drv))
                   (tot   (%aget sm 'trials-total))
                   (prom  (%aget sm 'promotions))
                   (rb    (%aget sm 'auto-rollbacks))
                   (crej  (%aget sm 'contract-rejected))
                   (stale (%aget sm 'stale-base-gen-conflicts))
                   (leaks (%aget sm 'unverified-trial-traffic-leaks))
                   (leaf  (path-expand "evolution/serving-stress-case.json" cdir)))
              (check tot => 96)
              (check (fx= tot (fx+ prom rb crej stale)) => #t)
              (check (fx>= prom 1) => #t)
              (check (fx>= crej 16) => #t)
              (check leaks => 0)
              (check (fx>= (config-evo-case-best-score drv 'serving 'stress-case) 500) => #t)
              (check (file-exists? leaf) => #t)
              ;; Atomically persisted evolution JSON MUST parse cleanly with zero truncation
              (let ((parsed (string->json (read-file-string leaf)
                              (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))))
                (check (and (hash-table? parsed) (hash-key? parsed "vsync-yield-us")) => #t))))
          (finally (%rm-rf! cdir)))))))
