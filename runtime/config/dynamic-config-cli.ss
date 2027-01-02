;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCli
;;;
;;; Declarative `:std/cli/getopt` command handler for `kontinuum config <action>`
;;; (invoked by the unified `bin: "kontinuum"` entrypoint). Zero hand-rolled
;;; flag loops.

(import :std/cli/getopt
        :std/encoding/json
        (only-in :tao3k/kontinuum/profiles/config/objects DefaultConfigInterface.)
        "dynamic-config.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-read-file-string)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-displayln))

(export
  run-kontinuum-config-subcommand!)

;; Declarative `:std/cli/getopt` specification shared by all `kontinuum config` actions.
(def %config-cli-opts
  (getopt
    (flag   'help       "-h" "--help"       help: "Show usage")
    (option 'config-dir "-c" "--config-dir" default: #f help: "Dynamic config directory")
    (option 'domain          "--domain"     default: #f help: "Target config domain id")
    (option 'patch-json      "--patch-json" default: #f help: "Inline JSON patch payload")
    (option 'patch-file      "--patch-file" default: #f help: "JSON patch file path")
    (option 'preset          "--preset"     default: #f help: "Workload preset id")))

(def (%print-config-cli-usage!)
  (for-each host-console-displayln
    '("Usage:"
      "  kontinuum config sync        --config-dir <DIR>"
      "  kontinuum config show        --config-dir <DIR> [--domain <id>]"
      "  kontinuum config status      --config-dir <DIR>"
      "  kontinuum config check       --config-dir <DIR>"
      "  kontinuum config domains     --config-dir <DIR>"
      "  kontinuum config doctor      --config-dir <DIR>"
      "  kontinuum config export      --config-dir <DIR>"
      "  kontinuum config presets     --config-dir <DIR>"
      "  kontinuum config plan-preset --config-dir <DIR> --preset <id>"
      "  kontinuum config schema      --config-dir <DIR> [--domain <id>]"
      "  kontinuum config explain     --config-dir <DIR> [--domain <id>]"
      "  kontinuum config history     --config-dir <DIR> [--domain <id>]"
      "  kontinuum config plan        --config-dir <DIR> [--domain <id>] (--patch-json <JSON> | --patch-file <FILE>)"
      "  kontinuum config reload      --config-dir <DIR> --domain <id> (--patch-json <JSON> | --patch-file <FILE>)"
      "  kontinuum config rollback    --config-dir <DIR> --domain <id>")))

(def (%resolve-patch-payload opt)
  (let ((pj (hash-get opt 'patch-json))
        (pf (hash-get opt 'patch-file)))
    (cond
      ((string? pj) pj)
      ((and (string? pf) (host-storage-file-exists? pf))
       (host-storage-read-file-string pf))
      (else #f))))

(def (%emit-json-result res)
  (host-console-displayln (json->string res))
  (if (hash-get res "ok") 0 2))

(def (%for-each-domain rt dom render-fn)
  (for-each (lambda (d) (host-console-displayln "[" d "] " (render-fn rt d)))
            (if dom (list dom) (dynamic-config-domain-ids rt)))
  0)

;; Declarative action dispatch table: `action-name -> (lambda (rt dir dom opt) => exit-code)`.
(def +config-cli-actions+
  (list
    (cons "sync"
      (lambda (rt dir _dom _opt)
        (dynamic-config-sync-dir! rt dir)
        (host-console-displayln "CONFIG_SYNC_OK dir=" dir " domains=" (dynamic-config-domain-ids rt))
        0))
    (cons "show"
      (lambda (rt dir dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%for-each-domain rt dom dynamic-config-export-json-string)))
    (cons "status"
      (lambda (rt dir _dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%emit-json-result (dynamic-config-active-tile-catalog-status-hash rt))))
    (cons "domains"
      (lambda (rt dir _dom _opt)
        (dynamic-config-load-dir! rt dir)
        (host-console-displayln (json->string (dynamic-config-domains-manifest-hash rt)))
        0))
    (cons "doctor"
      (lambda (rt dir _dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%emit-json-result (dynamic-config-doctor-hash rt))))
    (cons "export"
      (lambda (rt dir _dom _opt)
        (dynamic-config-load-dir! rt dir)
        (host-console-displayln (json->string (dynamic-config-bundle-export-hash rt)))
        0))
    (cons "presets"
      (lambda (_rt _dir _dom _opt)
        (host-console-displayln (json->string (dynamic-config-presets-catalog-hash)))
        0))
    (cons "plan-preset"
      (lambda (rt dir _dom opt)
        (dynamic-config-load-dir! rt dir)
        (let ((preset (hash-get opt 'preset)))
          (if (not (and (string? preset) (fx> (string-length preset) 0)))
            (begin (host-console-displayln "ERROR: plan-preset requires --preset <id>") 2)
            (%emit-json-result (dynamic-config-plan-preset-hash rt preset))))))
    (cons "schema"
      (lambda (rt dir dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%for-each-domain rt dom (lambda (r d) (json->string (dynamic-config-domain-schema-hash r d))))))
    (cons "explain"
      (lambda (rt dir dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%for-each-domain rt dom (lambda (r d) (json->string (dynamic-config-explain-domain-hash r d))))))
    (cons "history"
      (lambda (rt dir dom _opt)
        (dynamic-config-load-dir! rt dir)
        (%for-each-domain rt dom (lambda (r d) (json->string (dynamic-config-history-hash r d))))))
    (cons "plan"
      (lambda (rt dir dom opt)
        (dynamic-config-load-dir! rt dir)
        (let ((payload (%resolve-patch-payload opt)))
          (if (not payload)
            (begin (host-console-displayln "ERROR: plan requires --patch-json <JSON> or --patch-file <FILE>") 2)
            (%emit-json-result
              (if dom
                (dynamic-config-plan-json-hash rt dom payload)
                (dynamic-config-plan-bundle-hash rt payload)))))))
    (cons "reload"
      (lambda (rt dir dom opt)
        (dynamic-config-load-dir! rt dir)
        (let ((payload (%resolve-patch-payload opt)))
          (if (or (not dom) (not payload))
            (begin (host-console-displayln "ERROR: reload requires --domain <id> and (--patch-json <JSON> | --patch-file <FILE>)") 2)
            (let-values (((ok? gen info) (dynamic-config-reload-json! rt dom payload)))
              (%emit-json-result (hash ("ok" ok?)
                                       ("domain" (symbol->string dom))
                                       ("active_gen" gen)
                                       ("detail" (if ok? "json-swapped" info)))))))))
    (cons "rollback"
      (lambda (rt dir dom _opt)
        (dynamic-config-load-dir! rt dir)
        (if (not dom)
          (begin (host-console-displayln "ERROR: rollback requires --domain <id>") 2)
          (let-values (((ok? gen info) (dynamic-config-rollback! rt dom)))
            (%emit-json-result (hash ("ok" ok?)
                                     ("domain" (symbol->string dom))
                                     ("active_gen" gen)
                                     ("detail" (if ok? "rolled-back" info))))))))
    (cons "check"
      (lambda (rt dir _dom _opt)
        (with-catch
          (lambda (e)
            (host-console-displayln "CONFIG_CHECK_FAIL: "
              (call-with-output-string (lambda (p) (display-exception e p))))
            2)
          (lambda ()
            (let* ((entries (dynamic-config-parse-dir-interface dir))
                   (loaded  (dynamic-config-load-dir! rt dir)))
              (host-console-displayln "CONFIG_CHECK_OK dir=" dir
                " declared_domains=" (length entries)
                " loaded_leaves=" loaded)
              0)))))))

(def (run-kontinuum-config-subcommand! args (iface DefaultConfigInterface.))
  (if (or (null? args)
          (string=? (car args) "help")
          (string=? (car args) "--help")
          (string=? (car args) "-h"))
    (begin (%print-config-cli-usage!) 0)
    (let* ((action (car args))
           (entry  (assoc action +config-cli-actions+)))
      (if (not entry)
        (begin (host-console-displayln "ERROR: unknown config action: " action) 2)
        (with-catch
          (lambda (e)
            (host-console-displayln "ERROR: "
              (call-with-output-string (lambda (p) (display-exception e p))))
            2)
          (lambda ()
            (let* ((opt (getopt-parse %config-cli-opts (cdr args)))
                   (dir (hash-get opt 'config-dir))
                   (ds  (hash-get opt 'domain))
                   (dom (and (string? ds) (fx> (string-length ds) 0) (string->symbol ds))))
              (cond
                ((hash-get opt 'help)
                 (%print-config-cli-usage!)
                 0)
                ((not (and (string? dir) (fx> (string-length dir) 0)))
                 (host-console-displayln "ERROR: missing --config-dir <DIR>")
                 2)
                (else
                 (let ((rt (make-dynamic-config-runtime iface config-dir: dir)))
                   ((cdr entry) rt dir dom opt)))))))))))
