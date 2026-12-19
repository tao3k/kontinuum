;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/funcs.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/profiles/inference/model-graph-families
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/profiles/platforms/funcs)

(include "conformance-funflow-runner.ss")

(def (%make-test-machine (pid 'wave30-base-machine))
  (let* ((hw UnifiedAmxProfile.)
         (m-ext (.o extension-id: 'test-models
                    catalog: (list (cons 'qwen3 Qwen3Profile.))))
         (o-ext (.o extension-id: 'test-ops
                    ops: (list (car +paired-k-verify-op-catalog+))
                    coalesced-narrow-factor: 1.0
                    zero-shift-factor: 1.0
                    fp32-epilogue-factor: 1.0)))
    (.o platform-id: pid
        adaptation-tier: 'profile-verified
        hardware: hw
        models: m-ext
        ops: o-ext
        op-limits: (tile-op-limits-from-hardware hw))))

(.def (PlatformProfileFuncsSpec. @ ConformanceFunflowSpec.)
  target-name:          "platform-profile-capability-and-routing-safety"
  source-path:          "profiles/platforms/funcs.ss"
  boundary-probe-id:    "platform-profile-capability-and-routing-safety:filter-catalog-overlay-cas-registry-and-validation-bounds"
  concurrency-probe-id: "platform-profile-capability-and-routing-safety:concurrent-8thread-registry-resolve-and-overlay-storm"
  attack-probe-id:      "platform-profile-capability-and-routing-safety:attack:malformed-ops-overlay-bad-mixin-or-sram-ceiling-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sram (cf-jint (cf-jref st "maxSramBytes")))
           (mmas (cf-jint (cf-jref st "maxLiveMmas")))
           (nops (cf-jint (cf-jref st "admittedOps")))
           (hw   (.o core-sram-bytes: sram max-live-mma-tiles: mmas))
           (ops  (let lp ((i 0) (acc '()))
                   (if (fx>= i nops)
                     (reverse acc)
                     (lp (fx+ i 1)
                         (cons (.o pso-name: (string-append "op-" (number->string i))
                                   sram-bytes: (fxquotient sram 2)
                                   live-mmas: (fxmax 1 (fxquotient mmas 2)))
                               acc))))))
      (cf-assert-eq! "trace-filter-ops" (length (filter-hw-admissible-ops ops hw)) nops)))

  boundary-check!:
  (lambda ()
    ;; 1. Pure helpers: filter-hw-admissible-ops, upsert-model-catalog-entry, resolve-models-catalog
    (let* ((hw (.o core-sram-bytes: 32768 max-live-mma-tiles: 8))
           (ok-op (.o pso-name: "ok" sram-bytes: 32768 live-mmas: 8))
           (hi-sram (.o pso-name: "hi-sram" sram-bytes: 32769 live-mmas: 4))
           (hi-mma (.o pso-name: "hi-mma" sram-bytes: 16384 live-mmas: 9))
           (kept (filter-hw-admissible-ops (list ok-op hi-sram hi-mma 'not-obj) hw)))
      (cf-assert-eq! "filter-exact-1" (length kept) 1)
      (cf-assert-eq! "filter-exact-kept-op" (.@ (car kept) pso-name) "ok")
      (cf-assert-eq! "filter-bad-hw" (filter-hw-admissible-ops (list ok-op) #f) '())
      (cf-assert-eq! "filter-bad-list" (filter-hw-admissible-ops 'bad hw) '()))
    (let* ((c0 (upsert-model-catalog-entry '() 'arch-a 'proto-1))
           (c1 (upsert-model-catalog-entry c0 'arch-b 'proto-2))
           (c2 (upsert-model-catalog-entry c1 'arch-a 'proto-3)))
      (cf-assert-eq! "upsert-len-2" (length c2) 2)
      (cf-assert-eq! "upsert-updated" (cdr (assq 'arch-a c2)) 'proto-3))
    (let ((base-mach (%make-test-machine 'wave30-base-machine)))
      (register-universal-machine-base! base-mach)
      (cf-assert-eq! "resolve-bad-arch-empty" (resolve-models-catalog (.@ base-mach models) "") #f)
      (cf-assert-eq! "resolve-bad-arch-int" (resolve-models-catalog (.@ base-mach models) 123) #f)
      (cf-assert-eq! "resolve-bad-models-ext" (resolve-models-catalog #f 'nonexistent-arch-xyz) #f)

      ;; 2. Machine validation, SRAM/MMA ceiling enforcement, CAS registry, and explain
      (cf-assert-true! "validate-base-ok" (eq? (validate-machine-profile! base-mach) base-mach))
      (cf-assert-true! "validate-base-cached" (eq? (validate-machine-profile! base-mach) base-mach))
      ;; Validating a second machine below the 256-entry cap must preserve the first entry in cache.
      (let* ((m1 (%make-test-machine 'wave30-cache-m1))
             (m2 (%make-test-machine 'wave30-cache-m2))
             (m1-hw (.@ m1 hardware))
             (m1-ops-cell (.@ (.@ m1 ops) ops))
             (m1-bad-op (.mix (.o sram-bytes: (fx+ (.@ m1-hw core-sram-bytes) 1))
                              (car m1-ops-cell))))
        (cf-assert-true! "validate-cache-m1-ok" (eq? (validate-machine-profile! m1) m1))
        (cf-assert-true! "validate-cache-m2-ok" (eq? (validate-machine-profile! m2) m2))
        (set-car! m1-ops-cell m1-bad-op)
        (cf-assert-true! "validate-cache-m1-retained" (eq? (validate-machine-profile! m1) m1)))
      (cf-assert-true! "validate-non-obj-err"
        (cf-rejects-error? (lambda () (validate-machine-profile! #f))))
      (let* ((hw (.@ base-mach hardware))
             (bad-sram-op (.mix (.o sram-bytes: (fx+ (.@ hw core-sram-bytes) 1))
                                (car (.@ (.@ base-mach ops) ops))))
             (bad-ops (.mix (.o ops: (list bad-sram-op)) (.@ base-mach ops))))
        (cf-assert-true! "reject-sram-ceiling"
          (cf-rejects-error? (lambda () (validate-platform-ops! bad-ops hw)))))
      (let ((custom (.mix (.o platform-id: 'wave30-test-machine) base-mach)))
        (register-machine-profile! custom)
        (cf-assert-true! "resolve-registered-sym" (eq? (resolve-machine-profile 'wave30-test-machine) custom))
        (cf-assert-true! "resolve-registered-str" (eq? (resolve-machine-profile "wave30-test-machine") custom))
        (cf-assert-eq! "resolve-empty-str" (resolve-machine-profile "") #f)
        (cf-assert-true! "registered-contains" (if (memq 'wave30-test-machine (registered-machine-profiles)) #t #f))
        (let ((ex (explain-machine-profile custom)))
          (cf-assert-eq! "explain-pid" (cdr (assq 'platform-id ex)) 'wave30-test-machine))
        (with-machine-profile custom
          (lambda ()
            (cf-assert-true! "with-machine-active" (eq? (active-machine-profile) custom)))))

      ;; 3. Dynamic overlay loading & fail-closed rejection of malformed overlays/mixins/factors
      (reset-platforms-funcs-fault-count!)
      (let-values (((ok? m) (try-load-machine-profile 'wave30-test-machine
                              dynamic-overlay: "{\"ops\":{\"coalesced-narrow-factor\":1.25}}")))
        (cf-assert-eq! "dyn-ops-cal-ok" ok? #t)
        (cf-assert-eq! "dyn-tier-adapted" (.@ m adaptation-tier) 'dynamic-ai-adapted))
      (for-each
        (lambda (thunk-reason)
          (let-values (((ok? why) ((car thunk-reason))))
            (cf-assert-eq! "try-load-reject-ok" ok? #f)
            (cf-assert-eq! "try-load-reject-why" why (cdr thunk-reason))))
        (list
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine hardware: 99))
                'invalid-hardware-override)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine mixins: '(not-an-object)))
                'invalid-machine-mixins)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine dynamic-overlay: "{bad-json"))
                'malformed-dynamic-overlay-json)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine dynamic-overlay: '(1 2 3)))
                'invalid-dynamic-overlay)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine dynamic-overlay: "{\"ops\":42}"))
                'invalid-dynamic-ops-overlay)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine dynamic-overlay: "{\"ops\":{\"specs\":\"bad\"}}"))
                'invalid-dynamic-ops-specs)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine
                             dynamic-overlay: "{\"ops\":{\"coalesced-narrow-factor\":-1.0}}"))
                'invalid-coalesced-narrow-factor)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine
                             dynamic-overlay: "{\"ops\":{\"zero-shift-factor\":0}}"))
                'invalid-zero-shift-factor)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine
                             dynamic-overlay: "{\"ops\":{\"fp32-epilogue-factor\":-0.5}}"))
                'invalid-fp32-epilogue-factor)
          (cons (lambda () (try-load-machine-profile 'wave30-test-machine ai-op-specs: 'not-a-list))
                'invalid-ai-op-specs)))
      (cf-assert-true! "fault-count-tracked" (fx>= (platforms-funcs-fault-count) 1))
      (cf-assert-true! "load-machine-errors-on-bad"
        (cf-rejects-error? (lambda () (load-machine-profile 'wave30-test-machine hardware: 99))))))

  properties:
  (list
    (cf-property 'filter-admissible-ops-never-exceeds-hw-caps
      (gen-fixnum-range 8192 65536)
      (lambda (_spec sram)
        (let* ((hw (.o core-sram-bytes: sram max-live-mma-tiles: 8))
               (ops (list (.o sram-bytes: (fx- sram 1) live-mmas: 4)
                          (.o sram-bytes: sram live-mmas: 8)
                          (.o sram-bytes: (fx+ sram 1) live-mmas: 4)
                          (.o sram-bytes: 4096 live-mmas: 9)))
               (res (filter-hw-admissible-ops ops hw)))
          (fx= (length res) 2)))
      trials: 30 seed: 30401)
    (cf-property 'invalid-narrow-factor-always-rejected
      (gen-fixnum-range -50 0)
      (lambda (_spec bad-f)
        (let ((base-mach (%make-test-machine 'wave30-pbt-base)))
          (let-values (((ok? why) (try-load-machine-profile base-mach
                                    dynamic-overlay: (hash ("ops" (hash ("coalesced-narrow-factor" bad-f)))))))
            (and (not ok?) (eq? why 'invalid-coalesced-narrow-factor)))))
      trials: 30 seed: 30402))

  worker-setup:
  (lambda ()
    (let ((base-mach (%make-test-machine 'wave30-worker-base)))
      (register-universal-machine-base! base-mach)
      base-mach))

  worker-step!:
  (lambda (base-mach tid k)
    (let ((pid (string->symbol (string-append "wave30-w-" (number->string (fxmodulo (fx+ tid k) 4))))))
      (register-machine-profile! (.mix (.o platform-id: pid) base-mach))
      (let ((hit (resolve-machine-profile pid)))
        (cf-assert-true! "w-resolved" (not (not hit)))
        (cf-assert-eq! "w-pid-match" (.@ hit platform-id) pid))
      (let-values (((ok? why) (try-load-machine-profile base-mach dynamic-overlay: "{\"ops\":42}")))
        (cf-assert-eq! "w-bad-ops-rejected" ok? #f)
        (cf-assert-eq! "w-bad-ops-why" why 'invalid-dynamic-ops-overlay))))

  attack-check!:
  (lambda (_final-st _doc)
    (let ((base-mach (%make-test-machine 'wave30-attack-base)))
      (let-values (((ok1 _w1) (try-load-machine-profile base-mach dynamic-overlay: "{\"ops\":42}"))
                   ((ok2 _w2) (try-load-machine-profile base-mach mixins: '(42)))
                   ((ok3 _w3) (try-load-machine-profile base-mach hardware: 'bad)))
        (and (not ok1) (not ok2) (not ok3))))))

(def (main . args)
  (conformance-funflow-main! PlatformProfileFuncsSpec. args))
