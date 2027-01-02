;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Binary Entrypoint for Kontinuum (`bin: "kontinuum"`, `< 95 LOC`).
;;; Validates `HttpPlaneWithFeatures.` contract admissibility via `prefix-in hp.`
;;; before dispatching subcommand entrypoints via `prefix-in`.

(import :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        (prefix-in :tao3k/kontinuum/server/http-plane/interface hp.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (prefix-in :tao3k/kontinuum/server/http-plane/kontinuum-serve srv.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli dgw.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-process wrk.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve msh.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-cluster-router rtr.)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-config-dir)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-process-exit!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-display host-console-displayln
                 host-console-error-port host-console-flush-stdout!))

(export parse-kontinuum-cli-command
        apply-serve-cli-flags!
        kontinuum-usage-string
        main)

(def (main . args)
  (unless (hp.http-plane-admissible?)
    (error "kontinuum: HttpPlane POO contract assembly inadmissible"))
  (let ((model-env (host-env-get "KONTINUUM_MODEL_DIR" #f)))
    (let-values (((mode rest)
                  (parse-kontinuum-cli-command
                    args (hp.http-plane-nonempty-env? model-env))))
      (case mode
        ((help)
         (host-console-display (kontinuum-usage-string))
         (host-console-flush-stdout!))
        ((version)
         (host-console-displayln "kontinuum (unified Actor-Fanout Yuanxu binary)")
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
               (let* ((rc  (run-serve-dry-run-boot!))
                      (fed (l0gw.validate-live-federation-dry-run-boot!)))
                 (unless (and (fx= rc 0) fed)
                   (host-process-exit! (if (fx= rc 0) 2 rc))))
               (begin
                 (bootstrap-serve-dynamic-config!
                   (host-config-dir) preset: (host-env-get "KONTINUUM_PRESET" #f))
                 (srv.main)))))))
        ((config)
         (let ((rc (run-kontinuum-config-subcommand! rest)))
           (unless (fx= rc 0) (host-process-exit! rc))))
        ((gateway)
         (apply dgw.main (cons "serve" rest)))
        ((worker)
         (apply wrk.main rest))
        ((mesh)
         (apply msh.main rest))
        ((router)
         (apply rtr.main rest))
        ((repl)
         (apply dgw.main rest))
        (else
         (display (string-append "Unknown subcommand: " (car rest) "\n\n"
                                 (kontinuum-usage-string))
                  (host-console-error-port))
         (host-process-exit! 2))))))
