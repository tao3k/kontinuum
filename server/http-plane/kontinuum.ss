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
;;;   kontinuum serve [flags]         Actor-Fanout OpenAI HTTP/1.1 + SSE inference server
;;;   kontinuum gateway [http-port]   0-MB-GPU Delimited-Continuation SSE gateway
;;;   kontinuum mesh [flags]          Co-resident IDWR Mesh EMMU serving daemon
;;;   kontinuum router [flags]        Multi-node EMMU cluster router / K8s GIE EPP coordinator
;;;   kontinuum repl [worker-port]    Interactive Cognitive DAG control-plane CLI
;;;   kontinuum help | -h | --help    Print this help message
;;;   kontinuum version | --version   Print version banner

(import :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        (rename-in :tao3k/kontinuum/server/http-plane/kontinuum-serve (main serve-main))
        (rename-in :tao3k/kontinuum/server/delimited-control/cli (main control-plane-cli-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/moe-worker-main (main worker-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/idwr-mesh-serve (main mesh-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/idwr-cluster-router (main router-main))
        ;; Static AOT link roots for on-demand Worker compiler bridges (zero dev `dlopen` tax).
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 active-graph-pipeline-profile)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-dfa-collapse-bridge
                 slot-dfa-run-stream!)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-cone-frontends
                 StreamingNaturalForkCompiler.)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
                 idwr-emmu-rt-open)
        (only-in :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
                 moe-fast-rpc-dispatch-frame!)
        (only-in :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner
                 ascent-verify-workflow-schedule)
        (only-in :tao3k/kontinuum/runtime/decode/causal-spec-ascent
                 ascent-run-spec-tree-datalog)
        (only-in :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
                 start-span-kernel-supervisor!)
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
                 (let ((cdir   (host-env-get "KONTINUUM_CONFIG_DIR" #f))
                       (preset (host-env-get "KONTINUUM_PRESET" #f)))
                   (when (or (and (string? cdir) (fx> (string-length cdir) 0))
                             (and (string? preset) (fx> (string-length preset) 0)))
                     (bootstrap-serve-dynamic-config! cdir preset: preset)))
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
