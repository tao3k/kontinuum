;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   ServeBootConfigPlanTest
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & CLI/Catalog Integration Suite for Kontinuum's unified POO
;;; production server boot planner, fail-closed coupled `doctor` preflight,
;;; `--dry-run-boot`, deduplicated `/v1/models` live catalog union, and
;;; wait-free `/health` dynamic-config summary (`REQ-SBCP-1..6`).

(export ServeBootConfigPlanSpec.
        serve-boot-config-plan-pbt-test
        serve-boot-config-plan-extra-unit-test)

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/config/presets
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/serve-boot-config)

(def %sbcp-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont-sbcp-" tag "-"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000)))))))
    (create-directory* d)
    d))

(def (%write-str! path s)
  (call-with-output-file path (lambda (p) (display s p))))

(def (%list-nodup? xs)
  (let ((seen (make-hash-table)))
    (let lp ((cur xs))
      (cond
       ((null? cur) #t)
       ((hash-get seen (car cur)) #f)
       (else
        (hash-put! seen (car cur) #t)
        (lp (cdr cur)))))))

(def (%env-from-alist alist)
  (lambda (k)
    (let ((p (assoc k alist)))
      (and p (cdr p)))))

(.def (ServeBootConfigPlanEngine. @ [AlgorithmEngineBase.])
  feature-name: 'serve-boot-config-plan
  execute: (lambda (rt)
             (build-dynamic-models-payload "qwen4-35b-a3b-moe" rt)))

(define-algorithm-spec ServeBootConfigPlanSpec. [AlgorithmVerificationSpec.]
  (engine: ServeBootConfigPlanEngine.)
  (feature: 'serve-boot-config-plan)

  (properties
    (property "four-layer-boot-precedence-and-provenance"
      (spec)
      (trials: 24)
      (seed: 641)
      ((idx (gen-fixnum-range 0 3))
       (port-delta (gen-fixnum-range 0 2000)))
      (let* ((presets '("interactive-low-latency"
                        "deep-reasoning-verified"
                        "dense-high-throughput"
                        "host-symbiotic-quiet"))
             (pid   (list-ref presets idx))
             (pnum  (fx+ 8080 port-delta))
             (env-f (%env-from-alist
                      (list (cons "KONTINUUM_PORT" (number->string pnum))
                            (cons "KONTINUUM_MAX_SEQ_LEN" "8192")))))
        (let-values (((ok? plan rt)
                      (resolve-serve-boot-plan
                        env-lookup: env-f
                        preset: pid
                        strict-doctor?: #t
                        dry-run?: #f)))
          (and ok?
               (dynamic-config-runtime? rt)
               (fx= (serve-boot-plan-param plan "port" 0) pnum)
               (string=? (serve-boot-plan-provenance plan "port") "cli-env")
               (fx= (serve-boot-plan-param plan "max_seq_len" 0) 8192)
               (string=? (serve-boot-plan-provenance plan "max_seq_len") "cli-env")
               (string=? (serve-boot-plan-provenance plan "backend") "base-defaults")
               (eq? (hash-get plan "doctor_ok") #t)
               (string? (hash-get plan "bundle_digest"))
               (fx= (string-length (hash-get plan "bundle_digest")) 64)))))

    (property "models-catalog-union-always-unique-and-complete"
      (spec)
      (trials: 24)
      (seed: 642)
      ((pidx (gen-fixnum-range 0 3))
       (lidx (gen-fixnum-range 0 2)))
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface.))
             (presets '("interactive-low-latency"
                        "deep-reasoning-verified"
                        "dense-high-throughput"
                        "host-symbiotic-quiet"))
             (loaded-ids '("qwen4-35b-a3b-moe" "gemma4-31b-dense" "custom-local-ckpt"))
             (pid (list-ref presets pidx))
             (lid (list-ref loaded-ids lidx)))
        (dynamic-config-apply-preset! rt pid)
        (let* ((resp (build-dynamic-models-payload lid rt))
               (data (hash-get resp "data"))
               (ids  (map (lambda (m) (hash-get m "id")) data))
               (cat  (map (lambda (p) (if (symbol? (car p)) (symbol->string (car p)) (car p)))
                          (dynamic-config-active-model-profiles rt)))
               (hlth (build-dynamic-config-health-summary rt pid)))
          (and (equal? (hash-get resp "object") "list")
               (pair? ids)
               (string=? (car ids) lid)
               (%list-nodup? ids)
               (andmap (lambda (cid) (if (member cid ids) #t #f)) cat)
               (eq? (hash-get hlth "mounted") #t)
               (equal? (hash-get hlth "preset") pid)
               (eq? (hash-get hlth "doctor_ok") #t)
               (string? (hash-get hlth "bundle_digest"))
               (fx= (string-length (hash-get hlth "bundle_digest")) 64))))))

  (complexity
    (law "models-catalog-union-const-time"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt _sz)
        (length (hash-get (build-dynamic-models-payload "qwen4-35b-a3b-moe" rt) "data")))))

  (benchmarks
    (benchmark "dynamic-models-catalog-and-health-projection"
      (spec)
      (iters: 300)
      (warmup: 20)
      (samples: 3)
      (setup: ()
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt)
        (build-dynamic-models-payload "qwen4-35b-a3b-moe" rt)))))

(define-algorithm-test-suite serve-boot-config-plan-pbt-test
  "Server.HttpPlane Unified POO Boot Plan & Live Catalog PBT (REQ-SBCP-1..6)"
  ServeBootConfigPlanSpec.)

(def serve-boot-config-plan-extra-unit-test
  (test-suite "Server.HttpPlane Boot Doctor Preflight, Dry-Run, Sizing & CLI Integration"

    (test-case "REQ-SBCP-2 & 3: Fail-closed coupled boot doctor preflight & zero-side-effect dry-run-boot"
      (let ((live-rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (install-active-serve-boot-runtime! live-rt "interactive-low-latency")
        (let ((orig-dig (dynamic-config-bundle-digest live-rt))
              (orig-pre (active-serve-preset-id)))
          ;; 1. Valid dry-run with a different preset leaves live runtime untouched.
          (let* ((buf (open-output-string))
                 (rc  (run-serve-dry-run-boot!
                        env-lookup: (%env-from-alist '(("KONTINUUM_PORT" . "9090")))
                        preset: "deep-reasoning-verified"
                        out-port: buf))
                 (out (get-output-string buf))
                 (doc (string->json out %sbcp-json-opts)))
            (check rc => 0)
            (check (hash-get doc "ok") => #t)
            (check (hash-get doc "dry_run") => #t)
            (check (hash-get doc "preset") => "deep-reasoning-verified")
            (check (hash-get doc "doctor_ok") => #t)
            (check (eq? (active-serve-dynamic-config-runtime) live-rt) => #t)
            (check (active-serve-preset-id) => orig-pre)
            (check (dynamic-config-bundle-digest live-rt) => orig-dig))
          ;; 2. Unknown preset fails closed with exit code 2.
          (let* ((buf (open-output-string))
                 (rc  (run-serve-dry-run-boot!
                        env-lookup: (%env-from-alist '())
                        preset: "nonexistent-preset-id"
                        out-port: buf)))
            (check rc => 2))
          ;; 3. Invalid port bounds fail closed (`rt == #f`).
          (let-values (((ok? plan rt)
                        (resolve-serve-boot-plan
                          env-lookup: (%env-from-alist '(("KONTINUUM_PORT" . "99999")))
                          strict-doctor?: #t
                          dry-run?: #f)))
            (check ok? => #f)
            (check rt => #f)
            (check (string? (hash-get plan "error")) => #t))
          ;; 4. Coupled cross-domain doctor violation from `<config-dir>` fails closed!
          (let ((dir (%make-temp-dir "bad-doctor")))
            (%write-str! (path-expand "serving.json" dir)
                         "{\"enable-thinking\":true,\"thinking-max-tokens\":64,\"answer-max-tokens\":256}")
            (%write-str! (path-expand "interface.ss" dir)
                         "(config-interface (serving (json \"serving.json\")))\n")
            (let-values (((ok? plan rt)
                          (resolve-serve-boot-plan
                            env-lookup: (%env-from-alist '())
                            config-dir: dir
                            strict-doctor?: #t
                            dry-run?: #f)))
              (check ok? => #f)
              (check rt => #f)
              (check (hash-get plan "doctor_ok") => #f)
              (check (string? (hash-get plan "error")) => #t))))))

    (test-case "REQ-SBCP-6: Pure boot sizing helpers, request controls, CLI manifest flags & banners"
      (check (resolve-serve-weight-mem-mode "auto" 3000000000 0) => 1)
      (check (resolve-serve-weight-mem-mode "q2t-mmap" 0 0) => 3)
      (let-values (((dec sm) (resolve-serve-ssm-policy #t "auto" "auto" 0 2097152 128)))
        (check dec => 1)
        (check sm => 2))
      (let-values (((dec sm) (resolve-serve-ssm-policy #t "auto" "auto" 1 2097152 128)))
        (check dec => 1)
        (check sm => 0))
      (let* ((rctl (resolve-serve-request-controls
                     (hash ("enable_thinking" #f) ("max_tokens" 128) ("priority" "high")))))
        (check (vector-ref rctl 0) => #f)
        (check (vector-ref rctl 1) => 128)
        (check (vector-ref rctl 5) => 1))
      (let ((alist (proto-cli-serve-flag-env-alist))
            (usage (kontinuum-usage-string)))
        (check (assoc "--preset" alist) => '("--preset" . "KONTINUUM_PRESET"))
        (check (assoc "--dry-run-boot" alist) => '("--dry-run-boot" . "KONTINUUM_DRY_RUN_BOOT"))
        (check (rc-string-contains? usage "doctor") => #t)
        (check (rc-string-contains? usage "plan-preset") => #t))
      (let-values (((ok? err) (apply-serve-cli-flags! '("--preset" "host-symbiotic-quiet" "--dry-run-boot"))))
        (check ok? => #t)
        (check err => #f)
        (check (getenv "KONTINUUM_PRESET" #f) => "host-symbiotic-quiet")
        (check (getenv "KONTINUUM_DRY_RUN_BOOT" #f) => "1")))

    (test-case "REQ-SBCP-7: Profile-driven model_dir resolution honors cli-env > config-dir > workload-preset"
      (let-values (((ok? plan _rt)
                    (resolve-serve-boot-plan
                      env-lookup: (%env-from-alist '())
                      preset: "dense-high-throughput"
                      strict-doctor?: #t
                      dry-run?: #t)))
        (check ok? => #t)
        (check (serve-boot-plan-param plan "default_model_id" "") => "gemma4-31b-dense")
        (check (serve-boot-plan-param plan "model_dir" "") => ".cache/models/Gemma4-31B-Dense")
        (check (serve-boot-plan-provenance plan "model_dir") => "workload-preset"))
      (let-values (((ok2? plan2 _rt2)
                    (resolve-serve-boot-plan
                      env-lookup: (%env-from-alist '(("KONTINUUM_MODEL_DIR" . "/custom/weights/my-ckpt")))
                      preset: "dense-high-throughput"
                      strict-doctor?: #t
                      dry-run?: #t)))
        (check ok2? => #t)
        (check (serve-boot-plan-param plan2 "model_dir" "") => "/custom/weights/my-ckpt")
        (check (serve-boot-plan-provenance plan2 "model_dir") => "cli-env")))))
