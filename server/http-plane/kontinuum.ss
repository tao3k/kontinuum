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
;;;   kontinuum serve [flags]         True-SMP OpenAI HTTP/1.1 + SSE inference server
;;;   kontinuum gateway [http-port]   0-MB-GPU Delimited-Continuation SSE gateway
;;;   kontinuum mesh [flags]          Co-resident IDWR Mesh EMMU serving daemon
;;;   kontinuum desktop [worker-port] Interactive Cognitive DAG control-plane CLI
;;;   kontinuum help | -h | --help    Print this help message
;;;   kontinuum version | --version   Print version banner

(import (rename-in :tao3k/kontinuum/server/http-plane/kontinuum-serve (main serve-main))
        (rename-in :tao3k/kontinuum/server/delimited-control/cli (main desktop-main))
        (rename-in :tao3k/kontinuum/server/idwr-mesh/idwr-mesh-serve (main mesh-main)))

(export parse-kontinuum-cli-command
        apply-serve-cli-flags!
        kontinuum-usage-string
        main)

(def (kontinuum-usage-string)
  (string-append
    "Kontinuum Unified True-SMP Binary\n\n"
    "Usage:\n"
    "  kontinuum serve [--port N] [--model-dir PATH] [--dtype D] [--backend B] [--format F]\n"
    "                  [--linear-mode M] [--kv-dtype K] [--max-seq-len N]\n"
    "  kontinuum gateway [http-port]\n"
    "  kontinuum mesh [--port 19480] [--self-check] [--max-seconds N] [--auto-rehydrate]\n"
    "                 [--checkpoint-on-exit] [--checkpoint-interval-sec N]\n"
    "                 [--auto-compact-retracted-threshold N] [--max-clusters-per-tenant N]\n"
    "                 [--tenant-policy-file PATH] [--audit-log-path PATH]\n"
    "                 [--audit-max-bytes N] [gguf/kidx/pack flags]\n"
    "  kontinuum desktop [worker-port]\n"
    "  kontinuum help | --help | -h\n"
    "  kontinuum version | --version | -V\n"))

;; Map ergonomic `serve` CLI flags directly onto the canonical `KONTINUUM_*` env vars.
;; Returns `(values ok? error-string-or-#f)`.
(def (apply-serve-cli-flags! args)
  (def flag->env
    '(("--port"        . "KONTINUUM_PORT")
      ("--model-dir"   . "KONTINUUM_MODEL_DIR")
      ("--model"       . "KONTINUUM_MODEL_DIR")
      ("--dtype"       . "KONTINUUM_DTYPE")
      ("--backend"     . "KONTINUUM_BACKEND")
      ("--format"      . "KONTINUUM_FORMAT")
      ("--linear-mode" . "KONTINUUM_LINEAR_MODE")
      ("--kv-dtype"    . "KONTINUUM_KV_DTYPE")
      ("--max-seq-len" . "KONTINUUM_MAX_SEQ_LEN")))
  (let lp ((xs args))
    (cond
     ((null? xs) (values #t #f))
     ((or (string=? (car xs) "--help") (string=? (car xs) "-h"))
      (values 'help #f))
     (else
      (let ((p (assoc (car xs) flag->env)))
        (cond
         ((not p)
          (values #f (string-append "unknown serve flag: " (car xs))))
         ((null? (cdr xs))
          (values #f (string-append "missing value for flag: " (car xs))))
         (else
          (setenv (cdr p) (cadr xs))
          (lp (cddr xs)))))))))

;; Pure subcommand classifier returning `(values mode-sym rest-args)`.
(def (parse-kontinuum-cli-command args (has-model-env? #f))
  (cond
   ((null? args)
    (if has-model-env?
      (values 'serve '())
      (values 'desktop '())))
   ((or (string=? (car args) "help")
        (string=? (car args) "--help")
        (string=? (car args) "-h"))
    (values 'help '()))
   ((or (string=? (car args) "version")
        (string=? (car args) "--version")
        (string=? (car args) "-V"))
    (values 'version '()))
   ((string=? (car args) "serve")
    (values 'serve (cdr args)))
   ((string=? (car args) "gateway")
    (values 'gateway (cdr args)))
   ((or (string=? (car args) "mesh")
        (string=? (car args) "mesh-serve"))
    (values 'mesh (cdr args)))
   ((or (string=? (car args) "desktop")
        (string=? (car args) "cli")
        (string=? (car args) "repl"))
    (values 'desktop (cdr args)))
   ((string->number (car args))
    (values 'desktop args))
   (else
    (values 'unknown args))))

(def (main . args)
  (let ((model-env (getenv "KONTINUUM_MODEL_DIR" #f)))
    (let-values (((mode rest)
                  (parse-kontinuum-cli-command
                    args
                    (and (string? model-env) (fx> (string-length model-env) 0)))))
      (case mode
        ((help)
         (display (kontinuum-usage-string))
         (force-output))
        ((version)
         (displayln "kontinuum (unified True-SMP binary)")
         (force-output))
        ((serve)
         (let-values (((ok? err) (apply-serve-cli-flags! rest)))
           (cond
            ((eq? ok? 'help)
             (display (kontinuum-usage-string))
             (force-output))
            ((not ok?)
             (display (string-append err " — run `kontinuum --help`\n") (current-error-port))
             (exit 2))
            (else
             (serve-main)))))
        ((gateway)
         (apply desktop-main (cons "serve" rest)))
        ((mesh)
         (apply mesh-main rest))
        ((desktop)
         (apply desktop-main rest))
        (else
         (display (string-append "Unknown subcommand: " (car rest) "\n\n"
                                 (kontinuum-usage-string))
                  (current-error-port))
         (exit 2))))))
