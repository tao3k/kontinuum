;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Binary Entrypoint for Kontinuum (`bin: "kontinuum"`).
;;; Declared via `(exe: "kontinuum" bin: "kontinuum")` inside `server/http-plane/build.ss`
;;; — the SOLE `exe:` slot in the repository (zero top-level `bin/` directory,
;;; zero separate `kontinuum-serve` binary).
;;;
;;; Subcommands:
;;;   kontinuum gateway [http-port]   Canonical 0-MB-GPU Delimited-Continuation SSE gateway (zero-copy mmap real GGUFs)
;;;   kontinuum worker [port]         Isolated Metal 3 / wavefront GPU worker process for `kontinuum gateway`
;;;   kontinuum serve [flags]         Reference 0-ULP Actor-Fanout server (`<= 64 MiB` synthetic/oracle models)
;;;   kontinuum mesh [flags]          Co-resident IDWR Mesh EMMU serving daemon
;;;   kontinuum router [flags]        Multi-node EMMU cluster router / K8s GIE EPP coordinator
;;;   kontinuum repl [worker-port]    Interactive Cognitive DAG control-plane CLI
;;;   kontinuum help | -h | --help    Print this help message
;;;   kontinuum version | --version   Print version banner

(import :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        (rename-in :tao3k/kontinuum/server/http-plane/kontinuum-serve (main serve-main))
        (rename-in :tao3k/kontinuum/server/delimited-control/cli (main control-plane-cli-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/worker-process (main worker-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/idwr-mesh-serve (main mesh-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/idwr-cluster-router (main router-main))
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-config-dir)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-display host-console-displayln host-console-error-port host-console-flush-stdout!))

(export parse-kontinuum-cli-command
        apply-serve-cli-flags!
        kontinuum-usage-string
        main)

(def (main . args)
  (let ((model-env (host-env-get "KONTINUUM_MODEL_DIR" #f)))
    (let-values (((mode rest)
                  (parse-kontinuum-cli-command
                    args
                    (and (string? model-env) (fx> (string-length model-env) 0)))))
      (case mode
        ((help)
         (host-console-display (kontinuum-usage-string))
         (host-console-flush-stdout!))
        ((version)
         (host-console-displayln "kontinuum (unified Actor-Fanout binary)")
         (host-console-flush-stdout!))
        ((serve)
         (let-values (((ok? err) (apply-serve-cli-flags! rest)))
           (cond
            ((eq? ok? 'help)
             (host-console-display (kontinuum-usage-string))
             (host-console-flush-stdout!))
            ((not ok?)
             (display (string-append err " — run `kontinuum --help`\n") (host-console-error-port))
             (host-process-exit! 2))
            (else
             (if (serve-boot-truthy-string? (host-env-get "KONTINUUM_DRY_RUN_BOOT" #f))
               (let ((rc (run-serve-dry-run-boot!)))
                 (unless (fx= rc 0) (host-process-exit! rc)))
               (begin
                 (let ((cdir   (host-config-dir))
                       (preset (host-env-get "KONTINUUM_PRESET" #f)))
                   (bootstrap-serve-dynamic-config! cdir preset: preset))
                 (serve-main)))))))
        ((config)
         (let ((rc (run-kontinuum-config-subcommand! rest)))
           (unless (fx= rc 0) (host-process-exit! rc))))
        ((gateway)
         (apply control-plane-cli-main (cons "serve" rest)))
        ((worker)
         (apply worker-main rest))
        ((mesh)
         (apply mesh-main rest))
        ((router)
         (apply router-main rest))
        ((repl)
         (apply control-plane-cli-main rest))
        (else
         (display (string-append "Unknown subcommand: " (car rest) "\n\n"
                                 (kontinuum-usage-string))
                  (host-console-error-port))
         (host-process-exit! 2))))))
